// KTrade Core — Non-Stationary Market Regime Classifier & Strategy Regime Attribution (P5)
// Computes Rescaled-Range Hurst Exponent (H), Realized Volatility Percentile, Efficiency Ratio,
// classifies bars into 4 formally verified regimes, and breaks down backtest trades by regime.

namespace kt_analytics;

import std;
import math;
import kt_core.model.ohlcv;
import kt_core.backtest.simulator;

const REGIME_TREND_BULL:      i32 = 0;
const REGIME_TREND_BEAR:      i32 = 1;
const REGIME_MEAN_REVERT:     i32 = 2;
const REGIME_HIGH_VOL_CRISIS: i32 = 3;

struct RegimeSnapshot {
    current_regime:   i32 = REGIME_MEAN_REVERT,
    current_label:    u8[..24] = "MEAN_REVERT",
    hurst:            f64 = 0.50,
    ann_vol_pct:      f64 = 0.0,
    vol_percentile:   f64 = 50.0,
    efficiency_ratio: f64 = 0.0,
    pct_time:         f64[4] = [0.0; 4],
}

struct RegimeAttributionRow {
    regime_code:  i32 = 0,
    label:        u8[..24] = "",
    trades:       i64 = 0,
    wins:         i64 = 0,
    win_rate_pct: f64 = 0.0,
    net_pnl:      f64 = 0.0,
    avg_pnl:      f64 = 0.0,
}

// Formally verified 4-state regime classifier (`k verify --solver builtin`).
fn classify_regime_code(hurst_bp: i64, vol_pct_rank: i64, trend_sign: i64) -> i32
    ensures valid_regime: result >= 0 && result <= 3
{
    if vol_pct_rank >= 85 { return REGIME_HIGH_VOL_CRISIS; }
    if hurst_bp >= 5400 {
        if trend_sign >= 0 { return REGIME_TREND_BULL; }
        return REGIME_TREND_BEAR;
    }
    REGIME_MEAN_REVERT
}

fn regime_label(code: i32) -> const u8[:] {
    if code == REGIME_TREND_BULL { return "TREND_BULL"; }
    if code == REGIME_TREND_BEAR { return "TREND_BEAR"; }
    if code == REGIME_HIGH_VOL_CRISIS { return "CRISIS_HIGH_VOL"; }
    "MEAN_REVERT"
}

// Rescaled-Range (R/S) Hurst Exponent across multi-scale lags [8, 16, 32, 64].
// H > 0.55 = persistent trend, H < 0.45 = mean-reverting chop, H ~ 0.50 = random walk.
fn compute_hurst_rs(bars: const kt_model::OHLCV[:]) -> f64 {
    if bars.len < 20 { return 0.50; }
    var rets: f64[>..] = [];
    for i in 1..bars.len {
        let p0 = bars[i - 1].close;
        let p1 = bars[i].close;
        if p0 > 1e-12 && p1 > 1e-12 && is_finite(p0) && is_finite(p1) {
            rets.push(log(p1 / p0));
        }
    }
    let n = rets.len;
    if n < 16 { return 0.50; }

    let lags: i64[4] = [8, 16, 32, 64];
    var lx: f64[4] = [0.0; 4];
    var ly: f64[4] = [0.0; 4];
    var pts: i64 = 0;

    for li in 0..4 {
        let lag = lags[li];
        if lag > n { continue; }
        let chunks = n / lag;
        if chunks <= 0 { continue; }
        var rs_sum: f64 = 0.0;
        var rs_cnt: i64 = 0;
        for c in 0..chunks {
            let off = c * lag;
            var mu: f64 = 0.0;
            for k in 0..lag { mu += rets[off + k]; }
            mu /= lag;
            var cum: f64 = 0.0;
            var cmin: f64 = 0.0;
            var cmax: f64 = 0.0;
            var vs: f64 = 0.0;
            for k in 0..lag {
                let d = rets[off + k] - mu;
                cum += d;
                if cum < cmin { cmin = cum; }
                if cum > cmax { cmax = cum; }
                vs += d * d;
            }
            let sd = sqrt(vs / lag);
            if sd > 1e-12 && (cmax - cmin) > 1e-12 {
                rs_sum += (cmax - cmin) / sd;
                rs_cnt += 1;
            }
        }
        if rs_cnt > 0 {
            lx[pts] = log(lag as f64);
            ly[pts] = log(rs_sum / rs_cnt);
            pts += 1;
        }
    }
    if pts < 2 { return 0.50; }

    var mx: f64 = 0.0; var my: f64 = 0.0;
    for i in 0..pts { mx += lx[i]; my += ly[i]; }
    mx /= pts; my /= pts;
    var num: f64 = 0.0; var den: f64 = 0.0;
    for i in 0..pts {
        let dx = lx[i] - mx;
        num += dx * (ly[i] - my);
        den += dx * dx;
    }
    if den <= 1e-12 { return 0.50; }
    clamp(num / den, 0.05, 0.95)
}

fn compute_efficiency_ratio(bars: const kt_model::OHLCV[:], period_in: i64 = 20) -> f64 {
    let n = bars.len;
    let p = clamp(period_in, 2, max(2, n - 1));
    if n <= p { return 0.0; }
    let net_mv = abs(bars[n - 1].close - bars[n - 1 - p].close);
    var path: f64 = 0.0;
    for i in (n - p)..n {
        path += abs(bars[i].close - bars[i - 1].close);
    }
    if path <= 1e-12 { return 0.0; }
    clamp(net_mv / path, 0.0, 1.0)
}

fn rolling_vol_at(bars: const kt_model::OHLCV[:], idx: i64, win: i64) -> f64 {
    if idx < 2 || win < 2 { return 0.0; }
    let start = max(1, idx - win + 1);
    let cnt = idx - start + 1;
    if cnt < 2 { return 0.0; }
    var mu: f64 = 0.0;
    var rs: f64[32] = [0.0; 32];
    let cap = min(cnt, 32);
    for k in 0..cap {
        let bi = idx - cap + 1 + k;
        let p0 = bars[bi - 1].close;
        let r = if p0 > 1e-12 { (bars[bi].close - p0) / p0 } else { 0.0 };
        rs[k] = r;
        mu += r;
    }
    mu /= cap;
    var vs: f64 = 0.0;
    for k in 0..cap { let d = rs[k] - mu; vs += d * d; }
    sqrt(vs / max(1, cap - 1))
}

fn analyze_market_regime(bars: const kt_model::OHLCV[:], ann_periods: f64 = 365.0) -> RegimeSnapshot {
    var snap = RegimeSnapshot { .. };
    let n = bars.len;
    if n < 24 { return snap; }

    let h = compute_hurst_rs(bars);
    let er = compute_efficiency_ratio(bars, 20);
    snap.hurst = h;
    snap.efficiency_ratio = er;

    var vols: f64[>..] = [];
    for i in 20..n { vols.push(rolling_vol_at(bars, i, 20)); }
    if vols.len == 0 { return snap; }
    let cur_v = vols[vols.len - 1];
    snap.ann_vol_pct = cur_v * sqrt(max(1.0, ann_periods)) * 100.0;

    var below: i64 = 0;
    for v in vols { if v <= cur_v { below += 1; } }
    snap.vol_percentile = ((below as f64) / vols.len) * 100.0;

    // Historical time share across the 4 regimes
    var r_cnts: i64[4] = [0; 4];
    var last_code: i32 = REGIME_MEAN_REVERT;
    for i in 20..n {
        let vi = vols[i - 20];
        var bl: i64 = 0;
        for v in vols { if v <= vi { bl += 1; } }
        let vrank = (bl * 100) / vols.len;
        let er_i = compute_efficiency_ratio(bars[0..(i + 1)], 20);
        // Blend global Hurst with local efficiency ratio for per-bar trend/chop classification
        let h_eff_bp = floor((h * 0.65 + (0.35 + er_i * 0.45) * 0.35) * 10000.0) as i64;
        let t_sign: i64 = if bars[i].close >= bars[i - 20].close { 1 } else { -1 };
        let rc = classify_regime_code(h_eff_bp, vrank, t_sign);
        r_cnts[rc] += 1;
        last_code = rc;
    }

    let tot = max(1, n - 20);
    for k in 0..4 { snap.pct_time[k] = ((r_cnts[k] as f64) / tot) * 100.0; }
    snap.current_regime = last_code;
    snap.current_label.clear();
    snap.current_label.append(regime_label(last_code));
    snap
}

fn compute_regime_attribution(
    bars: const kt_model::OHLCV[:],
    trades: const kt_backtest::TradeRecord[:],
    out: RegimeAttributionRow[4]&,
) {
    for k in 0..4 {
        var row = RegimeAttributionRow { regime_code: k as i32, .. };
        row.label.append(regime_label(k as i32));
        out[k] = row;
    }
    let n = bars.len;
    if n < 24 || trades.len == 0 { return; }

    let h = compute_hurst_rs(bars);
    var vols: f64[>..] = [];
    for i in 20..n { vols.push(rolling_vol_at(bars, i, 20)); }
    if vols.len == 0 { return; }

    for tr in trades {
        let bi = clamp(tr.entry_bar, 20, n - 1);
        let vi = vols[bi - 20];
        var bl: i64 = 0;
        for v in vols { if v <= vi { bl += 1; } }
        let vrank = (bl * 100) / vols.len;
        let er_i = compute_efficiency_ratio(bars[0..(bi + 1)], 20);
        let h_eff_bp = floor((h * 0.65 + (0.35 + er_i * 0.45) * 0.35) * 10000.0) as i64;
        let t_sign: i64 = if bars[bi].close >= bars[bi - 20].close { 1 } else { -1 };
        let rc = classify_regime_code(h_eff_bp, vrank, t_sign);
        out[rc].trades += 1;
        if tr.net_pnl >= 0.0 { out[rc].wins += 1; }
        out[rc].net_pnl += tr.net_pnl;
    }
    for k in 0..4 {
        if out[k].trades > 0 {
            out[k].win_rate_pct = ((out[k].wins as f64) / out[k].trades) * 100.0;
            out[k].avg_pnl = out[k].net_pnl / out[k].trades;
        }
    }
}
