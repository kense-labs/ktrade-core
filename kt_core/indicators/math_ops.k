// KTrade Indicators — Pure Technical Analysis Math Primitives
// Numerical equivalents of LuxAlgo/Vela (`src/core/native-indicators/classics/math.ts`).

namespace kt_ind;

import std;
import math;
import kt_core.model.ohlcv;

const TA_NAN: f64 = -1.797693134862315e307;

fn is_valid_val(v: f64) -> bool {
    v > -1e300 && v < 1e300 && v == v
}

fn extract_close(bars: const kt_model::OHLCV[:], out: f64[>..]&) {
    out.clear();
    for b in bars { out.push(b.close); }
}

fn extract_high(bars: const kt_model::OHLCV[:], out: f64[>..]&) {
    out.clear();
    for b in bars { out.push(b.high); }
}

fn extract_low(bars: const kt_model::OHLCV[:], out: f64[>..]&) {
    out.clear();
    for b in bars { out.push(b.low); }
}

fn extract_hl2(bars: const kt_model::OHLCV[:], out: f64[>..]&) {
    out.clear();
    for b in bars { out.push((b.high + b.low) * 0.5); }
}

fn extract_hlc3(bars: const kt_model::OHLCV[:], out: f64[>..]&) {
    out.clear();
    for b in bars { out.push((b.high + b.low + b.close) / 3.0); }
}

fn extract_ohlc4(bars: const kt_model::OHLCV[:], out: f64[>..]&) {
    out.clear();
    for b in bars { out.push((b.open + b.high + b.low + b.close) * 0.25); }
}

fn extract_volume(bars: const kt_model::OHLCV[:], out: f64[>..]&) {
    out.clear();
    for b in bars { out.push(b.volume); }
}

fn ta_sma(src: const f64[:], period: i64, out: f64[>..]&) {
    out.clear();
    let p = max(1, period);
    var sum: f64 = 0.0;
    var valid_cnt: i64 = 0;
    for i in 0..src.len {
        if is_valid_val(src[i]) { sum += src[i]; valid_cnt += 1; }
        if i >= p {
            if is_valid_val(src[i - p]) { sum -= src[i - p]; valid_cnt -= 1; }
        }
        if i + 1 >= p && valid_cnt == p {
            out.push(sum / (p));
        } else {
            out.push(TA_NAN);
        }
    }
}

fn ta_ema(src: const f64[:], period: i64, out: f64[>..]&) {
    out.clear();
    let p = max(1, period);
    let alpha = 2.0 / ((p + 1) as f64);
    var seeded = false;
    var acc: f64 = 0.0;
    var cnt: i64 = 0;
    var ema: f64 = 0.0;
    for i in 0..src.len {
        let v = src[i];
        if !is_valid_val(v) {
            out.push(TA_NAN);
            continue;
        }
        if !seeded {
            acc += v;
            cnt += 1;
            if cnt == p {
                ema = acc / (p);
                seeded = true;
                out.push(ema);
            } else {
                out.push(TA_NAN);
            }
        } else {
            ema = alpha * v + (1.0 - alpha) * ema;
            out.push(ema);
        }
    }
}

// Wilder's RMA / SMMA
fn ta_rma(src: const f64[:], period: i64, out: f64[>..]&) {
    out.clear();
    let p = max(1, period);
    let alpha = 1.0 / (p as f64);
    var seeded = false;
    var acc: f64 = 0.0;
    var cnt: i64 = 0;
    var rma: f64 = 0.0;
    for i in 0..src.len {
        let v = src[i];
        if !is_valid_val(v) {
            out.push(TA_NAN);
            continue;
        }
        if !seeded {
            acc += v;
            cnt += 1;
            if cnt == p {
                rma = acc / (p);
                seeded = true;
                out.push(rma);
            } else {
                out.push(TA_NAN);
            }
        } else {
            rma = alpha * v + (1.0 - alpha) * rma;
            out.push(rma);
        }
    }
}

fn ta_wma(src: const f64[:], period: i64, out: f64[>..]&) {
    out.clear();
    let p = max(1, period);
    let denom = ((p * (p + 1)) as f64) * 0.5;
    for i in 0..src.len {
        if i + 1 < p {
            out.push(TA_NAN);
            continue;
        }
        var sum: f64 = 0.0;
        var ok = true;
        for k in 0..p {
            let v = src[i - k];
            if !is_valid_val(v) { ok = false; break; }
            sum += v * ((p - k));
        }
        out.push(if ok { sum / denom } else { TA_NAN });
    }
}

fn ta_hma(src: const f64[:], period: i64, out: f64[>..]&) {
    let p = max(2, period);
    var w1: f64[>..] = [];
    var w2: f64[>..] = [];
    ta_wma(src, max(1, p / 2), w1);
    ta_wma(src, p, w2);
    var diff: f64[>..] = [];
    for i in 0..src.len {
        if is_valid_val(w1[i]) && is_valid_val(w2[i]) {
            diff.push(2.0 * w1[i] - w2[i]);
        } else {
            diff.push(TA_NAN);
        }
    }
    let sq = max(1, floor(sqrt(p as f64) + 0.5) as i64);
    ta_wma(diff[..], sq, out);
}

fn ta_dema(src: const f64[:], period: i64, out: f64[>..]&) {
    out.clear();
    var e1: f64[>..] = [];
    var e2: f64[>..] = [];
    ta_ema(src, period, e1);
    ta_ema(e1[..], period, e2);
    for i in 0..src.len {
        if is_valid_val(e1[i]) && is_valid_val(e2[i]) {
            out.push(2.0 * e1[i] - e2[i]);
        } else {
            out.push(TA_NAN);
        }
    }
}

fn ta_tema(src: const f64[:], period: i64, out: f64[>..]&) {
    out.clear();
    var e1: f64[>..] = [];
    var e2: f64[>..] = [];
    var e3: f64[>..] = [];
    ta_ema(src, period, e1);
    ta_ema(e1[..], period, e2);
    ta_ema(e2[..], period, e3);
    for i in 0..src.len {
        if is_valid_val(e1[i]) && is_valid_val(e2[i]) && is_valid_val(e3[i]) {
            out.push(3.0 * e1[i] - 3.0 * e2[i] + e3[i]);
        } else {
            out.push(TA_NAN);
        }
    }
}

fn ta_vwma(bars: const kt_model::OHLCV[:], period: i64, out: f64[>..]&) {
    out.clear();
    let p = max(1, period);
    for i in 0..bars.len {
        if i + 1 < p { out.push(TA_NAN); continue; }
        var pv: f64 = 0.0;
        var vsum: f64 = 0.0;
        for k in 0..p {
            let b = bars[i - k];
            pv += b.close * b.volume;
            vsum += b.volume;
        }
        out.push(if vsum > 0.0 { pv / vsum } else { bars[i].close });
    }
}

fn ta_kama(src: const f64[:], period: i64, out: f64[>..]&) {
    out.clear();
    let p = max(2, period);
    let fast_sc = 2.0 / 3.0;
    let slow_sc = 2.0 / 31.0;
    var cur = if src.len > 0 { src[0] } else { 0.0 };
    for i in 0..src.len {
        if i < p {
            cur = src[i];
            out.push(TA_NAN);
            continue;
        }
        let change = abs(src[i] - src[i - p]);
        var volat: f64 = 0.0;
        for k in 0..p {
            volat += abs(src[i - k] - src[i - k - 1]);
        }
        let er = if volat > 1e-12 { change / volat } else { 0.0 };
        let sc = er * (fast_sc - slow_sc) + slow_sc;
        cur = cur + (sc * sc) * (src[i] - cur);
        out.push(cur);
    }
}

fn ta_stdev(src: const f64[:], period: i64, out: f64[>..]&) {
    out.clear();
    let p = max(1, period);
    for i in 0..src.len {
        if i + 1 < p { out.push(TA_NAN); continue; }
        var mean: f64 = 0.0;
        var ok = true;
        for k in 0..p {
            let v = src[i - k];
            if !is_valid_val(v) { ok = false; break; }
            mean += v;
        }
        if !ok { out.push(TA_NAN); continue; }
        mean /= (p);
        var var_s: f64 = 0.0;
        for k in 0..p {
            let d = src[i - k] - mean;
            var_s += d * d;
        }
        out.push(sqrt(max(0.0, var_s / (p))));
    }
}

fn ta_highest(src: const f64[:], period: i64, out: f64[>..]&) {
    out.clear();
    let p = max(1, period);
    for i in 0..src.len {
        if i + 1 < p { out.push(TA_NAN); continue; }
        var hi = src[i];
        for k in 1..p {
            if src[i - k] > hi { hi = src[i - k]; }
        }
        out.push(hi);
    }
}

fn ta_lowest(src: const f64[:], period: i64, out: f64[>..]&) {
    out.clear();
    let p = max(1, period);
    for i in 0..src.len {
        if i + 1 < p { out.push(TA_NAN); continue; }
        var lo = src[i];
        for k in 1..p {
            if src[i - k] < lo { lo = src[i - k]; }
        }
        out.push(lo);
    }
}

fn ta_tr(bars: const kt_model::OHLCV[:], out: f64[>..]&) {
    out.clear();
    for i in 0..bars.len {
        let b = bars[i];
        if i == 0 {
            out.push(b.high - b.low);
        } else {
            let pc = bars[i - 1].close;
            let r1 = b.high - b.low;
            let r2 = abs(b.high - pc);
            let r3 = abs(b.low - pc);
            out.push(max(r1, max(r2, r3)));
        }
    }
}

fn ta_atr(bars: const kt_model::OHLCV[:], period: i64, out: f64[>..]&) {
    var tr: f64[>..] = [];
    ta_tr(bars, tr);
    ta_rma(tr[..], period, out);
}

fn ta_rsi(src: const f64[:], period: i64, out: f64[>..]&) {
    out.clear();
    if src.len == 0 { return; }
    var gains: f64[>..] = [];
    var losses: f64[>..] = [];
    gains.push(0.0);
    losses.push(0.0);
    for i in 1..src.len {
        let d = src[i] - src[i - 1];
        gains.push(if d > 0.0 { d } else { 0.0 });
        losses.push(if d < 0.0 { -d } else { 0.0 });
    }
    var ag: f64[>..] = [];
    var al: f64[>..] = [];
    ta_rma(gains[..], period, ag);
    ta_rma(losses[..], period, al);
    for i in 0..src.len {
        if !is_valid_val(ag[i]) || !is_valid_val(al[i]) {
            out.push(TA_NAN);
        } else if al[i] <= 1e-12 {
            out.push(100.0);
        } else {
            let rs = ag[i] / al[i];
            out.push(100.0 - 100.0 / (1.0 + rs));
        }
    }
}

fn ta_linreg(src: const f64[:], period: i64, out: f64[>..]&) {
    out.clear();
    let p = max(2, period);
    let pf = p as f64;
    let sum_x = pf * (pf - 1.0) * 0.5;
    let sum_x2 = pf * (pf - 1.0) * (2.0 * pf - 1.0) / 6.0;
    let denom = pf * sum_x2 - sum_x * sum_x;
    for i in 0..src.len {
        if i + 1 < p || abs(denom) < 1e-12 {
            out.push(TA_NAN);
            continue;
        }
        var sum_y: f64 = 0.0;
        var sum_xy: f64 = 0.0;
        for k in 0..p {
            let y = src[i - (p - 1 - k)];
            sum_y += y;
            sum_xy += (k) * y;
        }
        let slope = (pf * sum_xy - sum_x * sum_y) / denom;
        let intercept = (sum_y - slope * sum_x) / pf;
        out.push(intercept + slope * (pf - 1.0));
    }
}

fn ta_vwap(bars: const kt_model::OHLCV[:], out: f64[>..]&) {
    out.clear();
    var cum_pv: f64 = 0.0;
    var cum_v: f64 = 0.0;
    var prev_day: i64 = -1;
    for b in bars {
        let day = b.time / 86400000;
        if day != prev_day {
            cum_pv = 0.0;
            cum_v = 0.0;
            prev_day = day;
        }
        let tp = (b.high + b.low + b.close) / 3.0;
        cum_pv += tp * b.volume;
        cum_v += b.volume;
        out.push(if cum_v > 0.0 { cum_pv / cum_v } else { tp });
    }
}
