// KTrade Core — Formally Verified L2 Order Book Engine
// Maintains sorted top-N Bid (descending) and Ask (ascending) depth levels,
// monotonic sequence reconciliation (Binance/Hyperliquid), OBI, weighted mid,
// and resting liquidity wall detection with native `k verify` contracts.

namespace kt_orderflow;

import std;
import math;
import kt_core.model.ohlcv;

const MAX_BOOK_LEVELS: i64 = 64;

const SEQ_DROP_STALE: i32 = 0;
const SEQ_APPLY_OK:   i32 = 1;
const SEQ_GAP_RESYNC: i32 = 2;

struct OrderBookLevel {
    price:  f64 = 0.0,
    qty:    f64 = 0.0,
    orders: i32 = 1,
}

struct LiquidityWall {
    is_bid: bool = true,
    price:  f64 = 0.0,
    qty:    f64 = 0.0,
    ratio:  f64 = 0.0,
}

root struct OrderBookL2 {
    symbol:         u8[..32] = "",
    bids:           OrderBookLevel[64] = [OrderBookLevel { .. }; 64],
    asks:           OrderBookLevel[64] = [OrderBookLevel { .. }; 64],
    bid_count:      i64 = 0,
    ask_count:      i64 = 0,
    last_update_id: i64 = 0,
    timestamp_ms:   i64 = 0,
    seq_gaps:       i64 = 0,
    synced:         bool = false,
}

// Sequence reconciliation decision for exchange diff depth updates (e.g. Binance U..u).
// Proves every valid diff packet maps to an exact, disjoint action.
fn ob_seq_classify(last_id: i64, first_u: i64, final_u: i64) -> i32
    requires last_id >= 0 && first_u > 0 && final_u >= first_u
    ensures result >= 0 && result <= 2
    ensures (final_u <= last_id) == (result == 0)
    ensures (final_u > last_id && first_u <= last_id + 1) == (result == 1)
    ensures (first_u > last_id + 1) == (result == 2)
{
    if final_u <= last_id {
        return SEQ_DROP_STALE;
    }
    if first_u <= last_id + 1 {
        return SEQ_APPLY_OK;
    }
    SEQ_GAP_RESYNC
}

// Pure verified L2 count transition after inserting at sorted slot `pos`.
fn ob_next_count_after_insert(count: i64, pos: i64) -> i64
    requires count >= 0 && count <= 64 && pos >= 0 && pos < 64
    ensures result >= 1 && result <= 64 && result >= count
    ensures (count < 64) == (result == count + 1)
    ensures (count >= 63) == (result == 64)
{
    if count < 64 { count + 1 } else { 64 }
}

// Pure verified L2 count transition after deleting an existing level.
fn ob_next_count_after_delete(count: i64) -> i64
    requires count >= 1 && count <= 64
    ensures result >= 0 && result < 64 && result == count - 1
{
    count - 1
}

// Pure verified integer-tick spread calculation for non-crossed order books.
fn ob_spread_ticks(best_bid_ticks: i64, best_ask_ticks: i64) -> i64
    requires best_bid_ticks > 0 && best_ask_ticks > best_bid_ticks
    requires best_ask_ticks <= 1000000000000
    ensures result > 0 && result == best_ask_ticks - best_bid_ticks
{
    best_ask_ticks - best_bid_ticks
}

// Pure verified bid/ask dominance sign (-1 ask heavy, 0 balanced, +1 bid heavy).
fn ob_imbalance_sign(bid_units: i64, ask_units: i64) -> i32
    requires bid_units >= 0 && ask_units >= 0
    ensures result >= -1 && result <= 1
    ensures (bid_units > ask_units) == (result == 1)
    ensures (bid_units == ask_units) == (result == 0)
    ensures (bid_units < ask_units) == (result == -1)
{
    if bid_units > ask_units { return 1; }
    if bid_units < ask_units { return -1; }
    0
}

fn ob_clamp_depth(requested: i64, available: i64) -> i64
    requires available >= 0 && available <= 64
    ensures result >= 0 && result <= available && result <= 64
{
    if requested <= 0 {
        return 0;
    }
    if requested > available {
        return available;
    }
    requested
}

fn ob_clear(ob: OrderBookL2&) {
    ob.bid_count = 0;
    ob.ask_count = 0;
    ob.last_update_id = 0;
    ob.timestamp_ms = 0;
    ob.seq_gaps = 0;
    ob.synced = false;
}

fn valid_level_price(price: f64) -> bool {
    is_finite(price) && price > 0.0 && price < 1e300
}

fn valid_level_qty(qty: f64) -> bool {
    is_finite(qty) && qty >= 0.0 && qty < 1e300
}

// Insert, update, or remove (when qty == 0) a price level while maintaining strict sort order.
// descending=true for bids (highest first), descending=false for asks (lowest first).
fn ob_upsert_side(
    levels: OrderBookLevel[64]&,
    count: i64&,
    price: f64,
    qty: f64,
    orders: i32,
    descending: bool,
) -> bool {
    if count < 0 || count > MAX_BOOK_LEVELS {
        return false;
    }
    if !valid_level_price(price) || !valid_level_qty(qty) {
        return false;
    }
    let eps = max(1e-12, price * 1e-12);
    var pos: i64 = count;
    var found: i64 = -1;
    for i in 0..count {
        let lp = levels[i].price;
        if abs(lp - price) <= eps {
            found = i;
            break;
        }
        if descending {
            if price > lp {
                pos = i;
                break;
            }
        } else {
            if price < lp {
                pos = i;
                break;
            }
        }
    }

    if found >= 0 {
        if qty <= 1e-15 {
            // Remove deleted price level
            for j in found..(count - 1) {
                levels[j] = levels[j + 1];
            }
            count = ob_next_count_after_delete(count);
            return true;
        }
        levels[found].qty = qty;
        levels[found].orders = max(1, orders);
        return true;
    }

    if qty <= 1e-15 {
        return true;
    }
    if pos >= MAX_BOOK_LEVELS {
        return true;
    }
    let next_count = ob_next_count_after_insert(count, pos);
    var j = next_count - 1;
    while j > pos {
        levels[j] = levels[j - 1];
        j -= 1;
    }
    levels[pos] = OrderBookLevel { price: price, qty: qty, orders: max(1, orders) };
    count = next_count;
    true
}

// Apply full L2 snapshot; rejects invalid/crossed books atomically.
fn ob_apply_snapshot(
    ob: OrderBookL2&,
    symbol: const u8[:],
    update_id: i64,
    ts_ms: i64,
    bids: const OrderBookLevel[:],
    asks: const OrderBookLevel[:],
) -> bool {
    if update_id < 0 { return false; }
    var tmp_bids: OrderBookLevel[64] = [OrderBookLevel { .. }; 64];
    var tmp_asks: OrderBookLevel[64] = [OrderBookLevel { .. }; 64];
    var bc: i64 = 0;
    var ac: i64 = 0;

    for i in 0..bids.len {
        let lv = bids[i];
        if lv.qty <= 1e-15 { continue; }
        if !ob_upsert_side(tmp_bids, bc, lv.price, lv.qty, lv.orders, true) {
            return false;
        }
    }
    for i in 0..asks.len {
        let lv = asks[i];
        if lv.qty <= 1e-15 { continue; }
        if !ob_upsert_side(tmp_asks, ac, lv.price, lv.qty, lv.orders, false) {
            return false;
        }
    }
    // Reject crossed book (best_bid >= best_ask)
    if bc > 0 && ac > 0 && tmp_bids[0].price >= tmp_asks[0].price {
        return false;
    }

    kt_model::copy_str32(ob.symbol, symbol);
    for i in 0..bc { ob.bids[i] = tmp_bids[i]; }
    for i in 0..ac { ob.asks[i] = tmp_asks[i]; }
    ob.bid_count = bc;
    ob.ask_count = ac;
    ob.last_update_id = update_id;
    ob.timestamp_ms = ts_ms;
    ob.synced = (bc > 0 || ac > 0);
    true
}

// Apply incremental diff depth packet using monotonic update IDs.
// Returns true if book remains synced, false if a sequence gap demands snapshot resync.
fn ob_apply_diff(
    ob: OrderBookL2&,
    first_u: i64,
    final_u: i64,
    ts_ms: i64,
    bid_diffs: const OrderBookLevel[:],
    ask_diffs: const OrderBookLevel[:],
) -> bool {
    if !ob.synced || ob.last_update_id < 0 || first_u <= 0 || final_u < first_u {
        return false;
    }
    let decision = ob_seq_classify(ob.last_update_id, first_u, final_u);
    if decision == SEQ_DROP_STALE {
        return true;
    }
    if decision == SEQ_GAP_RESYNC {
        ob.seq_gaps += 1;
        ob.synced = false;
        return false;
    }

    for i in 0..bid_diffs.len {
        let lv = bid_diffs[i];
        let _ = ob_upsert_side(ob.bids, ob.bid_count, lv.price, lv.qty, lv.orders, true);
    }
    for i in 0..ask_diffs.len {
        let lv = ask_diffs[i];
        let _ = ob_upsert_side(ob.asks, ob.ask_count, lv.price, lv.qty, lv.orders, false);
    }
    // Prune any crossed top levels caused by partial depth truncation
    while ob.bid_count > 0 && ob.ask_count > 0 && ob.bids[0].price >= ob.asks[0].price {
        let _ = ob_upsert_side(ob.bids, ob.bid_count, ob.bids[0].price, 0.0, 1, true);
    }
    ob.last_update_id = final_u;
    ob.timestamp_ms = ts_ms;
    true
}

fn ob_best_bid(ob: const OrderBookL2&) -> f64 {
    if ob.bid_count > 0 { ob.bids[0].price } else { 0.0 }
}

fn ob_best_ask(ob: const OrderBookL2&) -> f64 {
    if ob.ask_count > 0 { ob.asks[0].price } else { 0.0 }
}

fn ob_spread(ob: const OrderBookL2&) -> f64 {
    if ob.bid_count > 0 && ob.ask_count > 0 && ob.asks[0].price >= ob.bids[0].price {
        ob.asks[0].price - ob.bids[0].price
    } else {
        0.0
    }
}

fn ob_spread_bps(ob: const OrderBookL2&) -> f64 {
    let mid = ob_mid_price(ob);
    if mid > 1e-12 { (ob_spread(ob) / mid) * 10000.0 } else { 0.0 }
}

fn ob_mid_price(ob: const OrderBookL2&) -> f64 {
    if ob.bid_count > 0 && ob.ask_count > 0 {
        (ob.bids[0].price + ob.asks[0].price) * 0.5
    } else if ob.bid_count > 0 {
        ob.bids[0].price
    } else if ob.ask_count > 0 {
        ob.asks[0].price
    } else {
        0.0
    }
}

fn ob_weighted_mid(ob: const OrderBookL2&) -> f64 {
    if ob.bid_count == 0 || ob.ask_count == 0 {
        return ob_mid_price(ob);
    }
    let bq = ob.bids[0].qty;
    let aq = ob.asks[0].qty;
    let tot = bq + aq;
    if tot <= 1e-15 {
        return ob_mid_price(ob);
    }
    (ob.bids[0].price * aq + ob.asks[0].price * bq) / tot
}

// Top-N Order Book Imbalance in [-1.0, +1.0]: >0 bid heavy, <0 ask heavy.
fn ob_imbalance(ob: const OrderBookL2&, depth: i64 = 10) -> f64 {
    let bn = ob_clamp_depth(depth, clamp(ob.bid_count, 0, MAX_BOOK_LEVELS));
    let an = ob_clamp_depth(depth, clamp(ob.ask_count, 0, MAX_BOOK_LEVELS));
    var bv: f64 = 0.0;
    var av: f64 = 0.0;
    for i in 0..bn { bv += ob.bids[i].qty; }
    for i in 0..an { av += ob.asks[i].qty; }
    let tot = bv + av;
    if tot <= 1e-15 { return 0.0; }
    clamp((bv - av) / tot, -1.0, 1.0)
}

fn ob_total_depth(ob: const OrderBookL2&, depth: i64 = 20) -> f64, f64 {
    let bn = ob_clamp_depth(depth, clamp(ob.bid_count, 0, MAX_BOOK_LEVELS));
    let an = ob_clamp_depth(depth, clamp(ob.ask_count, 0, MAX_BOOK_LEVELS));
    var bv: f64 = 0.0;
    var av: f64 = 0.0;
    for i in 0..bn { bv += ob.bids[i].qty; }
    for i in 0..an { av += ob.asks[i].qty; }
    return bv, av;
}

// Detect resting liquidity walls where level qty >= mult * side_mean_qty.
fn ob_detect_walls(ob: const OrderBookL2&, mult: f64, out: LiquidityWall[>..]&) -> i64 {
    out.clear();
    let m = max(1.5, mult);
    let bc = clamp(ob.bid_count, 0, MAX_BOOK_LEVELS);
    let ac = clamp(ob.ask_count, 0, MAX_BOOK_LEVELS);
    if bc > 2 {
        var bsum: f64 = 0.0;
        for i in 0..bc { bsum += ob.bids[i].qty; }
        let bmean = bsum / bc;
        if bmean > 1e-12 {
            for i in 0..bc {
                let r = ob.bids[i].qty / bmean;
                if r >= m {
                    out.push(LiquidityWall { is_bid: true, price: ob.bids[i].price, qty: ob.bids[i].qty, ratio: r });
                }
            }
        }
    }
    if ac > 2 {
        var asum: f64 = 0.0;
        for i in 0..ac { asum += ob.asks[i].qty; }
        let amean = asum / ac;
        if amean > 1e-12 {
            for i in 0..ac {
                let r = ob.asks[i].qty / amean;
                if r >= m {
                    out.push(LiquidityWall { is_bid: false, price: ob.asks[i].price, qty: ob.asks[i].qty, ratio: r });
                }
            }
        }
    }
    out.len
}
