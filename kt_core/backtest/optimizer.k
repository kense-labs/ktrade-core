// KTrade Core — Anti-Overfitting Quantitative Validation Lab
// 1. 2D Parameter Sensitivity Grid & Plateau Robustness Score (exposes cliff overfitting)
// 2. Walk-Forward Out-of-Sample (IS/OOS) Optimization with formally verified disjoint split
// 3. Deterministic Monte Carlo Trade-Sequence Resampling (P50 / P95 / P99 drawdown & ruin prob)

namespace kt_backtest;

import std;
import math;
import kt_core.model.ohlcv;
import kt_core.indicators.math_ops;
import kt_core.risk.portfolio_risk;
import .simulator;

root struct ParamGrid2D {
    rows:          i64 = 0,
    cols:          i64 = 0,
    p1_vals:       i64[>..] = [],
    p2_vals:       i64[>..] = [],
    sharpe_grid:   f64[>..] = [],
    pnl_grid:      f64[>..] = [],
    dd_grid:       f64[>..] = [],
    best_r:        i64 = 0,
    best_c:        i64 = 0,
    best_sharpe:   f64 = 0.0,
    plateau_score: f64 = 0.0, // Neighborhood avg / peak ratio in [0, 1]; low = fragile cliff
}

struct WalkForwardFold {
    fold_idx:        i64 = 0,
    is_start:        i64 = 0,
    is_end:          i64 = 0,
    oos_start:       i64 = 0,
    oos_end:         i64 = 0,
    chosen_fast:     i64 = 0,
    chosen_slow:     i64 = 0,
    is_net_pnl_pct:  f64 = 0.0,
    oos_net_pnl_pct: f64 = 0.0,
    oos_max_dd_pct:  f64 = 0.0,
    oos_trades:      i64 = 0,
}

root struct WalkForwardReport {
    folds:           WalkForwardFold[>..] = [],
    oos_net_pnl_pct: f64 = 0.0,
    oos_max_dd_pct:  f64 = 0.0,
    oos_trades:      i64 = 0,
    wfe_ratio:       f64 = 0.0, // Walk-Forward Efficiency (OOS return / IS return)
}

struct MonteCarloReport {
    runs:          i64 = 0,
    trade_count:   i64 = 0,
    dd_p50_pct:    f64 = 0.0,
    dd_p95_pct:    f64 = 0.0,
    dd_p99_pct:    f64 = 0.0,
    pnl_p05_pct:   f64 = 0.0,
    pnl_p50_pct:   f64 = 0.0,
    pnl_p95_pct:   f64 = 0.0,
    ruin_prob_pct: f64 = 0.0, // % of resampled paths breaching ruin_dd_pct
}

// Formally verified In-Sample / Out-of-Sample split guaranteeing non-empty disjoint IS & OOS.
fn wfo_split_point(window_len: i64, is_pct: i64) -> i64
    requires window_len >= 4 && window_len <= 100000
    requires is_pct >= 50 && is_pct <= 85
    ensures result >= 2 && result < window_len
{
    let raw = (window_len * is_pct) / 100;
    if raw < 2 { return 2; }
    if raw >= window_len { return window_len - 1; }
    raw
}

fn mc_next_u64(state: u64&) -> u64 {
    var x = state;
    x ^= x >> 12;
    x ^= x << 25;
    x ^= x >> 27;
    state = x;
    x * 2685821657736338717
}

fn eval_ema_cross_signals(
    bars: const kt_model::OHLCV[:],
    fast_p: i64,
    slow_p: i64,
    long_out: f64[>..]&,
    exit_out: f64[>..]&,
) {
    long_out.clear();
    exit_out.clear();
    let n = bars.len;
    if n < 2 { return; }
    var closes: f64[>..] = [];
    kt_ind::extract_close(bars, closes);
    var ef: f64[>..] = [];
    var es: f64[>..] = [];
    kt_ind::ta_ema(closes[..], max(2, fast_p), ef);
    kt_ind::ta_ema(closes[..], max(fast_p + 1, slow_p), es);
    for i in 0..n {
        var l_s = 0.0;
        var x_s = 0.0;
        if i > 0 && kt_ind::is_valid_val(ef[i]) && kt_ind::is_valid_val(es[i])
           && kt_ind::is_valid_val(ef[i - 1]) && kt_ind::is_valid_val(es[i - 1]) {
            if ef[i - 1] <= es[i - 1] && ef[i] > es[i] { l_s = 1.0; }
            if ef[i - 1] >= es[i - 1] && ef[i] < es[i] { x_s = 1.0; }
        }
        long_out.push(l_s);
        exit_out.push(x_s);
    }
}

// 2D Parameter Sensitivity Grid for EMA Cross (`fast_vals x slow_vals`) with plateau robustness score.
fn run_ema_param_grid_2d(
    bars: const kt_model::OHLCV[:],
    fast_vals: const i64[:],
    slow_vals: const i64[:],
    cfg: const BacktestConfig&,
    out: ParamGrid2D&,
) {
    out.p1_vals.clear();
    out.p2_vals.clear();
    out.sharpe_grid.clear();
    out.pnl_grid.clear();
    out.dd_grid.clear();
    out.rows = fast_vals.len;
    out.cols = slow_vals.len;
    out.best_r = 0;
    out.best_c = 0;
    out.best_sharpe = -1e9;
    out.plateau_score = 0.0;
    if fast_vals.len == 0 || slow_vals.len == 0 || bars.len < 10 { return; }

    for f in fast_vals { out.p1_vals.push(f); }
    for s in slow_vals { out.p2_vals.push(s); }

    var long_s: f64[>..] = [];
    var short_s: f64[>..] = [];
    var exit_s: f64[>..] = [];
    var an = BacktestAnalytics { .. };

    for r in 0..fast_vals.len {
        for c in 0..slow_vals.len {
            let fv = fast_vals[r];
            let sv = slow_vals[c];
            if fv >= sv {
                out.sharpe_grid.push(-99.0);
                out.pnl_grid.push(0.0);
                out.dd_grid.push(0.0);
                continue;
            }
            eval_ema_cross_signals(bars, fv, sv, long_s, exit_s);
            run_institutional_backtest(bars, long_s[..], short_s[..], exit_s[..], cfg, an);
            out.sharpe_grid.push(an.sharpe_ratio);
            out.pnl_grid.push(an.net_pnl_pct);
            out.dd_grid.push(an.max_drawdown_pct);
            if an.sharpe_ratio > out.best_sharpe {
                out.best_sharpe = an.sharpe_ratio;
                out.best_r = r;
                out.best_c = c;
            }
        }
    }

    // Compute 3x3 neighborhood plateau score around best cell
    if out.best_sharpe > 1e-6 {
        var n_sum: f64 = 0.0;
        var n_cnt: i64 = 0;
        for dr in -1..2 {
            for dc in -1..2 {
                let rr = out.best_r + dr;
                let cc = out.best_c + dc;
                if rr >= 0 && rr < out.rows && cc >= 0 && cc < out.cols {
                    let v = out.sharpe_grid[rr * out.cols + cc];
                    if v > -50.0 {
                        n_sum += max(0.0, v);
                        n_cnt += 1;
                    }
                }
            }
        }
        if n_cnt > 0 {
            out.plateau_score = clamp((n_sum / n_cnt) / out.best_sharpe, 0.0, 1.0);
        }
    }
}

// Rolling Walk-Forward Out-of-Sample Optimization (IS train -> freeze -> OOS validate).
fn run_ema_walk_forward(
    bars: const kt_model::OHLCV[:],
    fold_count_in: i64,
    is_pct_in: i64,
    fast_vals: const i64[:],
    slow_vals: const i64[:],
    cfg: const BacktestConfig&,
    out: WalkForwardReport&,
) {
    out.folds.clear();
    out.oos_net_pnl_pct = 0.0;
    out.oos_max_dd_pct = 0.0;
    out.oos_trades = 0;
    out.wfe_ratio = 0.0;

    let fc = clamp(fold_count_in, 2, 12);
    let is_pct = clamp(is_pct_in, 50, 85);
    let win_len = bars.len / fc;
    if win_len < 20 || fast_vals.len == 0 || slow_vals.len == 0 { return; }

    var grid = ParamGrid2D { .. };
    var long_s: f64[>..] = [];
    var short_s: f64[>..] = [];
    var exit_s: f64[>..] = [];
    var an_is = BacktestAnalytics { .. };
    var an_oos = BacktestAnalytics { .. };

    var comp_oos_eq: f64 = 1.0;
    var comp_is_eq: f64 = 1.0;
    var peak_oos: f64 = 1.0;
    var max_dd: f64 = 0.0;

    for f in 0..fc {
        let w_start = f * win_len;
        let w_end = if f + 1 == fc { bars.len } else { w_start + win_len };
        let w_sz = w_end - w_start;
        if w_sz < 8 { continue; }
        let sp = wfo_split_point(min(w_sz, 100000), is_pct);
        let is_bars = bars[w_start..(w_start + sp)];
        let oos_bars = bars[(w_start + sp)..w_end];

        run_ema_param_grid_2d(is_bars, fast_vals, slow_vals, cfg, grid);
        let bf = fast_vals[grid.best_r];
        let bs = slow_vals[grid.best_c];
        if bf >= bs { continue; }

        eval_ema_cross_signals(is_bars, bf, bs, long_s, exit_s);
        run_institutional_backtest(is_bars, long_s[..], short_s[..], exit_s[..], cfg, an_is);
        eval_ema_cross_signals(oos_bars, bf, bs, long_s, exit_s);
        run_institutional_backtest(oos_bars, long_s[..], short_s[..], exit_s[..], cfg, an_oos);

        comp_is_eq *= max(0.01, 1.0 + an_is.net_pnl_pct / 100.0);
        comp_oos_eq *= max(0.01, 1.0 + an_oos.net_pnl_pct / 100.0);
        if comp_oos_eq > peak_oos { peak_oos = comp_oos_eq; }
        let fold_dd = ((peak_oos - comp_oos_eq) / peak_oos) * 100.0;
        if fold_dd > max_dd { max_dd = fold_dd; }
        if an_oos.max_drawdown_pct > max_dd { max_dd = an_oos.max_drawdown_pct; }
        out.oos_trades += an_oos.total_trades;

        out.folds.push(WalkForwardFold {
            fold_idx:        f,
            is_start:        w_start,
            is_end:          w_start + sp,
            oos_start:       w_start + sp,
            oos_end:         w_end,
            chosen_fast:     bf,
            chosen_slow:     bs,
            is_net_pnl_pct:  an_is.net_pnl_pct,
            oos_net_pnl_pct: an_oos.net_pnl_pct,
            oos_max_dd_pct:  an_oos.max_drawdown_pct,
            oos_trades:      an_oos.total_trades,
        });
    }

    out.oos_net_pnl_pct = (comp_oos_eq - 1.0) * 100.0;
    out.oos_max_dd_pct = max_dd;
    let is_tot = (comp_is_eq - 1.0) * 100.0;
    if abs(is_tot) > 1e-6 {
        out.wfe_ratio = out.oos_net_pnl_pct / is_tot;
    }
}

// Deterministic Monte Carlo trade-sequence bootstrap resampling.
fn run_monte_carlo_trades(
    trades: const TradeRecord[:],
    initial_capital: f64,
    runs_in: i64,
    ruin_dd_pct: f64,
    seed: u64,
) -> MonteCarloReport {
    var rep = MonteCarloReport { trade_count: trades.len, .. };
    let n = trades.len;
    let cap = max(100.0, initial_capital);
    let runs = clamp(runs_in, 50, 2000);
    if n < 2 { return rep; }

    var dds: f64[>..] = [];
    var pnls: f64[>..] = [];
    var ruin_hits: i64 = 0;
    var rng: u64 = if seed == 0 { 0x9E3779B97F4A7C15 } else { seed };
    let ruin_thr = clamp(ruin_dd_pct, 5.0, 95.0);

    for _ in 0..runs {
        var eq = cap;
        var pk = cap;
        var mdd: f64 = 0.0;
        for _ in 0..n {
            let pick = (mc_next_u64(rng) % (n as! u64)) as! i64;
            eq = max(1.0, eq + trades[pick].net_pnl);
            if eq > pk { pk = eq; }
            let dd = ((pk - eq) / pk) * 100.0;
            if dd > mdd { mdd = dd; }
        }
        dds.push(mdd);
        pnls.push(((eq - cap) / cap) * 100.0);
        if mdd >= ruin_thr { ruin_hits += 1; }
    }

    kt_risk::sort_f64_asc(dds);
    kt_risk::sort_f64_asc(pnls);
    rep.runs = runs;
    rep.dd_p50_pct = dds[clamp((runs * 50) / 100, 0, runs - 1)];
    rep.dd_p95_pct = dds[clamp((runs * 95) / 100, 0, runs - 1)];
    rep.dd_p99_pct = dds[clamp((runs * 99) / 100, 0, runs - 1)];
    rep.pnl_p05_pct = pnls[clamp((runs * 5) / 100, 0, runs - 1)];
    rep.pnl_p50_pct = pnls[clamp((runs * 50) / 100, 0, runs - 1)];
    rep.pnl_p95_pct = pnls[clamp((runs * 95) / 100, 0, runs - 1)];
    rep.ruin_prob_pct = (ruin_hits / runs) * 100.0;
    rep
}
