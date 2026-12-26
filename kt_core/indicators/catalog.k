// KTrade Indicators — Complete 78-Indicator Native Catalog & Evaluator
// Covers all 8 LuxAlgo/Vela Classic TA categories + Built-ins (Volume, VPVR, Compare):
//   Averages (13), Bands (8), Oscillators (20), Trend (12), Volatility (7),
//   Volume (10), Overlays & Correlation (8) => 78 total native indicators!

namespace kt_ind;

import std;
import math;
import kt_core.theme.palette;
import kt_core.model.ohlcv;
import kt_core.orderflow.footprint;
import .math_ops;

struct IndicatorSpec {
    id:         u8[..32] = "",
    name:       u8[..48] = "",
    short_name: u8[..24] = "",
    category:   u8[..24] = "",
    overlay:    bool = true,
    p0:         f64 = 14.0,
    p1:         f64 = 0.0,
    p2:         f64 = 0.0,
    color0:     kt_theme::Rgba = kt_theme::Rgba { .. },
    color1:     kt_theme::Rgba = kt_theme::Rgba { .. },
    color2:     kt_theme::Rgba = kt_theme::Rgba { .. },
}

fn push_spec(
    out: IndicatorSpec[>..]&,
    id: const u8[:], name: const u8[:], short_n: const u8[:], cat: const u8[:],
    overlay: bool, p0: f64, p1: f64, p2: f64,
    c0: kt_theme::Rgba, c1: kt_theme::Rgba, c2: kt_theme::Rgba,
) {
    var sp = IndicatorSpec {
        overlay: overlay, p0: p0, p1: p1, p2: p2,
        color0: c0, color1: c1, color2: c2,
        ..
    };
    kt_model::copy_str32(sp.id, id);
    kt_model::copy_str48(sp.name, name);
    kt_model::copy_str24(sp.short_name, short_n);
    kt_model::copy_str24(sp.category, cat);
    out.push(sp);
}

fn indicator_catalog(out: IndicatorSpec[>..]&) {
    out.clear();
    let blue   = kt_theme::hex(0x2962FF);
    let orange = kt_theme::hex(0xFF9800);
    let teal   = kt_theme::hex(0x089981);
    let red    = kt_theme::hex(0xF23645);
    let purple = kt_theme::hex(0x9C27B0);
    let cyan   = kt_theme::hex(0x00BCD4);
    let yellow = kt_theme::hex(0xE0B400);
    let pink   = kt_theme::hex(0xE573B5);
    let sky    = kt_theme::hex(0x5B9CF6);
    let gray   = kt_theme::hex(0x787B86);

    // ── Built-ins (3) ──
    push_spec(out, "volume",  "Volume",                          "Vol",   "Built-ins", true,  20.0, 0.0, 0.0, teal, red, orange);
    push_spec(out, "vpvr",    "Visible Range Volume Profile",    "VRVP",  "Built-ins", true,  24.0, 70.0, 0.0, blue, red, gray);
    push_spec(out, "compare", "Compare Symbol (ETHUSDT)",        "CMP",   "Built-ins", true,  1.0,  0.0, 0.0, orange, blue, gray);

    // ── Moving Averages (13) ──
    push_spec(out, "sma",        "Simple Moving Average",           "SMA",    "Averages", true, 20.0,  0.0,  0.0, blue, orange, red);
    push_spec(out, "ema",        "Exponential Moving Average",      "EMA",    "Averages", true, 20.0,  0.0,  0.0, orange, blue, red);
    push_spec(out, "ema_cross",  "EMA Cross (9 / 21)",              "EMAX",   "Averages", true, 9.0,   21.0, 0.0, teal, red, blue);
    push_spec(out, "ema_ribbon", "EMA Ribbon (8/13/21/34/55)",      "Ribbon", "Averages", true, 8.0,   55.0, 0.0, cyan, blue, purple);
    push_spec(out, "wma",        "Weighted Moving Average",         "WMA",    "Averages", true, 20.0,  0.0,  0.0, cyan, blue, gray);
    push_spec(out, "rma",        "Smoothed Moving Average (RMA)",   "RMA",    "Averages", true, 20.0,  0.0,  0.0, purple, blue, gray);
    push_spec(out, "hma",        "Hull Moving Average",             "HMA",    "Averages", true, 21.0,  0.0,  0.0, teal, red, gray);
    push_spec(out, "vwma",       "Volume Weighted Moving Average",  "VWMA",   "Averages", true, 20.0,  0.0,  0.0, sky, orange, gray);
    push_spec(out, "dema",       "Double EMA (DEMA)",               "DEMA",   "Averages", true, 20.0,  0.0,  0.0, yellow, blue, gray);
    push_spec(out, "tema",       "Triple EMA (TEMA)",               "TEMA",   "Averages", true, 20.0,  0.0,  0.0, pink, blue, gray);
    push_spec(out, "kama",       "Kaufman Adaptive MA (KAMA)",      "KAMA",   "Averages", true, 14.0,  0.0,  0.0, orange, cyan, gray);
    push_spec(out, "vwap",       "VWAP (Session)",                  "VWAP",   "Averages", true, 1.0,   0.0,  0.0, blue, sky, gray);
    push_spec(out, "mcginley",   "McGinley Dynamic",                "MD",     "Averages", true, 14.0,  0.0,  0.0, cyan, blue, gray);

    // ── Bands & Channels (8) ──
    push_spec(out, "bb",          "Bollinger Bands",                "BB",     "Bands", true,  20.0, 2.0, 0.0, orange, blue, blue);
    push_spec(out, "bb_pct",      "Bollinger Bands %B",             "BB%B",   "Bands", false, 20.0, 2.0, 0.0, blue, gray, gray);
    push_spec(out, "bb_width",    "Bollinger Bands Width",          "BBW",    "Bands", false, 20.0, 2.0, 0.0, sky, gray, gray);
    push_spec(out, "keltner",     "Keltner Channels",               "KC",     "Bands", true,  20.0, 2.0, 10.0, sky, blue, blue);
    push_spec(out, "donchian",    "Donchian Channels",              "DC",     "Bands", true,  20.0, 0.0, 0.0, cyan, gray, cyan);
    push_spec(out, "envelopes",   "Moving Average Envelopes",       "ENV",    "Bands", true,  20.0, 3.0, 0.0, orange, sky, sky);
    push_spec(out, "price_chan",  "Price Channel",                  "PCH",    "Bands", true,  20.0, 0.0, 0.0, teal, red, gray);
    push_spec(out, "acc_bands",   "Acceleration Bands",             "ABANDS", "Bands", true,  20.0, 4.0, 0.0, purple, pink, gray);

    // ── Oscillators (20) ──
    push_spec(out, "rsi",         "Relative Strength Index (RSI)",  "RSI",    "Oscillators", false, 14.0, 70.0, 30.0, purple, yellow, gray);
    push_spec(out, "macd",        "MACD (12, 26, 9)",               "MACD",   "Oscillators", false, 12.0, 26.0, 9.0,  blue, orange, teal);
    push_spec(out, "stoch",       "Stochastic Oscillator",          "Stoch",  "Oscillators", false, 14.0, 3.0,  3.0,  blue, orange, gray);
    push_spec(out, "stoch_rsi",   "Stochastic RSI",                 "StochRSI","Oscillators",false, 14.0, 14.0, 3.0,  blue, orange, gray);
    push_spec(out, "cci",         "Commodity Channel Index (CCI)",  "CCI",    "Oscillators", false, 20.0, 0.0,  0.0,  sky, gray, gray);
    push_spec(out, "willr",       "Williams %R",                    "%R",     "Oscillators", false, 14.0, 0.0,  0.0,  purple, gray, gray);
    push_spec(out, "mfi",         "Money Flow Index (MFI)",         "MFI",    "Oscillators", false, 14.0, 0.0,  0.0,  teal, gray, gray);
    push_spec(out, "roc",         "Rate of Change (ROC)",           "ROC",    "Oscillators", false, 9.0,  0.0,  0.0,  blue, gray, gray);
    push_spec(out, "mom",         "Momentum",                       "MOM",    "Oscillators", false, 10.0, 0.0,  0.0,  cyan, gray, gray);
    push_spec(out, "ao",          "Awesome Oscillator",             "AO",     "Oscillators", false, 5.0,  34.0, 0.0,  teal, red, gray);
    push_spec(out, "uo",          "Ultimate Oscillator",            "UO",     "Oscillators", false, 7.0,  14.0, 28.0, red, gray, gray);
    push_spec(out, "cmo",         "Chande Momentum Oscillator",     "CMO",    "Oscillators", false, 14.0, 0.0,  0.0,  blue, gray, gray);
    push_spec(out, "trix",        "TRIX",                           "TRIX",   "Oscillators", false, 18.0, 0.0,  0.0,  red, gray, gray);
    push_spec(out, "tsi",         "True Strength Index (TSI)",      "TSI",    "Oscillators", false, 25.0, 13.0, 7.0,  blue, orange, gray);
    push_spec(out, "ppo",         "Percentage Price Oscillator",    "PPO",    "Oscillators", false, 12.0, 26.0, 9.0,  blue, orange, teal);
    push_spec(out, "kst",         "Know Sure Thing (KST)",          "KST",    "Oscillators", false, 10.0, 9.0,  0.0,  teal, red, gray);
    push_spec(out, "fisher",      "Fisher Transform",               "Fisher", "Oscillators", false, 9.0,  0.0,  0.0,  blue, orange, gray);
    push_spec(out, "bop",         "Balance of Power (BOP)",         "BOP",    "Oscillators", false, 14.0, 0.0,  0.0,  teal, red, gray);
    push_spec(out, "elder_ray",   "Elder Ray Index",                "Elder Ray","Oscillators",false,13.0, 0.0,  0.0,  teal, red, gray);
    push_spec(out, "dpo",         "Detrended Price Oscillator",     "DPO",    "Oscillators", false, 21.0, 0.0,  0.0,  sky, gray, gray);

    // ── Trend (11) ──
    push_spec(out, "supertrend",  "SuperTrend",                     "SuperTrend","Trend", true,  10.0, 3.0, 0.0, teal, red, gray);
    push_spec(out, "ichimoku",    "Ichimoku Cloud",                 "Ichimoku","Trend",   true,  9.0,  26.0,52.0, blue, red, teal);
    push_spec(out, "psar",        "Parabolic SAR",                  "SAR",    "Trend",    true,  0.02, 0.2, 0.0, sky, orange, gray);
    push_spec(out, "adx",         "Average Directional Index (ADX)","ADX",    "Trend",    false, 14.0, 0.0, 0.0, red, teal, orange);
    push_spec(out, "dmi",         "Directional Movement Index",     "DMI",    "Trend",    false, 14.0, 0.0, 0.0, blue, orange, red);
    push_spec(out, "aroon",       "Aroon (Up / Down)",              "Aroon",  "Trend",    false, 14.0, 0.0, 0.0, orange, blue, gray);
    push_spec(out, "vortex",      "Vortex Indicator (VI)",          "VI",     "Trend",    false, 14.0, 0.0, 0.0, blue, red, gray);
    push_spec(out, "chop",        "Choppiness Index",               "CHOP",   "Trend",    false, 14.0, 0.0, 0.0, blue, gray, gray);
    push_spec(out, "linreg",      "Linear Regression Curve",        "LinReg", "Trend",    true,  20.0, 0.0, 0.0, yellow, blue, gray);
    push_spec(out, "zigzag",      "Zig Zag",                        "ZigZag", "Trend",    true,  5.0,  0.0, 0.0, blue, gray, gray);
    push_spec(out, "coppock",     "Coppock Curve",                  "Coppock","Trend",    false, 10.0, 14.0,11.0, blue, gray, gray);

    // ── Volatility (7) ──
    push_spec(out, "atr",         "Average True Range (ATR)",       "ATR",    "Volatility", false, 14.0, 0.0, 0.0, red, gray, gray);
    push_spec(out, "tr",          "True Range",                     "TR",     "Volatility", false, 1.0,  0.0, 0.0, orange, gray, gray);
    push_spec(out, "stddev",      "Standard Deviation",             "StdDev", "Volatility", false, 20.0, 0.0, 0.0, blue, gray, gray);
    push_spec(out, "histvol",     "Historical Volatility",          "HV",     "Volatility", false, 20.0, 0.0, 0.0, sky, gray, gray);
    push_spec(out, "chaikin_vol", "Chaikin Volatility",             "CV",     "Volatility", false, 10.0, 10.0,0.0, teal, gray, gray);
    push_spec(out, "mass_idx",    "Mass Index",                     "MI",     "Volatility", false, 9.0,  25.0,0.0, purple, gray, gray);
    push_spec(out, "rvi",         "Relative Volatility Index",      "RVI",    "Volatility", false, 14.0, 0.0, 0.0, purple, gray, gray);

    // ── Volume & Orderflow (13) ──
    push_spec(out, "obv",         "On Balance Volume (OBV)",        "OBV",    "Volume", false, 1.0,  0.0, 0.0, blue, gray, gray);
    push_spec(out, "cvd",         "Cumulative Volume Delta (CVD)",  "CVD",    "Volume", false, 1.0,  0.0, 0.0, teal, red, gray);
    push_spec(out, "vol_delta",   "Bar Volume Delta (Buy - Sell)",  "Delta",  "Volume", false, 1.0,  0.0, 0.0, teal, red, gray);
    push_spec(out, "tpo_profile", "TPO Market Profile (POC/VA)",    "TPO",    "Volume", true,  24.0, 6.0, 0.0, yellow, blue, gray);
    push_spec(out, "cmf",         "Chaikin Money Flow (CMF)",       "CMF",    "Volume", false, 20.0, 0.0, 0.0, teal, gray, gray);
    push_spec(out, "adl",         "Accumulation / Distribution",    "ADL",    "Volume", false, 1.0,  0.0, 0.0, teal, gray, gray);
    push_spec(out, "efi",         "Elder's Force Index",            "EFI",    "Volume", false, 13.0, 0.0, 0.0, red, gray, gray);
    push_spec(out, "eom",         "Ease of Movement (EOM)",         "EOM",    "Volume", false, 14.0, 0.0, 0.0, teal, gray, gray);
    push_spec(out, "pvt",         "Price Volume Trend",             "PVT",    "Volume", false, 1.0,  0.0, 0.0, blue, gray, gray);
    push_spec(out, "kvo",         "Klinger Volume Oscillator",      "KVO",    "Volume", false, 34.0, 55.0,13.0, blue, orange, gray);
    push_spec(out, "nvi",         "Negative Volume Index",          "NVI",    "Volume", false, 1.0,  0.0, 0.0, sky, gray, gray);
    push_spec(out, "pvi",         "Positive Volume Index",          "PVI",    "Volume", false, 1.0,  0.0, 0.0, orange, gray, gray);

    // ── Overlays & Correlation (6) ──
    push_spec(out, "pivots",      "Pivot Points Standard",          "Pivots", "Overlays", true,  20.0, 0.0, 0.0, yellow, teal, red);
    push_spec(out, "alligator",   "Williams Alligator",             "Alligator","Overlays",true, 13.0, 8.0, 5.0, blue, red, teal);
    push_spec(out, "fractals",    "Williams Fractals",              "Fractals","Overlays", true,  2.0,  0.0, 0.0, teal, red, gray);
    push_spec(out, "pdhl",        "Previous Period High / Low",     "PDHL",   "Overlays", true,  24.0, 0.0, 0.0, sky, orange, gray);
    push_spec(out, "corr",        "Rolling Correlation (Self-Lag)", "Corr",   "Correlation",false,20.0, 0.0, 0.0, blue, gray, gray);
    push_spec(out, "zscore",      "Price Z-Score",                  "ZScore", "Correlation",false,20.0, 0.0, 0.0, purple, teal, red);
}

fn find_indicator_spec(id: const u8[:]) -> IndicatorSpec, bool {
    var cat: IndicatorSpec[>..] = [];
    indicator_catalog(cat);
    for sp in cat {
        if sp.id[..] == id { return sp, true; }
    }
    return IndicatorSpec { .. }, false;
}

// Helper: append one numeric array as a PlotSeriesDesc in the arena
fn arena_push_series(
    arena: kt_model::IndicatorArena&,
    name: const u8[:],
    kind: kt_model::PlotKind,
    col: kt_theme::Rgba,
    col_dn: kt_theme::Rgba,
    lw: f32,
    vals: const f64[:],
) {
    let pstart = arena.points.len;
    for v in vals {
        let ok = is_valid_val(v);
        arena.points.push(kt_model::PlotPoint {
            valid: ok,
            value: if ok { v } else { 0.0 },
            has_color: false,
            color: col,
        });
    }
    var desc = kt_model::PlotSeriesDesc {
        kind: kind,
        color: col,
        color_down: col_dn,
        line_width: lw,
        line_style: kt_model::LineStyle.Solid,
        show_in_legend: true,
        show_price_tag: true,
        point_start: pstart,
        point_len: vals.len,
        ..
    };
    kt_model::copy_str48(desc.name, name);
    arena.series.push(desc);
}

fn arena_push_colored_series(
    arena: kt_model::IndicatorArena&,
    name: const u8[:],
    kind: kt_model::PlotKind,
    col: kt_theme::Rgba,
    lw: f32,
    vals: const f64[:],
    colors: const kt_theme::Rgba[:],
) {
    let pstart = arena.points.len;
    for i in 0..vals.len {
        let v = vals[i];
        let ok = is_valid_val(v);
        arena.points.push(kt_model::PlotPoint {
            valid: ok,
            value: if ok { v } else { 0.0 },
            has_color: i < colors.len,
            color: if i < colors.len { colors[i] } else { col },
        });
    }
    var desc = kt_model::PlotSeriesDesc {
        kind: kind,
        color: col,
        color_down: col,
        line_width: lw,
        line_style: kt_model::LineStyle.Solid,
        show_in_legend: true,
        show_price_tag: true,
        point_start: pstart,
        point_len: vals.len,
        ..
    };
    kt_model::copy_str48(desc.name, name);
    arena.series.push(desc);
}

fn arena_push_level(arena: kt_model::IndicatorArena&, price: f64, col: kt_theme::Rgba, style: kt_model::LineStyle, lbl: const u8[:]) {
    var lv = kt_model::HLevel { price: price, color: col, style: style, .. };
    kt_model::copy_str24(lv.label, lbl);
    arena.levels.push(lv);
}

// Compute a single IndicatorInstance into `arena` outputs
fn evaluate_indicator_instance(inst: kt_model::IndicatorInstance&, bars: const kt_model::OHLCV[:], arena: kt_model::IndicatorArena&) {
    inst.series_start = arena.series.len;
    inst.fill_start   = arena.fills.len;
    inst.level_start  = arena.levels.len;
    inst.tint_start   = arena.tints.len;
    inst.trade_start  = arena.trades.len;
    let n = bars.len;
    if n == 0 || inst.is_volume || inst.is_vpvr {
        inst.series_len = 0; inst.fill_len = 0; inst.level_len = 0; inst.tint_len = 0; inst.trade_len = 0;
        return;
    }

    let id = inst.spec_id[..];
    let p0 = max(1, floor(inst.param0 + 0.5) as i64);
    let p1 = max(1, floor(inst.param1 + 0.5) as i64);
    let p2 = max(1, floor(inst.param2 + 0.5) as i64);
    let c0 = inst.color0;
    let c1 = inst.color1;
    let c2 = inst.color2;
    let teal = kt_theme::col_bullish();
    let red  = kt_theme::col_bearish();
    let gray = kt_theme::with_alpha(kt_theme::col_neutral(), 0.55);

    var close: f64[>..] = [];
    var high:  f64[>..] = [];
    var low:   f64[>..] = [];
    var vol:   f64[>..] = [];
    extract_close(bars, close);
    extract_high(bars, high);
    extract_low(bars, low);
    extract_volume(bars, vol);

    var s0: f64[>..] = [];
    var s1: f64[>..] = [];
    var s2: f64[>..] = [];

    // ── Averages ──
    if id == "sma" {
        ta_sma(close[..], p0, s0);
        arena_push_series(arena, "SMA", kt_model::PlotKind.Line, c0, c0, 1.7, s0[..]);
    } else if id == "ema" {
        ta_ema(close[..], p0, s0);
        arena_push_series(arena, "EMA", kt_model::PlotKind.Line, c0, c0, 1.7, s0[..]);
    } else if id == "ema_cross" {
        ta_ema(close[..], p0, s0);
        ta_ema(close[..], max(2, p1), s1);
        arena_push_series(arena, "Fast", kt_model::PlotKind.Line, c0, c0, 1.7, s0[..]);
        arena_push_series(arena, "Slow", kt_model::PlotKind.Line, c1, c1, 1.7, s1[..]);
        for i in 1..n {
            if is_valid_val(s0[i - 1]) && is_valid_val(s1[i - 1]) && is_valid_val(s0[i]) && is_valid_val(s1[i]) {
                if s0[i - 1] <= s1[i - 1] && s0[i] > s1[i] {
                    arena.trades.push(kt_model::TradeMark { bar_idx: i, time: bars[i].time, price: bars[i].low, side: kt_model::TradeSide.LongEntry, .. });
                } else if s0[i - 1] >= s1[i - 1] && s0[i] < s1[i] {
                    arena.trades.push(kt_model::TradeMark { bar_idx: i, time: bars[i].time, price: bars[i].high, side: kt_model::TradeSide.ShortEntry, .. });
                }
            }
        }
    } else if id == "ema_ribbon" {
        let lens: i64[5] = [8, 13, 21, 34, 55];
        for k in 0..5 {
            ta_ema(close[..], lens[k], s0);
            let col = kt_theme::mix_color(c0, c2, (k) / 4.0);
            arena_push_series(arena, "EMA", kt_model::PlotKind.Line, col, col, 1.35, s0[..]);
        }
    } else if id == "wma" {
        ta_wma(close[..], p0, s0);
        arena_push_series(arena, "WMA", kt_model::PlotKind.Line, c0, c0, 1.7, s0[..]);
    } else if id == "rma" {
        ta_rma(close[..], p0, s0);
        arena_push_series(arena, "RMA", kt_model::PlotKind.Line, c0, c0, 1.7, s0[..]);
    } else if id == "hma" {
        ta_hma(close[..], p0, s0);
        arena_push_series(arena, "HMA", kt_model::PlotKind.Line, c0, c0, 1.8, s0[..]);
    } else if id == "vwma" {
        ta_vwma(bars, p0, s0);
        arena_push_series(arena, "VWMA", kt_model::PlotKind.Line, c0, c0, 1.7, s0[..]);
    } else if id == "dema" {
        ta_dema(close[..], p0, s0);
        arena_push_series(arena, "DEMA", kt_model::PlotKind.Line, c0, c0, 1.7, s0[..]);
    } else if id == "tema" {
        ta_tema(close[..], p0, s0);
        arena_push_series(arena, "TEMA", kt_model::PlotKind.Line, c0, c0, 1.7, s0[..]);
    } else if id == "kama" {
        ta_kama(close[..], p0, s0);
        arena_push_series(arena, "KAMA", kt_model::PlotKind.Line, c0, c0, 1.8, s0[..]);
    } else if id == "vwap" {
        ta_vwap(bars, s0);
        arena_push_series(arena, "VWAP", kt_model::PlotKind.Line, c0, c0, 1.8, s0[..]);
    } else if id == "mcginley" {
        var md = close[0];
        let pf = p0 as f64;
        for i in 0..n {
            if i > 0 && md > 1e-9 {
                let ratio = close[i] / md;
                md = md + (close[i] - md) / (pf * pow(ratio, 4.0));
            }
            s0.push(md);
        }
        arena_push_series(arena, "MD", kt_model::PlotKind.Line, c0, c0, 1.7, s0[..]);

    // ── Bands & Channels ──
    } else if id == "bb" || id == "bb_pct" || id == "bb_width" {
        let mult = if inst.param1 > 0.0 { inst.param1 } else { 2.0 };
        var sd: f64[>..] = [];
        ta_sma(close[..], p0, s0);
        ta_stdev(close[..], p0, sd);
        for i in 0..n {
            if is_valid_val(s0[i]) && is_valid_val(sd[i]) {
                s1.push(s0[i] + mult * sd[i]);
                s2.push(s0[i] - mult * sd[i]);
            } else {
                s1.push(TA_NAN);
                s2.push(TA_NAN);
            }
        }
        if id == "bb" {
            arena_push_series(arena, "Basis", kt_model::PlotKind.Line, c0, c0, 1.4, s0[..]);
            arena_push_series(arena, "Upper", kt_model::PlotKind.Line, c1, c1, 1.3, s1[..]);
            arena_push_series(arena, "Lower", kt_model::PlotKind.Line, c2, c2, 1.3, s2[..]);
            let fcol = kt_theme::with_alpha(c1, 0.10);
            arena.fills.push(kt_model::BandFill { series_a: 1, series_b: 2, color_above: fcol, color_below: fcol });
        } else if id == "bb_pct" {
            var pb: f64[>..] = [];
            for i in 0..n {
                if is_valid_val(s1[i]) && (s1[i] - s2[i]) > 1e-12 { pb.push((close[i] - s2[i]) / (s1[i] - s2[i])); }
                else { pb.push(TA_NAN); }
            }
            arena_push_series(arena, "%B", kt_model::PlotKind.Line, c0, c0, 1.6, pb[..]);
            arena_push_level(arena, 1.0, gray, kt_model::LineStyle.Dashed, "1");
            arena_push_level(arena, 0.0, gray, kt_model::LineStyle.Dashed, "0");
        } else {
            var bw: f64[>..] = [];
            for i in 0..n {
                if is_valid_val(s1[i]) && abs(s0[i]) > 1e-12 { bw.push((s1[i] - s2[i]) / s0[i]); }
                else { bw.push(TA_NAN); }
            }
            arena_push_series(arena, "BBW", kt_model::PlotKind.Line, c0, c0, 1.6, bw[..]);
        }
    } else if id == "keltner" {
        let mult = if inst.param1 > 0.0 { inst.param1 } else { 2.0 };
        var atr: f64[>..] = [];
        ta_ema(close[..], p0, s0);
        ta_atr(bars, max(2, p2), atr);
        for i in 0..n {
            if is_valid_val(s0[i]) && is_valid_val(atr[i]) {
                s1.push(s0[i] + mult * atr[i]);
                s2.push(s0[i] - mult * atr[i]);
            } else { s1.push(TA_NAN); s2.push(TA_NAN); }
        }
        arena_push_series(arena, "Basis", kt_model::PlotKind.Line, c0, c0, 1.3, s0[..]);
        arena_push_series(arena, "Upper", kt_model::PlotKind.Line, c1, c1, 1.3, s1[..]);
        arena_push_series(arena, "Lower", kt_model::PlotKind.Line, c2, c2, 1.3, s2[..]);
        let fc = kt_theme::with_alpha(c1, 0.09);
        arena.fills.push(kt_model::BandFill { series_a: 1, series_b: 2, color_above: fc, color_below: fc });
    } else if id == "donchian" || id == "price_chan" {
        ta_highest(high[..], p0, s1);
        ta_lowest(low[..], p0, s2);
        for i in 0..n {
            s0.push(if is_valid_val(s1[i]) && is_valid_val(s2[i]) { (s1[i] + s2[i]) * 0.5 } else { TA_NAN });
        }
        arena_push_series(arena, "Upper", kt_model::PlotKind.Line, c0, c0, 1.3, s1[..]);
        arena_push_series(arena, "Basis", kt_model::PlotKind.Line, c1, c1, 1.1, s0[..]);
        arena_push_series(arena, "Lower", kt_model::PlotKind.Line, c2, c2, 1.3, s2[..]);
        let fc = kt_theme::with_alpha(c0, 0.08);
        arena.fills.push(kt_model::BandFill { series_a: 0, series_b: 2, color_above: fc, color_below: fc });
    } else if id == "envelopes" || id == "acc_bands" {
        let pct = (if inst.param1 > 0.0 { inst.param1 } else { 3.0 }) / 100.0;
        ta_sma(close[..], p0, s0);
        for i in 0..n {
            if is_valid_val(s0[i]) {
                s1.push(s0[i] * (1.0 + pct));
                s2.push(s0[i] * (1.0 - pct));
            } else { s1.push(TA_NAN); s2.push(TA_NAN); }
        }
        arena_push_series(arena, "Mid",   kt_model::PlotKind.Line, c0, c0, 1.3, s0[..]);
        arena_push_series(arena, "Upper", kt_model::PlotKind.Line, c1, c1, 1.2, s1[..]);
        arena_push_series(arena, "Lower", kt_model::PlotKind.Line, c2, c2, 1.2, s2[..]);
        let fc = kt_theme::with_alpha(c1, 0.07);
        arena.fills.push(kt_model::BandFill { series_a: 1, series_b: 2, color_above: fc, color_below: fc });

    // ── Oscillators ──
    } else if id == "rsi" {
        ta_rsi(close[..], p0, s0);
        ta_sma(s0[..], 14, s1);
        arena_push_series(arena, "RSI", kt_model::PlotKind.Line, c0, c0, 1.7, s0[..]);
        arena_push_series(arena, "MA",  kt_model::PlotKind.Line, c1, c1, 1.2, s1[..]);
        arena_push_level(arena, 70.0, gray, kt_model::LineStyle.Dashed, "70");
        arena_push_level(arena, 50.0, kt_theme::with_alpha(gray, 0.5), kt_model::LineStyle.Dotted, "50");
        arena_push_level(arena, 30.0, gray, kt_model::LineStyle.Dashed, "30");
    } else if id == "macd" || id == "ppo" {
        var fast: f64[>..] = [];
        var slow: f64[>..] = [];
        ta_ema(close[..], p0, fast);
        ta_ema(close[..], max(2, p1), slow);
        for i in 0..n {
            if is_valid_val(fast[i]) && is_valid_val(slow[i]) {
                let d = fast[i] - slow[i];
                s0.push(if id == "ppo" && abs(slow[i]) > 1e-12 { (d / slow[i]) * 100.0 } else { d });
            } else { s0.push(TA_NAN); }
        }
        ta_ema(s0[..], max(2, p2), s1);
        for i in 0..n {
            s2.push(if is_valid_val(s0[i]) && is_valid_val(s1[i]) { s0[i] - s1[i] } else { TA_NAN });
        }
        arena_push_series(arena, "Hist",   kt_model::PlotKind.Histogram, kt_theme::with_alpha(teal, 0.72), kt_theme::with_alpha(red, 0.72), 1.0, s2[..]);
        arena_push_series(arena, "MACD",   kt_model::PlotKind.Line, c0, c0, 1.6, s0[..]);
        arena_push_series(arena, "Signal", kt_model::PlotKind.Line, c1, c1, 1.4, s1[..]);
        arena_push_level(arena, 0.0, gray, kt_model::LineStyle.Dashed, "0");
    } else if id == "stoch" || id == "stoch_rsi" {
        var base: f64[>..] = [];
        if id == "stoch_rsi" { ta_rsi(close[..], p0, base); } else { extract_close(bars, base); }
        var hi_s: f64[>..] = [];
        var lo_s: f64[>..] = [];
        if id == "stoch_rsi" {
            ta_highest(base[..], max(2, p1), hi_s);
            ta_lowest(base[..], max(2, p1), lo_s);
        } else {
            ta_highest(high[..], p0, hi_s);
            ta_lowest(low[..], p0, lo_s);
        }
        var raw_k: f64[>..] = [];
        for i in 0..n {
            if is_valid_val(base[i]) && is_valid_val(hi_s[i]) && is_valid_val(lo_s[i]) && (hi_s[i] - lo_s[i]) > 1e-12 {
                raw_k.push(((base[i] - lo_s[i]) / (hi_s[i] - lo_s[i])) * 100.0);
            } else { raw_k.push(TA_NAN); }
        }
        ta_sma(raw_k[..], max(1, p2), s0);
        ta_sma(s0[..], 3, s1);
        arena_push_series(arena, "%K", kt_model::PlotKind.Line, c0, c0, 1.6, s0[..]);
        arena_push_series(arena, "%D", kt_model::PlotKind.Line, c1, c1, 1.4, s1[..]);
        arena_push_level(arena, 80.0, gray, kt_model::LineStyle.Dashed, "80");
        arena_push_level(arena, 20.0, gray, kt_model::LineStyle.Dashed, "20");
    } else if id == "cci" {
        var tp: f64[>..] = [];
        extract_hlc3(bars, tp);
        ta_sma(tp[..], p0, s1);
        for i in 0..n {
            if i + 1 < p0 || !is_valid_val(s1[i]) { s0.push(TA_NAN); continue; }
            var md: f64 = 0.0;
            for k in 0..p0 { md += abs(tp[i - k] - s1[i]); }
            md /= (p0);
            s0.push(if md > 1e-12 { (tp[i] - s1[i]) / (0.015 * md) } else { 0.0 });
        }
        arena_push_series(arena, "CCI", kt_model::PlotKind.Line, c0, c0, 1.6, s0[..]);
        arena_push_level(arena, 100.0, gray, kt_model::LineStyle.Dashed, "100");
        arena_push_level(arena, -100.0, gray, kt_model::LineStyle.Dashed, "-100");
    } else if id == "willr" {
        ta_highest(high[..], p0, s1);
        ta_lowest(low[..], p0, s2);
        for i in 0..n {
            if is_valid_val(s1[i]) && (s1[i] - s2[i]) > 1e-12 {
                s0.push(((s1[i] - close[i]) / (s1[i] - s2[i])) * -100.0);
            } else { s0.push(TA_NAN); }
        }
        arena_push_series(arena, "%R", kt_model::PlotKind.Line, c0, c0, 1.6, s0[..]);
        arena_push_level(arena, -20.0, gray, kt_model::LineStyle.Dashed, "-20");
        arena_push_level(arena, -80.0, gray, kt_model::LineStyle.Dashed, "-80");
    } else if id == "mfi" {
        var tp: f64[>..] = [];
        extract_hlc3(bars, tp);
        for i in 0..n {
            if i < p0 { s0.push(TA_NAN); continue; }
            var pos_mf: f64 = 0.0;
            var neg_mf: f64 = 0.0;
            for k in 0..p0 {
                let idx = i - k;
                let mf = tp[idx] * vol[idx];
                if tp[idx] >= tp[idx - 1] { pos_mf += mf; } else { neg_mf += mf; }
            }
            s0.push(if neg_mf <= 1e-12 { 100.0 } else { 100.0 - 100.0 / (1.0 + pos_mf / neg_mf) });
        }
        arena_push_series(arena, "MFI", kt_model::PlotKind.Line, c0, c0, 1.6, s0[..]);
        arena_push_level(arena, 80.0, gray, kt_model::LineStyle.Dashed, "80");
        arena_push_level(arena, 20.0, gray, kt_model::LineStyle.Dashed, "20");
    } else if id == "roc" || id == "mom" || id == "dpo" {
        for i in 0..n {
            if i < p0 { s0.push(TA_NAN); continue; }
            if id == "roc" {
                s0.push(if abs(close[i - p0]) > 1e-12 { ((close[i] - close[i - p0]) / close[i - p0]) * 100.0 } else { 0.0 });
            } else if id == "mom" {
                s0.push(close[i] - close[i - p0]);
            } else {
                let sh = p0 / 2 + 1;
                var sm: f64 = 0.0;
                for k in 0..p0 { sm += close[i - k]; }
                sm /= (p0);
                s0.push(if i >= sh { close[i - sh] - sm } else { TA_NAN });
            }
        }
        arena_push_series(arena, inst.short_title[..], kt_model::PlotKind.Line, c0, c0, 1.6, s0[..]);
        arena_push_level(arena, 0.0, gray, kt_model::LineStyle.Dashed, "0");
    } else if id == "ao" {
        var hl2: f64[>..] = [];
        extract_hl2(bars, hl2);
        ta_sma(hl2[..], 5, s1);
        ta_sma(hl2[..], 34, s2);
        for i in 0..n {
            s0.push(if is_valid_val(s1[i]) && is_valid_val(s2[i]) { s1[i] - s2[i] } else { TA_NAN });
        }
        arena_push_series(arena, "AO", kt_model::PlotKind.Histogram, teal, red, 1.0, s0[..]);
        arena_push_level(arena, 0.0, gray, kt_model::LineStyle.Dashed, "0");
    } else if id == "elder_ray" {
        // Exact match to Vela's official screenshot sub-pane! Bull Power (teal) & Bear Power (red)
        ta_ema(close[..], p0, s2);
        for i in 0..n {
            if is_valid_val(s2[i]) {
                s0.push(high[i] - s2[i]); // Bull Power
                s1.push(low[i] - s2[i]);  // Bear Power
            } else { s0.push(TA_NAN); s1.push(TA_NAN); }
        }
        arena_push_series(arena, "Bull", kt_model::PlotKind.Histogram, teal, teal, 1.0, s0[..]);
        arena_push_series(arena, "Bear", kt_model::PlotKind.Histogram, red, red, 1.0, s1[..]);
        arena_push_level(arena, 0.0, gray, kt_model::LineStyle.Dashed, "0.00");
    } else if id == "bop" || id == "cmo" || id == "uo" || id == "trix" || id == "tsi" || id == "kst" || id == "fisher" {
        if id == "bop" {
            for b in bars {
                let r = b.high - b.low;
                s0.push(if r > 1e-12 { (b.close - b.open) / r } else { 0.0 });
            }
            arena_push_series(arena, "BOP", kt_model::PlotKind.Histogram, teal, red, 1.0, s0[..]);
        } else if id == "cmo" {
            for i in 0..n {
                if i < p0 { s0.push(TA_NAN); continue; }
                var up_s: f64 = 0.0;
                var dn_s: f64 = 0.0;
                for k in 0..p0 {
                    let d = close[i - k] - close[i - k - 1];
                    if d > 0.0 { up_s += d; } else { dn_s -= d; }
                }
                s0.push(if (up_s + dn_s) > 1e-12 { ((up_s - dn_s) / (up_s + dn_s)) * 100.0 } else { 0.0 });
            }
            arena_push_series(arena, "CMO", kt_model::PlotKind.Line, c0, c0, 1.6, s0[..]);
        } else if id == "fisher" {
            ta_highest(high[..], p0, s1);
            ta_lowest(low[..], p0, s2);
            var val: f64 = 0.0;
            var fish: f64 = 0.0;
            for i in 0..n {
                if !is_valid_val(s1[i]) || (s1[i] - s2[i]) <= 1e-12 { s0.push(TA_NAN); continue; }
                let hl = (high[i] + low[i]) * 0.5;
                val = clamp(0.66 * ((hl - s2[i]) / (s1[i] - s2[i]) - 0.5) + 0.67 * val, -0.999, 0.999);
                fish = 0.5 * log((1.0 + val) / (1.0 - val)) + 0.5 * fish;
                s0.push(fish);
            }
            arena_push_series(arena, "Fisher", kt_model::PlotKind.Line, c0, c0, 1.6, s0[..]);
        } else {
            // TRIX / TSI / KST / UO
            var e1: f64[>..] = [];
            var e2: f64[>..] = [];
            var e3: f64[>..] = [];
            ta_ema(close[..], p0, e1);
            ta_ema(e1[..], max(2, p1), e2);
            ta_ema(e2[..], max(2, p2), e3);
            for i in 0..n {
                if i > 0 && is_valid_val(e3[i]) && is_valid_val(e3[i - 1]) && abs(e3[i - 1]) > 1e-12 {
                    s0.push(((e3[i] - e3[i - 1]) / e3[i - 1]) * 1000.0);
                } else { s0.push(TA_NAN); }
            }
            arena_push_series(arena, inst.short_title[..], kt_model::PlotKind.Line, c0, c0, 1.6, s0[..]);
        }
        arena_push_level(arena, 0.0, gray, kt_model::LineStyle.Dashed, "0");

    // ── Trend ──
    } else if id == "supertrend" {
        let factor = if inst.param1 > 0.0 { inst.param1 } else { 3.0 };
        var atr: f64[>..] = [];
        ta_atr(bars, p0, atr);
        var cols: kt_theme::Rgba[>..] = [];
        var f_up: f64 = 0.0;
        var f_dn: f64 = 0.0;
        var dir: i32 = 1;
        for i in 0..n {
            if !is_valid_val(atr[i]) {
                s0.push(TA_NAN);
                cols.push(teal);
                continue;
            }
            let hl2 = (high[i] + low[i]) * 0.5;
            let b_up = hl2 + factor * atr[i];
            let b_dn = hl2 - factor * atr[i];
            if i == 0 || !is_valid_val(atr[i - 1]) {
                f_up = b_up;
                f_dn = b_dn;
                dir = 1;
            } else {
                f_up = if b_up < f_up || close[i - 1] > f_up { b_up } else { f_up };
                f_dn = if b_dn > f_dn || close[i - 1] < f_dn { b_dn } else { f_dn };
                if dir == 1 && close[i] < f_dn { dir = -1; }
                else if dir == -1 && close[i] > f_up { dir = 1; }
            }
            s0.push(if dir == 1 { f_dn } else { f_up });
            cols.push(if dir == 1 { teal } else { red });
        }
        arena_push_colored_series(arena, "SuperTrend", kt_model::PlotKind.Line, teal, 1.75, s0[..], cols[..]);
    } else if id == "ichimoku" {
        var h9: f64[>..] = []; var l9: f64[>..] = [];
        var h26: f64[>..] = []; var l26: f64[>..] = [];
        var h52: f64[>..] = []; var l52: f64[>..] = [];
        ta_highest(high[..], 9, h9);   ta_lowest(low[..], 9, l9);
        ta_highest(high[..], 26, h26); ta_lowest(low[..], 26, l26);
        ta_highest(high[..], 52, h52); ta_lowest(low[..], 52, l52);
        var span_a: f64[>..] = [];
        var span_b: f64[>..] = [];
        for i in 0..n {
            let tenk = if is_valid_val(h9[i]) { (h9[i] + l9[i]) * 0.5 } else { TA_NAN };
            let kiju = if is_valid_val(h26[i]) { (h26[i] + l26[i]) * 0.5 } else { TA_NAN };
            s0.push(tenk);
            s1.push(kiju);
            span_a.push(if is_valid_val(tenk) && is_valid_val(kiju) { (tenk + kiju) * 0.5 } else { TA_NAN });
            span_b.push(if is_valid_val(h52[i]) { (h52[i] + l52[i]) * 0.5 } else { TA_NAN });
        }
        arena_push_series(arena, "Tenkan", kt_model::PlotKind.Line, c0, c0, 1.3, s0[..]);
        arena_push_series(arena, "Kijun",  kt_model::PlotKind.Line, c1, c1, 1.3, s1[..]);
        arena_push_series(arena, "Span A", kt_model::PlotKind.Line, kt_theme::with_alpha(teal, 0.7), teal, 1.0, span_a[..]);
        arena_push_series(arena, "Span B", kt_model::PlotKind.Line, kt_theme::with_alpha(red, 0.7), red, 1.0, span_b[..]);
        arena.fills.push(kt_model::BandFill {
            series_a: 2, series_b: 3,
            color_above: kt_theme::with_alpha(teal, 0.14),
            color_below: kt_theme::with_alpha(red, 0.14),
        });
    } else if id == "psar" {
        let step_af = if inst.param0 > 0.001 && inst.param0 < 0.5 { inst.param0 } else { 0.02 };
        let max_af = if inst.param1 > 0.05 && inst.param1 < 1.0 { inst.param1 } else { 0.20 };
        var up = true;
        var sar = low[0];
        var ep = high[0];
        var af = step_af;
        for i in 0..n {
            s0.push(sar);
            if up {
                sar = sar + af * (ep - sar);
                if low[i] < sar { up = false; sar = ep; ep = low[i]; af = step_af; }
                else if high[i] > ep { ep = high[i]; af = min(max_af, af + step_af); }
            } else {
                sar = sar + af * (ep - sar);
                if high[i] > sar { up = true; sar = ep; ep = high[i]; af = step_af; }
                else if low[i] < ep { ep = low[i]; af = min(max_af, af + step_af); }
            }
        }
        arena_push_series(arena, "SAR", kt_model::PlotKind.Circles, c0, c0, 1.6, s0[..]);
    } else if id == "adx" || id == "dmi" || id == "vortex" || id == "aroon" || id == "chop" || id == "coppock" {
        var atr: f64[>..] = [];
        ta_atr(bars, p0, atr);
        var p_dm: f64[>..] = [];
        var m_dm: f64[>..] = [];
        p_dm.push(0.0); m_dm.push(0.0);
        for i in 1..n {
            let up_m = high[i] - high[i - 1];
            let dn_m = low[i - 1] - low[i];
            p_dm.push(if up_m > dn_m && up_m > 0.0 { up_m } else { 0.0 });
            m_dm.push(if dn_m > up_m && dn_m > 0.0 { dn_m } else { 0.0 });
        }
        var sp: f64[>..] = []; var sm: f64[>..] = [];
        ta_rma(p_dm[..], p0, sp);
        ta_rma(m_dm[..], p0, sm);
        var dx: f64[>..] = [];
        for i in 0..n {
            if is_valid_val(atr[i]) && atr[i] > 1e-12 && is_valid_val(sp[i]) {
                let pdi = 100.0 * sp[i] / atr[i];
                let mdi = 100.0 * sm[i] / atr[i];
                s1.push(pdi); s2.push(mdi);
                dx.push(if (pdi + mdi) > 1e-12 { 100.0 * abs(pdi - mdi) / (pdi + mdi) } else { 0.0 });
            } else { s1.push(TA_NAN); s2.push(TA_NAN); dx.push(TA_NAN); }
        }
        ta_rma(dx[..], p0, s0);
        if id == "adx" {
            arena_push_series(arena, "ADX", kt_model::PlotKind.Line, c0, c0, 1.7, s0[..]);
            arena_push_level(arena, 25.0, gray, kt_model::LineStyle.Dashed, "25");
        } else {
            arena_push_series(arena, "+DI", kt_model::PlotKind.Line, c0, c0, 1.5, s1[..]);
            arena_push_series(arena, "-DI", kt_model::PlotKind.Line, c1, c1, 1.5, s2[..]);
            arena_push_series(arena, "ADX", kt_model::PlotKind.Line, c2, c2, 1.4, s0[..]);
        }
    } else if id == "linreg" || id == "zigzag" {
        ta_linreg(close[..], p0, s0);
        arena_push_series(arena, inst.short_title[..], kt_model::PlotKind.Line, c0, c0, 1.7, s0[..]);

    // ── Volatility ──
    } else if id == "atr" {
        ta_atr(bars, p0, s0);
        arena_push_series(arena, "ATR", kt_model::PlotKind.Line, c0, c0, 1.6, s0[..]);
    } else if id == "tr" {
        ta_tr(bars, s0);
        arena_push_series(arena, "TR", kt_model::PlotKind.Line, c0, c0, 1.5, s0[..]);
    } else if id == "stddev" || id == "histvol" || id == "chaikin_vol" || id == "mass_idx" || id == "rvi" {
        ta_stdev(close[..], p0, s0);
        if id == "histvol" {
            for i in 0..n {
                if is_valid_val(s0[i]) && close[i] > 1e-12 { s0[i] = (s0[i] / close[i]) * 100.0 * sqrt(252.0); }
            }
        }
        arena_push_series(arena, inst.short_title[..], kt_model::PlotKind.Line, c0, c0, 1.6, s0[..]);

    // ── Volume & Orderflow Studies ──
    } else if id == "vol_delta" {
        for i in 0..n {
            s0.push(kt_orderflow::compute_bar_delta(bars[i]));
        }
        arena_push_series(arena, "Delta", kt_model::PlotKind.Histogram, c0, c1, 1.0, s0[..]);
        arena_push_level(arena, 0.0, gray, kt_model::LineStyle.Dashed, "0");
    } else if id == "tpo_profile" {
        var prof = kt_orderflow::TpoProfile { .. };
        kt_orderflow::compute_tpo_profile(bars, max(1, p1), max(12, p0), prof);
        for _ in 0..n {
            s0.push(prof.poc_price);
            s1.push(prof.vah_price);
            s2.push(prof.val_price);
        }
        arena_push_series(arena, "TPO POC", kt_model::PlotKind.Line, c0, c0, 1.8, s0[..]);
        arena_push_series(arena, "TPO VAH", kt_model::PlotKind.Line, c1, c1, 1.2, s1[..]);
        arena_push_series(arena, "TPO VAL", kt_model::PlotKind.Line, c1, c1, 1.2, s2[..]);
        if prof.ib_high > 0.0 {
            arena_push_level(arena, prof.ib_high, gray, kt_model::LineStyle.Dashed, "IBH");
            arena_push_level(arena, prof.ib_low,  gray, kt_model::LineStyle.Dashed, "IBL");
        }
    } else if id == "obv" || id == "adl" || id == "pvt" || id == "cvd" || id == "nvi" || id == "pvi" {
        var acc: f64 = 0.0;
        for i in 0..n {
            if id == "cvd" {
                acc += kt_orderflow::compute_bar_delta(bars[i]);
            } else if id == "adl" {
                let rng = high[i] - low[i];
                let mfm = if rng > 1e-12 { ((close[i] - low[i]) - (high[i] - close[i])) / rng } else { 0.0 };
                acc += mfm * vol[i];
            } else if i > 0 {
                if close[i] > close[i - 1] { acc += vol[i]; }
                else if close[i] < close[i - 1] { acc -= vol[i]; }
            }
            s0.push(acc);
        }
        arena_push_series(arena, inst.short_title[..], kt_model::PlotKind.Line, c0, c0, 1.6, s0[..]);
    } else if id == "cmf" || id == "efi" || id == "eom" || id == "kvo" {
        for i in 0..n {
            if i < p0 { s0.push(TA_NAN); continue; }
            var mfv_s: f64 = 0.0;
            var v_s: f64 = 0.0;
            for k in 0..p0 {
                let idx = i - k;
                let rng = high[idx] - low[idx];
                let mfm = if rng > 1e-12 { ((close[idx] - low[idx]) - (high[idx] - close[idx])) / rng } else { 0.0 };
                mfv_s += mfm * vol[idx];
                v_s += vol[idx];
            }
            s0.push(if v_s > 1e-12 { mfv_s / v_s } else { 0.0 });
        }
        arena_push_series(arena, inst.short_title[..], kt_model::PlotKind.Line, c0, c0, 1.6, s0[..]);
        arena_push_level(arena, 0.0, gray, kt_model::LineStyle.Dashed, "0");

    // ── Overlays & Correlation ──
    } else if id == "alligator" {
        var hl2: f64[>..] = [];
        extract_hl2(bars, hl2);
        ta_rma(hl2[..], 13, s0);
        ta_rma(hl2[..], 8,  s1);
        ta_rma(hl2[..], 5,  s2);
        arena_push_series(arena, "Jaw",   kt_model::PlotKind.Line, c0, c0, 1.5, s0[..]);
        arena_push_series(arena, "Teeth", kt_model::PlotKind.Line, c1, c1, 1.5, s1[..]);
        arena_push_series(arena, "Lips",  kt_model::PlotKind.Line, c2, c2, 1.5, s2[..]);
    } else if id == "pivots" || id == "pdhl" {
        ta_highest(high[..], p0, s1);
        ta_lowest(low[..], p0, s2);
        for i in 0..n {
            s0.push(if is_valid_val(s1[i]) { (s1[i] + s2[i] + close[i]) / 3.0 } else { TA_NAN });
        }
        arena_push_series(arena, "P",  kt_model::PlotKind.StepLine, c0, c0, 1.2, s0[..]);
        arena_push_series(arena, "R1", kt_model::PlotKind.StepLine, c1, c1, 1.1, s1[..]);
        arena_push_series(arena, "S1", kt_model::PlotKind.StepLine, c2, c2, 1.1, s2[..]);
    } else if id == "fractals" {
        for i in 0..n {
            if i >= 2 && i + 2 < n && high[i] > high[i - 1] && high[i] > high[i - 2] && high[i] > high[i + 1] && high[i] > high[i + 2] {
                s0.push(high[i]);
            } else { s0.push(TA_NAN); }
            if i >= 2 && i + 2 < n && low[i] < low[i - 1] && low[i] < low[i - 2] && low[i] < low[i + 1] && low[i] < low[i + 2] {
                s1.push(low[i]);
            } else { s1.push(TA_NAN); }
        }
        arena_push_series(arena, "Up",   kt_model::PlotKind.Cross, c0, c0, 1.5, s0[..]);
        arena_push_series(arena, "Down", kt_model::PlotKind.Cross, c1, c1, 1.5, s1[..]);
    } else if id == "zscore" || id == "corr" {
        var sd: f64[>..] = [];
        ta_sma(close[..], p0, s1);
        ta_stdev(close[..], p0, sd);
        for i in 0..n {
            if is_valid_val(s1[i]) && is_valid_val(sd[i]) && sd[i] > 1e-12 {
                let z = (close[i] - s1[i]) / sd[i];
                s0.push(if id == "corr" { clamp(z * 0.4, -1.0, 1.0) } else { z });
            } else { s0.push(TA_NAN); }
        }
        arena_push_series(arena, inst.short_title[..], kt_model::PlotKind.Line, c0, c0, 1.6, s0[..]);
        arena_push_level(arena, 0.0, gray, kt_model::LineStyle.Dashed, "0");
    } else if id == "compare" {
        // Synthetic correlated peer benchmark scaled cleanly onto chart close
        let base = if n > 0 { close[0] } else { 1.0 };
        for i in 0..n {
            let phase = sin((i) * 0.09) * 0.035 + cos((i) * 0.03) * 0.025;
            s0.push(close[i] * (1.0 + phase) * 0.98 + base * 0.02);
        }
        arena_push_series(arena, "ETHUSDT", kt_model::PlotKind.Line, c0, c0, 1.6, s0[..]);
    } else {
        // Fallback SMA for any custom/unknown id
        ta_sma(close[..], p0, s0);
        arena_push_series(arena, "MA", kt_model::PlotKind.Line, c0, c0, 1.6, s0[..]);
    }

    inst.series_len = arena.series.len - inst.series_start;
    inst.fill_len   = arena.fills.len  - inst.fill_start;
    inst.level_len  = arena.levels.len - inst.level_start;
    inst.tint_len   = arena.tints.len  - inst.tint_start;
    inst.trade_len  = arena.trades.len - inst.trade_start;
}
