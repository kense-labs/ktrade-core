// KTrade Core — Orderflow Footprint, CVD & TPO Market Profile Engine
// Aggregates tick trades into Bid x Ask footprint price levels with diagonal
// imbalances, computes exact Cumulative Volume Delta (from Binance taker_buy_vol
// or tick trades), and computes Session TPO Market Profile (IB, POC, VAH/VAL).

namespace kt_orderflow;

import std;
import math;
import kt_core.model.ohlcv;

struct FootprintLevel {
    price:          f64 = 0.0,
    bid_vol:        f64 = 0.0, // Aggressive sells hitting bid (is_buyer_maker == true)
    ask_vol:        f64 = 0.0, // Aggressive buys lifting ask (is_buyer_maker == false)
    buy_imbalance:  bool = false,
    sell_imbalance: bool = false,
}

struct FootprintBar {
    bar_idx:     i64 = 0,
    bar_time_ms: i64 = 0,
    tick_size:   f64 = 1.0,
    level_start: i64 = 0,
    level_len:   i64 = 0,
    total_buy:   f64 = 0.0,
    total_sell:  f64 = 0.0,
    delta:       f64 = 0.0,
    max_delta:   f64 = 0.0,
    min_delta:   f64 = 0.0,
    poc_price:   f64 = 0.0,
    imb_buys:    i32 = 0,
    imb_sells:   i32 = 0,
}

root struct FootprintStore {
    bars:   FootprintBar[>..] = [],
    levels: FootprintLevel[>..] = [],
}

struct TpoBucket {
    price_lo:  f64 = 0.0,
    price_hi:  f64 = 0.0,
    price_mid: f64 = 0.0,
    tpo_count: i32 = 0,
    in_va:     bool = false,
    is_poc:    bool = false,
}

root struct TpoProfile {
    buckets:   TpoBucket[>..] = [],
    poc_price: f64 = 0.0,
    vah_price: f64 = 0.0,
    val_price: f64 = 0.0,
    ib_high:   f64 = 0.0,
    ib_low:    f64 = 0.0,
    poor_high: bool = false,
    poor_low:  bool = false,
    total_tpo: i64 = 0,
}

// Compute bar-level volume delta.
// Uses exact aggressive buy volume (`taker_buy_vol`) when supplied by exchange
// (e.g. Binance Klines field 9), falling back to close-location proxy otherwise.
fn compute_bar_delta(b: kt_model::OHLCV) -> f64 {
    if b.volume <= 0.0 || !is_finite(b.volume) {
        return 0.0;
    }
    if b.taker_buy_vol > 0.0 && b.taker_buy_vol <= b.volume && is_finite(b.taker_buy_vol) {
        return (2.0 * b.taker_buy_vol) - b.volume;
    }
    let span = b.high - b.low;
    if span > 1e-12 {
        let ratio = clamp((b.close - b.low) / span, 0.0, 1.0);
        return ((2.0 * ratio) - 1.0) * b.volume;
    }
    if b.close >= b.open { b.volume } else { -b.volume }
}

// Compute per-bar delta and Cumulative Volume Delta (CVD) over an OHLCV slice.
fn compute_cvd_series(bars: const kt_model::OHLCV[:], delta_out: f64[>..]&, cvd_out: f64[>..]&) {
    delta_out.clear();
    cvd_out.clear();
    var acc: f64 = 0.0;
    for i in 0..bars.len {
        let d = compute_bar_delta(bars[i]);
        acc += d;
        delta_out.push(d);
        cvd_out.push(acc);
    }
}

fn fp_bucket_index(price: f64, tick_size: f64) -> i64 {
    if tick_size <= 1e-12 || !is_finite(price) { return 0; }
    floor((price / tick_size) + 0.5) as i64
}

fn clamp_tpo_buckets(requested: i64) -> i64
    ensures result >= 8 && result <= 120
{
    if requested < 8 { return 8; }
    if requested > 120 { return 120; }
    requested
}

fn va_target_count(total_tpo: i64) -> i64
    requires total_tpo >= 0 && total_tpo <= 1000000000
    ensures result >= 0 && result <= total_tpo
{
    (total_tpo * 70 + 99) / 100
}

// Choose a readable footprint tick step for a visible price level (~6-14 rows per bar).
fn auto_footprint_tick(bars: const kt_model::OHLCV[:], min_tick: f64) -> f64 {
    let base = max(1e-8, min_tick);
    if bars.len == 0 { return base; }
    var sum_rng: f64 = 0.0;
    let take = min(bars.len, 24);
    let start = bars.len - take;
    for i in start..bars.len {
        sum_rng += max(0.0, bars[i].high - bars[i].low);
    }
    let avg_rng = sum_rng / take;
    if avg_rng <= base * 8.0 { return base; }
    let raw = avg_rng / 8.0;
    let mult = max(1.0, floor((raw / base) + 0.5));
    mult * base
}

// Aggregate tick trades into FootprintBars aligned to OHLCV bar timestamps.
fn build_footprints_from_trades(
    bars: const kt_model::OHLCV[:],
    bar_interval_ms: i64,
    trades: const kt_model::AggTrade[:],
    tick_size_in: f64,
    imb_ratio: f64,
    store: FootprintStore&,
) {
    store.bars.clear();
    store.levels.clear();
    if bars.len == 0 || trades.len == 0 || bar_interval_ms <= 0 {
        return;
    }
    let tick = if tick_size_in > 1e-12 { tick_size_in } else { auto_footprint_tick(bars, 0.01) };
    let ratio = max(1.5, imb_ratio);

    for bi in 0..bars.len {
        let t0 = bars[bi].time;
        let t1 = if bi + 1 < bars.len { bars[bi + 1].time } else { t0 + bar_interval_ms };

        var lv_keys: i64[>..] = [];
        var lv_vals: FootprintLevel[>..] = [];
        var tot_buy: f64 = 0.0;
        var tot_sell: f64 = 0.0;
        var running_delta: f64 = 0.0;
        var max_d: f64 = 0.0;
        var min_d: f64 = 0.0;
        var has_trade = false;

        for ti in 0..trades.len {
            let tr = trades[ti];
            if tr.time_ms < t0 || tr.time_ms >= t1 { continue; }
            if tr.qty <= 0.0 || tr.price <= 0.0 { continue; }
            let bk = fp_bucket_index(tr.price, tick);
            var idx: i64 = -1;
            for k in 0..lv_keys.len {
                if lv_keys[k] == bk { idx = k; break; }
            }
            if idx < 0 {
                idx = lv_keys.len;
                lv_keys.push(bk);
                lv_vals.push(FootprintLevel { price: bk * tick, .. });
            }
            if tr.is_buyer_maker {
                lv_vals[idx].bid_vol += tr.qty;
                tot_sell += tr.qty;
                running_delta -= tr.qty;
            } else {
                lv_vals[idx].ask_vol += tr.qty;
                tot_buy += tr.qty;
                running_delta += tr.qty;
            }
            if !has_trade {
                max_d = running_delta;
                min_d = running_delta;
                has_trade = true;
            } else {
                if running_delta > max_d { max_d = running_delta; }
                if running_delta < min_d { min_d = running_delta; }
            }
        }
        if !has_trade { continue; }

        // Insertion-sort levels ascending by price for diagonal imbalance comparison
        for i in 1..lv_vals.len {
            let key_k = lv_keys[i];
            let key_v = lv_vals[i];
            var j = i - 1;
            while j >= 0 && lv_keys[j] > key_k {
                lv_keys[j + 1] = lv_keys[j];
                lv_vals[j + 1] = lv_vals[j];
                j -= 1;
            }
            lv_keys[j + 1] = key_k;
            lv_vals[j + 1] = key_v;
        }

        // Diagonal imbalances (Ask[k] vs Bid[k-1] for buy; Bid[k] vs Ask[k+1] for sell) & POC
        var poc_px = bars[bi].close;
        var poc_vol: f64 = -1.0;
        var imb_b: i32 = 0;
        var imb_s: i32 = 0;
        for k in 0..lv_vals.len {
            let tot_lv = lv_vals[k].bid_vol + lv_vals[k].ask_vol;
            if tot_lv > poc_vol {
                poc_vol = tot_lv;
                poc_px = lv_vals[k].price;
            }
            if k > 0 && lv_vals[k].ask_vol > 0.0 && lv_vals[k].ask_vol >= lv_vals[k - 1].bid_vol * ratio {
                lv_vals[k].buy_imbalance = true;
                imb_b += 1;
            }
            if k + 1 < lv_vals.len && lv_vals[k].bid_vol > 0.0 && lv_vals[k].bid_vol >= lv_vals[k + 1].ask_vol * ratio {
                lv_vals[k].sell_imbalance = true;
                imb_s += 1;
            }
        }

        let start_off = store.levels.len;
        for k in 0..lv_vals.len {
            store.levels.push(lv_vals[k]);
        }
        store.bars.push(FootprintBar {
            bar_idx:     bi,
            bar_time_ms: t0,
            tick_size:   tick,
            level_start: start_off,
            level_len:   lv_vals.len,
            total_buy:   tot_buy,
            total_sell:  tot_sell,
            delta:       tot_buy - tot_sell,
            max_delta:   max_d,
            min_delta:   min_d,
            poc_price:   poc_px,
            imb_buys:    imb_b,
            imb_sells:   imb_s,
        });
    }
}

// Compute Session TPO / Market Profile (Initial Balance, POC, 70% VAH/VAL, Poor High/Low).
fn compute_tpo_profile(
    bars: const kt_model::OHLCV[:],
    ib_bars: i64,
    num_buckets_in: i64,
    prof: TpoProfile&,
) {
    prof.buckets.clear();
    prof.poc_price = 0.0;
    prof.vah_price = 0.0;
    prof.val_price = 0.0;
    prof.ib_high = 0.0;
    prof.ib_low = 0.0;
    prof.poor_high = false;
    prof.poor_low = false;
    prof.total_tpo = 0;
    if bars.len == 0 { return; }

    let nb = clamp_tpo_buckets(num_buckets_in);
    var lo = bars[0].low;
    var hi = bars[0].high;
    for i in 1..bars.len {
        if bars[i].low < lo { lo = bars[i].low; }
        if bars[i].high > hi { hi = bars[i].high; }
    }
    let span = hi - lo;
    if span <= 1e-12 { return; }

    let ib_n = clamp(ib_bars, 1, bars.len);
    var ib_lo = bars[0].low;
    var ib_hi = bars[0].high;
    for i in 1..ib_n {
        if bars[i].low < ib_lo { ib_lo = bars[i].low; }
        if bars[i].high > ib_hi { ib_hi = bars[i].high; }
    }
    prof.ib_low = ib_lo;
    prof.ib_high = ib_hi;

    let step = span / nb;
    for b in 0..nb {
        let blo = lo + b * step;
        let bhi = blo + step;
        prof.buckets.push(TpoBucket {
            price_lo: blo,
            price_hi: bhi,
            price_mid: (blo + bhi) * 0.5,
            ..
        });
    }

    var total: i64 = 0;
    for i in 0..bars.len {
        let b0 = clamp(floor((bars[i].low - lo) / step) as i64, 0, nb - 1);
        let b1 = clamp(floor((bars[i].high - lo) / step) as i64, 0, nb - 1);
        for k in b0..(b1 + 1) {
            prof.buckets[k].tpo_count += 1;
            total += 1;
        }
    }
    prof.total_tpo = total;
    if total == 0 { return; }

    // Locate POC (bucket with maximum TPO count; tie-break closest to center)
    var poc_idx: i64 = 0;
    var best_tpo: i32 = -1;
    let center = nb / 2;
    for k in 0..nb {
        let c = prof.buckets[k].tpo_count;
        if c > best_tpo || (c == best_tpo && abs(k - center) < abs(poc_idx - center)) {
            best_tpo = c;
            poc_idx = k;
        }
    }
    prof.buckets[poc_idx].is_poc = true;
    prof.buckets[poc_idx].in_va = true;
    prof.poc_price = prof.buckets[poc_idx].price_mid;

    // Expand 70% Value Area outward from POC
    let target = va_target_count(min(total, 1000000000));
    var va_lo = poc_idx;
    var va_hi = poc_idx;
    var acc: i64 = prof.buckets[poc_idx].tpo_count;
    while acc < target && (va_lo > 0 || va_hi + 1 < nb) {
        let up_c: i64 = if va_hi + 1 < nb { prof.buckets[va_hi + 1].tpo_count } else { -1 };
        let dn_c: i64 = if va_lo > 0 { prof.buckets[va_lo - 1].tpo_count } else { -1 };
        if up_c >= dn_c && va_hi + 1 < nb {
            va_hi += 1;
            prof.buckets[va_hi].in_va = true;
            acc += up_c;
        } else if va_lo > 0 {
            va_lo -= 1;
            prof.buckets[va_lo].in_va = true;
            acc += dn_c;
        } else {
            break;
        }
    }
    prof.val_price = prof.buckets[va_lo].price_lo;
    prof.vah_price = prof.buckets[va_hi].price_hi;
    // Poor high / poor low: >=2 TPOs sitting right on extreme bucket (unfinished auction)
    prof.poor_high = prof.buckets[nb - 1].tpo_count >= 2;
    prof.poor_low  = prof.buckets[0].tpo_count >= 2;
}
