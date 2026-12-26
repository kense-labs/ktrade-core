// KTrade Core — Institutional Strategy Backtest Simulator v2
// Realistic market friction engine:
//   - NextBarOpen (anti-lookahead default) vs BarClose fills
//   - Maker/Taker fees (bps), slippage (bps), half-spread (bps), 8h perp funding accrual
//   - Conservative intrabar SL-first execution, trailing stops, isolated margin liquidation
//   - Formally verified core accounting & execution order transitions (`k verify`)
//   - Full equity/drawdown curves, Sharpe, Sortino, Calmar, SQN, Expectancy, MAE/MFE, trade ledger

namespace kt_backtest;

import std;
import math;
import kt_core.model.ohlcv;
import kt_core.indicators.math_ops;
import kt_core.risk.position_sizer;

enum FillModel {
    NextBarOpen,
    BarClose,
}

const EXIT_NONE: i32 = 0;
const EXIT_SL:   i32 = 1;
const EXIT_TP:   i32 = 2;
const EXIT_LIQ:  i32 = 3;

struct BacktestConfig {
    initial_capital:     f64 = 10000.0,
    fill_model:          FillModel = FillModel.NextBarOpen,
    maker_fee_bps:       f64 = 2.0,
    taker_fee_bps:       f64 = 5.0,
    slippage_bps:        f64 = 3.0,
    spread_bps:          f64 = 1.0,
    funding_bps_8h:      f64 = 1.0,
    leverage:            f64 = 1.0,
    maint_margin_rate:   f64 = 0.005,
    stop_loss_pct:       f64 = 0.0,  // 0 = disabled; e.g. 2.0 = 2% stop
    take_profit_pct:     f64 = 0.0,  // 0 = disabled; e.g. 4.0 = 4% target
    trailing_stop_pct:   f64 = 0.0,  // 0 = disabled; e.g. 2.5 = 2.5% trail
    risk_per_trade_bps:  i64 = 0,    // 0 = 100% equity * leverage; >0 uses verified risk sizer
    max_drawdown_halt_bp:i64 = 10000,// 10000 = no halt; e.g. 2000 = halt at 20% DD
    stop_loss_first:     bool = true,
    ann_bars_per_year:   f64 = 8760.0, // Default 1h crypto (24*365)
}

struct TradeRecord {
    id:            i64 = 0,
    side:          i32 = 1, // +1 Long, -1 Short
    entry_bar:     i64 = 0,
    exit_bar:      i64 = 0,
    entry_time_ms: i64 = 0,
    exit_time_ms:  i64 = 0,
    entry_price:   f64 = 0.0,
    exit_price:    f64 = 0.0,
    qty:           f64 = 0.0,
    fees_paid:     f64 = 0.0,
    funding_paid:  f64 = 0.0,
    net_pnl:       f64 = 0.0,
    r_multiple:    f64 = 0.0,
    mae_pct:       f64 = 0.0,
    mfe_pct:       f64 = 0.0,
    exit_reason:   u8[..16] = "",
}

root struct BacktestAnalytics {
    total_trades:      i64 = 0,
    wins:              i64 = 0,
    losses:            i64 = 0,
    win_rate_pct:      f64 = 0.0,
    net_pnl_pct:       f64 = 0.0,
    max_drawdown_pct:  f64 = 0.0,
    profit_factor:     f64 = 0.0,
    final_equity:      f64 = 10000.0,
    sharpe_ratio:      f64 = 0.0,
    sortino_ratio:     f64 = 0.0,
    calmar_ratio:      f64 = 0.0,
    sqn:               f64 = 0.0,
    expectancy:        f64 = 0.0,
    payoff_ratio:      f64 = 0.0,
    total_fees:        f64 = 0.0,
    total_funding:     f64 = 0.0,
    max_consec_loss:   i64 = 0,
    avg_mae_pct:       f64 = 0.0,
    avg_mfe_pct:       f64 = 0.0,
    exposure_pct:      f64 = 0.0,
    halted_by_risk:    bool = false,
    equity_curve:      f64[>..] = [],
    drawdown_curve:    f64[>..] = [],
    trades:            TradeRecord[>..] = [],
}

// Proved fee calculation in integer cents (strictly non-negative, <= notional, overflow-free).
fn bt_apply_fee_cents(notional_cents: i64, fee_bps: i64) -> i64
    requires notional_cents >= 0 && notional_cents <= 1000000000000
    requires fee_bps >= 0 && fee_bps <= 500
    ensures result >= 0 && result <= notional_cents
{
    let raw = (notional_cents * fee_bps) / 10000;
    if raw < 0 { return 0; }
    if raw > notional_cents { return notional_cents; }
    raw
}

// Proved zero-lookahead fill bar resolution: NextBarOpen NEVER fills before signal_bar + 1.
fn bt_fill_bar_index(signal_bar: i64, total_bars: i64, next_bar_open: bool) -> i64
    requires signal_bar >= 0 && total_bars >= 1 && signal_bar < total_bars
    ensures !(!next_bar_open) || (result == signal_bar)
    ensures !(next_bar_open && signal_bar + 1 < total_bars) || (result == signal_bar + 1)
    ensures !(next_bar_open && signal_bar + 1 == total_bars) || (result == -1)
    ensures result == -1 || (result >= signal_bar && result < total_bars)
{
    if !next_bar_open { return signal_bar; }
    if signal_bar + 1 < total_bars { return signal_bar + 1; }
    -1
}

// Proved conservative intrabar priority: Liquidation overrides everything; SL overrides TP when `sl_first`.
fn bt_intrabar_exit_code(hit_sl: bool, hit_tp: bool, hit_liq: bool, sl_first: bool) -> i32
    ensures result >= 0 && result <= 3
    ensures !hit_liq || (result == 3)
    ensures !(!hit_liq && hit_sl && hit_tp && sl_first) || (result == 1)
    ensures !(!hit_liq && hit_sl && hit_tp && !sl_first) || (result == 2)
    ensures !(!hit_liq && !hit_sl && !hit_tp) || (result == 0)
{
    if hit_liq { return EXIT_LIQ; }
    if hit_sl && hit_tp {
        return if sl_first { EXIT_SL } else { EXIT_TP };
    }
    if hit_sl { return EXIT_SL; }
    if hit_tp { return EXIT_TP; }
    EXIT_NONE
}

fn adverse_fill_price(raw_px: f64, is_buy: bool, slip_bps: f64, spread_bps: f64) -> f64 {
    let bps = max(0.0, slip_bps) + max(0.0, spread_bps) * 0.5;
    let mult = bps / 10000.0;
    if is_buy { raw_px * (1.0 + mult) } else { max(1e-9, raw_px * (1.0 - mult)) }
}

fn clear_analytics(out: BacktestAnalytics&, init_cap: f64) {
    out.total_trades = 0;
    out.wins = 0;
    out.losses = 0;
    out.win_rate_pct = 0.0;
    out.net_pnl_pct = 0.0;
    out.max_drawdown_pct = 0.0;
    out.profit_factor = 0.0;
    out.final_equity = init_cap;
    out.sharpe_ratio = 0.0;
    out.sortino_ratio = 0.0;
    out.calmar_ratio = 0.0;
    out.sqn = 0.0;
    out.expectancy = 0.0;
    out.payoff_ratio = 0.0;
    out.total_fees = 0.0;
    out.total_funding = 0.0;
    out.max_consec_loss = 0;
    out.avg_mae_pct = 0.0;
    out.avg_mfe_pct = 0.0;
    out.exposure_pct = 0.0;
    out.halted_by_risk = false;
    out.equity_curve.clear();
    out.drawdown_curve.clear();
    out.trades.clear();
}

// Run institutional-grade strategy simulation with full friction, risk controls, and analytics.
fn run_institutional_backtest(
    bars: const kt_model::OHLCV[:],
    long_sig: const f64[:],
    short_sig: const f64[:],
    exit_sig: const f64[:],
    cfg: const BacktestConfig&,
    out: BacktestAnalytics&,
) {
    let init_cap = max(100.0, cfg.initial_capital);
    clear_analytics(out, init_cap);
    let n = bars.len;
    if n < 2 { return; }

    let next_open = match cfg.fill_model { NextBarOpen => true, BarClose => false };
    let lev = clamp(cfg.leverage, 1.0, 20.0);
    let taker_bps_i = clamp(floor(max(0.0, cfg.taker_fee_bps) + 0.5) as i64, 0, 500);
    let maker_bps_i = clamp(floor(max(0.0, cfg.maker_fee_bps) + 0.5) as i64, 0, 500);

    var equity = init_cap;
    var peak_eq = init_cap;
    var max_dd_pct: f64 = 0.0;
    var pos: i32 = 0; // 0=flat, +1=long, -1=short
    var entry_bar: i64 = 0;
    var entry_px: f64 = 0.0;
    var qty: f64 = 0.0;
    var stop_px: f64 = 0.0;
    var tp_px: f64 = 0.0;
    var liq_px: f64 = 0.0;
    var trail_peak: f64 = 0.0;
    var entry_fee: f64 = 0.0;
    var acc_funding: f64 = 0.0;
    var init_risk_amt: f64 = 0.0;
    var mae_pct: f64 = 0.0;
    var mfe_pct: f64 = 0.0;

    var pending_side: i32 = 0; // +1 long, -1 short, 2 exit
    var bars_in_market: i64 = 0;
    var consec_loss: i64 = 0;
    var max_consec: i64 = 0;
    var gross_win: f64 = 0.0;
    var gross_loss: f64 = 0.0;
    var trade_seq: i64 = 0;

    for i in 0..n {
        let b = bars[i];
        if b.close <= 0.0 || b.open <= 0.0 {
            out.equity_curve.push(equity);
            out.drawdown_curve.push(if peak_eq > 0.0 { ((peak_eq - equity) / peak_eq) * 100.0 } else { 0.0 });
            continue;
        }

        // 1. Execute pending NextBarOpen signal at current bar's open
        if next_open && pending_side != 0 {
            if pos != 0 && (pending_side == 2 || pending_side == -pos) {
                let raw_exit = b.open;
                let fill_exit = adverse_fill_price(raw_exit, pos < 0, cfg.slippage_bps, cfg.spread_bps);
                let ex_notional_c = clamp(floor(qty * fill_exit * 100.0) as i64, 0, 1000000000000);
                let exit_fee = bt_apply_fee_cents(ex_notional_c, taker_bps_i) / 100.0;
                let raw_pnl = if pos == 1 { (fill_exit - entry_px) * qty } else { (entry_px - fill_exit) * qty };
                let net = raw_pnl - entry_fee - exit_fee - acc_funding;
                equity = max(1.0, equity + net);
                out.total_fees += entry_fee + exit_fee;
                out.total_funding += acc_funding;
                trade_seq += 1;
                var tr = TradeRecord {
                    id: trade_seq, side: pos, entry_bar: entry_bar, exit_bar: i,
                    entry_time_ms: bars[entry_bar].time, exit_time_ms: b.time,
                    entry_price: entry_px, exit_price: fill_exit, qty: qty,
                    fees_paid: entry_fee + exit_fee, funding_paid: acc_funding,
                    net_pnl: net,
                    r_multiple: if init_risk_amt > 1e-9 { net / init_risk_amt } else { 0.0 },
                    mae_pct: mae_pct, mfe_pct: mfe_pct, ..
                };
                tr.exit_reason.append("SIGNAL");
                out.trades.push(tr);
                if net >= 0.0 { out.wins += 1; gross_win += net; consec_loss = 0; }
                else { out.losses += 1; gross_loss += (-net); consec_loss += 1; if consec_loss > max_consec { max_consec = consec_loss; } }
                pos = 0;
            }
            if pos == 0 && (pending_side == 1 || pending_side == -1) && !out.halted_by_risk {
                let is_long = pending_side == 1;
                let fill_entry = adverse_fill_price(b.open, is_long, cfg.slippage_bps, cfg.spread_bps);
                var open_qty: f64 = 0.0;
                var sl = 0.0;
                var tp = 0.0;
                if cfg.stop_loss_pct > 0.0 {
                    sl = if is_long { fill_entry * (1.0 - cfg.stop_loss_pct / 100.0) } else { fill_entry * (1.0 + cfg.stop_loss_pct / 100.0) };
                }
                if cfg.take_profit_pct > 0.0 {
                    tp = if is_long { fill_entry * (1.0 + cfg.take_profit_pct / 100.0) } else { fill_entry * (1.0 - cfg.take_profit_pct / 100.0) };
                }
                if cfg.risk_per_trade_bps > 0 && sl > 0.0 {
                    let plan = kt_risk::compute_fixed_risk_size(equity, cfg.risk_per_trade_bps, fill_entry, sl, tp, lev, cfg.maint_margin_rate, is_long);
                    if plan.allowed {
                        open_qty = plan.qty;
                        init_risk_amt = plan.risk_amount;
                    }
                } else {
                    open_qty = (equity * lev) / fill_entry;
                    init_risk_amt = if sl > 0.0 { open_qty * abs(fill_entry - sl) } else { equity * 0.02 };
                }
                if open_qty > 0.0 {
                    let en_c = clamp(floor(open_qty * fill_entry * 100.0) as i64, 0, 1000000000000);
                    entry_fee = bt_apply_fee_cents(en_c, taker_bps_i) / 100.0;
                    pos = pending_side;
                    entry_bar = i;
                    entry_px = fill_entry;
                    qty = open_qty;
                    stop_px = sl;
                    tp_px = tp;
                    liq_px = if lev > 1.01 { kt_risk::liquidation_price_isolated(fill_entry, lev, cfg.maint_margin_rate, is_long) } else { 0.0 };
                    trail_peak = fill_entry;
                    acc_funding = 0.0;
                    mae_pct = 0.0;
                    mfe_pct = 0.0;
                }
            }
            pending_side = 0;
        }

        // 2. While holding position: track MAE/MFE, accrue 8h funding, check intrabar LIQ / SL / Trail / TP
        if pos != 0 {
            bars_in_market += 1;
            if i > entry_bar && cfg.funding_bps_8h != 0.0 {
                let dt_ms = max(0, b.time - bars[i - 1].time);
                let periods_8h = dt_ms / 28800000.0;
                let signed_rate = (cfg.funding_bps_8h / 10000.0) * periods_8h * (if pos == 1 { 1.0 } else { -1.0 });
                acc_funding += (qty * b.close) * signed_rate;
            }
            // Update trailing stop using favorable excursion
            if pos == 1 {
                let fav = ((b.high - entry_px) / entry_px) * 100.0;
                let adv = ((entry_px - b.low) / entry_px) * 100.0;
                if fav > mfe_pct { mfe_pct = fav; }
                if adv > mae_pct { mae_pct = adv; }
                if cfg.trailing_stop_pct > 0.0 {
                    if b.high > trail_peak { trail_peak = b.high; }
                    let trail_sl = trail_peak * (1.0 - cfg.trailing_stop_pct / 100.0);
                    if stop_px <= 0.0 || trail_sl > stop_px { stop_px = trail_sl; }
                }
            } else {
                let fav = ((entry_px - b.low) / entry_px) * 100.0;
                let adv = ((b.high - entry_px) / entry_px) * 100.0;
                if fav > mfe_pct { mfe_pct = fav; }
                if adv > mae_pct { mae_pct = adv; }
                if cfg.trailing_stop_pct > 0.0 {
                    if b.low < trail_peak { trail_peak = b.low; }
                    let trail_sl = trail_peak * (1.0 + cfg.trailing_stop_pct / 100.0);
                    if stop_px <= 0.0 || trail_sl < stop_px { stop_px = trail_sl; }
                }
            }

            let hit_liq = if liq_px > 0.0 { (pos == 1 && b.low <= liq_px) || (pos == -1 && b.high >= liq_px) } else { false };
            let hit_sl  = if stop_px > 0.0 { (pos == 1 && b.low <= stop_px) || (pos == -1 && b.high >= stop_px) } else { false };
            let hit_tp  = if tp_px > 0.0 { (pos == 1 && b.high >= tp_px) || (pos == -1 && b.low <= tp_px) } else { false };
            let ex_code = bt_intrabar_exit_code(hit_sl, hit_tp, hit_liq, cfg.stop_loss_first);
            if ex_code != EXIT_NONE {
                let is_maker_exit = ex_code == EXIT_TP;
                let raw_ex = if ex_code == EXIT_LIQ { liq_px } else if ex_code == EXIT_SL { stop_px } else { tp_px };
                let fill_ex = if is_maker_exit { raw_ex } else { adverse_fill_price(raw_ex, pos < 0, cfg.slippage_bps, cfg.spread_bps) };
                let ex_c = clamp(floor(qty * fill_ex * 100.0) as i64, 0, 1000000000000);
                let ex_fee = bt_apply_fee_cents(ex_c, if is_maker_exit { maker_bps_i } else { taker_bps_i }) / 100.0;
                let raw_pnl = if pos == 1 { (fill_ex - entry_px) * qty } else { (entry_px - fill_ex) * qty };
                let net = raw_pnl - entry_fee - ex_fee - acc_funding;
                equity = max(1.0, equity + net);
                out.total_fees += entry_fee + ex_fee;
                out.total_funding += acc_funding;
                trade_seq += 1;
                var tr = TradeRecord {
                    id: trade_seq, side: pos, entry_bar: entry_bar, exit_bar: i,
                    entry_time_ms: bars[entry_bar].time, exit_time_ms: b.time,
                    entry_price: entry_px, exit_price: fill_ex, qty: qty,
                    fees_paid: entry_fee + ex_fee, funding_paid: acc_funding,
                    net_pnl: net,
                    r_multiple: if init_risk_amt > 1e-9 { net / init_risk_amt } else { 0.0 },
                    mae_pct: mae_pct, mfe_pct: mfe_pct, ..
                };
                if ex_code == EXIT_LIQ { tr.exit_reason.append("LIQ"); }
                else if ex_code == EXIT_SL { tr.exit_reason.append(if cfg.trailing_stop_pct > 0.0 { "TRAIL" } else { "STOP" }); }
                else { tr.exit_reason.append("TAKE_PROFIT"); }
                out.trades.push(tr);
                if net >= 0.0 { out.wins += 1; gross_win += net; consec_loss = 0; }
                else { out.losses += 1; gross_loss += (-net); consec_loss += 1; if consec_loss > max_consec { max_consec = consec_loss; } }
                pos = 0;
            }
        }

        // 3. Evaluate bar-close signals
        let want_long  = (long_sig.len == n && kt_ind::is_valid_val(long_sig[i]) && long_sig[i] != 0.0);
        let want_short = (short_sig.len == n && kt_ind::is_valid_val(short_sig[i]) && short_sig[i] != 0.0);
        let want_exit  = (exit_sig.len == n && kt_ind::is_valid_val(exit_sig[i]) && exit_sig[i] != 0.0);

        let fill_idx = bt_fill_bar_index(i, n, next_open);
        if next_open {
            if fill_idx >= 0 {
                if want_exit { pending_side = 2; }
                else if want_long { pending_side = 1; }
                else if want_short { pending_side = -1; }
            }
        } else {
            // BarClose mode
            if pos != 0 && (want_exit || (pos == 1 && want_short) || (pos == -1 && want_long)) {
                let fill_ex = adverse_fill_price(b.close, pos < 0, cfg.slippage_bps, cfg.spread_bps);
                let ex_c = clamp(floor(qty * fill_ex * 100.0) as i64, 0, 1000000000000);
                let ex_fee = bt_apply_fee_cents(ex_c, taker_bps_i) / 100.0;
                let raw_pnl = if pos == 1 { (fill_ex - entry_px) * qty } else { (entry_px - fill_ex) * qty };
                let net = raw_pnl - entry_fee - ex_fee - acc_funding;
                equity = max(1.0, equity + net);
                out.total_fees += entry_fee + ex_fee;
                out.total_funding += acc_funding;
                trade_seq += 1;
                var tr = TradeRecord {
                    id: trade_seq, side: pos, entry_bar: entry_bar, exit_bar: i,
                    entry_time_ms: bars[entry_bar].time, exit_time_ms: b.time,
                    entry_price: entry_px, exit_price: fill_ex, qty: qty,
                    fees_paid: entry_fee + ex_fee, funding_paid: acc_funding,
                    net_pnl: net,
                    r_multiple: if init_risk_amt > 1e-9 { net / init_risk_amt } else { 0.0 },
                    mae_pct: mae_pct, mfe_pct: mfe_pct, ..
                };
                tr.exit_reason.append("SIGNAL");
                out.trades.push(tr);
                if net >= 0.0 { out.wins += 1; gross_win += net; consec_loss = 0; }
                else { out.losses += 1; gross_loss += (-net); consec_loss += 1; if consec_loss > max_consec { max_consec = consec_loss; } }
                pos = 0;
            }
            if pos == 0 && !out.halted_by_risk && (want_long || want_short) {
                let is_long = want_long;
                let fill_entry = adverse_fill_price(b.close, is_long, cfg.slippage_bps, cfg.spread_bps);
                let sl = if cfg.stop_loss_pct > 0.0 { if is_long { fill_entry * (1.0 - cfg.stop_loss_pct / 100.0) } else { fill_entry * (1.0 + cfg.stop_loss_pct / 100.0) } } else { 0.0 };
                let tp = if cfg.take_profit_pct > 0.0 { if is_long { fill_entry * (1.0 + cfg.take_profit_pct / 100.0) } else { fill_entry * (1.0 - cfg.take_profit_pct / 100.0) } } else { 0.0 };
                var open_qty = (equity * lev) / fill_entry;
                init_risk_amt = if sl > 0.0 { open_qty * abs(fill_entry - sl) } else { equity * 0.02 };
                if cfg.risk_per_trade_bps > 0 && sl > 0.0 {
                    let plan = kt_risk::compute_fixed_risk_size(equity, cfg.risk_per_trade_bps, fill_entry, sl, tp, lev, cfg.maint_margin_rate, is_long);
                    open_qty = if plan.allowed { plan.qty } else { 0.0 };
                    init_risk_amt = plan.risk_amount;
                }
                if open_qty > 0.0 {
                    let en_c = clamp(floor(open_qty * fill_entry * 100.0) as i64, 0, 1000000000000);
                    entry_fee = bt_apply_fee_cents(en_c, taker_bps_i) / 100.0;
                    pos = if is_long { 1 } else { -1 };
                    entry_bar = i; entry_px = fill_entry; qty = open_qty;
                    stop_px = sl; tp_px = tp;
                    liq_px = if lev > 1.01 { kt_risk::liquidation_price_isolated(fill_entry, lev, cfg.maint_margin_rate, is_long) } else { 0.0 };
                    trail_peak = fill_entry; acc_funding = 0.0; mae_pct = 0.0; mfe_pct = 0.0;
                }
            }
        }

        // 4. Mark-to-market equity & circuit breaker check
        let unreal = if pos == 1 { (b.close - entry_px) * qty - entry_fee - acc_funding }
                     else if pos == -1 { (entry_px - b.close) * qty - entry_fee - acc_funding }
                     else { 0.0 };
        let mtm_eq = max(1.0, equity + unreal);
        if mtm_eq > peak_eq { peak_eq = mtm_eq; }
        let dd_pct = if peak_eq > 0.0 { ((peak_eq - mtm_eq) / peak_eq) * 100.0 } else { 0.0 };
        if dd_pct > max_dd_pct { max_dd_pct = dd_pct; }
        let dd_bps = clamp(floor(dd_pct * 100.0) as i64, 0, 10000);
        if !kt_risk::circuit_breaker_allow(0, 10000, dd_bps, clamp(cfg.max_drawdown_halt_bp, 0, 10000), 0, 10000) {
            out.halted_by_risk = true;
        }
        out.equity_curve.push(mtm_eq);
        out.drawdown_curve.push(dd_pct);
    }

    // 5. Compute institutional performance ratios
    let tot = out.wins + out.losses;
    out.total_trades = tot;
    out.final_equity = equity;
    out.net_pnl_pct = ((equity - init_cap) / init_cap) * 100.0;
    out.max_drawdown_pct = max_dd_pct;
    out.win_rate_pct = if tot > 0 { ((out.wins as f64) / tot) * 100.0 } else { 0.0 };
    out.profit_factor = if gross_loss > 1e-9 { gross_win / gross_loss } else if gross_win > 0.0 { 99.0 } else { 0.0 };
    out.max_consec_loss = max_consec;
    out.exposure_pct = ((bars_in_market as f64) / n) * 100.0;

    if tot > 0 {
        let avg_win = if out.wins > 0 { gross_win / out.wins } else { 0.0 };
        let avg_loss = if out.losses > 0 { gross_loss / out.losses } else { 0.0 };
        out.payoff_ratio = if avg_loss > 1e-9 { avg_win / avg_loss } else if avg_win > 0.0 { 99.0 } else { 0.0 };
        var sum_pnl: f64 = 0.0;
        var sum_mae: f64 = 0.0;
        var sum_mfe: f64 = 0.0;
        for tr in out.trades {
            sum_pnl += tr.net_pnl;
            sum_mae += tr.mae_pct;
            sum_mfe += tr.mfe_pct;
        }
        let mean_t = sum_pnl / tot;
        out.expectancy = mean_t;
        out.avg_mae_pct = sum_mae / tot;
        out.avg_mfe_pct = sum_mfe / tot;
        var var_t: f64 = 0.0;
        for tr in out.trades {
            let d = tr.net_pnl - mean_t;
            var_t += d * d;
        }
        let sd_t = sqrt(var_t / max(1, tot - 1));
        if sd_t > 1e-9 {
            out.sqn = sqrt(min(tot, 100) * 1.0) * (mean_t / sd_t);
        }
    }

    // Equity-curve Sharpe, Sortino & Calmar ratios
    if out.equity_curve.len >= 3 {
        let m = out.equity_curve.len - 1;
        var sum_r: f64 = 0.0;
        var rets: f64[>..] = [];
        for i in 1..out.equity_curve.len {
            let r = (out.equity_curve[i] - out.equity_curve[i - 1]) / max(1.0, out.equity_curve[i - 1]);
            rets.push(r);
            sum_r += r;
        }
        let mean_r = sum_r / m;
        var v_all: f64 = 0.0;
        var v_dn: f64 = 0.0;
        var dn_cnt: i64 = 0;
        for r in rets {
            let d = r - mean_r;
            v_all += d * d;
            if r < 0.0 { v_dn += r * r; dn_cnt += 1; }
        }
        let ann = sqrt(max(1.0, cfg.ann_bars_per_year));
        let sd_all = sqrt(v_all / max(1, m - 1));
        if sd_all > 1e-12 { out.sharpe_ratio = (mean_r / sd_all) * ann; }
        let sd_dn = if dn_cnt > 0 { sqrt(v_dn / dn_cnt) } else { 0.0 };
        if sd_dn > 1e-12 { out.sortino_ratio = (mean_r / sd_dn) * ann; }
        let years = max(0.01, m / max(1.0, cfg.ann_bars_per_year));
        let cagr_pct = (pow(max(0.01, equity / init_cap), 1.0 / years) - 1.0) * 100.0;
        if max_dd_pct > 1e-6 { out.calmar_ratio = cagr_pct / max_dd_pct; }
    }
}
