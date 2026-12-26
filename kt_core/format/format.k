// KTrade Core — Price, Volume, Percentage, Tick & Calendar Formatting
// Ported from LuxAlgo/Vela (`src/renderers/native/chrome/ticks.ts` & `src/core/format/`).

namespace kt_format;

import std;
import math;

struct CalendarDate {
    year:   i64 = 1970,
    month:  i64 = 1,
    day:    i64 = 1,
    hour:   i64 = 0,
    minute: i64 = 0,
    second: i64 = 0,
}

// Howard Hinnant's civil-from-days algorithm (exact Gregorian calendar, zero libc dependency)
fn epoch_ms_to_date(epoch_ms: i64, tz_offset_sec: i64 = 0) -> CalendarDate {
    let total_sec = epoch_ms / 1000 + tz_offset_sec;
    var days = total_sec / 86400;
    var rem = total_sec % 86400;
    if rem < 0 {
        rem += 86400;
        days -= 1;
    }
    let hour = rem / 3600;
    let minute = (rem % 3600) / 60;
    let second = rem % 60;

    let z = days + 719468;
    let era = (if z >= 0 { z } else { z - 146096 }) / 146097;
    let doe = z - era * 146097;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    var y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = mp + (if mp < 10 { 3 } else { -9 });
    if m <= 2 { y += 1; }

    CalendarDate {
        year:   y,
        month:  m,
        day:    d,
        hour:   hour,
        minute: minute,
        second: second,
    }
}

fn month_short(m: i64) -> const u8[:] {
    if m == 1  { return "Jan"; }
    if m == 2  { return "Feb"; }
    if m == 3  { return "Mar"; }
    if m == 4  { return "Apr"; }
    if m == 5  { return "May"; }
    if m == 6  { return "Jun"; }
    if m == 7  { return "Jul"; }
    if m == 8  { return "Aug"; }
    if m == 9  { return "Sep"; }
    if m == 10 { return "Oct"; }
    if m == 11 { return "Nov"; }
    if m == 12 { return "Dec"; }
    "Jan"
}

fn append_2d(out: u8[>..]&, v: i64) {
    let x = if v < 0 { 0 } else if v > 99 { v % 100 } else { v };
    out.push(('0' + (x / 10)) as u8);
    out.push(('0' + (x % 10)) as u8);
}

fn append_int(out: u8[>..]&, val: i64, thousands_sep: bool = false) {
    var v = val;
    if v < 0 {
        out.push('-');
        v = -v;
    }
    if v == 0 {
        out.push('0');
        return;
    }
    var digs: u8[32] = [0; 32];
    var n: i64 = 0;
    while v > 0 && n < 32 {
        digs[n] = ('0' + (v % 10)) as u8;
        v /= 10;
        n += 1;
    }
    for i in 0..n {
        let rev = n - 1 - i;
        out.push(digs[rev]);
        if thousands_sep && rev > 0 && (rev % 3) == 0 {
            out.push(',');
        }
    }
}

fn format_fixed(out: u8[>..]&, val: f64, decimals: i32, thousands_sep: bool = false, force_sign: bool = false) {
    if val != val {
        out.append("NaN");
        return;
    }
    let dec = clamp(decimals, 0, 8);
    var v = val;
    if v < 0.0 {
        out.push('-');
        v = -v;
    } else if force_sign {
        out.push('+');
    }

    var mul: f64 = 1.0;
    for _ in 0..dec { mul *= 10.0; }
    let scaled = floor(v * mul + 0.5) as i64;
    let imul = mul as i64;
    let ipart = if dec > 0 { scaled / imul } else { scaled };
    let fpart = if dec > 0 { scaled % imul } else { 0 };

    append_int(out, ipart, thousands_sep);
    if dec > 0 {
        out.push('.');
        var fdigs: u8[10] = [0; 10];
        var f = fpart;
        for i in 0..dec {
            fdigs[dec - 1 - i] = ('0' + (f % 10)) as u8;
            f /= 10;
        }
        for i in 0..dec {
            out.push(fdigs[i]);
        }
    }
}

fn format_price(out: u8[>..]&, val: f64, decimals: i32 = 2, thousands_sep: bool = false) {
    format_fixed(out, val, decimals, thousands_sep, false);
}

fn format_pct(out: u8[>..]&, pct: f64, force_sign: bool = true) {
    format_fixed(out, pct, 2, false, force_sign);
    out.push('%');
}

fn format_compact_vol(out: u8[>..]&, v: f64) {
    let av = abs(v);
    if av >= 1000000000.0 {
        format_fixed(out, v / 1000000000.0, 2, false, false);
        out.push('B');
    } else if av >= 1000000.0 {
        format_fixed(out, v / 1000000.0, 2, false, false);
        out.push('M');
    } else if av >= 1000.0 {
        format_fixed(out, v / 1000.0, 2, false, false);
        out.push('K');
    } else {
        format_fixed(out, v, 0, false, false);
    }
}

fn format_countdown(out: u8[>..]&, remaining_sec: i64) {
    let s = max(0, remaining_sec);
    let h = s / 3600;
    let m = (s % 3600) / 60;
    let sec = s % 60;
    if h > 0 {
        append_int(out, h, false);
        out.push(':');
        append_2d(out, m);
        out.push(':');
        append_2d(out, sec);
    } else {
        append_2d(out, m);
        out.push(':');
        append_2d(out, sec);
    }
}

fn format_clock(out: u8[>..]&, epoch_ms: i64, tz_offset_sec: i64, tz_label: const u8[:]) {
    let d = epoch_ms_to_date(epoch_ms, tz_offset_sec);
    append_2d(out, d.hour);
    out.push(':');
    append_2d(out, d.minute);
    out.push(':');
    append_2d(out, d.second);
    out.append(" (");
    out.append(tz_label);
    out.push(')');
}

fn format_time_tick(out: u8[>..]&, epoch_ms: i64, span_ms: i64, tz_offset_sec: i64, is_day_boundary: bool, is_month_boundary: bool, is_year_boundary: bool) {
    let d = epoch_ms_to_date(epoch_ms, tz_offset_sec);
    if is_year_boundary {
        append_int(out, d.year, false);
        return;
    }
    if span_ms >= 86400000 * 45 {
        if is_month_boundary {
            out.append(month_short(d.month));
        } else {
            out.append(month_short(d.month));
            out.push(' ');
            append_int(out, d.day, false);
        }
        return;
    }
    if span_ms >= 86400000 * 5 {
        out.append(month_short(d.month));
        out.push(' ');
        append_int(out, d.day, false);
        return;
    }
    if is_day_boundary {
        out.append(month_short(d.month));
        out.push(' ');
        append_int(out, d.day, false);
        return;
    }
    append_2d(out, d.hour);
    out.push(':');
    append_2d(out, d.minute);
}

fn format_crosshair_time(out: u8[>..]&, epoch_ms: i64, tz_offset_sec: i64, show_hm: bool) {
    let d = epoch_ms_to_date(epoch_ms, tz_offset_sec);
    append_2d(out, d.day);
    out.push(' ');
    out.append(month_short(d.month));
    out.append(" '");
    append_2d(out, d.year % 100);
    if show_hm {
        out.push(' ');
        append_2d(out, d.hour);
        out.push(':');
        append_2d(out, d.minute);
    }
}

// ── Exact 1/2/5×10^n Nice-Number Price Tick Generator ───────────────────────

fn tick_count_for_height(pane_h: f32) -> i64 {
    let c = floor(clamp(pane_h, 100.0, 800.0) / 50.0 + 0.5) as i64;
    clamp(c, 2, 16)
}

fn nice_price_step(min_v: f64, max_v: f64, target: i64) -> f64 {
    if max_v <= min_v { return 1.0; }
    let t = max(1, target) as f64;
    let raw = (max_v - min_v) / t;
    if raw <= 0.0 { return 1.0; }
    let exp_val = floor(log10(raw));
    let mag = pow(10.0, exp_val);
    let norm = raw / mag;
    let mult = if norm < 1.5 { 1.0 } else if norm < 3.0 { 2.0 } else if norm < 7.0 { 5.0 } else { 10.0 };
    mult * mag
}

fn price_decimals_for_range(min_v: f64, max_v: f64, target: i64) -> i32 {
    if max_v <= min_v { return 2; }
    let step = nice_price_step(min_v, max_v, target);
    if step <= 0.0 { return 2; }
    let d = (-(floor(log10(step)) as i32)) + 1;
    let c = clamp(d, 0, 8);
    if c == 0 { 2 } else { c }
}

fn generate_price_ticks(out: f64[>..]&, min_v: f64, max_v: f64, target: i64, is_log: bool) {
    out.clear();
    if max_v <= min_v { return; }
    if is_log && min_v > 0.0 && (log10(max_v) - log10(min_v)) >= 1.1 {
        let start_e = floor(log10(min_v)) as i64;
        let end_e = ceil(log10(max_v)) as i64;
        let mults: f64[3] = [1.0, 2.0, 5.0];
        for e in start_e..(end_e + 1) {
            let base = pow(10.0, e as f64);
            for m in mults {
                let v = m * base;
                if v >= min_v && v <= max_v {
                    out.push(v);
                }
            }
        }
        return;
    }
    let step = nice_price_step(min_v, max_v, target);
    if step <= 0.0 { return; }
    let start = ceil(min_v / step) * step;
    let count = (floor((max_v - start) / step + 0.000001) as i64) + 1;
    if count <= 0 || count > 256 { return; }
    for i in 0..count {
        out.push(start + (i) * step);
    }
}
