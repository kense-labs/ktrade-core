// KTrade Core — Formally Verified Risk Management, Position Sizing & Circuit Breaker
// All core risk budget, Kelly clamping, notional leverage cap, and circuit-breaker
// monotonicity invariants are mathematically proved via `k verify --solver builtin`.

namespace kt_risk;

import std;
import math;

struct RiskLimits {
    max_risk_per_trade_bps: i64 = 100,  // 1.00% of equity per trade
    max_daily_loss_bps:     i64 = 300,  // 3.00% daily loss circuit breaker
    max_drawdown_bps:       i64 = 1000, // 10.00% max drawdown circuit breaker
    max_open_risk_bps:      i64 = 500,  // 5.00% aggregate open risk
    max_leverage_x10:       i64 = 50,   // 5.0x notional cap
    kelly_cap_bps:          i64 = 2500, // 25.00% max Kelly allocation
}

struct PositionSizePlan {
    allowed:         bool = false,
    is_long:         bool = true,
    qty:             f64 = 0.0,
    notional:        f64 = 0.0,
    margin_required: f64 = 0.0,
    risk_amount:     f64 = 0.0,
    stop_distance:   f64 = 0.0,
    rr_ratio:        f64 = 0.0,
    liq_price:       f64 = 0.0,
    effective_lev:   f64 = 0.0,
    reject_reason:   u8[..48] = "",
}

// Proved risk budget in integer cents: strictly bounded [0, equity_cents], overflow-free.
fn risk_budget_cents(equity_cents: i64, risk_bps: i64) -> i64
    requires equity_cents >= 0 && equity_cents <= 1000000000000
    requires risk_bps >= 0 && risk_bps <= 1000
    ensures result >= 0 && result <= equity_cents
{
    let raw = (equity_cents * risk_bps) / 10000;
    if raw < 0 { return 0; }
    if raw > equity_cents { return equity_cents; }
    raw
}

// Proved notional leverage cap in integer cents (leverage in tenths: 10 = 1.0x .. 200 = 20.0x).
fn risk_notional_cap_cents(equity_cents: i64, max_lev_x10: i64) -> i64
    requires equity_cents >= 0 && equity_cents <= 100000000000
    requires max_lev_x10 >= 10 && max_lev_x10 <= 200
    ensures result >= equity_cents
{
    let raw = (equity_cents * max_lev_x10) / 10;
    if raw < equity_cents { return equity_cents; }
    raw
}

// Proved Kelly fraction clamp: non-positive expectancy ALWAYS yields 0; positive never exceeds cap_bps.
fn kelly_clamp_bps(raw_bps: i64, cap_bps: i64) -> i64
    requires cap_bps >= 0 && cap_bps <= 2500
    ensures result >= 0 && result <= cap_bps
    ensures !(raw_bps <= 0) || (result == 0)
    ensures !(raw_bps > 0 && cap_bps > 0) || (result > 0)
    ensures !(raw_bps > 0 && raw_bps <= cap_bps) || (result == raw_bps)
    ensures !(raw_bps > cap_bps) || (result == cap_bps)
{
    if raw_bps <= 0 { return 0; }
    if raw_bps > cap_bps { return cap_bps; }
    raw_bps
}

// Proved monotonic account circuit breaker: breaching daily loss, max drawdown,
// or aggregate open risk ALWAYS denies new entries (fail-closed on negative inputs too).
fn circuit_breaker_allow(
    daily_loss_bps: i64,
    max_daily_loss_bps: i64,
    cur_dd_bps: i64,
    max_dd_bps: i64,
    open_risk_bps: i64,
    max_open_risk_bps: i64,
) -> bool
    requires max_daily_loss_bps >= 0 && max_daily_loss_bps <= 10000
    requires max_dd_bps >= 0 && max_dd_bps <= 10000
    requires max_open_risk_bps >= 0 && max_open_risk_bps <= 10000
    ensures !(daily_loss_bps < 0 || cur_dd_bps < 0 || open_risk_bps < 0) || !result
    ensures !(daily_loss_bps >= max_daily_loss_bps) || !result
    ensures !(cur_dd_bps >= max_dd_bps) || !result
    ensures !(open_risk_bps >= max_open_risk_bps) || !result
    ensures !(daily_loss_bps >= 0 && cur_dd_bps >= 0 && open_risk_bps >= 0
              && daily_loss_bps < max_daily_loss_bps
              && cur_dd_bps < max_dd_bps
              && open_risk_bps < max_open_risk_bps) || result
{
    if daily_loss_bps < 0 || cur_dd_bps < 0 || open_risk_bps < 0 { return false; }
    if daily_loss_bps >= max_daily_loss_bps { return false; }
    if cur_dd_bps >= max_dd_bps { return false; }
    if open_risk_bps >= max_open_risk_bps { return false; }
    true
}

// Compute fractional Kelly allocation in bps, clamped via formally verified `kelly_clamp_bps`.
fn kelly_fraction_bps(win_prob: f64, payoff_ratio: f64, fraction: f64, cap_bps: i64) -> i64 {
    if !is_finite(win_prob) || !is_finite(payoff_ratio) || !is_finite(fraction) { return 0; }
    if win_prob <= 0.0 || win_prob >= 1.0 || payoff_ratio <= 1e-9 || fraction <= 0.0 { return 0; }
    let full_k = win_prob - ((1.0 - win_prob) / payoff_ratio);
    let scaled = full_k * clamp(fraction, 0.0, 1.0) * 10000.0;
    let raw_i = if scaled <= 0.0 { 0 } else if scaled > 100000.0 { 100000 } else { floor(scaled + 1e-9) as i64 };
    kelly_clamp_bps(raw_i, clamp(cap_bps, 0, 2500))
}

// Isolated margin liquidation price (strictly positive; respects maintenance margin rate).
fn liquidation_price_isolated(entry_px: f64, leverage: f64, maint_margin_rate: f64, is_long: bool) -> f64 {
    if !is_finite(entry_px) || entry_px <= 0.0 { return 0.0; }
    let lev = clamp(leverage, 1.0, 100.0);
    let mmr = clamp(maint_margin_rate, 0.0, 0.25);
    let inv_lev = 1.0 / lev;
    if is_long {
        max(0.0, entry_px * (1.0 - inv_lev + mmr))
    } else {
        entry_px * (1.0 + inv_lev - mmr)
    }
}

// Fixed-fractional risk position sizing backed by verified `risk_budget_cents` and `risk_notional_cap_cents`.
fn compute_fixed_risk_size(
    equity: f64,
    risk_bps: i64,
    entry_px: f64,
    stop_px: f64,
    tp_px: f64,
    leverage: f64,
    maint_margin_rate: f64,
    is_long: bool,
) -> PositionSizePlan {
    var plan = PositionSizePlan { is_long: is_long, .. };
    if !is_finite(equity) || equity <= 0.0 || !is_finite(entry_px) || entry_px <= 0.0 || !is_finite(stop_px) || stop_px <= 0.0 {
        plan.reject_reason.append("invalid_price_or_equity");
        return plan;
    }
    if is_long && stop_px >= entry_px {
        plan.reject_reason.append("long_stop_must_be_below_entry");
        return plan;
    }
    if !is_long && stop_px <= entry_px {
        plan.reject_reason.append("short_stop_must_be_above_entry");
        return plan;
    }

    let eq_cents = clamp(floor(equity * 100.0) as i64, 0, 100000000000);
    let r_bps = clamp(risk_bps, 1, 1000);
    let lev = clamp(leverage, 1.0, 20.0);
    let lev_x10 = clamp(floor(lev * 10.0 + 0.5) as i64, 10, 200);

    let budget_cents = risk_budget_cents(eq_cents, r_bps);
    let max_notional_cents = risk_notional_cap_cents(eq_cents, lev_x10);
    let risk_amt = budget_cents / 100.0;
    let max_notional = max_notional_cents / 100.0;

    let stop_dist = abs(entry_px - stop_px);
    if stop_dist <= 1e-12 {
        plan.reject_reason.append("zero_stop_distance");
        return plan;
    }

    var qty = risk_amt / stop_dist;
    var notional = qty * entry_px;
    if notional > max_notional {
        notional = max_notional;
        qty = notional / entry_px;
    }
    let eff_risk = qty * stop_dist;
    let liq_px = liquidation_price_isolated(entry_px, lev, maint_margin_rate, is_long);

    // Reject if stop loss sits beyond isolated liquidation price
    if lev > 1.01 {
        if is_long && stop_px <= liq_px {
            plan.reject_reason.append("stop_beyond_liquidation");
            plan.liq_price = liq_px;
            return plan;
        }
        if !is_long && stop_px >= liq_px {
            plan.reject_reason.append("stop_beyond_liquidation");
            plan.liq_price = liq_px;
            return plan;
        }
    }

    var rr: f64 = 0.0;
    if is_finite(tp_px) && tp_px > 0.0 {
        let reward = if is_long { tp_px - entry_px } else { entry_px - tp_px };
        if reward > 0.0 { rr = reward / stop_dist; }
    }

    plan.allowed = qty > 0.0;
    plan.qty = qty;
    plan.notional = notional;
    plan.margin_required = notional / lev;
    plan.risk_amount = eff_risk;
    plan.stop_distance = stop_dist;
    plan.rr_ratio = rr;
    plan.liq_price = liq_px;
    plan.effective_lev = notional / equity;
    plan
}

// ATR volatility-targeted sizing: sets stop distance to `atr_mult * atr_val`.
fn compute_atr_volatility_size(
    equity: f64,
    risk_bps: i64,
    entry_px: f64,
    atr_val: f64,
    atr_mult: f64,
    rr_target: f64,
    leverage: f64,
    maint_margin_rate: f64,
    is_long: bool,
) -> PositionSizePlan {
    if !is_finite(atr_val) || atr_val <= 1e-12 || !is_finite(atr_mult) || atr_mult <= 0.1 {
        var p = PositionSizePlan { is_long: is_long, .. };
        p.reject_reason.append("invalid_atr");
        return p;
    }
    let dist = atr_val * atr_mult;
    let stop_px = if is_long { entry_px - dist } else { entry_px + dist };
    let tp_px = if rr_target > 0.0 {
        if is_long { entry_px + dist * rr_target } else { entry_px - dist * rr_target }
    } else { 0.0 };
    compute_fixed_risk_size(equity, risk_bps, entry_px, stop_px, tp_px, leverage, maint_margin_rate, is_long)
}
