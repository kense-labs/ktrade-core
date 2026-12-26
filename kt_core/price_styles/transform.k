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
            time:          b.time,
            open:          ha_open,
            high:          ha_high,
            low:           ha_low,
            close:         ha_close,
            volume:        b.volume,
            taker_buy_vol: b.taker_buy_vol,
            trade_count:   b.trade_count,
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
        time:          raw.time,
        open:          ha_open,
        high:          ha_high,
        low:           ha_low,
        close:         ha_close,
        volume:        raw.volume,
        taker_buy_vol: raw.taker_buy_vol,
        trade_count:   raw.trade_count,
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

// Compute an automatic price brick/range size using mean recent bar range.
fn auto_activity_step(raw: const kt_model::OHLCV[:], scale: f64) -> f64 {
    if raw.len == 0 { return 1.0; }
    let take = min(raw.len, 50);
    let start = raw.len - take;
    var sum_r: f64 = 0.0;
    for i in start..raw.len {
        sum_r += max(0.0, raw[i].high - raw[i].low);
    }
    let avg_r = sum_r / take;
    max(raw[raw.len - 1].close * 0.0005, avg_r * scale)
}

// Non-time Renko bricks (filters sideways time noise; capped at 4000 bricks).
fn build_renko_bars(raw: const kt_model::OHLCV[:], brick_size_in: f64, dst: kt_model::OHLCV[>..]&) {
    dst.clear();
    if raw.len == 0 { return; }
    let brick = if brick_size_in > 1e-12 { brick_size_in } else { auto_activity_step(raw, 0.75) };
    if brick <= 1e-12 { return; }

    var anchor = floor(raw[0].close / brick) * brick;
    var acc_vol: f64 = 0.0;
    var acc_buy: f64 = 0.0;
    var acc_cnt: i64 = 0;

    for i in 0..raw.len {
        let b = raw[i];
        acc_vol += max(0.0, b.volume);
        acc_buy += clamp(b.taker_buy_vol, 0.0, max(0.0, b.volume));
        acc_cnt += max(0, b.trade_count);

        var emitted: i64 = 0;
        while b.close >= anchor + brick && dst.len < 4000 && emitted < 32 {
            let next_c = anchor + brick;
            dst.push(kt_model::OHLCV {
                time:          b.time + emitted,
                open:          anchor,
                high:          next_c,
                low:           anchor,
                close:         next_c,
                volume:        acc_vol,
                taker_buy_vol: acc_buy,
                trade_count:   acc_cnt,
            });
            anchor = next_c;
            acc_vol = 0.0;
            acc_buy = 0.0;
            acc_cnt = 0;
            emitted += 1;
        }
        while b.close <= anchor - brick && dst.len < 4000 && emitted < 32 {
            let next_c = anchor - brick;
            dst.push(kt_model::OHLCV {
                time:          b.time + emitted,
                open:          anchor,
                high:          anchor,
                low:           next_c,
                close:         next_c,
                volume:        acc_vol,
                taker_buy_vol: acc_buy,
                trade_count:   acc_cnt,
            });
            anchor = next_c;
            acc_vol = 0.0;
            acc_buy = 0.0;
            acc_cnt = 0;
            emitted += 1;
        }
    }
    if dst.len == 0 {
        dst.push(raw[raw.len - 1]);
    }
}

// Non-time Range Bars (each bar spans a constant high - low price range).
fn build_range_bars(raw: const kt_model::OHLCV[:], range_in: f64, dst: kt_model::OHLCV[>..]&) {
    dst.clear();
    if raw.len == 0 { return; }
    let r_step = if range_in > 1e-12 { range_in } else { auto_activity_step(raw, 1.15) };
    var cur = raw[0];
    for i in 1..raw.len {
        let b = raw[i];
        if b.high > cur.high { cur.high = b.high; }
        if b.low  < cur.low  { cur.low  = b.low; }
        cur.close = b.close;
        cur.volume += max(0.0, b.volume);
        cur.taker_buy_vol += clamp(b.taker_buy_vol, 0.0, max(0.0, b.volume));
        cur.trade_count += max(0, b.trade_count);
        if (cur.high - cur.low) >= r_step {
            dst.push(cur);
            cur = kt_model::OHLCV {
                time:          b.time,
                open:          b.close,
                high:          b.close,
                low:           b.close,
                close:         b.close,
                volume:        0.0,
                taker_buy_vol: 0.0,
                trade_count:   0,
            };
        }
    }
    if cur.volume > 0.0 || dst.len == 0 {
        dst.push(cur);
    }
}

// Non-time Volume Bars (closes a bar once cumulative traded volume meets bucket threshold).
fn build_volume_bars(raw: const kt_model::OHLCV[:], vol_bucket_in: f64, dst: kt_model::OHLCV[>..]&) {
    dst.clear();
    if raw.len == 0 { return; }
    var bucket = vol_bucket_in;
    if bucket <= 1e-12 {
        var sum_v: f64 = 0.0;
        for i in 0..raw.len { sum_v += max(0.0, raw[i].volume); }
        bucket = max(1.0, (sum_v / raw.len) * 1.5);
    }
    var cur = raw[0];
    var has_open = true;
    for i in 1..raw.len {
        let b = raw[i];
        if !has_open {
            cur = b;
            has_open = true;
        } else {
            if b.high > cur.high { cur.high = b.high; }
            if b.low  < cur.low  { cur.low  = b.low; }
            cur.close = b.close;
            cur.volume += max(0.0, b.volume);
            cur.taker_buy_vol += clamp(b.taker_buy_vol, 0.0, max(0.0, b.volume));
            cur.trade_count += max(0, b.trade_count);
        }
        if cur.volume >= bucket {
            dst.push(cur);
            has_open = false;
        }
    }
    if has_open {
        dst.push(cur);
    }
}

// Return display bars for the requested price style (Heikin-Ashi / Renko / Range / Volume transforms; others copy)
fn resolve_display_bars(style: kt_model::PriceStyle, raw: const kt_model::OHLCV[:], out: kt_model::OHLCV[>..]&) {
    match style {
        HeikinAshi => {
            heikin_ashi_full(raw, out);
        },
        Renko => {
            build_renko_bars(raw, 0.0, out);
        },
        RangeBars => {
            build_range_bars(raw, 0.0, out);
        },
        VolumeBars => {
            build_volume_bars(raw, 0.0, out);
        },
        _ => {
            out.clear();
            for i in 0..raw.len {
                out.push(raw[i]);
            }
        },
    }
}
