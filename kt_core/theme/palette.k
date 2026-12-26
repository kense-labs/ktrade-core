// KTrade Core — Vela Semantic Palette & Color Utilities
// Exact hex values and color math ported from LuxAlgo/Vela (`packages/vela-ui/src/lib/palette.ts` & `color.ts`).

namespace kt_theme;

import std;
import vec;
import math;

struct Rgba {
    r: f32 = 0.0,
    g: f32 = 0.0,
    b: f32 = 0.0,
    a: f32 = 1.0,
}

fn rgba(r: f32, g: f32, b: f32, a: f32 = 1.0) -> Rgba {
    Rgba { r: r, g: g, b: b, a: a }
}

fn rgb_u8(r: i64, g: i64, b: i64, a: f32 = 1.0) -> Rgba {
    Rgba {
        r: (r / 255.0) as f32,
        g: (g / 255.0) as f32,
        b: (b / 255.0) as f32,
        a: a,
    }
}

fn hex(v: u32, a: f32 = 1.0) -> Rgba {
    let r = ((v >> 16) & 0xFF) as f32 / 255.0;
    let g = ((v >> 8) & 0xFF) as f32 / 255.0;
    let b = (v & 0xFF) as f32 / 255.0;
    Rgba { r: r, g: g, b: b, a: a }
}

fn with_alpha(c: Rgba, a: f32) -> Rgba {
    Rgba { r: c.r, g: c.g, b: c.b, a: clamp(a, 0.0, 1.0) }
}

fn mul_alpha(c: Rgba, factor: f32) -> Rgba {
    Rgba { r: c.r, g: c.g, b: c.b, a: clamp(c.a * factor, 0.0, 1.0) }
}

fn mix_color(a: Rgba, b: Rgba, t: f32) -> Rgba {
    let k = clamp(t, 0.0, 1.0);
    Rgba {
        r: a.r + (b.r - a.r) * k,
        g: a.g + (b.g - a.g) * k,
        b: a.b + (b.b - a.b) * k,
        a: a.a + (b.a - a.a) * k,
    }
}

fn to_f4(c: Rgba) -> float4 {
    float4 { c.r, c.g, c.b, c.a }
}

fn srgb_to_linear(v: f32) -> f32 {
    if v <= 0.04045 { return v / 12.92; }
    pow(((v + 0.055) / 1.055) as f64, 2.4) as f32
}

fn relative_luminance(c: Rgba) -> f32 {
    0.2126 * srgb_to_linear(c.r) + 0.7152 * srgb_to_linear(c.g) + 0.0722 * srgb_to_linear(c.b)
}

fn is_dark_color(c: Rgba) -> bool {
    relative_luminance(c) < 0.25
}

fn contrast_ratio(a: Rgba, b: Rgba) -> f32 {
    let la = relative_luminance(a);
    let lb = relative_luminance(b);
    let hi = max(la, lb);
    let lo = min(la, lb);
    (hi + 0.05) / (lo + 0.05)
}

fn readable_ink(bg: Rgba) -> Rgba {
    let white = hex(0xFFFFFF);
    let black = hex(0x000000);
    if contrast_ratio(bg, white) >= contrast_ratio(bg, black) { white } else { black }
}

// ── Exact Vela Semantic Palette Constants ────────────────────────────────────

fn col_accent() -> Rgba        { hex(0x2962FF) } // #2962ff
fn col_accent_bright() -> Rgba { hex(0x38C0FD) } // #38c0fd
fn col_bullish() -> Rgba       { hex(0x089981) } // #089981
fn col_bearish() -> Rgba       { hex(0xF23645) } // #f23645
fn col_neutral() -> Rgba       { hex(0x787B86) } // #787b86
fn col_highlight() -> Rgba     { hex(0xE0B400) } // #e0b400
fn col_warning() -> Rgba       { hex(0xFF9800) } // #ff9800
fn col_info() -> Rgba          { hex(0x5B9CF6) } // #5b9cf6
fn col_marker() -> Rgba        { hex(0xFF5D00) } // #ff5d00
fn col_valid() -> Rgba         { hex(0x0ECB81) } // #0ecb81
fn col_invalid() -> Rgba       { hex(0xF6465D) } // #f6465d
fn col_session_pre() -> Rgba   { with_alpha(hex(0xFF9800), 0.08) }
fn col_session_post() -> Rgba  { with_alpha(hex(0x2962FF), 0.08) }
fn col_session_night() -> Rgba { with_alpha(hex(0x9333EA), 0.08) }
fn col_session_off() -> Rgba   { hex(0x9CA3AF) } // #9ca3af
fn col_series_line() -> Rgba   { hex(0x3B82F6) } // #3b82f6
fn col_crosshair() -> Rgba     { hex(0x9AA0AD) } // #9aa0ad
fn col_slate_deep() -> Rgba    { hex(0x1E293B) } // #1e293b
fn col_slate() -> Rgba         { hex(0x475569) } // #475569
fn col_chip_plate() -> Rgba    { hex(0x595959) } // #595959
fn col_trade_long() -> Rgba    { hex(0x2962FF) } // #2962ff
fn col_trade_short() -> Rgba   { hex(0xF23645) } // #f23645
fn col_trade_exit() -> Rgba    { hex(0xD500F9) } // #d500f9
fn col_transparent() -> Rgba   { Rgba { r: 0.0, g: 0.0, b: 0.0, a: 0.0 } }

// VPVR canonical colors (matching official Vela screenshot: blue up / red down)
fn col_vpvr_up() -> Rgba       { hex(0x2962FF) }
fn col_vpvr_down() -> Rgba     { hex(0xD32F3F) }

// Exact 8-color categorical sequence from Vela `CATEGORICAL`
fn categorical_at(idx: i64) -> Rgba {
    let m = ((idx % 8) + 8) % 8;
    if m == 0 { return hex(0x2962FF); }
    if m == 1 { return hex(0x089981); }
    if m == 2 { return hex(0xF23645); }
    if m == 3 { return hex(0xFF9800); }
    if m == 4 { return hex(0x7E57C2); }
    if m == 5 { return hex(0x26A69A); }
    if m == 6 { return hex(0x5B9CF6); }
    hex(0xE573B5)
}

fn categorical_color(key: const u8[:]) -> Rgba {
    var h: u32 = 0;
    for i in 0..key.len {
        h = h * 31 + key[i];
    }
    categorical_at(h % 8)
}

// Brand symbol badge colors matching Vela's symbol-icon palette
fn symbol_brand_color(sym: const u8[:]) -> Rgba {
    if starts_with(sym, "BTC") { return hex(0xF7931A); }
    if starts_with(sym, "ETH") { return hex(0x627EEA); }
    if starts_with(sym, "BNB") { return hex(0xF3BA2F); }
    if starts_with(sym, "SOL") { return hex(0x9945FF); }
    if starts_with(sym, "HYPE") { return hex(0x26A69A); }
    if starts_with(sym, "XRP") { return hex(0x23292F); }
    if starts_with(sym, "NVDA") { return hex(0x76B900); }
    if starts_with(sym, "AAPL") { return hex(0x555555); }
    if starts_with(sym, "TSLA") { return hex(0xCC0000); }
    if starts_with(sym, "SPY") || starts_with(sym, "QQQ") { return hex(0x2962FF); }
    categorical_color(sym)
}
