// KTrade Core — Cross-Market Multi-Factor Screener & MTF Confluence Matrix (P3)
// Evaluates RSI, EMA trend, Relative Volume (RVOL), VPVR POC deviation, BB squeeze,
// Funding Rate anomaly, and 5-timeframe MTF confluence from a single OHLCV slice.

namespace kt_screen;

import std;
import math;
import kt_core.model.ohlcv;
import kt_core.indicators.math_ops;
import kt_core.indicators.vpvr;
import kt_core.data.bar_store;

struct ScanFilter {
    min_rsi:          f64 = 0.0,
    max_rsi:          f64 = 100.0,
    min_rvol:         f64 = 0.0,
    min_mtf_score:    i64 = -5,
    max_mtf_score:    i64 = 5,
    only_squeeze:     bool = false,
}

struct ScanResultRow {
    symbol:           u8[..32] = "",
    timeframe:        u8[..16] = "",
    last_close:       f64 = 0.0,
    change_24_pct:    f64 = 0.0,
    rsi_14:           f64 = 50.0,
    ema_trend:        i32 = 0,       // +1 bull, -1 bear, 0 flat
    rvol:             f64 = 1.0,
    poc_dist_pct:     f64 = 0.0,
    bb_width_pct:     f64 = 0.0,
    is_squeeze:       bool = false,
    funding_bps:      f64 = 0.0,
    mtf_score:        i64 = 0,       // sum of 5-scale trends in [-5, +5]
    mtf_dirs:         i32[5] = [0; 5],
    composite_score:  f64 = 0.0,
    signal_label:     u8[..24] = "",
}

// Formally verified MTF confluence bound (`k verify --solver builtin`).
fn mtf_confluence_clamp(score: i64) -> i64
    ensures bounded: result >= -5 && result <= 5
{
    if score < -5 { return -5; }
    if score > 5 { return 5; }
    score
}

fn trend_dir_from_bars(bars: const kt_model::OHLCV[:]) -> i32 {
    if bars.len < 6 { return 0; }
    var cl: f64[>..] = [];
    kt_ind::extract_close(bars, cl);
    var ef: f64[>..] = [];
    var es: f64[>..] = [];
    let p_fast = min(9, max(2, bars.len / 4));
    let p_slow = min(21, max(p_fast + 1, bars.len / 2));
    kt_ind::ta_ema(cl[..], p_fast, ef);
    kt_ind::ta_ema(cl[..], p_slow, es);
    let last = bars.len - 1;
    if !kt_ind::is_valid_val(ef[last]) || !kt_ind::is_valid_val(es[last]) { return 0; }
    if ef[last] > es[last] && cl[last] >= ef[last] { return 1; }
    if ef[last] < es[last] && cl[last] <= ef[last] { return -1; }
    if ef[last] > es[last] { 1 } else if ef[last] < es[last] { -1 } else { 0 }
}

// Compute 5-scale Multi-Timeframe trend confluence using deterministic bar aggregation.
fn compute_mtf_confluence(bars: const kt_model::OHLCV[:], base_interval_ms: i64, dirs_out: i32[5]&) -> i64 {
    let mults: i64[5] = [1, 2, 4, 8, 16];
    var total: i64 = 0;
    for k in 0..5 {
        var dir: i32 = 0;
        if k == 0 {
            dir = trend_dir_from_bars(bars);
        } else if base_interval_ms > 0 {
            var agg: kt_model::OHLCV[>..] = [];
            kt_data::aggregate_bars(bars, base_interval_ms * mults[k], agg);
            dir = trend_dir_from_bars(agg[..]);
        }
        dirs_out[k] = dir;
        total += dir;
    }
    mtf_confluence_clamp(total)
}

// Scan one instrument's OHLCV slice into a ranked multi-factor ScanResultRow.
fn scan_symbol_bars(
    symbol: const u8[:],
    timeframe: const u8[:],
    bars: const kt_model::OHLCV[:],
    funding_rate: f64,
    flt: const ScanFilter&,
) -> ScanResultRow, bool {
    var row = ScanResultRow { .. };
    kt_model::copy_str32(row.symbol, symbol);
    row.timeframe.append(timeframe[0..min(timeframe.len, 16)]);
    if bars.len < 24 { return row, false; }

    let n = bars.len;
    let last_c = bars[n - 1].close;
    let ref_idx = max(0, n - 25);
    let ref_c = bars[ref_idx].close;
    row.last_close = last_c;
    row.change_24_pct = if ref_c > 1e-12 { ((last_c - ref_c) / ref_c) * 100.0 } else { 0.0 };

    var cl: f64[>..] = [];
    var vol: f64[>..] = [];
    kt_ind::extract_close(bars, cl);
    kt_ind::extract_volume(bars, vol);

    var rsi_s: f64[>..] = [];
    kt_ind::ta_rsi(cl[..], 14, rsi_s);
    if kt_ind::is_valid_val(rsi_s[n - 1]) { row.rsi_14 = rsi_s[n - 1]; }

    row.ema_trend = trend_dir_from_bars(bars);

    var vsma: f64[>..] = [];
    kt_ind::ta_sma(vol[..], 20, vsma);
    if kt_ind::is_valid_val(vsma[n - 1]) && vsma[n - 1] > 1e-12 {
        row.rvol = vol[n - 1] / vsma[n - 1];
    }

    var sma20: f64[>..] = [];
    var sd20: f64[>..] = [];
    kt_ind::ta_sma(cl[..], 20, sma20);
    kt_ind::ta_stdev(cl[..], 20, sd20);
    if kt_ind::is_valid_val(sma20[n - 1]) && kt_ind::is_valid_val(sd20[n - 1]) && sma20[n - 1] > 1e-12 {
        row.bb_width_pct = ((4.0 * sd20[n - 1]) / sma20[n - 1]) * 100.0;
        row.is_squeeze = row.bb_width_pct < 3.5;
    }

    var vpvr = kt_ind::VpvrProfile { .. };
    kt_ind::build_vpvr_profile(bars, max(0, n - 120), n - 1, 24, 0.70, vpvr);
    if vpvr.valid && vpvr.poc >= 0 && vpvr.poc < vpvr.rows.len {
        let poc_p = vpvr.rows[vpvr.poc].price;
        if poc_p > 1e-12 {
            row.poc_dist_pct = ((last_c - poc_p) / poc_p) * 100.0;
        }
    }

    row.funding_bps = funding_rate * 10000.0;
    let iv_ms = max(60000, kt_model::timeframe_ms(timeframe));
    row.mtf_score = compute_mtf_confluence(bars, iv_ms, row.mtf_dirs);

    // Composite signal score combining MTF trend, RSI momentum, RVOL burst & squeeze
    let rsi_bias = (row.rsi_14 - 50.0) / 25.0;
    let vol_boost = min(2.0, max(0.5, row.rvol));
    row.composite_score = (row.mtf_score * 12.0 + rsi_bias * 15.0) * (0.75 + 0.25 * vol_boost);

    if row.mtf_score >= 4 && row.rsi_14 < 72.0 { row.signal_label.append("STRONG_BULL"); }
    else if row.mtf_score <= -4 && row.rsi_14 > 28.0 { row.signal_label.append("STRONG_BEAR"); }
    else if row.rsi_14 >= 72.0 { row.signal_label.append("OVERBOUGHT"); }
    else if row.rsi_14 <= 28.0 { row.signal_label.append("OVERSOLD"); }
    else if row.is_squeeze { row.signal_label.append("VOL_SQUEEZE"); }
    else { row.signal_label.append("NEUTRAL"); }

    let passes = (row.rsi_14 >= flt.min_rsi && row.rsi_14 <= flt.max_rsi)
              && (row.rvol >= flt.min_rvol)
              && (row.mtf_score >= flt.min_mtf_score && row.mtf_score <= flt.max_mtf_score)
              && (!flt.only_squeeze || row.is_squeeze);
    return row, passes;
}

// Sort rows descending by absolute composite signal strength.
fn sort_scan_rows(rows: ScanResultRow[>..]&) {
    for i in 1..rows.len {
        let key = rows[i];
        let key_s = abs(key.composite_score);
        var j = i - 1;
        while j >= 0 && abs(rows[j].composite_score) < key_s {
            rows[j + 1] = rows[j];
            j -= 1;
        }
        rows[j + 1] = key;
    }
}
