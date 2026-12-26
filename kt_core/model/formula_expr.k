// KTrade Core — Synthetic Formula / Ratio / Spread Chart Engine (P3)
// Parses binary instrument formulas (`ETHUSDT/BTCUSDT`, `NVDA/SPY`, `BTC-PERP-BTCUSDT`)
// and inner-joins OHLCV bars on strictly ascending timestamps with verified pointer bounds.

namespace kt_model;

import std;
import math;
import .ohlcv;

const FORMULA_OP_NONE: i32 = 0;
const FORMULA_OP_DIV:  i32 = 1; // A / B (Ratio)
const FORMULA_OP_SUB:  i32 = 2; // A - B (Spread / Basis)
const FORMULA_OP_ADD:  i32 = 3; // A + B (Basket sum)
const FORMULA_OP_MUL:  i32 = 4; // A * B (Product)

struct FormulaSpec {
    valid:   bool = false,
    op:      i32 = FORMULA_OP_NONE,
    lhs:     u8[..32] = "",
    rhs:     u8[..32] = "",
    display: u8[..64] = "",
}

// Formally verified formula operator range check (`k verify --solver builtin`).
fn formula_op_valid(op: i32) -> bool
    ensures bounded: !result || (op >= 1 && op <= 4)
    ensures complete: !(op >= 1 && op <= 4) || result
{
    op >= 1 && op <= 4
}

// Formally verified monotonic two-pointer join step:
//   0 = match (advance both), 1 = advance A, 2 = advance B, -1 = exhausted.
fn formula_join_step(ta: i64, tb: i64, ia: i64, ib: i64, len_a: i64, len_b: i64) -> i32
    requires ia >= 0 && ib >= 0 && len_a >= 0 && len_b >= 0
    ensures result >= -1 && result <= 2
    ensures !(ia >= len_a || ib >= len_b) || (result == -1)
    ensures !(ia < len_a && ib < len_b && ta == tb) || (result == 0)
    ensures !(ia < len_a && ib < len_b && ta < tb) || (result == 1)
    ensures !(ia < len_a && ib < len_b && ta > tb) || (result == 2)
{
    if ia >= len_a || ib >= len_b { return -1; }
    if ta == tb { return 0; }
    if ta < tb { return 1; }
    2
}

fn trim_formula_slice(s: const u8[:]) -> const u8[:] {
    var a: i64 = 0;
    var b = s.len;
    while a < b && (s[a] == ' ' || s[a] == '\t') { a += 1; }
    while b > a && (s[b - 1] == ' ' || s[b - 1] == '\t') { b -= 1; }
    s[a..b]
}

fn is_known_hyphen_suffix(rhs: const u8[:]) -> bool {
    rhs == "PERP" || rhs == "USD" || rhs == "USDT" || rhs == "USDC" || rhs == "EUR" || rhs == "JPY" || rhs == "GBP"
}

// Parse binary symbol formula (`A/B`, `A-B`, `A+B`, `A*B`) without misclassifying `BTC-USD` or `BTC-PERP`.
fn parse_formula_expr(raw: const u8[:]) -> FormulaSpec {
    var spec = FormulaSpec { .. };
    let t = trim_formula_slice(raw);
    if t.len < 3 { return spec; }

    var op_pos: i64 = -1;
    var op: i32 = FORMULA_OP_NONE;
    for i in 1..(t.len - 1) {
        let c = t[i];
        if c == '/' { op_pos = i; op = FORMULA_OP_DIV; break; }
        if c == '+' { op_pos = i; op = FORMULA_OP_ADD; break; }
        if c == '*' { op_pos = i; op = FORMULA_OP_MUL; break; }
    }
    if op_pos < 0 {
        // Handle `-` carefully: prefer spaced ` - `, or last `-` whose RHS is a full symbol (not `-PERP`/`-USD`)
        var last_dash: i64 = -1;
        for i in 1..(t.len - 1) {
            if t[i] == '-' {
                if t[i - 1] == ' ' || t[i + 1] == ' ' {
                    op_pos = i;
                    op = FORMULA_OP_SUB;
                    break;
                }
                last_dash = i;
            }
        }
        if op_pos < 0 && last_dash > 0 {
            let rhs_cand = trim_formula_slice(t[(last_dash + 1)..t.len]);
            if rhs_cand.len >= 3 && !is_known_hyphen_suffix(rhs_cand) {
                op_pos = last_dash;
                op = FORMULA_OP_SUB;
            }
        }
    }

    if op_pos <= 0 || !formula_op_valid(op) { return spec; }
    let l = trim_formula_slice(t[0..op_pos]);
    let r = trim_formula_slice(t[(op_pos + 1)..t.len]);
    if l.len == 0 || r.len == 0 || l.len > 31 || r.len > 31 { return spec; }

    spec.valid = true;
    spec.op = op;
    copy_str32(spec.lhs, l);
    copy_str32(spec.rhs, r);
    let op_ch: u8 = if op == FORMULA_OP_DIV { '/' }
                    else if op == FORMULA_OP_SUB { '-' }
                    else if op == FORMULA_OP_ADD { '+' }
                    else { '*' };
    spec.display.append(l);
    spec.display.push(op_ch);
    spec.display.append(r);
    spec
}

fn is_formula_symbol(raw: const u8[:]) -> bool {
    parse_formula_expr(raw).valid
}

fn apply_formula_scalar(a: f64, b: f64, op: i32) -> f64, bool {
    if !is_finite(a) || !is_finite(b) { return 0.0, false; }
    if op == FORMULA_OP_DIV {
        if abs(b) <= 1e-12 { return 0.0, false; }
        return a / b, true;
    }
    if op == FORMULA_OP_SUB { return a - b, true; }
    if op == FORMULA_OP_ADD { return a + b, true; }
    if op == FORMULA_OP_MUL { return a * b, true; }
    return 0.0, false;
}

// Inner-join two strictly ascending OHLCV series by timestamp and evaluate binary formula bar-by-bar.
fn synthesize_formula_bars(
    a: const OHLCV[:],
    b: const OHLCV[:],
    op: i32,
    out: OHLCV[>..]&,
) {
    out.clear();
    if !formula_op_valid(op) || a.len == 0 || b.len == 0 { return; }

    var ia: i64 = 0;
    var ib: i64 = 0;
    while ia < a.len && ib < b.len {
        let step = formula_join_step(a[ia].time, b[ib].time, ia, ib, a.len, b.len);
        if step < 0 { break; }
        if step == 1 { ia += 1; continue; }
        if step == 2 { ib += 1; continue; }

        let ba = a[ia];
        let bb = b[ib];
        let ov, ook = apply_formula_scalar(ba.open, bb.open, op);
        let hv, hok = apply_formula_scalar(ba.high, bb.high, op);
        let lv, lok = apply_formula_scalar(ba.low, bb.low, op);
        let cv, cok = apply_formula_scalar(ba.close, bb.close, op);
        if ook && hok && lok && cok && is_finite(ov) && is_finite(hv) && is_finite(lv) && is_finite(cv) {
            let hi = max(max(ov, cv), max(hv, lv));
            let lo = min(min(ov, cv), min(hv, lv));
            out.push(OHLCV {
                time: ba.time,
                open: ov,
                high: hi,
                low: lo,
                close: cv,
                volume: min(ba.volume, bb.volume),
                taker_buy_vol: 0.0,
                trade_count: min(ba.trade_count, bb.trade_count),
            });
        }
        ia += 1;
        ib += 1;
    }
}

// ── P5 N-Leg Weighted Synthetic Factor Basket Engine (up to 4 legs) ──
// Examples: "0.5*NVDA + 0.5*AMD - SPY", "ETHUSDT - 0.90*BTCUSDT", "0.4*BTCUSDT + 0.4*ETHUSDT + 0.2*SOLUSDT"

struct BasketLeg {
    symbol: u8[..32] = "",
    weight: f64 = 1.0,
}

struct BasketSpec {
    valid:     bool = false,
    leg_count: i64 = 0,
    legs:      BasketLeg[4] = [BasketLeg { .. }; 4],
    display:   u8[..96] = "",
}

fn basket_leg_count_valid(n: i64) -> bool
    ensures valid: result == (n >= 2 && n <= 4)
{
    n >= 2 && n <= 4
}

fn parse_pos_f64_simple(s: const u8[:]) -> f64, bool {
    let t = trim_formula_slice(s);
    if t.len == 0 { return 0.0, false; }
    var int_p: f64 = 0.0;
    var frac_p: f64 = 0.0;
    var frac_d: f64 = 1.0;
    var in_f = false;
    var digits: i64 = 0;
    for c in t {
        if c == '.' && !in_f { in_f = true; continue; }
        if c < '0' || c > '9' { return 0.0, false; }
        digits += 1;
        let dv = (c - '0') as f64;
        if in_f { frac_d *= 10.0; frac_p += dv / frac_d; }
        else { int_p = int_p * 10.0 + dv; }
    }
    if digits == 0 { return 0.0, false; }
    return int_p + frac_p, true;
}

// Parse weighted multi-leg basket expressions (>= 3 legs OR explicit scalar `w*SYM` term).
// Leaves binary unweighted `A/B`, `A-B`, `A+B`, `A*B` untouched for `parse_formula_expr`.
fn parse_basket_expr(raw: const u8[:]) -> BasketSpec {
    var spec = BasketSpec { .. };
    let t = trim_formula_slice(raw);
    if t.len < 5 { return spec; }
    for c in t { if c == '/' { return spec; } }

    var legs: BasketLeg[4] = [BasketLeg { .. }; 4];
    var lc: i64 = 0;
    var has_scalar_weight = false;

    var pos: i64 = 0;
    var sign: f64 = 1.0;
    while pos < t.len && lc < 4 {
        while pos < t.len && (t[pos] == ' ' || t[pos] == '\t') { pos += 1; }
        if pos >= t.len { break; }
        if t[pos] == '+' { sign = 1.0; pos += 1; continue; }
        if t[pos] == '-' && lc > 0 { sign = -1.0; pos += 1; continue; }
        if t[pos] == '-' && lc == 0 { sign = -1.0; pos += 1; }

        let start = pos;
        var end = pos;
        while end < t.len {
            let ch = t[end];
            if ch == '+' { break; }
            if ch == '-' && end > start {
                if t[end - 1] == ' ' || (end + 1 < t.len && t[end + 1] == ' ') { break; }
                var nxt = end + 1;
                while nxt < t.len && t[nxt] != '+' && t[nxt] != '-' && t[nxt] != ' ' { nxt += 1; }
                let suf = t[(end + 1)..nxt];
                if !is_known_hyphen_suffix(suf) { break; }
            }
            end += 1;
        }
        let term = trim_formula_slice(t[start..end]);
        pos = end;
        if term.len == 0 { return BasketSpec { .. }; }

        var star: i64 = -1;
        for k in 0..term.len { if term[k] == '*' { star = k; break; } }
        var w = sign;
        var sym_s = term;
        if star > 0 && star + 1 < term.len {
            let wv, wok = parse_pos_f64_simple(term[0..star]);
            if wok && wv > 0.0 {
                w = sign * wv;
                sym_s = trim_formula_slice(term[(star + 1)..term.len]);
                has_scalar_weight = true;
            }
        }
        if sym_s.len == 0 || sym_s.len > 31 { return BasketSpec { .. }; }
        var lg = BasketLeg { weight: w, .. };
        copy_str32(lg.symbol, sym_s);
        legs[lc] = lg;
        lc += 1;
        sign = 1.0;
    }

    if pos < t.len { return BasketSpec { .. }; }
    if !basket_leg_count_valid(lc) { return BasketSpec { .. }; }
    if lc == 2 && !has_scalar_weight { return BasketSpec { .. }; }

    spec.valid = true;
    spec.leg_count = lc;
    for i in 0..lc { spec.legs[i] = legs[i]; }
    spec.display.append(t[0..min(t.len, 96)]);
    spec
}

fn is_basket_symbol(raw: const u8[:]) -> bool {
    parse_basket_expr(raw).valid
}

// Strict N-pointer ascending timestamp inner-join synthesis of 2..4 weighted OHLCV legs.
fn synthesize_basket_bars(
    bars_flat: const OHLCV[:],
    offsets: const i64[:],
    lens: const i64[:],
    weights: const f64[:],
    out: OHLCV[>..]&,
) {
    out.clear();
    let m = min(4, min(offsets.len, min(lens.len, weights.len)));
    if !basket_leg_count_valid(m) { return; }
    var idx: i64[4] = [0; 4];

    loop {
        var max_t: i64 = -1;
        var all_eq = true;
        var first_t: i64 = 0;
        for a in 0..m {
            if idx[a] >= lens[a] { return; }
            let ta = bars_flat[offsets[a] + idx[a]].time;
            if a == 0 { first_t = ta; max_t = ta; }
            else {
                if ta != first_t { all_eq = false; }
                if ta > max_t { max_t = ta; }
            }
        }
        if !all_eq {
            for a in 0..m {
                while idx[a] < lens[a] && bars_flat[offsets[a] + idx[a]].time < max_t {
                    idx[a] += 1;
                }
            }
            continue;
        }
        var vo: f64 = 0.0; var vh: f64 = 0.0; var vl: f64 = 0.0; var vc: f64 = 0.0;
        var vmin_vol: f64 = 1e30;
        for a in 0..m {
            let b = bars_flat[offsets[a] + idx[a]];
            let w = weights[a];
            vo += w * b.open;
            vh += w * (if w >= 0.0 { b.high } else { b.low });
            vl += w * (if w >= 0.0 { b.low } else { b.high });
            vc += w * b.close;
            if b.volume < vmin_vol { vmin_vol = b.volume; }
            idx[a] += 1;
        }
        let hi = max(max(vo, vc), max(vh, vl));
        let lo = min(min(vo, vc), min(vh, vl));
        out.push(OHLCV { time: first_t, open: vo, high: hi, low: lo, close: vc, volume: vmin_vol, .. });
    }
}
