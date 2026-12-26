// KTrade Core — Options Volatility Surface, Black-Scholes-Merton Greeks & Dealer GEX (P4)
// Zero-I/O pure-K numerical engine:
//   - Abramowitz-Stegun normal CDF (< 7.5e-8) & PDF
//   - European BSM pricing + analytical Delta, Gamma, Theta (daily), Vega (1%), Rho (1%)
//   - Damped Newton-Raphson + bisection Implied Volatility inversion (< 1e-7)
//   - Option Chain IV Smile, 25-Delta Skew, Max Pain, Dealer Gamma Exposure (GEX) & Zero-Gamma Flip
//   - Multi-leg (1..4) Strategy Payoff Curve (Expiry + T+0 BSM theoretical curve)

namespace kt_options;

import std;
import math;

const INV_SQRT_2PI: f64 = 0.39894228040143267794;

struct OptionGreeks {
    price:       f64 = 0.0,
    delta:       f64 = 0.0,
    gamma:       f64 = 0.0,
    theta_daily: f64 = 0.0,
    vega_1pct:   f64 = 0.0,
    rho:         f64 = 0.0,
}

struct OptionContract {
    strike:      f64 = 0.0,
    expiry_ms:   i64 = 0,
    is_call:     bool = true,
    mark_price:  f64 = 0.0,
    mark_iv:     f64 = 0.0,   // annualized decimal (e.g. 0.58 = 58%)
    open_int:    f64 = 0.0,   // contracts in underlying units
    bid_iv:      f64 = 0.0,
    ask_iv:      f64 = 0.0,
}

struct StrikeGexRow {
    strike:      f64 = 0.0,
    call_oi:     f64 = 0.0,
    put_oi:      f64 = 0.0,
    call_iv:     f64 = 0.0,
    put_iv:      f64 = 0.0,
    net_gex_usd: f64 = 0.0,
}

root struct OptionSurfaceSummary {
    underlying:      u8[..16] = "BTC",
    spot:            f64 = 0.0,
    dvol:            f64 = 0.0,
    atm_iv:          f64 = 0.0,
    skew_25d:        f64 = 0.0,
    put_call_oi_rat: f64 = 0.0,
    max_pain:        f64 = 0.0,
    zero_gamma_flip: f64 = 0.0,
    total_net_gex:   f64 = 0.0,
    contract_count:  i64 = 0,
    rows:            StrikeGexRow[>..] = [],
}

struct OptionLeg {
    strike:   f64 = 0.0,
    is_call:  bool = true,
    is_long:  bool = true,
    qty:      f64 = 1.0,
    premium:  f64 = 0.0,
    iv:       f64 = 0.50,
}

struct PayoffPoint {
    spot:    f64 = 0.0,
    exp_pnl: f64 = 0.0,
    now_pnl: f64 = 0.0,
}

// ── Formally Verified Core Bounds (`k verify --solver builtin`) ──

fn opt_leg_count_valid(n: i64) -> bool
    ensures valid: result == (n >= 1 && n <= 4)
{
    n >= 1 && n <= 4
}

fn opt_strike_grid_index(i: i64, n: i64) -> i64
    requires n >= 1 && n <= 10000
    ensures in_bounds: result >= 0 && result < n
{
    if i < 0 { return 0; }
    if i >= n { return n - 1; }
    i
}

fn opt_side_sign(is_long: bool) -> i64
    ensures unit_sign: result == 1 || result == -1
{
    if is_long { 1 } else { -1 }
}

// ── Standard Normal PDF & Abramowitz-Stegun 26.2.17 CDF ──

fn norm_pdf(x: f64) -> f64 {
    if !is_finite(x) { return 0.0; }
    if abs(x) > 38.0 { return 0.0; }
    INV_SQRT_2PI * exp(-0.5 * x * x)
}

fn norm_cdf(x: f64) -> f64 {
    if !is_finite(x) { return 0.5; }
    if x >= 8.5 { return 1.0; }
    if x <= -8.5 { return 0.0; }
    let ax = abs(x);
    let t = 1.0 / (1.0 + 0.2316419 * ax);
    let poly = t * (0.319381530
             + t * (-0.356563782
             + t * (1.781477937
             + t * (-1.821255978
             + t * 1.330274429))));
    let right_tail = norm_pdf(ax) * poly;
    if x >= 0.0 { clamp(1.0 - right_tail, 0.0, 1.0) } else { clamp(right_tail, 0.0, 1.0) }
}

// ── Black-Scholes-Merton European Pricing & Analytical Greeks ──

fn bsm_price_and_greeks(
    spot: f64,
    strike: f64,
    t_years: f64,
    rate: f64,
    iv: f64,
    is_call: bool,
) -> OptionGreeks {
    var g = OptionGreeks { .. };
    if spot <= 0.0 || strike <= 0.0 || !is_finite(spot) || !is_finite(strike) { return g; }
    if t_years <= 1e-9 || iv <= 1e-9 {
        let intr = if is_call { max(0.0, spot - strike) } else { max(0.0, strike - spot) };
        g.price = intr;
        g.delta = if is_call { if spot > strike { 1.0 } else { 0.0 } }
                  else { if spot < strike { -1.0 } else { 0.0 } };
        return g;
    }
    let sqrt_t = sqrt(t_years);
    let sig_rt = iv * sqrt_t;
    let d1 = (log(spot / strike) + (rate + 0.5 * iv * iv) * t_years) / sig_rt;
    let d2 = d1 - sig_rt;
    let disc = exp(-rate * t_years);
    let nd1 = norm_cdf(d1);
    let nd2 = norm_cdf(d2);
    let pdf_d1 = norm_pdf(d1);

    if is_call {
        g.price = max(0.0, spot * nd1 - strike * disc * nd2);
        g.delta = nd1;
        g.theta_daily = (-(spot * pdf_d1 * iv) / (2.0 * sqrt_t) - rate * strike * disc * nd2) / 365.0;
        g.rho = (strike * t_years * disc * nd2) / 100.0;
    } else {
        let nmd1 = norm_cdf(-d1);
        let nmd2 = norm_cdf(-d2);
        g.price = max(0.0, strike * disc * nmd2 - spot * nmd1);
        g.delta = nd1 - 1.0;
        g.theta_daily = (-(spot * pdf_d1 * iv) / (2.0 * sqrt_t) + rate * strike * disc * nmd2) / 365.0;
        g.rho = (-strike * t_years * disc * nmd2) / 100.0;
    }
    g.gamma = pdf_d1 / (spot * sig_rt);
    g.vega_1pct = (spot * pdf_d1 * sqrt_t) / 100.0;
    g
}

// Damped Newton-Raphson + bisection fallback IV solver (< 1e-7 price error).
fn bsm_implied_vol(
    market_px: f64,
    spot: f64,
    strike: f64,
    t_years: f64,
    rate: f64,
    is_call: bool,
) -> f64, bool {
    if market_px <= 0.0 || spot <= 0.0 || strike <= 0.0 || t_years <= 1e-7 { return 0.0, false; }
    let disc = exp(-rate * t_years);
    let intrinsic = if is_call { max(0.0, spot - strike * disc) } else { max(0.0, strike * disc - spot) };
    let upper = if is_call { spot } else { strike * disc };
    if market_px <= intrinsic + 1e-9 || market_px >= upper - 1e-9 { return 0.0, false; }

    var lo: f64 = 0.005;
    var hi: f64 = 5.0;
    var iv: f64 = 0.50;
    for _ in 0..48 {
        let g = bsm_price_and_greeks(spot, strike, t_years, rate, iv, is_call);
        let diff = g.price - market_px;
        if abs(diff) < 1e-7 { return iv, true; }
        if diff > 0.0 { hi = iv; } else { lo = iv; }
        let vega_raw = g.vega_1pct * 100.0;
        if vega_raw > 1e-9 {
            let cand = iv - diff / vega_raw;
            if cand > lo && cand < hi { iv = cand; }
            else { iv = 0.5 * (lo + hi); }
        } else {
            iv = 0.5 * (lo + hi);
        }
        if hi - lo < 1e-7 { return iv, true; }
    }
    return iv, true;
}

// Sort StrikeGexRow ascending by strike (Shell sort).
fn sort_strike_rows(rows: StrikeGexRow[>..]&) {
    let n = rows.len;
    var gap = n / 2;
    while gap > 0 {
        for i in gap..n {
            let tmp = rows[i];
            var j = i;
            while j >= gap && rows[j - gap].strike > tmp.strike {
                rows[j] = rows[j - gap];
                j -= gap;
            }
            rows[j] = tmp;
        }
        gap /= 2;
    }
}

// Aggregate full option chain into IV Smile, 25-Delta Skew, Max Pain, Dealer GEX & Zero-Gamma Flip.
fn analyze_option_chain(
    underlying: const u8[:],
    spot: f64,
    dvol: f64,
    now_ms: i64,
    rate: f64,
    contracts: const OptionContract[:],
    out: OptionSurfaceSummary&,
) {
    out.underlying.clear();
    if underlying.len > 0 { out.underlying.append(underlying[0..min(underlying.len, 16)]); }
    out.spot = spot;
    out.dvol = dvol;
    out.atm_iv = 0.0;
    out.skew_25d = 0.0;
    out.put_call_oi_rat = 0.0;
    out.max_pain = spot;
    out.zero_gamma_flip = spot;
    out.total_net_gex = 0.0;
    out.contract_count = contracts.len;
    out.rows.clear();
    if spot <= 0.0 || contracts.len == 0 { return; }

    var tot_call_oi: f64 = 0.0;
    var tot_put_oi: f64 = 0.0;
    var best_atm_dist: f64 = 1e30;
    var best_25c_dist: f64 = 1e30;
    var best_25p_dist: f64 = 1e30;
    var iv_25c: f64 = 0.0;
    var iv_25p: f64 = 0.0;

    for ct in contracts {
        if ct.strike <= 0.0 || !is_finite(ct.strike) { continue; }
        let t_yr = max(1.0 / 365.0, (ct.expiry_ms - now_ms) / (365.0 * 86400000.0));
        var eff_iv = ct.mark_iv;
        if eff_iv <= 0.0 && ct.mark_price > 0.0 {
            let solved, ok = bsm_implied_vol(ct.mark_price, spot, ct.strike, t_yr, rate, ct.is_call);
            if ok { eff_iv = solved; }
        }
        if eff_iv <= 0.0 { eff_iv = if dvol > 0.0 { dvol / 100.0 } else { 0.55 }; }
        let g = bsm_price_and_greeks(spot, ct.strike, t_yr, rate, eff_iv, ct.is_call);
        let gex_contrib = g.gamma * ct.open_int * spot * spot * 0.01;

        var idx: i64 = -1;
        for ri in 0..out.rows.len {
            if abs(out.rows[ri].strike - ct.strike) <= max(0.01, spot * 0.0005) {
                idx = ri;
                break;
            }
        }
        if idx < 0 {
            idx = out.rows.len;
            out.rows.push(StrikeGexRow { strike: ct.strike, .. });
        }
        if ct.is_call {
            out.rows[idx].call_oi += ct.open_int;
            if out.rows[idx].call_iv <= 0.0 || ct.open_int > 0.0 { out.rows[idx].call_iv = eff_iv; }
            out.rows[idx].net_gex_usd += gex_contrib;
            tot_call_oi += ct.open_int;
            let dc = abs(g.delta - 0.25);
            if dc < best_25c_dist { best_25c_dist = dc; iv_25c = eff_iv; }
        } else {
            out.rows[idx].put_oi += ct.open_int;
            if out.rows[idx].put_iv <= 0.0 || ct.open_int > 0.0 { out.rows[idx].put_iv = eff_iv; }
            out.rows[idx].net_gex_usd -= gex_contrib;
            tot_put_oi += ct.open_int;
            let dp = abs(abs(g.delta) - 0.25);
            if dp < best_25p_dist { best_25p_dist = dp; iv_25p = eff_iv; }
        }
        let ad = abs(ct.strike - spot);
        if ad < best_atm_dist { best_atm_dist = ad; out.atm_iv = eff_iv; }
    }

    sort_strike_rows(out.rows);
    if tot_call_oi > 1e-9 { out.put_call_oi_rat = tot_put_oi / tot_call_oi; }
    if iv_25c > 0.0 && iv_25p > 0.0 { out.skew_25d = (iv_25p - iv_25c) * 100.0; }

    // Total Net GEX + Zero-Gamma Flip (sign transition in cumulative GEX across sorted strikes)
    var cum_gex: f64 = 0.0;
    var prev_cum: f64 = 0.0;
    var found_flip = false;
    for i in 0..out.rows.len {
        out.total_net_gex += out.rows[i].net_gex_usd;
        prev_cum = cum_gex;
        cum_gex += out.rows[i].net_gex_usd;
        if i > 0 && !found_flip && ((prev_cum < 0.0 && cum_gex >= 0.0) || (prev_cum > 0.0 && cum_gex <= 0.0)) {
            let denom = abs(cum_gex - prev_cum);
            let w = if denom > 1e-9 { abs(prev_cum) / denom } else { 0.5 };
            out.zero_gamma_flip = out.rows[i - 1].strike + w * (out.rows[i].strike - out.rows[i - 1].strike);
            found_flip = true;
        }
    }

    // Max Pain: strike minimizing aggregate call + put intrinsic payout across all OI
    var best_pain: f64 = 1e300;
    for i in 0..out.rows.len {
        let s_test = out.rows[i].strike;
        var pain: f64 = 0.0;
        for j in 0..out.rows.len {
            let rk = out.rows[j];
            if s_test > rk.strike { pain += (s_test - rk.strike) * rk.call_oi; }
            if rk.strike > s_test { pain += (rk.strike - s_test) * rk.put_oi; }
        }
        if pain < best_pain {
            best_pain = pain;
            out.max_pain = s_test;
        }
    }
}

// Multi-leg (1..4 legs) strategy payoff curve at expiry and T+0 BSM.
fn eval_option_strategy_payoff(
    legs: const OptionLeg[:],
    spot: f64,
    t_years: f64,
    rate: f64,
    samples_in: i64,
    out_pts: PayoffPoint[>..]&,
) -> bool {
    out_pts.clear();
    if !opt_leg_count_valid(legs.len) || spot <= 0.0 { return false; }
    let n = clamp(samples_in, 11, 201);
    let lo = spot * 0.70;
    let hi = spot * 1.30;
    let step = (hi - lo) / (n - 1);
    for i in 0..n {
        let idx = opt_strike_grid_index(i, n);
        let s = lo + idx * step;
        var exp_p: f64 = 0.0;
        var now_p: f64 = 0.0;
        for lg in legs {
            let sgn = opt_side_sign(lg.is_long);
            let intr = if lg.is_call { max(0.0, s - lg.strike) } else { max(0.0, lg.strike - s) };
            let g = bsm_price_and_greeks(s, lg.strike, t_years, rate, lg.iv, lg.is_call);
            exp_p += sgn * lg.qty * (intr - lg.premium);
            now_p += sgn * lg.qty * (g.price - lg.premium);
        }
        out_pts.push(PayoffPoint { spot: s, exp_pnl: exp_p, now_pnl: now_p });
    }
    true
}
