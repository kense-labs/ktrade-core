// KTrade Core — Price Style Bar Transforms & Candle LOD
// Ported from LuxAlgo/Vela (`src/core/price-styles/heikin-ashi.ts` & `candle-lod.ts`).

namespace kt_styles;

import std;
import math;
import kt_core.model.ohlcv;

// Full Heikin-Ashi transformation (pure)
fn heikin_ashi_full(src: const kt_model::OHLCV[:], dst: kt_model::OHLCV[>..]&) {
    dst.clear();
    if src.len == 0 { return; }
    var prev_open = (src[0].open + src[0].close) * 0.5;
    var prev_close = (src[0].open + src[0].high + src[0].low + src[0].close) * 0.25;
    for i in 0..src.len {
        let b = src[i];
        let ha_close = (b.open + b.high + b.low + b.close) * 0.25;
        let ha_open = if i == 0 { (b.open + b.close) * 0.5 } else { (prev_open + prev_close) * 0.5 };
        let ha_high = max(b.high, max(ha_open, ha_close));
        let ha_low = min(b.low, min(ha_open, ha_close));
        dst.push(kt_model::OHLCV {
            time:   b.time,
            open:   ha_open,
            high:   ha_high,
            low:    ha_low,
            close:  ha_close,
            volume: b.volume,
        });
        prev_open = ha_open;
        prev_close = ha_close;
    }
}

// Incremental Heikin-Ashi update for the latest bar
fn heikin_ashi_next(prev_ha: kt_model::OHLCV, raw: kt_model::OHLCV) -> kt_model::OHLCV {
    let ha_close = (raw.open + raw.high + raw.low + raw.close) * 0.25;
    let ha_open = (prev_ha.open + prev_ha.close) * 0.5;
    let ha_high = max(raw.high, max(ha_open, ha_close));
    let ha_low = min(raw.low, min(ha_open, ha_close));
    kt_model::OHLCV {
        time:   raw.time,
        open:   ha_open,
        high:   ha_high,
        low:    ha_low,
        close:  ha_close,
        volume: raw.volume,
    }
}

// Compute candle body width in logical pixels matching Vela's bodySpacing curve
fn candle_body_width(body_spacing: f32) -> f32 {
    if body_spacing <= 1.2 { return 1.0; }
    if body_spacing <= 2.5 { return max(1.0, body_spacing - 0.6); }
    let raw = body_spacing * 0.72;
    let snapped = floor(raw);
    // Keep odd width when >= 3 so 1px centered wick aligns cleanly without subpixel blur
    if snapped >= 3.0 && ((snapped as i64) % 2 == 0) {
        return snapped - 1.0;
    }
    max(1.0, snapped)
}

// Return display bars for the requested price style (Heikin-Ashi transforms; others copy/reference)
fn resolve_display_bars(style: kt_model::PriceStyle, raw: const kt_model::OHLCV[:], out: kt_model::OHLCV[>..]&) {
    match style {
        HeikinAshi => {
            heikin_ashi_full(raw, out);
        },
        _ => {
            out.clear();
            for i in 0..raw.len {
                out.push(raw[i]);
            }
        },
    }
}
