// KTrade Indicators — Visible Range Volume Profile (VPVR)
// Exact port of LuxAlgo/Vela (`src/renderers/native/vpvr/profile.ts` & `paintVpvr.ts`).

namespace kt_ind;

import std;
import math;
import kt_core.model.ohlcv;

const VPVR_VA_ALPHA:      f32 = 0.62;
const VPVR_OUTSIDE_ALPHA: f32 = 0.28;
const VPVR_POC_ALPHA:     f32 = 0.90;

struct VpvrRow {
    price: f64 = 0.0,
    up:    f64 = 0.0,
    down:  f64 = 0.0,
}

root struct VpvrProfile {
    valid:     bool = false,
    rows:      VpvrRow[>..] = [],
    row_h:     f64 = 1.0,
    min_price: f64 = 0.0,
    max_total: f64 = 0.0,
    poc:       i64 = 0,
    va_from:   i64 = 0,
    va_to:     i64 = 0,
}

fn build_vpvr_profile(bars: const kt_model::OHLCV[:], i0: i64, i1: i64, row_count: i64, va_frac: f64, out: VpvrProfile&) {
    out.valid = false;
    out.rows.clear();
    if bars.len == 0 { return; }
    let from = clamp(i0, 0, bars.len - 1);
    let to = clamp(i1, 0, bars.len - 1);
    if from > to { return; }

    var min_p: f64 = 1e300;
    var max_p: f64 = -1e300;
    var has_vol = false;
    for i in from..(to + 1) {
        let b = bars[i];
        if b.volume <= 0.0 { continue; }
        has_vol = true;
        if b.low < min_p { min_p = b.low; }
        if b.high > max_p { max_p = b.high; }
    }
    if !has_vol { return; }

    let n = if max_p > min_p { clamp(row_count, 4, 128) } else { 1 };
    let row_h = if max_p > min_p { (max_p - min_p) / (n) } else { 1.0 };
    for k in 0..n {
        out.rows.push(VpvrRow { price: min_p + (k) * row_h, up: 0.0, down: 0.0 });
    }

    for i in from..(to + 1) {
        let b = bars[i];
        if b.volume <= 0.0 { continue; }
        let is_up = b.close >= b.open;
        let span = b.high - b.low;
        if span <= 0.0 {
            let k = clamp((floor((b.low - min_p) / row_h)) as i64, 0, n - 1);
            if is_up { out.rows[k].up += b.volume; } else { out.rows[k].down += b.volume; }
            continue;
        }
        let k0 = clamp((floor((b.low - min_p) / row_h)) as i64, 0, n - 1);
        let k1 = clamp((floor((b.high - min_p) / row_h - 1e-9)) as i64, 0, n - 1);
        for k in k0..(k1 + 1) {
            let rbot = min_p + (k) * row_h;
            let overlap = min(b.high, rbot + row_h) - max(b.low, rbot);
            if overlap > 0.0 {
                let share = b.volume * (overlap / span);
                if is_up { out.rows[k].up += share; } else { out.rows[k].down += share; }
            }
        }
    }

    var total: f64 = 0.0;
    var max_tot: f64 = 0.0;
    var poc: i64 = 0;
    for k in 0..n {
        let t = out.rows[k].up + out.rows[k].down;
        total += t;
        if t > max_tot {
            max_tot = t;
            poc = k;
        }
    }
    if max_tot <= 0.0 { return; }

    let target = total * clamp(va_frac, 0.0, 1.0);
    var va_from = poc;
    var va_to = poc;
    var acc = max_tot;
    while acc < target && (va_from > 0 || va_to < n - 1) {
        let below = if va_from > 0 { out.rows[va_from - 1].up + out.rows[va_from - 1].down } else { -1.0 };
        let above = if va_to < n - 1 { out.rows[va_to + 1].up + out.rows[va_to + 1].down } else { -1.0 };
        if above > below {
            va_to += 1;
            acc += above;
        } else {
            va_from -= 1;
            acc += below;
        }
    }

    out.valid = true;
    out.row_h = row_h;
    out.min_price = min_p;
    out.max_total = max_tot;
    out.poc = poc;
    out.va_from = va_from;
    out.va_to = va_to;
}
