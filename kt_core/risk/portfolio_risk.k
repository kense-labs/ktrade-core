// KTrade Core — Multi-Asset Portfolio Risk Analytics
// Computes Pearson correlation matrices, rolling benchmark Beta,
// and Historical Value-at-Risk (VaR) & Expected Shortfall (CVaR).

namespace kt_risk;

import std;
import math;
import kt_core.model.ohlcv;

root struct PortfolioRiskReport {
    asset_count:   i64 = 0,
    sample_len:    i64 = 0,
    var_95_pct:    f64 = 0.0,
    cvar_95_pct:   f64 = 0.0,
    var_99_pct:    f64 = 0.0,
    cvar_99_pct:   f64 = 0.0,
    ann_vol_pct:   f64 = 0.0,
    max_pair_corr: f64 = 0.0,
    avg_pair_corr: f64 = 0.0,
    corr_matrix:   f64[>..] = [],
    betas:         f64[>..] = [],
}

// Formally verified tail-quantile index in [0, sample_len - 1] for sorted ascending returns.
fn var_tail_index(sample_len: i64, alpha_bps: i64) -> i64
    requires sample_len >= 1 && sample_len <= 100000
    requires alpha_bps >= 1 && alpha_bps <= 5000
    ensures result >= 0 && result < sample_len
{
    let idx = (sample_len * alpha_bps) / 10000;
    if idx >= sample_len { sample_len - 1 } else { idx }
}

// Extract simple period returns from an OHLCV slice.
fn compute_returns_from_bars(bars: const kt_model::OHLCV[:], out: f64[>..]&) {
    out.clear();
    if bars.len < 2 { return; }
    for i in 1..bars.len {
        let p0 = bars[i - 1].close;
        let p1 = bars[i].close;
        if is_finite(p0) && is_finite(p1) && p0 > 1e-12 {
            out.push((p1 - p0) / p0);
        } else {
            out.push(0.0);
        }
    }
}

// Compute Pearson correlation strictly bounded in [-1.0, +1.0].
fn pearson_correlation(a: const f64[:], b: const f64[:]) -> f64 {
    let n = min(a.len, b.len);
    if n < 2 { return 0.0; }
    let oa = a.len - n;
    let ob = b.len - n;
    var ma: f64 = 0.0;
    var mb: f64 = 0.0;
    for i in 0..n {
        ma += a[oa + i];
        mb += b[ob + i];
    }
    ma /= n;
    mb /= n;
    var cov: f64 = 0.0;
    var va: f64 = 0.0;
    var vb: f64 = 0.0;
    for i in 0..n {
        let da = a[oa + i] - ma;
        let db = b[ob + i] - mb;
        cov += da * db;
        va += da * da;
        vb += db * db;
    }
    let denom = sqrt(va * vb);
    if denom <= 1e-15 || !is_finite(denom) { return 0.0; }
    clamp(cov / denom, -1.0, 1.0)
}

// Compute asset Beta = Cov(asset, bench) / Var(bench).
fn compute_beta(asset: const f64[:], bench: const f64[:]) -> f64 {
    let n = min(asset.len, bench.len);
    if n < 2 { return 0.0; }
    let oa = asset.len - n;
    let ob = bench.len - n;
    var ma: f64 = 0.0;
    var mb: f64 = 0.0;
    for i in 0..n {
        ma += asset[oa + i];
        mb += bench[ob + i];
    }
    ma /= n;
    mb /= n;
    var cov: f64 = 0.0;
    var vb: f64 = 0.0;
    for i in 0..n {
        let da = asset[oa + i] - ma;
        let db = bench[ob + i] - mb;
        cov += da * db;
        vb += db * db;
    }
    if vb <= 1e-15 || !is_finite(vb) { return 0.0; }
    cov / vb
}

// Sort returns ascending (insertion sort for <=1024 or Shell sort for larger series).
fn sort_f64_asc(vals: f64[>..]&) {
    let n = vals.len;
    var gap = n / 2;
    while gap > 0 {
        for i in gap..n {
            let tmp = vals[i];
            var j = i;
            while j >= gap && vals[j - gap] > tmp {
                vals[j] = vals[j - gap];
                j -= gap;
            }
            vals[j] = tmp;
        }
        gap /= 2;
    }
}

// Compute Historical VaR & CVaR (Expected Shortfall) in positive loss percentage.
// Guarantees `cvar_pct >= var_pct >= 0.0`.
fn compute_historical_var_cvar(returns: const f64[:], alpha_bps: i64) -> f64, f64 {
    if returns.len == 0 { return 0.0, 0.0; }
    let n = min(returns.len, 100000);
    var sorted: f64[>..] = [];
    for i in 0..n {
        let r = returns[returns.len - n + i];
        sorted.push(if is_finite(r) { r } else { 0.0 });
    }
    sort_f64_asc(sorted);
    let ab = clamp(alpha_bps, 1, 5000);
    let tidx = var_tail_index(sorted.len, ab);
    let q_ret = sorted[tidx];
    let var_loss = max(0.0, -q_ret) * 100.0;

    var tail_sum: f64 = 0.0;
    let tail_n = tidx + 1;
    for i in 0..tail_n {
        tail_sum += sorted[i];
    }
    let avg_tail = tail_sum / tail_n;
    let cvar_loss = max(var_loss, max(0.0, -avg_tail) * 100.0);
    return var_loss, cvar_loss;
}

// Compute complete multi-asset portfolio risk report from concatenated return series.
// `rets_flat[offsets[a] .. offsets[a] + lens[a]]` stores asset `a`'s period returns.
fn compute_portfolio_risk(
    rets_flat: const f64[:],
    offsets: const i64[:],
    lens: const i64[:],
    weights: const f64[:],
    bench_idx: i64,
    ann_periods: f64,
    out: PortfolioRiskReport&,
) {
    out.corr_matrix.clear();
    out.betas.clear();
    out.asset_count = 0;
    out.sample_len = 0;
    out.var_95_pct = 0.0;
    out.cvar_95_pct = 0.0;
    out.var_99_pct = 0.0;
    out.cvar_99_pct = 0.0;
    out.ann_vol_pct = 0.0;
    out.max_pair_corr = 0.0;
    out.avg_pair_corr = 0.0;

    let m = min(offsets.len, min(lens.len, weights.len));
    if m <= 0 { return; }

    var min_len: i64 = 1000000000;
    var w_sum: f64 = 0.0;
    for a in 0..m {
        if lens[a] < min_len { min_len = lens[a]; }
        w_sum += abs(weights[a]);
    }
    if min_len < 2 || w_sum <= 1e-12 { return; }

    out.asset_count = m;
    out.sample_len = min_len;

    // 1. N x N Correlation Matrix
    var pair_sum: f64 = 0.0;
    var pair_cnt: i64 = 0;
    var max_c: f64 = -1.0;
    for i in 0..m {
        let si = rets_flat[(offsets[i] + lens[i] - min_len)..(offsets[i] + lens[i])];
        for j in 0..m {
            let sj = rets_flat[(offsets[j] + lens[j] - min_len)..(offsets[j] + lens[j])];
            let c = if i == j { 1.0 } else { pearson_correlation(si, sj) };
            out.corr_matrix.push(c);
            if j > i {
                pair_sum += c;
                pair_cnt += 1;
                if c > max_c { max_c = c; }
            }
        }
    }
    if pair_cnt > 0 {
        out.avg_pair_corr = pair_sum / pair_cnt;
        out.max_pair_corr = max_c;
    }

    // 2. Betas against benchmark
    let b_i = clamp(bench_idx, 0, m - 1);
    let bench_s = rets_flat[(offsets[b_i] + lens[b_i] - min_len)..(offsets[b_i] + lens[b_i])];
    for a in 0..m {
        let sa = rets_flat[(offsets[a] + lens[a] - min_len)..(offsets[a] + lens[a])];
        out.betas.push(compute_beta(sa, bench_s));
    }

    // 3. Weighted Portfolio Return Series -> Volatility + Historical VaR / CVaR
    var port_rets: f64[>..] = [];
    var mean_r: f64 = 0.0;
    for t in 0..min_len {
        var r_t: f64 = 0.0;
        for a in 0..m {
            r_t += (weights[a] / w_sum) * rets_flat[offsets[a] + lens[a] - min_len + t];
        }
        port_rets.push(r_t);
        mean_r += r_t;
    }
    mean_r /= min_len;
    var var_sum: f64 = 0.0;
    for r in port_rets {
        let d = r - mean_r;
        var_sum += d * d;
    }
    let stdev = sqrt(var_sum / max(1, min_len - 1));
    out.ann_vol_pct = stdev * sqrt(max(1.0, ann_periods)) * 100.0;

    let v95, cv95 = compute_historical_var_cvar(port_rets[..], 500);
    let v99, cv99 = compute_historical_var_cvar(port_rets[..], 100);
    out.var_95_pct = v95;
    out.cvar_95_pct = cv95;
    out.var_99_pct = v99;
    out.cvar_99_pct = cv99;
}

// ── P4 Institutional Black-Swan Stress Testing (Correlation Breakdown -> 0.95) ──

struct StressScenarioResult {
    name:              u8[..24] = "",
    shock_pnl_pct:     f64 = 0.0,
    shock_pnl_usd:     f64 = 0.0,
    stressed_var99_pct:f64 = 0.0,
    breaches_cb:       bool = false,
}

fn stress_scenario_index(idx: i64) -> i64
    ensures bounded: result >= 0 && result < 4
{
    if idx < 0 { return 0; }
    if idx >= 4 { return 3; }
    idx
}

fn stress_loss_nonneg(loss_bps: i64) -> i64
    ensures non_neg: result >= 0
{
    if loss_bps < 0 { 0 } else { loss_bps }
}

// Evaluate 4 institutional crisis scenarios (crypto crash, equity crash, rate shock, liquidity freeze)
// under correlation breakdown (rho -> 0.95) and compare directly against circuit-breaker drawdown limit.
fn run_stress_scenarios(
    equity_usd: f64,
    crypto_weight_in: f64,
    equity_weight_in: f64,
    gross_leverage_in: f64,
    base_var99_pct: f64,
    cb_max_dd_pct: f64,
    out: StressScenarioResult[4]&,
) {
    let eq = max(0.0, equity_usd);
    let cw = clamp(crypto_weight_in, 0.0, 1.0);
    let ew = clamp(equity_weight_in, 0.0, 1.0);
    let lev = clamp(gross_leverage_in, 0.0, 20.0);
    let bvar = max(0.0, base_var99_pct);
    let cb = max(1.0, cb_max_dd_pct);

    let names: (const u8[:])[4] = ["Crypto -30% (r=.95)", "Equity -20% Crash", "Rates +200bp Shock", "Liquidity Gap -12%"];
    let c_shocks: f64[4] = [30.0, 15.0, 12.0, 12.0];
    let e_shocks: f64[4] = [8.0,  20.0, 14.0, 12.0];
    let v_mults:  f64[4] = [2.8,  2.4,  1.9,  3.0];

    for i in 0..4 {
        let si = stress_scenario_index(i);
        // Correlation breakdown amplifies joint tail impact when both sleeves are active
        let corr_amp = if cw > 0.05 && ew > 0.05 { 1.12 } else { 1.0 };
        let raw_loss = (cw * c_shocks[si] + ew * e_shocks[si]) * lev * corr_amp;
        let loss_bps = stress_loss_nonneg(floor(raw_loss * 100.0 + 0.5) as i64);
        let loss_pct = min(100.0, loss_bps / 100.0);
        let svar = min(100.0, max(loss_pct, bvar * v_mults[si]));

        var r = StressScenarioResult {
            shock_pnl_pct: -loss_pct,
            shock_pnl_usd: -(eq * (loss_pct / 100.0)),
            stressed_var99_pct: svar,
            breaches_cb: loss_pct >= cb,
            ..
        };
        r.name.append(names[si]);
        out[si] = r;
    }
}
