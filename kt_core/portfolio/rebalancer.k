// KTrade Core — Multi-Asset Portfolio Backtester & Automated Rebalancer (P5)
// Supports 2..8 assets across 4 institutional allocation schemes:
//   - EqualWeight, RiskParityInvVol, MomentumTopK, VolTarget15
// Tracks turnover, rebalancing fees, Benchmark Alpha, Information Ratio, Calmar & Up/Down Capture.

namespace kt_portfolio;

import std;
import math;
import kt_core.model.ohlcv;

enum AllocScheme {
    EqualWeight,
    RiskParityInvVol,
    MomentumTopK,
    VolTarget15,
}

struct PortfolioBacktestConfig {
    initial_capital:    f64 = 10000.0,
    rebal_cadence_bars: i64 = 24,
    rebal_fee_bps:      f64 = 5.0,
    slippage_bps:       f64 = 2.0,
    target_ann_vol_pct: f64 = 15.0,
    scheme:             AllocScheme = AllocScheme.RiskParityInvVol,
}

root struct PortfolioBacktestReport {
    asset_count:       i64 = 0,
    sample_len:        i64 = 0,
    rebalance_count:   i64 = 0,
    net_pnl_pct:       f64 = 0.0,
    cagr_pct:          f64 = 0.0,
    max_drawdown_pct:  f64 = 0.0,
    sharpe_ratio:      f64 = 0.0,
    calmar_ratio:      f64 = 0.0,
    benchmark_pnl_pct: f64 = 0.0,
    alpha_pct:         f64 = 0.0,
    info_ratio:        f64 = 0.0,
    up_capture_pct:    f64 = 0.0,
    down_capture_pct:  f64 = 0.0,
    total_turnover:    f64 = 0.0,
    total_fees:        f64 = 0.0,
    final_equity:      f64 = 10000.0,
    equity_curve:      f64[>..] = [],
    bench_curve:       f64[>..] = [],
    final_weights_pct: f64[>..] = [],
}

// ── Formally Verified Core Rebalancing Contracts (`k verify --solver builtin`) ──

fn rebal_due(bar_idx: i64, cadence: i64) -> bool
    requires bar_idx >= 0 && cadence >= 1 && cadence <= 10000
    ensures exact: result == ((bar_idx % cadence) == 0)
{
    (bar_idx % cadence) == 0
}

fn rebal_fee_cents(notional_cents: i64, fee_bps: i64) -> i64
    requires notional_cents >= 0 && notional_cents <= 100000000000
    requires fee_bps >= 0 && fee_bps <= 1000
    ensures bounded: result >= 0 && result <= notional_cents
{
    let raw = (notional_cents * fee_bps) / 10000;
    if raw < 0 { return 0; }
    if raw > notional_cents { return notional_cents; }
    raw
}

fn rebal_remainder_bps(sum_bps: i64) -> i64
    requires sum_bps >= 0 && sum_bps <= 10000
    ensures conserved: result >= 0 && (sum_bps + result) == 10000
{
    10000 - sum_bps
}

fn scheme_name(sc: AllocScheme) -> const u8[:] {
    match sc {
        EqualWeight => "Equal Weight",
        RiskParityInvVol => "Risk Parity",
        MomentumTopK => "Momentum Top-K",
        VolTarget15 => "Vol Target 15%",
    }
}

fn scheme_from_ord(ord: i64) -> AllocScheme {
    if ord == 0 { return AllocScheme.EqualWeight; }
    if ord == 2 { return AllocScheme.MomentumTopK; }
    if ord == 3 { return AllocScheme.VolTarget15; }
    AllocScheme.RiskParityInvVol
}

fn compute_inv_vol_weights(rets: const f64[:], m: i64, t: i64, stride: i64, w_out: f64[8]&) {
    let lookback = min(t, 20);
    if lookback < 4 {
        let eqw = 1.0 / m;
        for a in 0..m { w_out[a] = eqw; }
        return;
    }
    var inv_sum: f64 = 0.0;
    for a in 0..m {
        var mu: f64 = 0.0;
        for k in (t - lookback)..t { mu += rets[a * stride + k]; }
        mu /= lookback;
        var vs: f64 = 0.0;
        for k in (t - lookback)..t {
            let d = rets[a * stride + k] - mu;
            vs += d * d;
        }
        let sd = max(0.0005, sqrt(vs / max(1, lookback - 1)));
        let iv = 1.0 / sd;
        w_out[a] = iv;
        inv_sum += iv;
    }
    if inv_sum > 1e-12 {
        for a in 0..m { w_out[a] /= inv_sum; }
    }
}

fn compute_target_weights(
    rets: const f64[:],
    m: i64,
    t: i64,
    stride: i64,
    ann_periods: f64,
    cfg: const PortfolioBacktestConfig&,
    w_out: f64[8]&,
) {
    for a in 0..8 { w_out[a] = 0.0; }
    if m <= 0 { return; }
    let lookback = min(t, 20);

    match cfg.scheme {
        EqualWeight => {
            let eqw = 1.0 / m;
            for a in 0..m { w_out[a] = eqw; }
        },
        RiskParityInvVol => {
            compute_inv_vol_weights(rets, m, t, stride, w_out);
        },
        MomentumTopK => {
            if lookback < 4 {
                let eqw = 1.0 / m;
                for a in 0..m { w_out[a] = eqw; }
                return;
            }
            var mom: f64[8] = [0.0; 8];
            for a in 0..m {
                var c: f64 = 1.0;
                for k in (t - lookback)..t { c *= max(0.01, 1.0 + rets[a * stride + k]); }
                mom[a] = c - 1.0;
            }
            let top_k = max(1, m / 2);
            var picked: bool[8] = [false; 8];
            var pcnt: i64 = 0;
            for _ in 0..top_k {
                var best_a: i64 = -1;
                var best_v: f64 = -1e30;
                for a in 0..m {
                    if !picked[a] && mom[a] > best_v { best_v = mom[a]; best_a = a; }
                }
                if best_a >= 0 { picked[best_a] = true; pcnt += 1; }
            }
            let w_each = 1.0 / max(1, pcnt);
            for a in 0..m { w_out[a] = if picked[a] { w_each } else { 0.0 }; }
        },
        VolTarget15 => {
            compute_inv_vol_weights(rets, m, t, stride, w_out);
            if lookback < 5 { return; }
            var pmu: f64 = 0.0;
            var prets: f64[20] = [0.0; 20];
            for k in 0..lookback {
                var pr: f64 = 0.0;
                for a in 0..m { pr += w_out[a] * rets[a * stride + (t - lookback + k)]; }
                prets[k] = pr;
                pmu += pr;
            }
            pmu /= lookback;
            var pvar: f64 = 0.0;
            for k in 0..lookback { let d = prets[k] - pmu; pvar += d * d; }
            let ann_v = sqrt(pvar / max(1, lookback - 1)) * sqrt(max(1.0, ann_periods)) * 100.0;
            if ann_v > 1e-6 {
                let scale = clamp(cfg.target_ann_vol_pct / ann_v, 0.15, 1.0);
                for a in 0..m { w_out[a] *= scale; }
            }
        },
    }
}

// Run deterministic multi-asset portfolio backtest & rebalancing simulation.
fn run_portfolio_rebalance(
    bars_flat: const kt_model::OHLCV[:],
    offsets: const i64[:],
    lens: const i64[:],
    bench_idx_in: i64,
    ann_periods: f64,
    cfg: const PortfolioBacktestConfig&,
    out: PortfolioBacktestReport&,
) {
    out.equity_curve.clear();
    out.bench_curve.clear();
    out.final_weights_pct.clear();
    out.asset_count = 0;
    out.sample_len = 0;
    out.rebalance_count = 0;
    out.net_pnl_pct = 0.0;
    out.cagr_pct = 0.0;
    out.max_drawdown_pct = 0.0;
    out.sharpe_ratio = 0.0;
    out.calmar_ratio = 0.0;
    out.benchmark_pnl_pct = 0.0;
    out.alpha_pct = 0.0;
    out.info_ratio = 0.0;
    out.up_capture_pct = 0.0;
    out.down_capture_pct = 0.0;
    out.total_turnover = 0.0;
    out.total_fees = 0.0;
    out.final_equity = max(100.0, cfg.initial_capital);

    let m = min(8, min(offsets.len, lens.len));
    if m < 2 { return; }
    var min_len: i64 = 1000000000;
    for a in 0..m { if lens[a] < min_len { min_len = lens[a]; } }
    if min_len < 10 { return; }

    let n_ret = min_len - 1;
    var rets: f64[>..] = [];
    for a in 0..m {
        let base_off = offsets[a] + (lens[a] - min_len);
        for t in 1..min_len {
            let p0 = bars_flat[base_off + t - 1].close;
            let p1 = bars_flat[base_off + t].close;
            let r = if p0 > 1e-12 && is_finite(p0) && is_finite(p1) { (p1 - p0) / p0 } else { 0.0 };
            rets.push(clamp(r, -0.80, 5.0));
        }
    }

    let b_idx = clamp(bench_idx_in, 0, m - 1);
    let cap = max(100.0, cfg.initial_capital);
    let cadence = clamp(cfg.rebal_cadence_bars, 1, 10000);
    let cost_rate = max(0.0, cfg.rebal_fee_bps + cfg.slippage_bps) / 10000.0;

    var eq = cap;
    var peak = cap;
    var max_dd: f64 = 0.0;
    var bench_eq = cap;
    var cur_w: f64[8] = [0.0; 8];
    var tgt_w: f64[8] = [0.0; 8];
    var port_rets: f64[>..] = [];
    var active_rets: f64[>..] = [];

    var up_p_sum: f64 = 0.0; var up_b_sum: f64 = 0.0;
    var dn_p_sum: f64 = 0.0; var dn_b_sum: f64 = 0.0;

    out.equity_curve.push(eq);
    out.bench_curve.push(bench_eq);

    for t in 0..n_ret {
        if rebal_due(t, cadence) {
            compute_target_weights(rets[..], m, t, n_ret, ann_periods, cfg, tgt_w);
            var turn: f64 = 0.0;
            for a in 0..m { turn += abs(tgt_w[a] - cur_w[a]); }
            let one_way = turn * 0.5;
            if t > 0 && one_way > 1e-6 {
                let fee = eq * one_way * cost_rate;
                eq = max(1.0, eq - fee);
                out.total_turnover += one_way;
                out.total_fees += fee;
                out.rebalance_count += 1;
            }
            for a in 0..m { cur_w[a] = tgt_w[a]; }
        }

        // Advance portfolio & drifted weights by 1 bar
        var pr: f64 = 0.0;
        var sum_w: f64 = 0.0;
        for a in 0..m {
            let ra = rets[a * n_ret + t];
            pr += cur_w[a] * ra;
            cur_w[a] = cur_w[a] * (1.0 + ra);
            sum_w += cur_w[a];
        }
        let cash_w = max(0.0, 1.0 - sum_w / max(1e-9, 1.0 + pr));
        let denom = max(1e-9, 1.0 + pr);
        for a in 0..m { cur_w[a] /= denom; }
        let _ = cash_w;

        let br = rets[b_idx * n_ret + t];
        eq = max(1.0, eq * (1.0 + pr));
        bench_eq = max(1.0, bench_eq * (1.0 + br));
        if eq > peak { peak = eq; }
        let dd = ((peak - eq) / peak) * 100.0;
        if dd > max_dd { max_dd = dd; }

        port_rets.push(pr);
        active_rets.push(pr - br);
        if br > 0.0 { up_p_sum += pr; up_b_sum += br; }
        else if br < 0.0 { dn_p_sum += pr; dn_b_sum += br; }

        out.equity_curve.push(eq);
        out.bench_curve.push(bench_eq);
    }

    out.asset_count = m;
    out.sample_len = min_len;
    out.final_equity = eq;
    out.net_pnl_pct = ((eq - cap) / cap) * 100.0;
    out.benchmark_pnl_pct = ((bench_eq - cap) / cap) * 100.0;
    out.alpha_pct = out.net_pnl_pct - out.benchmark_pnl_pct;
    out.max_drawdown_pct = max_dd;

    let years = max(1.0 / 365.0, n_ret / max(1.0, ann_periods));
    out.cagr_pct = (pow(max(1e-4, eq / cap), 1.0 / years) - 1.0) * 100.0;
    if max_dd > 1e-4 { out.calmar_ratio = out.cagr_pct / max_dd; }
    if up_b_sum > 1e-9 { out.up_capture_pct = (up_p_sum / up_b_sum) * 100.0; }
    if dn_b_sum < -1e-9 { out.down_capture_pct = (dn_p_sum / dn_b_sum) * 100.0; }

    var pmu: f64 = 0.0; var amu: f64 = 0.0;
    for k in 0..port_rets.len { pmu += port_rets[k]; amu += active_rets[k]; }
    pmu /= max(1, port_rets.len);
    amu /= max(1, active_rets.len);
    var pvar: f64 = 0.0; var avar: f64 = 0.0;
    for k in 0..port_rets.len {
        let dp = port_rets[k] - pmu; pvar += dp * dp;
        let da = active_rets[k] - amu; avar += da * da;
    }
    let psd = sqrt(pvar / max(1, port_rets.len - 1));
    let asd = sqrt(avar / max(1, active_rets.len - 1));
    if psd > 1e-12 { out.sharpe_ratio = (pmu / psd) * sqrt(max(1.0, ann_periods)); }
    if asd > 1e-12 { out.info_ratio = (amu / asd) * sqrt(max(1.0, ann_periods)); }

    for a in 0..m { out.final_weights_pct.push(cur_w[a] * 100.0); }
}
