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
