// KTrade Core — Orderbook / Liquidity Heatmap Overlay Engine
// Ported from LuxAlgo/Vela (`src/heatmap/`): color ramps (Vela, Inferno, Viridis, Plasma),
// liquidity resting-order bands around swing highs/lows, and RGBA8 GPU texture rasterizer.

namespace kt_heatmap;

import std;
import math;
import kt_core.theme.palette;
import kt_core.model.ohlcv;
import kt_core.orderflow.orderbook;

const MAX_DEPTH_SLICES: i64 = 160;
const DEPTH_SNAP_LEVELS: i64 = 32;

struct DepthSnapshotSlice {
    time_ms: i64 = 0,
    bid_px:  f64[32] = [0.0; 32],
    bid_qty: f32[32] = [0.0; 32],
    bid_n:   i32 = 0,
    ask_px:  f64[32] = [0.0; 32],
    ask_qty: f32[32] = [0.0; 32],
    ask_n:   i32 = 0,
    max_qty: f32 = 0.0,
}

root struct DepthHistoryRing {
    slices:  DepthSnapshotSlice[>..] = [],
    head:    i64 = 0,
    count:   i64 = 0,
    version: u64 = 0,
}

fn depth_ring_next_head(head: i64) -> i64
    requires head >= 0 && head < 160
    ensures result >= 0 && result < 160
    ensures (head + 1 < 160) == (result == head + 1)
    ensures (head == 159) == (result == 0)
{
    if head + 1 < 160 { head + 1 } else { 0 }
}

fn depth_ring_slot_index(count: i64, head: i64, logical_pos: i64) -> i64
    requires count >= 1 && count <= 160
    requires head >= 0 && head < 160
    requires logical_pos >= 0 && logical_pos < count
    ensures result >= 0 && result < 160
{
    if count < 160 {
        return logical_pos;
    }
    let idx = head + logical_pos;
    if idx >= 160 { idx - 160 } else { idx }
}

fn depth_ring_clear(ring: DepthHistoryRing&) {
    ring.slices.clear();
    ring.head = 0;
    ring.count = 0;
    ring.version += 1;
}

fn depth_ring_record(ring: DepthHistoryRing&, ob: const kt_orderflow::OrderBookL2&) {
    if !ob.synced || (ob.bid_count == 0 && ob.ask_count == 0) {
        return;
    }
    var snap = DepthSnapshotSlice { time_ms: ob.timestamp_ms, .. };
    let bn = min(ob.bid_count, DEPTH_SNAP_LEVELS);
    let an = min(ob.ask_count, DEPTH_SNAP_LEVELS);
    var peak: f32 = 0.0;
    for i in 0..bn {
        snap.bid_px[i] = ob.bids[i].price;
        let q = max(0.0, ob.bids[i].qty) as f32;
        snap.bid_qty[i] = q;
        if q > peak { peak = q; }
    }
    for i in 0..an {
        snap.ask_px[i] = ob.asks[i].price;
        let q = max(0.0, ob.asks[i].qty) as f32;
        snap.ask_qty[i] = q;
        if q > peak { peak = q; }
    }
    snap.bid_n = bn as i32;
    snap.ask_n = an as i32;
    snap.max_qty = peak;

    if ring.slices.len < MAX_DEPTH_SLICES {
        ring.slices.push(snap);
        ring.count = ring.slices.len;
        ring.head = if ring.slices.len < MAX_DEPTH_SLICES { ring.slices.len } else { 0 };
    } else {
        ring.slices[ring.head] = snap;
        ring.head = depth_ring_next_head(ring.head);
        ring.count = MAX_DEPTH_SLICES;
    }
    ring.version += 1;
}

fn channel_byte(channel: f32) -> u8 {
    // Quantize in floating point before the checked conversion to RGBA8.
    return floor(clamp(channel, 0.0, 1.0) * 255.0) as u8;
}

enum HeatmapRamp {
    Vela,
    Inferno,
    Viridis,
    Plasma,
}

root struct HeatmapSurface {
    enabled:      bool = false,
    is_live_l2:   bool = false,
    ramp:         HeatmapRamp = HeatmapRamp.Vela,
    opacity:      f32 = 0.65,
    width:        i32 = 160,
    height:       i32 = 96,
    pixels:       u8[>..] = [],
    version:      u64 = 0,
    cache_i0:     i64 = -1,
    cache_i1:     i64 = -1,
    cache_len:    i64 = -1,
    cache_min:    f64 = 0.0,
    cache_max:    f64 = 0.0,
    cache_ramp:   i32 = -1,
    cache_l2_ver: u64 = 0,
}

fn ramp_color(ramp: HeatmapRamp, t_in: f32) -> kt_theme::Rgba {
    let t = clamp(t_in, 0.0, 1.0);
    if t < 0.06 {
        return kt_theme::Rgba { r: 0.0, g: 0.0, b: 0.0, a: 0.0 };
    }
    let alpha = clamp((t - 0.06) / 0.94, 0.0, 1.0);
    match ramp {
        Inferno => {
            let c0 = kt_theme::hex(0x140B34);
            let c1 = kt_theme::hex(0x84206B);
            let c2 = kt_theme::hex(0xE55C30);
            let c3 = kt_theme::hex(0xFCFFA4);
            let c = if t < 0.35 { kt_theme::mix_color(c0, c1, t / 0.35) }
                    else if t < 0.70 { kt_theme::mix_color(c1, c2, (t - 0.35) / 0.35) }
                    else { kt_theme::mix_color(c2, c3, (t - 0.70) / 0.30) };
            kt_theme::with_alpha(c, alpha * 0.88)
        },
        Viridis => {
            let c0 = kt_theme::hex(0x440154);
            let c1 = kt_theme::hex(0x21918C);
            let c2 = kt_theme::hex(0xFDE725);
            let c = if t < 0.55 { kt_theme::mix_color(c0, c1, t / 0.55) }
                    else { kt_theme::mix_color(c1, c2, (t - 0.55) / 0.45) };
            kt_theme::with_alpha(c, alpha * 0.85)
        },
        Plasma => {
            let c0 = kt_theme::hex(0x0D0887);
            let c1 = kt_theme::hex(0xCC4778);
            let c2 = kt_theme::hex(0xF0F921);
            let c = if t < 0.5 { kt_theme::mix_color(c0, c1, t / 0.5) }
                    else { kt_theme::mix_color(c1, c2, (t - 0.5) / 0.5) };
            kt_theme::with_alpha(c, alpha * 0.85)
        },
        Vela => {
            // Vela signature deep blue -> cyan -> bright gold liquidity clusters
            let c0 = kt_theme::hex(0x0F1C3F);
            let c1 = kt_theme::hex(0x1E4ED8);
            let c2 = kt_theme::hex(0x00B4D8);
            let c3 = kt_theme::hex(0xFFD166);
            let c = if t < 0.35 { kt_theme::mix_color(c0, c1, t / 0.35) }
                    else if t < 0.70 { kt_theme::mix_color(c1, c2, (t - 0.35) / 0.35) }
                    else { kt_theme::mix_color(c2, c3, (t - 0.70) / 0.30) };
            kt_theme::with_alpha(c, alpha * 0.86)
        },
    }
}

// Synthesize realistic resting-liquidity bands aligned to the visible bars & price window
fn rebuild_heatmap_texture(
    hm: HeatmapSurface&,
    bars: const kt_model::OHLCV[:],
    i0: i64,
    i1: i64,
    min_p: f64,
    max_p: f64,
) {
    if !hm.enabled || bars.len == 0 || i0 > i1 || max_p <= min_p { return; }
    let ramp_ord: i32 = match hm.ramp { Vela => 0, Inferno => 1, Viridis => 2, Plasma => 3 };
    let w = hm.width as i64;
    let h = hm.height as i64;
    let total_bytes = w * h * 4;
    if hm.pixels.len == total_bytes && hm.cache_i0 == i0 && hm.cache_i1 == i1 && hm.cache_len == bars.len
       && hm.cache_ramp == ramp_ord && abs(hm.cache_min - min_p) < 1e-9 && abs(hm.cache_max - max_p) < 1e-9 {
        return;
    }
    if hm.pixels.len != total_bytes {
        hm.pixels.resize(total_bytes, 0);
    }

    // Identify 6 persistent resting-order liquidity levels around key price bands
    var levels: f64[6] = [0.0; 6];
    var strengths: f32[6] = [0.92, 0.78, 0.85, 0.68, 0.96, 0.74];
    let span = max_p - min_p;
    levels[0] = min_p + span * 0.16;
    levels[1] = min_p + span * 0.31;
    levels[2] = min_p + span * 0.48;
    levels[3] = min_p + span * 0.62;
    levels[4] = min_p + span * 0.79;
    levels[5] = min_p + span * 0.90;

    let vis_n = max(1, i1 - i0 + 1);
    for py in 0..h {
        let price = max_p - ((py as f64) / (h)) * span;
        for px in 0..w {
            let b_idx = clamp(i0 + (px * vis_n) / w, i0, i1);
            let b = bars[b_idx];
            var intensity: f32 = 0.0;

            // Resting horizontal order-book walls (softened if swept by price)
            for k in 0..6 {
                let d_norm = abs(price - levels[k]) / (span * 0.022);
                if d_norm < 3.0 {
                    let g = exp(-(d_norm * d_norm) * 0.8) as f32;
                    let wave = 0.72 + 0.28 * (sin(((px) * 0.06) + ((k) * 1.4)) as f32);
                    intensity = max(intensity, g * strengths[k] * wave);
                }
            }
            // Local orderflow halo right around the candle high/low
            let near_hi = abs(price - b.high) / (span * 0.030);
            let near_lo = abs(price - b.low) / (span * 0.030);
            if near_hi < 2.2 {
                intensity = max(intensity, (exp(-(near_hi * near_hi)) as f32) * 0.42);
            }
            if near_lo < 2.2 {
                intensity = max(intensity, (exp(-(near_lo * near_lo)) as f32) * 0.42);
            }

            // Fade top 14% smoothly so top-left statusline/legend text stays crisp
            let top_fade: f32 = if py < (h / 7) { ((py as f32) / ((h / 7))) } else { 1.0 };
            let col = ramp_color(hm.ramp, intensity * top_fade);
            let off = (py * w + px) * 4;
            hm.pixels[off + 0] = channel_byte(col.r);
            hm.pixels[off + 1] = channel_byte(col.g);
            hm.pixels[off + 2] = channel_byte(col.b);
            hm.pixels[off + 3] = channel_byte(col.a);
        }
    }
    hm.is_live_l2 = false;
    hm.cache_i0 = i0;
    hm.cache_i1 = i1;
    hm.cache_len = bars.len;
    hm.cache_min = min_p;
    hm.cache_max = max_p;
    hm.cache_ramp = ramp_ord;
    hm.cache_l2_ver = 0;
    hm.version += 1;
}

// Rasterize REAL time-series L2 order-book depth history onto the GPU RGBA8 heatmap texture.
// Falls back to synthetic mode (with `is_live_l2 = false`) when no live L2 snapshots exist.
fn rebuild_heatmap_from_l2(
    hm: HeatmapSurface&,
    ring: const DepthHistoryRing&,
    bars: const kt_model::OHLCV[:],
    i0: i64,
    i1: i64,
    min_p: f64,
    max_p: f64,
) {
    if !hm.enabled || max_p <= min_p { return; }
    if ring.count <= 0 || ring.slices.len == 0 {
        rebuild_heatmap_texture(hm, bars, i0, i1, min_p, max_p);
        return;
    }

    let ramp_ord: i32 = match hm.ramp { Vela => 0, Inferno => 1, Viridis => 2, Plasma => 3 };
    let w = hm.width as i64;
    let h = hm.height as i64;
    let total_bytes = w * h * 4;
    if hm.is_live_l2 && hm.pixels.len == total_bytes && hm.cache_l2_ver == ring.version
       && hm.cache_ramp == ramp_ord && abs(hm.cache_min - min_p) < 1e-9 && abs(hm.cache_max - max_p) < 1e-9 {
        return;
    }
    if hm.pixels.len != total_bytes {
        hm.pixels.resize(total_bytes, 0);
    }

    // Compute peak quantity across active L2 history for log-scale normalization
    var global_peak: f32 = 1e-6;
    for s in 0..ring.count {
        let idx = depth_ring_slot_index(ring.count, ring.head, s);
        if ring.slices[idx].max_qty > global_peak {
            global_peak = ring.slices[idx].max_qty;
        }
    }
    let log_denom = max(1e-5, log(1.0 + (global_peak as f64))) as f32;
    let span = max_p - min_p;
    let band_sigma = max(1e-9, (span / h) * 1.35);

    for px in 0..w {
        // Right-aligned live history: newest snapshots sit at the right edge of the chart
        let s_pos = (px * ring.count) / max(1, w);
        let s_clamped = clamp(s_pos, 0, ring.count - 1);
        let ring_idx = depth_ring_slot_index(ring.count, ring.head, s_clamped);
        let snap = ring.slices[ring_idx];

        for py in 0..h {
            let price = max_p - ((py + 0.5) / h) * span;
            var qty_acc: f32 = 0.0;
            for k in 0..(snap.bid_n as i64) {
                let d = abs(price - snap.bid_px[k]) / band_sigma;
                if d < 2.2 {
                    qty_acc += snap.bid_qty[k] * (exp(-(d * d) * 0.65) as f32);
                }
            }
            for k in 0..(snap.ask_n as i64) {
                let d = abs(price - snap.ask_px[k]) / band_sigma;
                if d < 2.2 {
                    qty_acc += snap.ask_qty[k] * (exp(-(d * d) * 0.65) as f32);
                }
            }
            let intensity = clamp((log(1.0 + (qty_acc as f64)) as f32) / log_denom, 0.0, 1.0);
            let top_fade: f32 = if py < (h / 8) { (py as f32) / (h / 8) } else { 1.0 };
            let col = ramp_color(hm.ramp, intensity * top_fade);
            let off = (py * w + px) * 4;
            hm.pixels[off + 0] = channel_byte(col.r);
            hm.pixels[off + 1] = channel_byte(col.g);
            hm.pixels[off + 2] = channel_byte(col.b);
            hm.pixels[off + 3] = channel_byte(col.a);
        }
    }

    hm.is_live_l2 = true;
    hm.cache_i0 = i0;
    hm.cache_i1 = i1;
    hm.cache_len = bars.len;
    hm.cache_min = min_p;
    hm.cache_max = max_p;
    hm.cache_ramp = ramp_ord;
    hm.cache_l2_ver = ring.version;
    hm.version += 1;
}
