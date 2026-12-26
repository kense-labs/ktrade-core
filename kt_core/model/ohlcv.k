// KTrade Core — Neutral Financial Model
// Canonical bar, timeframe, series, indicator, quote, and marker data structures.
// Mirrors LuxAlgo/Vela ADR-0001 (Neutral Model as Cross-Layer Currency): epoch ms everywhere.

namespace kt_model;

import std;
import math;
import kt_core.theme.palette;

// Canonical OHLCV bar (time is bar open-time in Unix epoch milliseconds)
struct OHLCV {
    time:   i64 = 0,
    open:   f64 = 0.0,
    high:   f64 = 0.0,
    low:    f64 = 0.0,
    close:  f64 = 0.0,
    volume: f64 = 0.0,
    taker_buy_vol: f64 = 0.0,
    trade_count:   i64 = 0,
}

enum PriceStyle {
    Candles,
    HollowCandles,
    Bars,
    Line,
    LineMarkers,
    StepLine,
    Area,
    Baseline,
    Columns,
    HeikinAshi,
    Renko,
    RangeBars,
    VolumeBars,
}

enum ScaleMode {
    Normal,
    Log,
    Percent,
    Indexed100,
}

enum MarketSession {
    Regular,  // RTH
    Extended, // ETH
    All,      // 24h / overnight included
}

enum LineStyle {
    Solid,
    Dashed,
    Dotted,
}

enum PlotKind {
    Line,
    StepLine,
    Histogram,
    Area,
    Columns,
    Circles,
    Cross,
}

enum TradeSide {
    LongEntry,
    ShortEntry,
    Exit,
}

struct SymbolInfo {
    ticker:       u8[..32] = "",
    description:  u8[..64] = "",
    exchange:     u8[..24] = "",
    category:     u8[..24] = "", // "Crypto", "Futures", "Stocks", "Forex"
    provider:     u8[..24] = "", // "binance", "coinbase", "hyperliquid", "fixture"
    mintick:      f64 = 0.01,
    decimals:     i32 = 2,
    is_24_7:      bool = true,
    last_price:   f64 = 0.0,
    change_pct:   f64 = 0.0,
}

struct PlotPoint {
    valid:      bool = false,
    value:      f64 = 0.0,
    has_color:  bool = false,
    color:      kt_theme::Rgba = kt_theme::Rgba { .. },
}

struct PlotSeriesDesc {
    name:           u8[..48] = "",
    kind:           PlotKind = PlotKind.Line,
    color:          kt_theme::Rgba = kt_theme::Rgba { .. },
    color_down:     kt_theme::Rgba = kt_theme::Rgba { .. },
    line_width:     f32 = 1.5,
    line_style:     LineStyle = LineStyle.Solid,
    show_in_legend: bool = true,
    show_price_tag: bool = true,
    point_start:    i64 = 0,
    point_len:      i64 = 0,
}

struct BandFill {
    series_a:     i32 = 0,
    series_b:     i32 = 1,
    color_above:  kt_theme::Rgba = kt_theme::Rgba { .. },
    color_below:  kt_theme::Rgba = kt_theme::Rgba { .. },
}

struct HLevel {
    price:      f64 = 0.0,
    color:      kt_theme::Rgba = kt_theme::Rgba { .. },
    style:      LineStyle = LineStyle.Dashed,
    label:      u8[..24] = "",
}

struct BgTint {
    bar_idx:    i64 = 0,
    color:      kt_theme::Rgba = kt_theme::Rgba { .. },
}

struct TradeMark {
    bar_idx:    i64 = 0,
    time:       i64 = 0,
    price:      f64 = 0.0,
    side:       TradeSide = TradeSide.LongEntry,
    label:      u8[..32] = "",
}

enum TimelineEventKind {
    Macro,
    Earnings,
    Filing10K,
    Filing10Q,
    Filing8K,
    Funding,
    Alert,
}

struct TimelineMark {
    id:         i64 = 0,
    time:       i64 = 0,
    kind:       TimelineEventKind = TimelineEventKind.Macro,
    label:      u8[..8] = "",
    title:      u8[..64] = "",
    detail:     u8[..128] = "",
    color:      kt_theme::Rgba = kt_theme::Rgba { .. },
}

struct AggTrade {
    time_ms:        i64 = 0,
    price:          f64 = 0.0,
    qty:            f64 = 0.0,
    is_buyer_maker: bool = false,
    trade_id:       i64 = 0,
}

struct DerivativePoint {
    time_ms:          i64 = 0,
    funding_rate:     f64 = 0.0,
    open_interest:    f64 = 0.0,
    mark_price:       f64 = 0.0,
    oracle_price:     f64 = 0.0,
    basis_bps:        f64 = 0.0,
    long_short_ratio: f64 = 0.0,
}

struct IndicatorParam {
    key:        u8[..32] = "",
    label:      u8[..40] = "",
    val_f64:    f64 = 0.0,
    min_val:    f64 = 0.0,
    max_val:    f64 = 500.0,
    step:       f64 = 1.0,
    is_int:     bool = true,
}

struct IndicatorInstance {
    uid:          i64 = 0,
    cell_idx:     i32 = 0,
    spec_id:      u8[..40] = "",
    title:        u8[..64] = "",
    short_title:  u8[..32] = "",
    overlay:      bool = true,
    pane_id:      i32 = 0,      // 0 = main pane, >0 = sub-pane
    visible:      bool = true,
    is_volume:    bool = false,
    is_vpvr:      bool = false,
    is_compare:   bool = false,
    is_script:    bool = false,
    param0:       f64 = 14.0,
    param1:       f64 = 0.0,
    param2:       f64 = 0.0,
    param3:       f64 = 0.0,
    color0:       kt_theme::Rgba = kt_theme::Rgba { .. },
    color1:       kt_theme::Rgba = kt_theme::Rgba { .. },
    color2:       kt_theme::Rgba = kt_theme::Rgba { .. },
    script_start: i64 = 0,
    script_len:   i64 = 0,
    series_start: i64 = 0,
    series_len:   i64 = 0,
    fill_start:   i64 = 0,
    fill_len:     i64 = 0,
    level_start:  i64 = 0,
    level_len:    i64 = 0,
    tint_start:   i64 = 0,
    tint_len:     i64 = 0,
    trade_start:  i64 = 0,
    trade_len:    i64 = 0,
}

root struct IndicatorArena {
    instances:    IndicatorInstance[>..] = [],
    series:       PlotSeriesDesc[>..] = [],
    points:       PlotPoint[>..] = [],
    fills:        BandFill[>..] = [],
    levels:       HLevel[>..] = [],
    tints:        BgTint[>..] = [],
    trades:       TradeMark[>..] = [],
    script_bytes: u8[>..] = [],
}

fn indicator_arena_clear_outputs(a: IndicatorArena&) {
    a.series.clear();
    a.points.clear();
    a.fills.clear();
    a.levels.clear();
    a.tints.clear();
    a.trades.clear();
}

struct PriceAlert {
    id:           i64 = 0,
    symbol:       u8[..32] = "",
    price:        f64 = 0.0,
    above:        bool = true, // true = crosses above, false = crosses below
    triggered:    bool = false,
    active:       bool = true,
    note:         u8[..64] = "",
}

// Timeframe canonical conversion helpers
fn timeframe_ms(tf: const u8[:]) -> i64 {
    if tf == "1s"  { return 1000; }
    if tf == "15s" { return 15000; }
    if tf == "1"   || tf == "1m"  { return 60000; }
    if tf == "3"   || tf == "3m"  { return 180000; }
    if tf == "5"   || tf == "5m"  { return 300000; }
    if tf == "15"  || tf == "15m" { return 900000; }
    if tf == "22"  || tf == "22m" { return 1320000; }
    if tf == "30"  || tf == "30m" { return 1800000; }
    if tf == "45"  || tf == "45m" { return 2700000; }
    if tf == "60"  || tf == "1H"  || tf == "1h" { return 3600000; }
    if tf == "120" || tf == "2H"  || tf == "2h" { return 7200000; }
    if tf == "240" || tf == "4H"  || tf == "4h" { return 14400000; }
    if tf == "360" || tf == "6H"  || tf == "6h" { return 21600000; }
    if tf == "480" || tf == "8H"  || tf == "8h" { return 28800000; }
    if tf == "720" || tf == "12H" || tf == "12h" { return 43200000; }
    if tf == "1D"  || tf == "1d"  || tf == "D"  { return 86400000; }
    if tf == "3D"  || tf == "3d" { return 259200000; }
    if tf == "1W"  || tf == "1w"  || tf == "W"  { return 604800000; }
    if tf == "1M"  || tf == "M"   { return 2592000000; }
    3600000
}

fn timeframe_label(tf: const u8[:]) -> const u8[:] {
    if tf == "1"   { return "1m"; }
    if tf == "3"   { return "3m"; }
    if tf == "5"   { return "5m"; }
    if tf == "15"  { return "15m"; }
    if tf == "22"  { return "22m"; }
    if tf == "30"  { return "30m"; }
    if tf == "45"  { return "45m"; }
    if tf == "60"  { return "1h"; }
    if tf == "120" { return "2h"; }
    if tf == "240" { return "4h"; }
    if tf == "360" { return "6h"; }
    if tf == "480" { return "8h"; }
    if tf == "720" { return "12h"; }
    if tf == "D"   { return "1D"; }
    if tf == "W"   { return "1W"; }
    if tf == "M"   { return "1M"; }
    tf
}

// Return an empty interval for unsupported live timeframes. A fallback
// here would label hourly prices as the user's requested candle duration.
fn candle_interval(tf: const u8[:]) -> const u8[:] {
    if tf == "1s" { return "1s"; }
    if tf == "1"   || tf == "1m"  { return "1m"; }
    if tf == "3"   || tf == "3m"  { return "3m"; }
    if tf == "5"   || tf == "5m"  { return "5m"; }
    if tf == "15"  || tf == "15m" { return "15m"; }
    if tf == "30"  || tf == "30m" { return "30m"; }
    if tf == "60"  || tf == "1H"  || tf == "1h" { return "1h"; }
    if tf == "120" || tf == "2H"  || tf == "2h" { return "2h"; }
    if tf == "240" || tf == "4H"  || tf == "4h" { return "4h"; }
    if tf == "360" || tf == "6H"  || tf == "6h" { return "6h"; }
    if tf == "480" || tf == "8H"  || tf == "8h" { return "8h"; }
    if tf == "720" || tf == "12H" || tf == "12h" { return "12h"; }
    if tf == "1D"  || tf == "1d"  || tf == "D"  { return "1d"; }
    if tf == "3D"  || tf == "3d" { return "3d"; }
    if tf == "1W"  || tf == "1w"  || tf == "W"  { return "1w"; }
    if tf == "1M"  || tf == "M"   { return "1M"; }
    ""
}

fn binance_interval(tf: const u8[:], futures: bool = false) -> const u8[:] {
    let interval = candle_interval(tf);
    if futures && interval == "1s" { return ""; }
    interval
}

fn price_style_name(s: PriceStyle) -> const u8[:] {
    match s {
        Candles       => "Candles",
        HollowCandles => "Hollow Candles",
        Bars          => "Bars",
        Line          => "Line",
        LineMarkers   => "Line with Markers",
        StepLine      => "Step Line",
        Area          => "Area",
        Baseline      => "Baseline",
        Columns       => "Columns",
        HeikinAshi    => "Heikin Ashi",
        Renko         => "Renko",
        RangeBars     => "Range Bars",
        VolumeBars    => "Volume Bars",
    }
}

fn price_style_ord(s: PriceStyle) -> i32
    ensures result >= 0 && result <= 12
{
    match s {
        Candles       => 0,
        HollowCandles => 1,
        Bars          => 2,
        Line          => 3,
        LineMarkers   => 4,
        StepLine      => 5,
        Area          => 6,
        Baseline      => 7,
        Columns       => 8,
        HeikinAshi    => 9,
        Renko         => 10,
        RangeBars     => 11,
        VolumeBars    => 12,
    }
}

fn price_style_from_ord(ord: i32) -> PriceStyle {
    if ord == 1  { return PriceStyle.HollowCandles; }
    if ord == 2  { return PriceStyle.Bars; }
    if ord == 3  { return PriceStyle.Line; }
    if ord == 4  { return PriceStyle.LineMarkers; }
    if ord == 5  { return PriceStyle.StepLine; }
    if ord == 6  { return PriceStyle.Area; }
    if ord == 7  { return PriceStyle.Baseline; }
    if ord == 8  { return PriceStyle.Columns; }
    if ord == 9  { return PriceStyle.HeikinAshi; }
    if ord == 10 { return PriceStyle.Renko; }
    if ord == 11 { return PriceStyle.RangeBars; }
    if ord == 12 { return PriceStyle.VolumeBars; }
    PriceStyle.Candles
}

fn copy_str32(dst: u8[..32]&, src: const u8[:]) {
    dst.clear();
    let n = min(src.len, 32);
    if n > 0 { dst.append(src[0..n]); }
}

fn copy_str48(dst: u8[..48]&, src: const u8[:]) {
    dst.clear();
    let n = min(src.len, 48);
    if n > 0 { dst.append(src[0..n]); }
}

fn copy_str64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let n = min(src.len, 64);
    if n > 0 { dst.append(src[0..n]); }
}

fn copy_str24(dst: u8[..24]&, src: const u8[:]) {
    dst.clear();
    let n = min(src.len, 24);
    if n > 0 { dst.append(src[0..n]); }
}
