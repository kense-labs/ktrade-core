// KTrade Core — Local Paper & Bar-Replay Execution OMS + Automated Trade Journal (P3)
// Zero-I/O deterministic matching engine supporting Market, Limit, Stop, StopLimit,
// OCO groups, and Bracket (Entry + auto SL/TP) orders with formally verified cash/margin
// conservation, OCO mutual exclusion, circuit-breaker gating, and zero-lookahead replay.

namespace kt_exec;

import std;
import math;
import kt_core.model.ohlcv;
import kt_core.risk.position_sizer;
import kt_core.backtest.simulator;

enum OrderKind {
    Market,
    Limit,
    Stop,
    StopLimit,
}

enum OrderSide {
    Buy,
    Sell,
}

enum OrderStatus {
    Working,
    Filled,
    Cancelled,
    Rejected,
}

struct PaperOrder {
    id:           i64 = 0,
    oco_group_id: i64 = 0,
    symbol:       u8[..32] = "",
    side:         OrderSide = OrderSide.Buy,
    kind:         OrderKind = OrderKind.Market,
    status:       OrderStatus = OrderStatus.Working,
    qty:          f64 = 0.0,
    limit_price:  f64 = 0.0,
    stop_price:   f64 = 0.0,
    bracket_sl:   f64 = 0.0,
    bracket_tp:   f64 = 0.0,
    reduce_only:  bool = false,
    created_bar:  i64 = 0,
    created_ms:   i64 = 0,
    tag:          u8[..24] = "",
}

struct PaperPosition {
    symbol:         u8[..32] = "",
    side:           i32 = 0,        // 0=flat, +1=long, -1=short
    qty:            f64 = 0.0,
    avg_entry:      f64 = 0.0,
    margin_locked:  f64 = 0.0,
    realized_pnl:   f64 = 0.0,
    unrealized_pnl: f64 = 0.0,
    entry_fee:      f64 = 0.0,
    liq_price:      f64 = 0.0,
    entry_bar:      i64 = 0,
    entry_time_ms:  i64 = 0,
    init_risk_amt:  f64 = 0.0,
    mae_pct:        f64 = 0.0,
    mfe_pct:        f64 = 0.0,
}

struct JournalEntry {
    trade_id:      i64 = 0,
    symbol:        u8[..32] = "",
    timeframe:     u8[..16] = "",
    side:          i32 = 1,
    entry_time_ms: i64 = 0,
    exit_time_ms:  i64 = 0,
    entry_price:   f64 = 0.0,
    exit_price:    f64 = 0.0,
    qty:           f64 = 0.0,
    fees_paid:     f64 = 0.0,
    net_pnl:       f64 = 0.0,
    r_multiple:    f64 = 0.0,
    mae_pct:       f64 = 0.0,
    mfe_pct:       f64 = 0.0,
    capture_eff:   f64 = 0.0,
    exit_reason:   u8[..16] = "",
    recipe_uri:    u8[..160] = "",
    note:          u8[..96] = "",
}

root struct PaperAccount {
    cash_cents:        i64 = 1000000, // $10,000.00 default
    margin_cents:      i64 = 0,
    peak_eq_cents:     i64 = 1000000,
    day_start_cents:   i64 = 1000000,
    taker_fee_bps:     i64 = 5,
    maker_fee_bps:     i64 = 2,
    slippage_bps:      f64 = 2.0,
    leverage:          f64 = 2.0,
    maint_margin_rate: f64 = 0.005,
    risk_limits:       kt_risk::RiskLimits = kt_risk::RiskLimits { .. },
    next_order_id:     i64 = 1,
    next_oco_id:       i64 = 1,
    next_trade_id:     i64 = 1,
    halted_by_risk:    bool = false,
    orders:            PaperOrder[>..] = [],
    positions:         PaperPosition[>..] = [],
    journal:           JournalEntry[>..] = [],
}

// ── Formally Verified Core Invariants (`k verify --solver builtin`) ──

fn oms_can_lock_margin(cash_cents: i64, req_margin_cents: i64, fee_cents: i64) -> bool
    requires cash_cents >= 0 && cash_cents <= 100000000000
    requires req_margin_cents >= 0 && req_margin_cents <= 100000000000
    requires fee_cents >= 0 && fee_cents <= 1000000000
    ensures result == (cash_cents >= req_margin_cents + fee_cents)
{
    cash_cents >= req_margin_cents + fee_cents
}

fn oms_cash_after_lock(cash_cents: i64, req_margin_cents: i64, fee_cents: i64) -> i64
    requires cash_cents >= 0 && cash_cents <= 100000000000
    requires req_margin_cents >= 0 && req_margin_cents <= 100000000000
    requires fee_cents >= 0 && fee_cents <= 1000000000
    requires cash_cents >= req_margin_cents + fee_cents
    ensures result >= 0
    ensures result + req_margin_cents + fee_cents == cash_cents
{
    cash_cents - req_margin_cents - fee_cents
}

fn oms_oco_sibling_should_cancel(
    ord_id: i64,
    filled_id: i64,
    ord_oco: i64,
    filled_oco: i64,
    is_working: bool,
) -> bool
    requires ord_id >= 1 && filled_id >= 1 && ord_oco >= 0 && filled_oco >= 0
    ensures !(ord_id == filled_id) || !result
    ensures !(filled_oco == 0 || ord_oco != filled_oco) || !result
    ensures !(!is_working) || !result
    ensures !(is_working && filled_oco > 0 && ord_oco == filled_oco && ord_id != filled_id) || result
{
    is_working && filled_oco > 0 && ord_oco == filled_oco && ord_id != filled_id
}

fn oms_replay_bar_allowed(bar_idx: i64, replay_active: bool, cut_bar_idx: i64) -> bool
    requires bar_idx >= 0 && cut_bar_idx >= 0
    ensures !(replay_active && bar_idx > cut_bar_idx) || !result
    ensures !(!replay_active || bar_idx <= cut_bar_idx) || result
{
    if !replay_active { return true; }
    bar_idx <= cut_bar_idx
}

// ── Account & Position Helpers ──

fn oms_reset_account(acc: PaperAccount&, init_cash_usd: f64) {
    let cents = clamp(floor(max(100.0, init_cash_usd) * 100.0 + 0.5) as i64, 10000, 100000000000);
    acc.cash_cents = cents;
    acc.margin_cents = 0;
    acc.peak_eq_cents = cents;
    acc.day_start_cents = cents;
    acc.next_order_id = 1;
    acc.next_oco_id = 1;
    acc.next_trade_id = 1;
    acc.halted_by_risk = false;
    acc.orders.clear();
    acc.positions.clear();
    acc.journal.clear();
}

fn oms_equity_usd(acc: const PaperAccount&) -> f64 {
    var unreal: f64 = 0.0;
    for p in acc.positions {
        if p.side != 0 { unreal += p.unrealized_pnl; }
    }
    ((acc.cash_cents + acc.margin_cents) / 100.0) + unreal
}

fn oms_find_pos(acc: const PaperAccount&, symbol: const u8[:]) -> i64 {
    for i in 0..acc.positions.len {
        if acc.positions[i].symbol[..] == symbol { return i; }
    }
    -1
}

fn oms_check_circuit_breaker(acc: PaperAccount&) -> bool {
    let eq_c = max(0, floor(oms_equity_usd(acc) * 100.0 + 0.5) as i64);
    if eq_c > acc.peak_eq_cents { acc.peak_eq_cents = eq_c; }
    let daily_loss_bps = if acc.day_start_cents > 0 && eq_c < acc.day_start_cents {
        clamp(((acc.day_start_cents - eq_c) * 10000) / acc.day_start_cents, 0, 10000)
    } else { 0 };
    let dd_bps = if acc.peak_eq_cents > 0 && eq_c < acc.peak_eq_cents {
        clamp(((acc.peak_eq_cents - eq_c) * 10000) / acc.peak_eq_cents, 0, 10000)
    } else { 0 };
    var open_risk_usd: f64 = 0.0;
    for p in acc.positions {
        if p.side != 0 { open_risk_usd += max(0.0, p.init_risk_amt); }
    }
    let eq_usd = max(1.0, oms_equity_usd(acc));
    let open_risk_bps = clamp(floor((open_risk_usd / eq_usd) * 10000.0 + 0.5) as i64, 0, 10000);
    let ok = kt_risk::circuit_breaker_allow(
        daily_loss_bps, clamp(acc.risk_limits.max_daily_loss_bps, 0, 10000),
        dd_bps, clamp(acc.risk_limits.max_drawdown_bps, 0, 10000),
        open_risk_bps, clamp(acc.risk_limits.max_open_risk_bps, 0, 10000),
    );
    if !ok { acc.halted_by_risk = true; }
    ok
}

fn oms_cancel_order(acc: PaperAccount&, order_id: i64) -> bool {
    for i in 0..acc.orders.len {
        if acc.orders[i].id == order_id {
            let is_w = match acc.orders[i].status { Working => true, _ => false };
            if !is_w { return false; }
            acc.orders[i].status = OrderStatus.Cancelled;
            return true;
        }
    }
    false
}

fn oms_cancel_oco_siblings(acc: PaperAccount&, filled_id: i64, oco_id: i64) {
    if filled_id < 1 || oco_id <= 0 { return; }
    for i in 0..acc.orders.len {
        let is_w = match acc.orders[i].status { Working => true, _ => false };
        let oid = acc.orders[i].id;
        let ogrp = acc.orders[i].oco_group_id;
        if oid >= 1 && ogrp >= 0 && oms_oco_sibling_should_cancel(oid, filled_id, ogrp, oco_id, is_w) {
            acc.orders[i].status = OrderStatus.Cancelled;
        }
    }
}

fn oms_cancel_symbol_reduce_only(acc: PaperAccount&, symbol: const u8[:]) {
    for i in 0..acc.orders.len {
        let is_w = match acc.orders[i].status { Working => true, _ => false };
        if is_w && acc.orders[i].reduce_only && acc.orders[i].symbol[..] == symbol {
            acc.orders[i].status = OrderStatus.Cancelled;
        }
    }
}

fn oms_modify_order_price(acc: PaperAccount&, order_id: i64, new_price: f64) -> bool {
    if !is_finite(new_price) || new_price <= 0.0 { return false; }
    for i in 0..acc.orders.len {
        if acc.orders[i].id == order_id {
            let is_w = match acc.orders[i].status { Working => true, _ => false };
            if !is_w { return false; }
            match acc.orders[i].kind {
                Limit => { acc.orders[i].limit_price = new_price; return true; },
                Stop  => { acc.orders[i].stop_price = new_price; return true; },
                StopLimit => { acc.orders[i].stop_price = new_price; acc.orders[i].limit_price = new_price; return true; },
                Market => { return false; },
            }
        }
    }
    false
}

fn build_recipe_uri(out: u8[..160]&, symbol: const u8[:], tf: const u8[:]) {
    out.clear();
    out.append("kense-trade://open?symbol=");
    out.append(symbol[0..min(symbol.len, 24)]);
    out.append("&tf=");
    out.append(if tf.len > 0 { tf[0..min(tf.len, 12)] } else { "1h" });
    out.append("&ind=ema,rsi,vpvr");
}

fn oms_fill_open_or_close(
    acc: PaperAccount&,
    symbol: const u8[:],
    timeframe: const u8[:],
    is_buy: bool,
    qty: f64,
    fill_px: f64,
    is_maker: bool,
    sl_px: f64,
    tp_px: f64,
    bar_idx: i64,
    bar_ms: i64,
    reason: const u8[:],
) -> bool {
    if qty <= 0.0 || fill_px <= 0.0 || !is_finite(qty) || !is_finite(fill_px) { return false; }
    let lev = clamp(acc.leverage, 1.0, 20.0);
    let fee_bps = clamp(if is_maker { acc.maker_fee_bps } else { acc.taker_fee_bps }, 0, 500);
    let notional_c = clamp(floor(qty * fill_px * 100.0 + 0.5) as i64, 0, 1000000000000);
    let fee_c = kt_backtest::bt_apply_fee_cents(notional_c, fee_bps);
    let fee_usd = fee_c / 100.0;

    var pi = oms_find_pos(acc, symbol);
    let dir: i32 = if is_buy { 1 } else { -1 };

    // Case 1: Closing or reducing an opposite-direction open position
    if pi >= 0 && acc.positions[pi].side != 0 && acc.positions[pi].side != dir {
        let p = acc.positions[pi];
        let close_q = min(qty, p.qty);
        let frac = if p.qty > 1e-12 { close_q / p.qty } else { 1.0 };
        let rel_margin_c = clamp(floor(p.margin_locked * frac * 100.0 + 0.5) as i64, 0, acc.margin_cents);
        let raw_pnl = if p.side == 1 { (fill_px - p.avg_entry) * close_q } else { (p.avg_entry - fill_px) * close_q };
        let prop_entry_fee = p.entry_fee * frac;
        let net_pnl = raw_pnl - prop_entry_fee - fee_usd;
        let cash_delta_c = floor((raw_pnl - fee_usd) * 100.0 + 0.5) as i64;

        acc.margin_cents = max(0, acc.margin_cents - rel_margin_c);
        acc.cash_cents = max(0, acc.cash_cents + rel_margin_c + cash_delta_c);

        // Append automated JournalEntry with TradeRecipe snapshot & execution capture efficiency
        let realized_move_pct = if p.avg_entry > 1e-12 {
            ((if p.side == 1 { fill_px - p.avg_entry } else { p.avg_entry - fill_px }) / p.avg_entry) * 100.0
        } else { 0.0 };
        let cap_eff = if p.mfe_pct > 1e-6 { clamp(realized_move_pct / p.mfe_pct, -2.0, 1.0) } else { 0.0 };
        var je = JournalEntry {
            trade_id: acc.next_trade_id,
            side: p.side,
            entry_time_ms: p.entry_time_ms,
            exit_time_ms: bar_ms,
            entry_price: p.avg_entry,
            exit_price: fill_px,
            qty: close_q,
            fees_paid: prop_entry_fee + fee_usd,
            net_pnl: net_pnl,
            r_multiple: if p.init_risk_amt > 1e-9 { net_pnl / p.init_risk_amt } else { 0.0 },
            mae_pct: p.mae_pct,
            mfe_pct: p.mfe_pct,
            capture_eff: cap_eff,
            ..
        };
        acc.next_trade_id += 1;
        kt_model::copy_str32(je.symbol, symbol);
        je.timeframe.append(if timeframe.len > 0 { timeframe[0..min(timeframe.len, 16)] } else { "1h" });
        je.exit_reason.append(reason[0..min(reason.len, 16)]);
        build_recipe_uri(je.recipe_uri, symbol, timeframe);
        acc.journal.push(je);

        let rem_q = p.qty - close_q;
        if rem_q <= 1e-9 {
            acc.positions[pi].side = 0;
            acc.positions[pi].qty = 0.0;
            acc.positions[pi].margin_locked = 0.0;
            acc.positions[pi].unrealized_pnl = 0.0;
            acc.positions[pi].entry_fee = 0.0;
            acc.positions[pi].realized_pnl += net_pnl;
            oms_cancel_symbol_reduce_only(acc, symbol);
        } else {
            acc.positions[pi].qty = rem_q;
            acc.positions[pi].margin_locked = max(0.0, p.margin_locked - (rel_margin_c / 100.0));
            acc.positions[pi].entry_fee = max(0.0, p.entry_fee - prop_entry_fee);
            acc.positions[pi].realized_pnl += net_pnl;
        }
        let eq_c = max(0, floor(oms_equity_usd(acc) * 100.0 + 0.5) as i64);
        if eq_c > acc.peak_eq_cents { acc.peak_eq_cents = eq_c; }
        return true;
    }

    // Case 2: Opening or adding to position — enforce verified margin lock & conservation
    let req_margin_c = clamp(floor(((qty * fill_px) / lev) * 100.0 + 0.5) as i64, 1, 100000000000);
    let safe_cash = clamp(acc.cash_cents, 0, 100000000000);
    let safe_fee = clamp(fee_c, 0, 1000000000);
    if !oms_can_lock_margin(safe_cash, req_margin_c, safe_fee) {
        return false;
    }
    acc.cash_cents = oms_cash_after_lock(safe_cash, req_margin_c, safe_fee);
    acc.margin_cents += req_margin_c;

    if pi < 0 {
        var np = PaperPosition { .. };
        kt_model::copy_str32(np.symbol, symbol);
        acc.positions.push(np);
        pi = acc.positions.len - 1;
    }
    if acc.positions[pi].side == 0 {
        acc.positions[pi].side = dir;
        acc.positions[pi].qty = qty;
        acc.positions[pi].avg_entry = fill_px;
        acc.positions[pi].margin_locked = req_margin_c / 100.0;
        acc.positions[pi].entry_fee = fee_usd;
        acc.positions[pi].unrealized_pnl = -fee_usd;
        acc.positions[pi].entry_bar = bar_idx;
        acc.positions[pi].entry_time_ms = bar_ms;
        acc.positions[pi].mae_pct = 0.0;
        acc.positions[pi].mfe_pct = 0.0;
        acc.positions[pi].init_risk_amt = if sl_px > 0.0 { qty * abs(fill_px - sl_px) } else { qty * fill_px * 0.02 };
        acc.positions[pi].liq_price = if lev > 1.01 { kt_risk::liquidation_price_isolated(fill_px, lev, acc.maint_margin_rate, is_buy) } else { 0.0 };
    } else {
        let old_q = acc.positions[pi].qty;
        let new_q = old_q + qty;
        acc.positions[pi].avg_entry = (acc.positions[pi].avg_entry * old_q + fill_px * qty) / new_q;
        acc.positions[pi].qty = new_q;
        acc.positions[pi].margin_locked += req_margin_c / 100.0;
        acc.positions[pi].entry_fee += fee_usd;
    }

    // Spawn OCO Bracket SL + TP orders if requested
    if sl_px > 0.0 || tp_px > 0.0 {
        let oco_id = if sl_px > 0.0 && tp_px > 0.0 {
            let gid = acc.next_oco_id;
            acc.next_oco_id += 1;
            gid
        } else { 0 };
        let exit_side = if is_buy { OrderSide.Sell } else { OrderSide.Buy };
        if sl_px > 0.0 {
            var slo = PaperOrder {
                id: acc.next_order_id, oco_group_id: oco_id, side: exit_side,
                kind: OrderKind.Stop, status: OrderStatus.Working,
                qty: qty, stop_price: sl_px, reduce_only: true,
                created_bar: bar_idx, created_ms: bar_ms, ..
            };
            acc.next_order_id += 1;
            kt_model::copy_str32(slo.symbol, symbol);
            slo.tag.append("SL");
            acc.orders.push(slo);
        }
        if tp_px > 0.0 {
            var tpo = PaperOrder {
                id: acc.next_order_id, oco_group_id: oco_id, side: exit_side,
                kind: OrderKind.Limit, status: OrderStatus.Working,
                qty: qty, limit_price: tp_px, reduce_only: true,
                created_bar: bar_idx, created_ms: bar_ms, ..
            };
            acc.next_order_id += 1;
            kt_model::copy_str32(tpo.symbol, symbol);
            tpo.tag.append("TP");
            acc.orders.push(tpo);
        }
    }
    true
}

// Submit Market / Limit / Stop / StopLimit order with mandatory verified risk circuit breaker.
fn oms_submit_order(
    acc: PaperAccount&,
    symbol: const u8[:],
    timeframe: const u8[:],
    side: OrderSide,
    kind: OrderKind,
    qty: f64,
    limit_px: f64,
    stop_px: f64,
    sl_px: f64,
    tp_px: f64,
    reduce_only: bool,
    bar_idx: i64,
    bar_ms: i64,
    ref_px: f64,
    tag: const u8[:],
) -> i64 {
    if qty <= 0.0 || !is_finite(qty) || symbol.len == 0 { return -1; }
    if !reduce_only && !oms_check_circuit_breaker(acc) { return -1; }
    let is_buy = match side { Buy => true, Sell => false };

    let is_mkt = match kind { Market => true, _ => false };
    if is_mkt {
        if ref_px <= 0.0 || !is_finite(ref_px) { return -1; }
        let slip_mult = max(0.0, acc.slippage_bps) / 10000.0;
        let fill_px = if is_buy { ref_px * (1.0 + slip_mult) } else { max(1e-9, ref_px * (1.0 - slip_mult)) };
        let ok = oms_fill_open_or_close(acc, symbol, timeframe, is_buy, qty, fill_px, false, sl_px, tp_px, bar_idx, bar_ms, if tag.len > 0 { tag } else { "MARKET" });
        if !ok { return -1; }
        let oid = acc.next_order_id;
        acc.next_order_id += 1;
        var rec = PaperOrder {
            id: oid, side: side, kind: kind, status: OrderStatus.Filled,
            qty: qty, limit_price: fill_px, bracket_sl: sl_px, bracket_tp: tp_px,
            reduce_only: reduce_only, created_bar: bar_idx, created_ms: bar_ms, ..
        };
        kt_model::copy_str32(rec.symbol, symbol);
        rec.tag.append(if tag.len > 0 { tag[0..min(tag.len, 24)] } else { "MARKET" });
        acc.orders.push(rec);
        return oid;
    }

    let is_lim = match kind { Limit => true, _ => false };
    if is_lim && (!is_finite(limit_px) || limit_px <= 0.0) { return -1; }
    if !is_lim && (!is_finite(stop_px) || stop_px <= 0.0) { return -1; }

    let oid = acc.next_order_id;
    acc.next_order_id += 1;
    var ord = PaperOrder {
        id: oid, side: side, kind: kind, status: OrderStatus.Working,
        qty: qty, limit_price: limit_px, stop_price: stop_px,
        bracket_sl: sl_px, bracket_tp: tp_px, reduce_only: reduce_only,
        created_bar: bar_idx, created_ms: bar_ms, ..
    };
    kt_model::copy_str32(ord.symbol, symbol);
    ord.tag.append(if tag.len > 0 { tag[0..min(tag.len, 24)] } else { "ORDER" });
    acc.orders.push(ord);
    oid
}

// One-click risk-sized Bracket Market entry backed by formally verified `compute_fixed_risk_size`.
fn oms_submit_bracket_sized(
    acc: PaperAccount&,
    symbol: const u8[:],
    timeframe: const u8[:],
    is_long: bool,
    entry_px: f64,
    sl_px: f64,
    tp_px: f64,
    bar_idx: i64,
    bar_ms: i64,
) -> i64 {
    if !oms_check_circuit_breaker(acc) { return -1; }
    let eq = oms_equity_usd(acc);
    let plan = kt_risk::compute_fixed_risk_size(
        eq, acc.risk_limits.max_risk_per_trade_bps, entry_px, sl_px, tp_px,
        acc.leverage, acc.maint_margin_rate, is_long,
    );
    if !plan.allowed || plan.qty <= 0.0 { return -1; }
    oms_submit_order(
        acc, symbol, timeframe,
        if is_long { OrderSide.Buy } else { OrderSide.Sell },
        OrderKind.Market, plan.qty, 0.0, 0.0, sl_px, tp_px, false,
        bar_idx, bar_ms, entry_px, "BRACKET",
    )
}

fn oms_close_position_market(
    acc: PaperAccount&,
    symbol: const u8[:],
    timeframe: const u8[:],
    mark_px: f64,
    bar_idx: i64,
    bar_ms: i64,
    reason: const u8[:],
) -> bool {
    let pi = oms_find_pos(acc, symbol);
    if pi < 0 || acc.positions[pi].side == 0 || mark_px <= 0.0 { return false; }
    let is_buy = acc.positions[pi].side < 0;
    let qty = acc.positions[pi].qty;
    let slip_mult = max(0.0, acc.slippage_bps) / 10000.0;
    let fill_px = if is_buy { mark_px * (1.0 + slip_mult) } else { max(1e-9, mark_px * (1.0 - slip_mult)) };
    oms_fill_open_or_close(acc, symbol, timeframe, is_buy, qty, fill_px, false, 0.0, 0.0, bar_idx, bar_ms, reason)
}

// Advance Paper / Replay OMS by one OHLCV bar with strict zero-lookahead replay guard & conservative SL-first priority.
fn oms_step_bar(
    acc: PaperAccount&,
    symbol: const u8[:],
    timeframe: const u8[:],
    bar: kt_model::OHLCV,
    bar_idx: i64,
    replay_active: bool,
    cut_bar_idx: i64,
) {
    if bar_idx < 0 || cut_bar_idx < 0 { return; }
    if !oms_replay_bar_allowed(bar_idx, replay_active, cut_bar_idx) { return; }
    if bar.high <= 0.0 || bar.low <= 0.0 || bar.close <= 0.0 { return; }

    // 1. Update open position MAE/MFE & check isolated liquidation first
    let pi0 = oms_find_pos(acc, symbol);
    if pi0 >= 0 && acc.positions[pi0].side != 0 {
        let p = acc.positions[pi0];
        if p.side == 1 {
            let fav = ((bar.high - p.avg_entry) / p.avg_entry) * 100.0;
            let adv = ((p.avg_entry - bar.low) / p.avg_entry) * 100.0;
            if fav > acc.positions[pi0].mfe_pct { acc.positions[pi0].mfe_pct = fav; }
            if adv > acc.positions[pi0].mae_pct { acc.positions[pi0].mae_pct = adv; }
            if p.liq_price > 0.0 && bar.low <= p.liq_price {
                let _ = oms_fill_open_or_close(acc, symbol, timeframe, false, p.qty, p.liq_price, false, 0.0, 0.0, bar_idx, bar.time, "LIQ");
            }
        } else {
            let fav = ((p.avg_entry - bar.low) / p.avg_entry) * 100.0;
            let adv = ((bar.high - p.avg_entry) / p.avg_entry) * 100.0;
            if fav > acc.positions[pi0].mfe_pct { acc.positions[pi0].mfe_pct = fav; }
            if adv > acc.positions[pi0].mae_pct { acc.positions[pi0].mae_pct = adv; }
            if p.liq_price > 0.0 && bar.high >= p.liq_price {
                let _ = oms_fill_open_or_close(acc, symbol, timeframe, true, p.qty, p.liq_price, false, 0.0, 0.0, bar_idx, bar.time, "LIQ");
            }
        }
    }

    // 2. Conservative SL-first pass: check working Stop orders before Limit TP orders
    let ord_n = acc.orders.len;
    for pass in 0..2 {
        for i in 0..ord_n {
            if i >= acc.orders.len { break; }
            let o = acc.orders[i];
            let is_w = match o.status { Working => true, _ => false };
            if !is_w || o.symbol[..] != symbol { continue; }
            let is_stop = match o.kind { Stop => true, StopLimit => true, _ => false };
            if pass == 0 && !is_stop { continue; }
            if pass == 1 && is_stop { continue; }

            let is_buy = match o.side { Buy => true, Sell => false };
            var triggered = false;
            var raw_px = bar.close;
            var is_maker = false;
            if is_stop {
                if is_buy && bar.high >= o.stop_price { triggered = true; raw_px = max(bar.open, o.stop_price); }
                else if !is_buy && bar.low <= o.stop_price { triggered = true; raw_px = min(bar.open, o.stop_price); }
            } else {
                is_maker = true;
                if is_buy && bar.low <= o.limit_price { triggered = true; raw_px = min(bar.open, o.limit_price); }
                else if !is_buy && bar.high >= o.limit_price { triggered = true; raw_px = max(bar.open, o.limit_price); }
            }
            if !triggered { continue; }

            let slip_mult = if is_maker { 0.0 } else { max(0.0, acc.slippage_bps) / 10000.0 };
            let fill_px = if is_buy { raw_px * (1.0 + slip_mult) } else { max(1e-9, raw_px * (1.0 - slip_mult)) };
            let ok = oms_fill_open_or_close(
                acc, symbol, timeframe, is_buy, o.qty, fill_px, is_maker,
                o.bracket_sl, o.bracket_tp, bar_idx, bar.time,
                if o.tag.len > 0 { o.tag[..] } else if is_stop { "STOP" } else { "LIMIT" },
            );
            if ok {
                acc.orders[i].status = OrderStatus.Filled;
                oms_cancel_oco_siblings(acc, o.id, o.oco_group_id);
            }
        }
    }

    // 3. Mark-to-market open position & update circuit breaker peak
    let pi1 = oms_find_pos(acc, symbol);
    if pi1 >= 0 && acc.positions[pi1].side != 0 {
        let p = acc.positions[pi1];
        acc.positions[pi1].unrealized_pnl = if p.side == 1 {
            (bar.close - p.avg_entry) * p.qty - p.entry_fee
        } else {
            (p.avg_entry - bar.close) * p.qty - p.entry_fee
        };
    }
    let _ = oms_check_circuit_breaker(acc);
}
