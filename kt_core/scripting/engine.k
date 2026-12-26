// KTrade Core — Pure-K Pine-Subset Scripting & Strategy Backtest Engine
// Supports:
//   indicator("Title", overlay=true|false)
//   strategy("Title", overlay=true|false)
//   x = input.int(9, "Fast EMA") / input.float(2.0, "Mult")
//   v = expr   (series & scalar variables, +, -, *, /, >, <, >=, <=, cond ? a : b)
//   ta.sma / ema / rma / wma / hma / dema / tema / kama / rsi / stdev / highest / lowest / linreg / atr / vwap
//   ta.crossover(a, b) / ta.crossunder(a, b)
//   plot(expr, title="...", color=..., linewidth=2)
//   hline(70, color=...)
//   strategy.entry("Long", strategy.long|strategy.short, when=expr)
//   strategy.close("Long", when=expr) / strategy.close_all(when=expr)
// Returns structured line-number diagnostics and transactional rollback on error.

namespace kt_script;

import std;
import math;
import kt_core.theme.palette;
import kt_core.model.ohlcv;
import kt_core.indicators.math_ops;
import kt_core.indicators.catalog;
import kt_core.orderflow.footprint;
import kt_core.data.bar_store;
import kt_core.backtest.simulator;

const MAX_PINE_VARS:  i64 = 64;
const MAX_PINE_BYTES: i64 = 16384;
const MAX_PINE_LINES: i64 = 256;
const MAX_PINE_BARS:  i64 = 10000;
const MAX_PINE_PLOTS: i64 = 16;

struct PineLimits {
    max_bytes: i64 = MAX_PINE_BYTES,
    max_lines: i64 = MAX_PINE_LINES,
    max_bars:  i64 = MAX_PINE_BARS,
    max_plots: i64 = MAX_PINE_PLOTS,
}

fn pine_budget_ok(src_bytes: i64, bar_count: i64, max_bytes: i64, max_bars: i64) -> bool
    requires positive_caps: max_bytes >= 1 && max_bytes <= 65536 && max_bars >= 1 && max_bars <= 100000
    ensures reject_empty_or_oversize: !result || (src_bytes >= 1 && src_bytes <= max_bytes)
    ensures reject_bars_out_of_range: !result || (bar_count >= 1 && bar_count <= max_bars)
    ensures complete: !(src_bytes >= 1 && src_bytes <= max_bytes && bar_count >= 1 && bar_count <= max_bars) || result
{
    return src_bytes >= 1 && src_bytes <= max_bytes && bar_count >= 1 && bar_count <= max_bars;
}

fn pine_line_allowed(line_num: i64, max_lines: i64) -> bool
    requires valid_cap: max_lines >= 1 && max_lines <= 1024
    ensures bounded: !result || (line_num >= 1 && line_num <= max_lines)
    ensures complete: !(line_num >= 1 && line_num <= max_lines) || result
{
    return line_num >= 1 && line_num <= max_lines;
}

fn pine_plot_allowed(plot_count: i64, max_plots: i64) -> bool
    requires valid_cap: max_plots >= 1 && max_plots <= 32
    ensures bounded: !result || (plot_count >= 0 && plot_count < max_plots)
    ensures complete: !(plot_count >= 0 && plot_count < max_plots) || result
{
    return plot_count >= 0 && plot_count < max_plots;
}

struct ScriptDiag {
    ok:       bool = true,
    line_num: i64 = 0,
    message:  u8[..128] = "",
}

struct PineInputSpec {
    name:   u8[..24] = "",
    title:  u8[..40] = "",
    value:  f64 = 0.0,
    is_int: bool = true,
}

struct BacktestReport {
    is_strategy:      bool = false,
    total_trades:     i64 = 0,
    wins:             i64 = 0,
    losses:           i64 = 0,
    win_rate_pct:     f64 = 0.0,
    net_pnl_pct:      f64 = 0.0,
    max_drawdown_pct: f64 = 0.0,
    profit_factor:    f64 = 0.0,
    final_equity:     f64 = 10000.0,
}

struct PineVarSlot {
    name:      u8[..24] = "",
    is_scalar: bool = false,
    scalar:    f64 = 0.0,
    pool_off:  i64 = 0,
}

root struct PineEnv {
    vars:       PineVarSlot[64] = [PineVarSlot { .. }; 64],
    var_count:  i64 = 0,
    var_pool:   f64[>..] = [],
}

fn env_find(env: const PineEnv&, name: const u8[:]) -> i64 {
    for i in 0..env.var_count {
        if env.vars[i].name[..] == name { return i; }
    }
    -1
}

fn is_ident_char(c: u8) -> bool {
    (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_'
}

fn is_valid_ident(s: const u8[:]) -> bool {
    if s.len == 0 || s.len > 24 { return false; }
    let c0 = s[0];
    if !((c0 >= 'a' && c0 <= 'z') || (c0 >= 'A' && c0 <= 'Z') || c0 == '_') { return false; }
    for i in 1..s.len {
        if !is_ident_char(s[i]) { return false; }
    }
    true
}

fn trim_span(s: const u8[:]) -> const u8[:] {
    var a: i64 = 0;
    var b = s.len;
    while a < b && (s[a] == ' ' || s[a] == '\t' || s[a] == '\r') { a += 1; }
    while b > a && (s[b - 1] == ' ' || s[b - 1] == '\t' || s[b - 1] == '\r') { b -= 1; }
    s[a..b]
}

fn find_char_outside_parens(s: const u8[:], ch: u8, start: i64 = 0) -> i64 {
    var depth: i64 = 0;
    var in_str = false;
    for i in start..s.len {
        let c = s[i];
        if c == '"' { in_str = !in_str; }
        else if !in_str {
            if c == '(' { depth += 1; }
            else if c == ')' { depth -= 1; }
            else if c == ch && depth == 0 { return i; }
        }
    }
    -1
}

fn parse_simple_f64(s: const u8[:]) -> f64, bool {
    let t = trim_span(s);
    if t.len == 0 { return 0.0, false; }
    var i: i64 = 0;
    var neg = false;
    if t[0] == '-' { neg = true; i = 1; }
    else if t[0] == '+' { i = 1; }
    var val: f64 = 0.0;
    var has_d = false;
    while i < t.len && t[i] >= '0' && t[i] <= '9' {
        val = val * 10.0 + ((t[i] - '0'));
        has_d = true;
        i += 1;
    }
    if i < t.len && t[i] == '.' {
        i += 1;
        var frac: f64 = 0.1;
        while i < t.len && t[i] >= '0' && t[i] <= '9' {
            val += ((t[i] - '0')) * frac;
            frac *= 0.1;
            has_d = true;
            i += 1;
        }
    }
    if !has_d || i != t.len || !is_finite(val) { return 0.0, false; }
    return if neg { -val } else { val }, true;
}

fn eval_scalar_const(s: const u8[:], env: const PineEnv&) -> f64, bool {
    let t = trim_span(s);
    let num, ok = parse_simple_f64(t);
    if ok { return num, true; }
    let vi = env_find(env, t);
    if vi >= 0 && env.vars[vi].is_scalar {
        return env.vars[vi].scalar, true;
    }
    return 0.0, false;
}

// TA periods are positive integers. A signed 32-bit limit keeps the WMA
// denominator p * (p + 1) representable before conversion to floating point.
fn eval_period(s: const u8[:], env: const PineEnv&) -> i64, bool {
    let p, ok = eval_scalar_const(s, env);
    if !ok || !is_finite(p) || p < 1.0 || p > 2147483647.0 || floor(p) != p { return 0, false; }
    return p as i64, true;
}

fn hex_nibble(c: u8) -> i64 {
    if c >= '0' && c <= '9' { return (c - '0') as i64; }
    if c >= 'a' && c <= 'f' { return 10 + ((c - 'a') as i64); }
    if c >= 'A' && c <= 'F' { return 10 + ((c - 'A') as i64); }
    -1
}

fn parse_pine_color(s: const u8[:], fallback: kt_theme::Rgba) -> kt_theme::Rgba {
    let t = trim_span(s);
    if t == "color.orange" { return kt_theme::hex(0xFF9800); }
    if t == "color.blue"   { return kt_theme::hex(0x2962FF); }
    if t == "color.green"  || t == "color.teal" { return kt_theme::col_bullish(); }
    if t == "color.red"    { return kt_theme::col_bearish(); }
    if t == "color.purple" { return kt_theme::hex(0x9C27B0); }
    if t == "color.yellow" { return kt_theme::hex(0xE0B400); }
    if t == "color.aqua"   || t == "color.cyan" { return kt_theme::hex(0x00BCD4); }
    if t == "color.white"  { return kt_theme::hex(0xFFFFFF); }
    if t == "color.gray"   { return kt_theme::col_neutral(); }
    if t.len == 7 && t[0] == '#' {
        var v: u32 = 0;
        for i in 1..7 {
            let nb = hex_nibble(t[i]);
            if nb < 0 { return fallback; }
            v = (v << 4) | (nb as u32);
        }
        return kt_theme::hex(v);
    }
    fallback
}

fn strip_quotes(s: const u8[:]) -> const u8[:] {
    let t = trim_span(s);
    if t.len >= 2 && t[0] == '"' && t[t.len - 1] == '"' {
        return t[1..(t.len - 1)];
    }
    t
}

fn eval_source_series(expr: const u8[:], bars: const kt_model::OHLCV[:], out: f64[>..]&) -> bool {
    let t = trim_span(expr);
    out.clear();
    if t == "close"  { kt_ind::extract_close(bars, out); return true; }
    if t == "high"   { kt_ind::extract_high(bars, out); return true; }
    if t == "low"    { kt_ind::extract_low(bars, out); return true; }
    if t == "hl2"    { kt_ind::extract_hl2(bars, out); return true; }
    if t == "hlc3"   { kt_ind::extract_hlc3(bars, out); return true; }
    if t == "ohlc4"  { kt_ind::extract_ohlc4(bars, out); return true; }
    if t == "volume" { kt_ind::extract_volume(bars, out); return true; }
    if t == "open" {
        for b in bars { out.push(b.open); }
        return true;
    }
    let num, ok = parse_simple_f64(t);
    if ok {
        for _ in 0..bars.len { out.push(num); }
        return true;
    }
    false
}

// Find keyword operator (`and` / `or`) outside parentheses and brackets with identifier boundaries.
fn find_keyword_op(s: const u8[:], kw: const u8[:]) -> i64 {
    if kw.len == 0 || s.len < kw.len + 2 { return -1; }
    var depth: i64 = 0;
    var bdepth: i64 = 0;
    var in_str = false;
    for i in 0..(s.len - kw.len + 1) {
        let c = s[i];
        if c == '"' { in_str = !in_str; continue; }
        if in_str { continue; }
        if c == '(' { depth += 1; continue; }
        if c == ')' { depth -= 1; continue; }
        if c == '[' { bdepth += 1; continue; }
        if c == ']' { bdepth -= 1; continue; }
        if depth != 0 || bdepth != 0 { continue; }
        if i == 0 || i + kw.len >= s.len { continue; }
        if is_ident_char(s[i - 1]) || is_ident_char(s[i + kw.len]) { continue; }
        var ok = true;
        for j in 0..kw.len {
            if s[i + j] != kw[j] { ok = false; break; }
        }
        if ok { return i; }
    }
    -1
}

// Stack-safe recursive Pine v2 expression evaluator supporting variables, ternary,
// logical (`and`, `or`, `not`), comparisons (`>=`, `<=`, `>`, `<`, `==`, `!=`),
// arithmetic, history lookback (`expr[k]`), `request.security(tf, expr)`, and `ta.*`.
recursive fn eval_pine_expr(expr: const u8[:], bars: const kt_model::OHLCV[:], env: const PineEnv&, pool: f64[>..]&, depth_rem: i64) -> i64, bool {
    let t = trim_span(expr);
    if t.len == 0 || depth_rem <= 0 { return 0, false; }
    let n = bars.len;

    // 1. Ternary `cond ? a : b`
    let q_pos = find_char_outside_parens(t, '?', 0);
    if q_pos > 0 {
        let c_pos = find_char_outside_parens(t, ':', q_pos + 1);
        if c_pos > q_pos {
            let co, cok = eval_pine_expr(t[0..q_pos], bars, env, pool, depth_rem - 1);
            if !cok { return 0, false; }
            let ao, aok = eval_pine_expr(t[(q_pos + 1)..c_pos], bars, env, pool, depth_rem - 1);
            if !aok { return 0, false; }
            let bo, bok = eval_pine_expr(t[(c_pos + 1)..t.len], bars, env, pool, depth_rem - 1);
            if !bok { return 0, false; }
            for i in 0..n {
                let cv = pool[co + i];
                pool[co + i] = if kt_ind::is_valid_val(cv) && cv != 0.0 { pool[ao + i] } else { pool[bo + i] };
            }
            pool.resize(ao);
            return co, true;
        }
    }

    // 1b. Logical `or` / `and` / unary `not`
    let or_pos = find_keyword_op(t, "or");
    if or_pos > 0 {
        let l_off, l_ok = eval_pine_expr(t[0..or_pos], bars, env, pool, depth_rem - 1);
        if !l_ok { return 0, false; }
        let r_off, r_ok = eval_pine_expr(t[(or_pos + 2)..t.len], bars, env, pool, depth_rem - 1);
        if !r_ok { return 0, false; }
        for i in 0..n {
            let lt = kt_ind::is_valid_val(pool[l_off + i]) && pool[l_off + i] != 0.0;
            let rt = kt_ind::is_valid_val(pool[r_off + i]) && pool[r_off + i] != 0.0;
            pool[l_off + i] = if lt || rt { 1.0 } else { 0.0 };
        }
        pool.resize(r_off);
        return l_off, true;
    }
    let and_pos = find_keyword_op(t, "and");
    if and_pos > 0 {
        let l_off, l_ok = eval_pine_expr(t[0..and_pos], bars, env, pool, depth_rem - 1);
        if !l_ok { return 0, false; }
        let r_off, r_ok = eval_pine_expr(t[(and_pos + 3)..t.len], bars, env, pool, depth_rem - 1);
        if !r_ok { return 0, false; }
        for i in 0..n {
            let lt = kt_ind::is_valid_val(pool[l_off + i]) && pool[l_off + i] != 0.0;
            let rt = kt_ind::is_valid_val(pool[r_off + i]) && pool[r_off + i] != 0.0;
            pool[l_off + i] = if lt && rt { 1.0 } else { 0.0 };
        }
        pool.resize(r_off);
        return l_off, true;
    }
    if t.len > 4 && starts_with(t, "not") && (t[3] == ' ' || t[3] == '(') {
        let s_off, s_ok = eval_pine_expr(t[3..t.len], bars, env, pool, depth_rem - 1);
        if !s_ok { return 0, false; }
        for i in 0..n {
            let tv = kt_ind::is_valid_val(pool[s_off + i]) && pool[s_off + i] != 0.0;
            pool[s_off + i] = if tv { 0.0 } else { 1.0 };
        }
        return s_off, true;
    }

    // 2. Comparisons (`>=`, `<=`, `>`, `<`, `==`, `!=`) at top level
    var depth: i64 = 0;
    var bdepth: i64 = 0;
    var cmp_pos: i64 = -1;
    var cmp_len: i64 = 0;
    var cmp_kind: i32 = 0; // 1:>, 2:<, 3:>=, 4:<=, 5:==, 6:!=
    for i in 0..t.len {
        let c = t[i];
        if c == '(' { depth += 1; }
        else if c == ')' { depth -= 1; }
        else if c == '[' { bdepth += 1; }
        else if c == ']' { bdepth -= 1; }
        else if depth == 0 && bdepth == 0 && i > 0 {
            if c == '>' {
                if i + 1 < t.len && t[i + 1] == '=' { cmp_pos = i; cmp_len = 2; cmp_kind = 3; break; }
                cmp_pos = i; cmp_len = 1; cmp_kind = 1; break;
            } else if c == '<' {
                if i + 1 < t.len && t[i + 1] == '=' { cmp_pos = i; cmp_len = 2; cmp_kind = 4; break; }
                cmp_pos = i; cmp_len = 1; cmp_kind = 2; break;
            } else if c == '=' && i + 1 < t.len && t[i + 1] == '=' {
                cmp_pos = i; cmp_len = 2; cmp_kind = 5; break;
            } else if c == '!' && i + 1 < t.len && t[i + 1] == '=' {
                cmp_pos = i; cmp_len = 2; cmp_kind = 6; break;
            }
        }
    }
    if cmp_pos > 0 {
        let l_off, l_ok = eval_pine_expr(t[0..cmp_pos], bars, env, pool, depth_rem - 1);
        if !l_ok { return 0, false; }
        let r_off, r_ok = eval_pine_expr(t[(cmp_pos + cmp_len)..t.len], bars, env, pool, depth_rem - 1);
        if !r_ok { return 0, false; }
        for i in 0..n {
            let lv = pool[l_off + i];
            let rv = pool[r_off + i];
            if !kt_ind::is_valid_val(lv) || !kt_ind::is_valid_val(rv) {
                pool[l_off + i] = 0.0;
            } else if cmp_kind == 1 { pool[l_off + i] = if lv > rv { 1.0 } else { 0.0 }; }
            else if cmp_kind == 2   { pool[l_off + i] = if lv < rv { 1.0 } else { 0.0 }; }
            else if cmp_kind == 3   { pool[l_off + i] = if lv >= rv { 1.0 } else { 0.0 }; }
            else if cmp_kind == 4   { pool[l_off + i] = if lv <= rv { 1.0 } else { 0.0 }; }
            else if cmp_kind == 5   { pool[l_off + i] = if abs(lv - rv) <= 1e-12 { 1.0 } else { 0.0 }; }
            else                    { pool[l_off + i] = if abs(lv - rv) > 1e-12 { 1.0 } else { 0.0 }; }
        }
        pool.resize(r_off);
        return l_off, true;
    }

    // 3. Binary + / - at top level (rightmost split for left-associativity)
    depth = 0;
    bdepth = 0;
    var split_op: i64 = -1;
    var op_ch: u8 = 0;
    for ri in 0..t.len {
        let i = t.len - 1 - ri;
        let c = t[i];
        if c == ')' { depth += 1; }
        else if c == '(' { depth -= 1; }
        else if c == ']' { bdepth += 1; }
        else if c == '[' { bdepth -= 1; }
        else if depth == 0 && bdepth == 0 && i > 0 && (c == '+' || c == '-') {
            split_op = i; op_ch = c; break;
        }
    }
    if split_op < 0 {
        depth = 0;
        bdepth = 0;
        for ri in 0..t.len {
            let i = t.len - 1 - ri;
            let c = t[i];
            if c == ')' { depth += 1; }
            else if c == '(' { depth -= 1; }
            else if c == ']' { bdepth += 1; }
            else if c == '[' { bdepth -= 1; }
            else if depth == 0 && bdepth == 0 && i > 0 && (c == '*' || c == '/') {
                split_op = i; op_ch = c; break;
            }
        }
    }
    if split_op > 0 {
        let l_off, l_ok = eval_pine_expr(t[0..split_op], bars, env, pool, depth_rem - 1);
        if !l_ok { return 0, false; }
        let r_off, r_ok = eval_pine_expr(t[(split_op + 1)..t.len], bars, env, pool, depth_rem - 1);
        if !r_ok { return 0, false; }
        for i in 0..n {
            let lv = pool[l_off + i];
            let rv = pool[r_off + i];
            if !kt_ind::is_valid_val(lv) || !kt_ind::is_valid_val(rv) {
                pool[l_off + i] = kt_ind::TA_NAN;
            } else if op_ch == '+' { pool[l_off + i] = lv + rv; }
            else if op_ch == '-' { pool[l_off + i] = lv - rv; }
            else if op_ch == '*' { pool[l_off + i] = lv * rv; }
            else if abs(rv) > 1e-12 { pool[l_off + i] = lv / rv; }
            else { pool[l_off + i] = kt_ind::TA_NAN; }
        }
        pool.resize(r_off);
        return l_off, true;
    }

    // 4. Parenthesized expression
    if t[0] == '(' && t[t.len - 1] == ')' {
        return eval_pine_expr(t[1..(t.len - 1)], bars, env, pool, depth_rem - 1);
    }

    // 4b. History lookback indexing `expr[k]` (strictly causal: shifts right by k bars)
    if t[t.len - 1] == ']' {
        var lb: i64 = -1;
        var bd: i64 = 0;
        var pd: i64 = 0;
        for ri in 0..t.len {
            let idx = t.len - 1 - ri;
            let ch = t[idx];
            if ch == ']' { bd += 1; }
            else if ch == '[' {
                bd -= 1;
                if bd == 0 && pd == 0 { lb = idx; break; }
            } else if ch == ')' { pd += 1; }
            else if ch == '(' { pd -= 1; }
        }
        if lb > 0 {
            let k_val, kok = eval_scalar_const(t[(lb + 1)..(t.len - 1)], env);
            if !kok || !is_finite(k_val) || k_val < 0.0 || k_val > 5000.0 || floor(k_val) != k_val {
                return 0, false;
            }
            let shift = k_val as i64;
            let s_off, s_ok = eval_pine_expr(t[0..lb], bars, env, pool, depth_rem - 1);
            if !s_ok { return 0, false; }
            if shift > 0 {
                var idx_i = n - 1;
                while idx_i >= 0 {
                    pool[s_off + idx_i] = if idx_i >= shift { pool[s_off + idx_i - shift] } else { kt_ind::TA_NAN };
                    idx_i -= 1;
                }
            }
            return s_off, true;
        }
    }

    // 4c. Zero-lookahead Multi-Timeframe `request.security("4h", expr)`
    if starts_with(t, "request.security(") && t[t.len - 1] == ')' {
        let inner = t[17..(t.len - 1)];
        let cm = find_char_outside_parens(inner, ',', 0);
        if cm <= 0 { return 0, false; }
        let tf_str = strip_quotes(inner[0..cm]);
        let sub_expr = trim_span(inner[(cm + 1)..inner.len]);
        let off = pool.len;
        pool.resize(off + n, kt_ind::TA_NAN);
        let ok = eval_htf_security_into(bars, tf_str, sub_expr, env, pool, off);
        return off, ok;
    }

    // 5. ta.<fn>(...) calls
    if starts_with(t, "ta.") && t[t.len - 1] == ')' {
        var lp: i64 = -1;
        for i in 3..t.len { if t[i] == '(' { lp = i; break; } }
        if lp < 0 { return 0, false; }
        let fname = t[3..lp];
        let args_s = trim_span(t[(lp + 1)..(t.len - 1)]);
        if fname == "vwap" {
            let off = pool.len;
            pool.resize(off + n, 0.0);
            eval_ta_vwap_into(bars, pool, off);
            return off, true;
        }
        if fname == "cvd" {
            let off = pool.len;
            pool.resize(off + n, 0.0);
            var dl: f64[>..] = [];
            var cv: f64[>..] = [];
            kt_orderflow::compute_cvd_series(bars, dl, cv);
            for i in 0..n { pool[off + i] = cv[i]; }
            return off, true;
        }
        if fname == "delta" {
            let off = pool.len;
            pool.resize(off + n, 0.0);
            for i in 0..n { pool[off + i] = kt_orderflow::compute_bar_delta(bars[i]); }
            return off, true;
        }
        if fname == "atr" {
            let per, pok = eval_period(args_s, env);
            if !pok { return 0, false; }
            let off = pool.len;
            pool.resize(off + n, 0.0);
            eval_ta_atr_into(bars, per, pool, off);
            return off, true;
        }
        if fname == "stoch" {
            let per, pok = eval_period(args_s, env);
            if !pok { return 0, false; }
            var hi_s: f64[>..] = [];
            var lo_s: f64[>..] = [];
            var h_arr: f64[>..] = [];
            var l_arr: f64[>..] = [];
            kt_ind::extract_high(bars, h_arr);
            kt_ind::extract_low(bars, l_arr);
            kt_ind::ta_highest(h_arr[..], per, hi_s);
            kt_ind::ta_lowest(l_arr[..], per, lo_s);
            let off = pool.len;
            pool.resize(off + n, kt_ind::TA_NAN);
            for i in 0..n {
                if kt_ind::is_valid_val(hi_s[i]) && kt_ind::is_valid_val(lo_s[i]) {
                    let rng = hi_s[i] - lo_s[i];
                    pool[off + i] = if rng > 1e-12 { ((bars[i].close - lo_s[i]) / rng) * 100.0 } else { 50.0 };
                }
            }
            return off, true;
        }
        let comma = find_char_outside_parens(args_s, ',', 0);
        if comma < 0 { return 0, false; }
        if fname == "macd" || fname == "bb_upper" || fname == "bb_lower" {
            let cm2 = find_char_outside_parens(args_s, ',', comma + 1);
            if cm2 < 0 { return 0, false; }
            let s_off, s_ok = eval_pine_expr(args_s[0..comma], bars, env, pool, depth_rem - 1);
            if !s_ok { return 0, false; }
            let p1, p1ok = eval_period(args_s[(comma + 1)..cm2], env);
            if !p1ok { return 0, false; }
            let src_sl = pool[s_off..(s_off + n)];
            if fname == "macd" {
                let p2, p2ok = eval_period(args_s[(cm2 + 1)..args_s.len], env);
                if !p2ok { return 0, false; }
                var ef: f64[>..] = [];
                var es: f64[>..] = [];
                kt_ind::ta_ema(src_sl, p1, ef);
                kt_ind::ta_ema(src_sl, p2, es);
                for i in 0..n {
                    pool[s_off + i] = if kt_ind::is_valid_val(ef[i]) && kt_ind::is_valid_val(es[i]) { ef[i] - es[i] } else { kt_ind::TA_NAN };
                }
                return s_off, true;
            }
            let mult, mok = eval_scalar_const(args_s[(cm2 + 1)..args_s.len], env);
            if !mok || !is_finite(mult) || mult <= 0.0 { return 0, false; }
            var mid: f64[>..] = [];
            var sd: f64[>..] = [];
            kt_ind::ta_sma(src_sl, p1, mid);
            kt_ind::ta_stdev(src_sl, p1, sd);
            let sign: f64 = if fname == "bb_upper" { 1.0 } else { -1.0 };
            for i in 0..n {
                pool[s_off + i] = if kt_ind::is_valid_val(mid[i]) && kt_ind::is_valid_val(sd[i]) { mid[i] + sign * mult * sd[i] } else { kt_ind::TA_NAN };
            }
            return s_off, true;
        }
        if fname == "crossover" || fname == "crossunder" {
            let a_off, a_ok = eval_pine_expr(args_s[0..comma], bars, env, pool, depth_rem - 1);
            if !a_ok { return 0, false; }
            let b_off, b_ok = eval_pine_expr(args_s[(comma + 1)..args_s.len], bars, env, pool, depth_rem - 1);
            if !b_ok { return 0, false; }
            let is_over = (fname == "crossover");
            var prev_a = kt_ind::TA_NAN;
            var prev_b = kt_ind::TA_NAN;
            for i in 0..n {
                let ca = pool[a_off + i];
                let cb = pool[b_off + i];
                var sig = 0.0;
                if i > 0 && kt_ind::is_valid_val(ca) && kt_ind::is_valid_val(cb) && kt_ind::is_valid_val(prev_a) && kt_ind::is_valid_val(prev_b) {
                    if is_over && prev_a <= prev_b && ca > cb { sig = 1.0; }
                    else if !is_over && prev_a >= prev_b && ca < cb { sig = 1.0; }
                }
                prev_a = ca;
                prev_b = cb;
                pool[a_off + i] = sig;
            }
            pool.resize(b_off);
            return a_off, true;
        }
        let per, pok = eval_period(args_s[(comma + 1)..args_s.len], env);
        if !pok { return 0, false; }
        let s_off, s_ok = eval_pine_expr(args_s[0..comma], bars, env, pool, depth_rem - 1);
        if !s_ok { return 0, false; }
        let ok = apply_ta_unary_in_place(fname, per, pool, s_off, n);
        return s_off, ok;
    }

    // 6. User-defined variable lookup
    let vi = env_find(env, t);
    if vi >= 0 {
        let off = pool.len;
        pool.resize(off + n, 0.0);
        if env.vars[vi].is_scalar {
            let sv = env.vars[vi].scalar;
            for i in 0..n { pool[off + i] = sv; }
        } else {
            let vo = env.vars[vi].pool_off;
            for i in 0..n { pool[off + i] = env.var_pool[vo + i]; }
        }
        return off, true;
    }

    let off = pool.len;
    pool.resize(off + n, 0.0);
    let ok = eval_source_into(t, bars, pool, off);
    return off, ok;
}

fn eval_source_into(t: const u8[:], bars: const kt_model::OHLCV[:], pool: f64[>..]&, off: i64) -> bool {
    let n = bars.len;
    if t == "close"  { for i in 0..n { pool[off + i] = bars[i].close; } return true; }
    if t == "open"   { for i in 0..n { pool[off + i] = bars[i].open; } return true; }
    if t == "high"   { for i in 0..n { pool[off + i] = bars[i].high; } return true; }
    if t == "low"    { for i in 0..n { pool[off + i] = bars[i].low; } return true; }
    if t == "hl2"    { for i in 0..n { pool[off + i] = (bars[i].high + bars[i].low) * 0.5; } return true; }
    if t == "hlc3"   { for i in 0..n { pool[off + i] = (bars[i].high + bars[i].low + bars[i].close) / 3.0; } return true; }
    if t == "ohlc4"  { for i in 0..n { pool[off + i] = (bars[i].open + bars[i].high + bars[i].low + bars[i].close) * 0.25; } return true; }
    if t == "volume" { for i in 0..n { pool[off + i] = bars[i].volume; } return true; }
    let num, ok = parse_simple_f64(t);
    if ok {
        for i in 0..n { pool[off + i] = num; }
        return true;
    }
    false
}

fn eval_ta_vwap_into(bars: const kt_model::OHLCV[:], pool: f64[>..]&, off: i64) {
    var tmp: f64[>..] = [];
    kt_ind::ta_vwap(bars, tmp);
    for i in 0..tmp.len { pool[off + i] = tmp[i]; }
}

fn eval_ta_atr_into(bars: const kt_model::OHLCV[:], per: i64, pool: f64[>..]&, off: i64) {
    var tmp: f64[>..] = [];
    kt_ind::ta_atr(bars, per, tmp);
    for i in 0..tmp.len { pool[off + i] = tmp[i]; }
}

// Non-recursive zero-lookahead HTF series evaluator (`request.security("4h", close|ta.ema(close,20)|...)`).
// Maps strictly completed HTF bars (`htf_bar.time + htf_ms <= ltf_bar.time`) onto LTF bars.
fn eval_htf_security_into(
    bars: const kt_model::OHLCV[:],
    tf_str: const u8[:],
    sub_expr: const u8[:],
    env: const PineEnv&,
    pool: f64[>..]&,
    off: i64,
) -> bool {
    let htf_ms = kt_model::timeframe_ms(tf_str);
    if htf_ms <= 0 || sub_expr.len == 0 || bars.len == 0 { return false; }
    var htf_bars: kt_model::OHLCV[>..] = [];
    kt_data::aggregate_bars(bars, htf_ms, htf_bars);
    if htf_bars.len == 0 { return false; }

    var htf_vals: f64[>..] = [];
    let t = trim_span(sub_expr);
    if eval_source_series(t, htf_bars[..], htf_vals) {
        // direct source (close, high, low, open, hl2, hlc3, ohlc4, volume)
    } else if starts_with(t, "ta.") && t[t.len - 1] == ')' {
        var lp: i64 = -1;
        for i in 3..t.len { if t[i] == '(' { lp = i; break; } }
        if lp < 0 { return false; }
        let fname = t[3..lp];
        let args_s = trim_span(t[(lp + 1)..(t.len - 1)]);
        if fname == "vwap" {
            kt_ind::ta_vwap(htf_bars[..], htf_vals);
        } else if fname == "cvd" {
            var dl: f64[>..] = [];
            kt_orderflow::compute_cvd_series(htf_bars[..], dl, htf_vals);
        } else if fname == "atr" {
            let per, pok = eval_period(args_s, env);
            if !pok { return false; }
            kt_ind::ta_atr(htf_bars[..], per, htf_vals);
        } else {
            let cm = find_char_outside_parens(args_s, ',', 0);
            if cm < 0 { return false; }
            let per, pok = eval_period(args_s[(cm + 1)..args_s.len], env);
            if !pok { return false; }
            var src_s: f64[>..] = [];
            if !eval_source_series(args_s[0..cm], htf_bars[..], src_s) { return false; }
            if !apply_ta_unary_in_place(fname, per, src_s, 0, src_s.len) { return false; }
            for v in src_s { htf_vals.push(v); }
        }
    } else {
        return false;
    }

    if htf_vals.len != htf_bars.len { return false; }
    var hi: i64 = 0;
    for i in 0..bars.len {
        let bt = bars[i].time;
        while hi + 1 < htf_bars.len && (htf_bars[hi + 1].time + htf_ms) <= bt {
            hi += 1;
        }
        if (htf_bars[hi].time + htf_ms) <= bt {
            pool[off + i] = htf_vals[hi];
        } else {
            pool[off + i] = kt_ind::TA_NAN;
        }
    }
    true
}

fn apply_ta_unary_in_place(fname: const u8[:], per: i64, pool: f64[>..]&, off: i64, n: i64) -> bool {
    var tmp: f64[>..] = [];
    let src = pool[off..(off + n)];
    if fname == "sma"          { kt_ind::ta_sma(src, per, tmp); }
    else if fname == "ema"     { kt_ind::ta_ema(src, per, tmp); }
    else if fname == "rma"     { kt_ind::ta_rma(src, per, tmp); }
    else if fname == "wma"     { kt_ind::ta_wma(src, per, tmp); }
    else if fname == "hma"     { kt_ind::ta_hma(src, per, tmp); }
    else if fname == "dema"    { kt_ind::ta_dema(src, per, tmp); }
    else if fname == "tema"    { kt_ind::ta_tema(src, per, tmp); }
    else if fname == "kama"    { kt_ind::ta_kama(src, per, tmp); }
    else if fname == "rsi"     { kt_ind::ta_rsi(src, per, tmp); }
    else if fname == "stdev"   { kt_ind::ta_stdev(src, per, tmp); }
    else if fname == "highest" { kt_ind::ta_highest(src, per, tmp); }
    else if fname == "lowest"  { kt_ind::ta_lowest(src, per, tmp); }
    else if fname == "linreg"  { kt_ind::ta_linreg(src, per, tmp); }
    else { return false; }
    for i in 0..n { pool[off + i] = tmp[i]; }
    true
}

fn parse_when_arg(inner: const u8[:]) -> const u8[:] {
    var seg_start: i64 = 0;
    while seg_start <= inner.len {
        let cm = find_char_outside_parens(inner, ',', seg_start);
        let seg_end = if cm >= 0 { cm } else { inner.len };
        let seg = trim_span(inner[seg_start..seg_end]);
        let eq = find_char_outside_parens(seg, '=', 0);
        if eq > 0 {
            let k = trim_span(seg[0..eq]);
            if k == "when" { return trim_span(seg[(eq + 1)..seg.len]); }
        }
        if cm < 0 { break; }
        seg_start = cm + 1;
    }
    inner[0..0]
}

// Deterministic bar-by-bar strategy backtester (zero lookahead: fills on signal bar close).
fn run_strategy_backtest(
    bars: const kt_model::OHLCV[:],
    long_sig: const f64[:],
    short_sig: const f64[:],
    exit_sig: const f64[:],
    arena: kt_model::IndicatorArena&,
    report: BacktestReport&,
) {
    let n = bars.len;
    var pos: i32 = 0; // 0 = flat, 1 = long, -1 = short
    var entry_px: f64 = 0.0;
    var equity: f64 = 10000.0;
    var peak_eq: f64 = 10000.0;
    var max_dd: f64 = 0.0;
    var gross_win: f64 = 0.0;
    var gross_loss: f64 = 0.0;
    var wins: i64 = 0;
    var losses: i64 = 0;

    for i in 0..n {
        let px = bars[i].close;
        if px <= 0.0 { continue; }
        let want_long  = (long_sig.len == n && kt_ind::is_valid_val(long_sig[i]) && long_sig[i] != 0.0);
        let want_short = (short_sig.len == n && kt_ind::is_valid_val(short_sig[i]) && short_sig[i] != 0.0);
        let want_exit  = (exit_sig.len == n && kt_ind::is_valid_val(exit_sig[i]) && exit_sig[i] != 0.0);

        // Close existing position if exit signal or opposite entry triggers
        if pos != 0 && (want_exit || (pos == 1 && want_short) || (pos == -1 && want_long)) {
            let ret = if pos == 1 { (px - entry_px) / entry_px } else { (entry_px - px) / entry_px };
            let pnl = equity * ret;
            equity = max(1.0, equity + pnl);
            if pnl >= 0.0 { wins += 1; gross_win += pnl; }
            else          { losses += 1; gross_loss += (-pnl); }
            if equity > peak_eq { peak_eq = equity; }
            let dd = if peak_eq > 0.0 { ((peak_eq - equity) / peak_eq) * 100.0 } else { 0.0 };
            if dd > max_dd { max_dd = dd; }
            var tm = kt_model::TradeMark { bar_idx: i, time: bars[i].time, price: px, side: kt_model::TradeSide.Exit, .. };
            kt_model::copy_str32(tm.label, "Exit");
            arena.trades.push(tm);
            pos = 0;
        }

        // Open new position if flat
        if pos == 0 {
            if want_long {
                pos = 1;
                entry_px = px;
                var tm = kt_model::TradeMark { bar_idx: i, time: bars[i].time, price: bars[i].low, side: kt_model::TradeSide.LongEntry, .. };
                kt_model::copy_str32(tm.label, "Long");
                arena.trades.push(tm);
            } else if want_short {
                pos = -1;
                entry_px = px;
                var tm = kt_model::TradeMark { bar_idx: i, time: bars[i].time, price: bars[i].high, side: kt_model::TradeSide.ShortEntry, .. };
                kt_model::copy_str32(tm.label, "Short");
                arena.trades.push(tm);
            }
        }
    }

    let tot = wins + losses;
    report.is_strategy = true;
    report.total_trades = tot;
    report.wins = wins;
    report.losses = losses;
    report.win_rate_pct = if tot > 0 { ((wins as f64) / tot) * 100.0 } else { 0.0 };
    report.net_pnl_pct = ((equity - 10000.0) / 10000.0) * 100.0;
    report.max_drawdown_pct = max_dd;
    report.profit_factor = if gross_loss > 1e-9 { gross_win / gross_loss } else if gross_win > 0.0 { 99.0 } else { 0.0 };
    report.final_equity = equity;
}

// Full Pine-subset + Strategy runner returning BacktestReport and extracted input.* metadata.
fn run_pine_script_full(
    source: const u8[:],
    bars: const kt_model::OHLCV[:],
    inst: kt_model::IndicatorInstance&,
    arena: kt_model::IndicatorArena&,
    report: BacktestReport&,
    inputs: PineInputSpec[8]&,
    input_count: i64&,
) -> ScriptDiag {
    let saved_ser = arena.series.len;
    let saved_pts = arena.points.len;
    let saved_lvl = arena.levels.len;
    let saved_trd = arena.trades.len;
    inst.series_start = saved_ser;
    inst.fill_start   = arena.fills.len;
    inst.level_start  = saved_lvl;
    inst.tint_start   = arena.tints.len;
    inst.trade_start  = saved_trd;
    inst.is_script = true;

    report = BacktestReport { .. };
    input_count = 0;

    var env = PineEnv { .. };
    var is_strat = false;
    var long_sig: f64[>..] = [];
    var short_sig: f64[>..] = [];
    var exit_sig: f64[>..] = [];

    var line_num: i64 = 0;
    var pos: i64 = 0;
    var plot_count: i64 = 0;

    while pos < source.len {
        let start = pos;
        while pos < source.len && source[pos] != '\n' { pos += 1; }
        let line = trim_span(source[start..pos]);
        if pos < source.len { pos += 1; }
        line_num += 1;
        if line.len == 0 || starts_with(line, "//") { continue; }

        if (starts_with(line, "indicator(") || starts_with(line, "strategy(")) && line[line.len - 1] == ')' {
            let hdr_len: i64 = if starts_with(line, "strategy(") { 9 } else { 10 };
            if hdr_len == 9 { is_strat = true; }
            let inner = line[hdr_len..(line.len - 1)];
            let c0 = find_char_outside_parens(inner, ',', 0);
            let title_raw = if c0 >= 0 { strip_quotes(inner[0..c0]) } else { strip_quotes(inner) };
            kt_model::copy_str64(inst.title, title_raw);
            kt_model::copy_str32(inst.short_title, title_raw);
            if c0 >= 0 {
                let rest = trim_span(inner[(c0 + 1)..inner.len]);
                if rest == "overlay=false" || rest == "overlay = false" {
                    inst.overlay = false;
                } else if rest == "overlay=true" || rest == "overlay = true" {
                    inst.overlay = true;
                }
            }
        } else if starts_with(line, "plot(") && line[line.len - 1] == ')' {
            let inner = line[5..(line.len - 1)];
            var pcol = kt_theme::categorical_at(plot_count);
            var plw: f32 = 1.8;
            var pname: u8[..48] = "";
            kt_model::copy_str48(pname, "Plot");

            var seg_start: i64 = 0;
            var seg_idx: i64 = 0;
            var expr_slice: const u8[:] = inner[0..0];
            while seg_start <= inner.len {
                let cm = find_char_outside_parens(inner, ',', seg_start);
                let seg_end = if cm >= 0 { cm } else { inner.len };
                let seg = trim_span(inner[seg_start..seg_end]);
                if seg_idx == 0 {
                    expr_slice = seg;
                } else {
                    let eq = find_char_outside_parens(seg, '=', 0);
                    if eq > 0 {
                        let k = trim_span(seg[0..eq]);
                        let v = trim_span(seg[(eq + 1)..seg.len]);
                        if k == "color" { pcol = parse_pine_color(v, pcol); }
                        else if k == "title" { kt_model::copy_str48(pname, strip_quotes(v)); }
                        else if k == "linewidth" {
                            let fv, fok = parse_simple_f64(v);
                            if fok { plw = clamp(fv as f32, 1.0, 6.0); }
                        }
                    }
                }
                seg_idx += 1;
                if cm < 0 { break; }
                seg_start = cm + 1;
            }
            var pool: f64[>..] = [];
            let off, eok = eval_pine_expr(expr_slice, bars, env, pool, 16);
            if !eok {
                arena.series.resize(saved_ser);
                arena.points.resize(saved_pts);
                arena.levels.resize(saved_lvl);
                arena.trades.resize(saved_trd);
                var d = ScriptDiag { ok: false, line_num: line_num, .. };
                d.message.append("invalid plot expression");
                return d;
            }
            kt_ind::arena_push_series(arena, pname[..], kt_model::PlotKind.Line, pcol, pcol, plw, pool[off..(off + bars.len)]);
            plot_count += 1;
        } else if starts_with(line, "hline(") && line[line.len - 1] == ')' {
            let inner = line[6..(line.len - 1)];
            let cm = find_char_outside_parens(inner, ',', 0);
            let val_s = if cm >= 0 { inner[0..cm] } else { inner };
            let lv_v, ok = eval_scalar_const(val_s, env);
            if !ok {
                arena.series.resize(saved_ser);
                arena.points.resize(saved_pts);
                arena.levels.resize(saved_lvl);
                arena.trades.resize(saved_trd);
                var d = ScriptDiag { ok: false, line_num: line_num, .. };
                d.message.append("invalid hline numeric value");
                return d;
            }
            var lcol = kt_theme::with_alpha(kt_theme::col_neutral(), 0.6);
            if cm >= 0 {
                let rest = trim_span(inner[(cm + 1)..inner.len]);
                let eq = find_char_outside_parens(rest, '=', 0);
                if eq > 0 { lcol = parse_pine_color(rest[(eq + 1)..rest.len], lcol); }
            }
            kt_ind::arena_push_level(arena, lv_v, lcol, kt_model::LineStyle.Dashed, "");
        } else if starts_with(line, "strategy.entry(") && line[line.len - 1] == ')' {
            is_strat = true;
            let inner = line[15..(line.len - 1)];
            let when_e = parse_when_arg(inner);
            var pool: f64[>..] = [];
            let off, eok = eval_pine_expr(when_e, bars, env, pool, 16);
            if !eok {
                arena.series.resize(saved_ser);
                arena.points.resize(saved_pts);
                arena.levels.resize(saved_lvl);
                arena.trades.resize(saved_trd);
                var d = ScriptDiag { ok: false, line_num: line_num, .. };
                d.message.append("invalid strategy.entry when expression");
                return d;
            }
            var is_short = false;
            var seg_start: i64 = 0;
            while seg_start <= inner.len {
                let cm = find_char_outside_parens(inner, ',', seg_start);
                let seg_end = if cm >= 0 { cm } else { inner.len };
                if trim_span(inner[seg_start..seg_end]) == "strategy.short" { is_short = true; }
                if cm < 0 { break; }
                seg_start = cm + 1;
            }
            if is_short {
                short_sig.clear();
                for i in 0..bars.len { short_sig.push(pool[off + i]); }
            } else {
                long_sig.clear();
                for i in 0..bars.len { long_sig.push(pool[off + i]); }
            }
        } else if (starts_with(line, "strategy.close(") || starts_with(line, "strategy.close_all(")) && line[line.len - 1] == ')' {
            is_strat = true;
            let hdr_l: i64 = if starts_with(line, "strategy.close_all(") { 19 } else { 15 };
            let inner = line[hdr_l..(line.len - 1)];
            let when_e = parse_when_arg(inner);
            var pool: f64[>..] = [];
            let off, eok = eval_pine_expr(when_e, bars, env, pool, 16);
            if !eok {
                arena.series.resize(saved_ser);
                arena.points.resize(saved_pts);
                arena.levels.resize(saved_lvl);
                arena.trades.resize(saved_trd);
                var d = ScriptDiag { ok: false, line_num: line_num, .. };
                d.message.append("invalid strategy.close when expression");
                return d;
            }
            exit_sig.clear();
            for i in 0..bars.len { exit_sig.push(pool[off + i]); }
        } else {
            // Variable assignment: `ident = input.int(...) | input.float(...) | expr`
            let eq = find_char_outside_parens(line, '=', 0);
            if eq > 0 && (eq + 1 < line.len && line[eq + 1] != '=') && (line[eq - 1] != '>' && line[eq - 1] != '<' && line[eq - 1] != '!') {
                let lhs = trim_span(line[0..eq]);
                let rhs = trim_span(line[(eq + 1)..line.len]);
                if is_valid_ident(lhs) && env.var_count < MAX_PINE_VARS {
                    if (starts_with(rhs, "input.int(") || starts_with(rhs, "input.float(")) && rhs[rhs.len - 1] == ')' {
                        let is_int = starts_with(rhs, "input.int(");
                        let pfx: i64 = if is_int { 10 } else { 12 };
                        let inner = rhs[pfx..(rhs.len - 1)];
                        let cm = find_char_outside_parens(inner, ',', 0);
                        let v_s = if cm >= 0 { inner[0..cm] } else { inner };
                        let def_v, dok = parse_simple_f64(v_s);
                        if !dok || (is_int && floor(def_v) != def_v) {
                            arena.series.resize(saved_ser); arena.points.resize(saved_pts); arena.levels.resize(saved_lvl); arena.trades.resize(saved_trd);
                            var d = ScriptDiag { ok: false, line_num: line_num, .. };
                            d.message.append("invalid input default value");
                            return d;
                        }
                        let vi = env.var_count;
                        env.vars[vi].name.clear(); env.vars[vi].name.append(lhs);
                        env.vars[vi].is_scalar = true;
                        env.vars[vi].scalar = def_v;
                        env.var_count += 1;
                        if input_count < 8 {
                            inputs[input_count].name.clear(); inputs[input_count].name.append(lhs);
                            let ttl = if cm >= 0 { strip_quotes(inner[(cm + 1)..inner.len]) } else { lhs };
                            inputs[input_count].title.clear(); inputs[input_count].title.append(ttl[0..min(ttl.len, 40)]);
                            inputs[input_count].value = def_v;
                            inputs[input_count].is_int = is_int;
                            input_count += 1;
                        }
                        continue;
                    }
                    // Scalar or series variable assignment
                    let sv, sok = eval_scalar_const(rhs, env);
                    if sok {
                        let vi = env.var_count;
                        env.vars[vi].name.clear(); env.vars[vi].name.append(lhs);
                        env.vars[vi].is_scalar = true;
                        env.vars[vi].scalar = sv;
                        env.var_count += 1;
                        continue;
                    }
                    var pool: f64[>..] = [];
                    let off, eok = eval_pine_expr(rhs, bars, env, pool, 16);
                    if !eok {
                        arena.series.resize(saved_ser); arena.points.resize(saved_pts); arena.levels.resize(saved_lvl); arena.trades.resize(saved_trd);
                        var d = ScriptDiag { ok: false, line_num: line_num, .. };
                        d.message.append("invalid variable expression");
                        return d;
                    }
                    let vi = env.var_count;
                    let poff = env.var_pool.len;
                    for i in 0..bars.len { env.var_pool.push(pool[off + i]); }
                    env.vars[vi].name.clear(); env.vars[vi].name.append(lhs);
                    env.vars[vi].is_scalar = false;
                    env.vars[vi].pool_off = poff;
                    env.var_count += 1;
                    continue;
                }
            }
            arena.series.resize(saved_ser);
            arena.points.resize(saved_pts);
            arena.levels.resize(saved_lvl);
            arena.trades.resize(saved_trd);
            var d = ScriptDiag { ok: false, line_num: line_num, .. };
            d.message.append("unknown Pine statement");
            return d;
        }
    }

    if is_strat {
        run_strategy_backtest(bars, long_sig[..], short_sig[..], exit_sig[..], arena, report);
    }

    inst.series_len = arena.series.len - saved_ser;
    inst.level_len  = arena.levels.len - saved_lvl;
    inst.trade_len  = arena.trades.len - saved_trd;
    ScriptDiag { ok: true, line_num: 0, .. }
}

fn run_pine_script(
    source: const u8[:],
    bars: const kt_model::OHLCV[:],
    inst: kt_model::IndicatorInstance&,
    arena: kt_model::IndicatorArena&,
) -> ScriptDiag {
    var rep = BacktestReport { .. };
    var ins: PineInputSpec[8] = [PineInputSpec { .. }; 8];
    var inc: i64 = 0;
    run_pine_script_full(source, bars, inst, arena, rep, ins, inc)
}

fn run_pine_script_sandboxed(
    source: const u8[:],
    bars: const kt_model::OHLCV[:],
    limits: PineLimits,
    inst: kt_model::IndicatorInstance&,
    arena: kt_model::IndicatorArena&,
    report: BacktestReport&,
    inputs: PineInputSpec[8]&,
    input_count: i64&,
) -> ScriptDiag {
    let mb = clamp(limits.max_bytes, 1, 65536);
    let ml = clamp(limits.max_lines, 1, 1024);
    let mbar = clamp(limits.max_bars, 1, 100000);
    let mp = clamp(limits.max_plots, 1, 32);
    if !pine_budget_ok(source.len, bars.len, mb, mbar) {
        report = BacktestReport { .. };
        input_count = 0;
        var d = ScriptDiag { ok: false, line_num: 0, .. };
        if source.len == 0 { d.message.append("empty Pine script"); }
        else if source.len > mb { d.message.append("Pine script exceeds sandbox byte limit"); }
        else if bars.len == 0 { d.message.append("no market bars available"); }
        else { d.message.append("bar count exceeds sandbox limit"); }
        return d;
    }
    var lines: i64 = 1;
    var plots: i64 = 0;
    var p: i64 = 0;
    while p < source.len {
        let ls = p;
        while p < source.len && source[p] != '\n' { p += 1; }
        let l = trim_span(source[ls..p]);
        if p < source.len { p += 1; }
        if !pine_line_allowed(lines, ml) {
            report = BacktestReport { .. };
            input_count = 0;
            var d = ScriptDiag { ok: false, line_num: lines, .. };
            d.message.append("Pine script exceeds sandbox line limit");
            return d;
        }
        if starts_with(l, "plot(") {
            if !pine_plot_allowed(plots, mp) {
                report = BacktestReport { .. };
                input_count = 0;
                var d = ScriptDiag { ok: false, line_num: lines, .. };
                d.message.append("Pine script exceeds sandbox plot limit");
                return d;
            }
            plots += 1;
        }
        lines += 1;
    }
    return run_pine_script_full(source, bars, inst, arena, report, inputs, input_count);
}

fn parse_named_f64_arg(inner: const u8[:], target_key: const u8[:], env: const PineEnv&) -> f64, bool {
    var seg_start: i64 = 0;
    while seg_start <= inner.len {
        let cm = find_char_outside_parens(inner, ',', seg_start);
        let seg_end = if cm >= 0 { cm } else { inner.len };
        let seg = trim_span(inner[seg_start..seg_end]);
        let eq = find_char_outside_parens(seg, '=', 0);
        if eq > 0 {
            let k = trim_span(seg[0..eq]);
            if k == target_key {
                return eval_scalar_const(seg[(eq + 1)..seg.len], env);
            }
        }
        if cm < 0 { break; }
        seg_start = cm + 1;
    }
    return 0.0, false;
}

// Run Pine v2 strategy through the institutional friction backtester (`kt_backtest::run_institutional_backtest`).
// Supports `strategy.exit("XL", stop_pct=2.0, limit_pct=4.0, trail_pct=2.5)` overrides plus full analytics.
fn run_pine_strategy_institutional(
    source: const u8[:],
    bars: const kt_model::OHLCV[:],
    cfg_in: const kt_backtest::BacktestConfig&,
    limits: PineLimits,
    inst: kt_model::IndicatorInstance&,
    arena: kt_model::IndicatorArena&,
    analytics: kt_backtest::BacktestAnalytics&,
    inputs: PineInputSpec[8]&,
    input_count: i64&,
    ov0_name: const u8[:] = "",
    ov0_val: f64 = 0.0,
    ov1_name: const u8[:] = "",
    ov1_val: f64 = 0.0,
) -> ScriptDiag {
    let mb = clamp(limits.max_bytes, 1, 65536);
    let ml = clamp(limits.max_lines, 1, 1024);
    let mbar = clamp(limits.max_bars, 1, 100000);
    if !pine_budget_ok(source.len, bars.len, mb, mbar) {
        var d = ScriptDiag { ok: false, line_num: 0, .. };
        d.message.append("Pine strategy budget exceeded");
        return d;
    }

    let saved_ser = arena.series.len;
    let saved_pts = arena.points.len;
    let saved_lvl = arena.levels.len;
    let saved_trd = arena.trades.len;
    inst.series_start = saved_ser;
    inst.fill_start   = arena.fills.len;
    inst.level_start  = saved_lvl;
    inst.tint_start   = arena.tints.len;
    inst.trade_start  = saved_trd;
    inst.is_script = true;

    var cfg = cfg_in;
    var env = PineEnv { .. };
    var long_sig: f64[>..] = [];
    var short_sig: f64[>..] = [];
    var exit_sig: f64[>..] = [];
    input_count = 0;

    var line_num: i64 = 0;
    var pos: i64 = 0;
    var plot_count: i64 = 0;

    while pos < source.len {
        let start = pos;
        while pos < source.len && source[pos] != '\n' { pos += 1; }
        let line = trim_span(source[start..pos]);
        if pos < source.len { pos += 1; }
        line_num += 1;
        if !pine_line_allowed(line_num, ml) {
            arena.series.resize(saved_ser); arena.points.resize(saved_pts); arena.levels.resize(saved_lvl); arena.trades.resize(saved_trd);
            var d = ScriptDiag { ok: false, line_num: line_num, .. };
            d.message.append("Pine script exceeds sandbox line limit");
            return d;
        }
        if line.len == 0 || starts_with(line, "//") { continue; }

        if (starts_with(line, "indicator(") || starts_with(line, "strategy(")) && line[line.len - 1] == ')' {
            let hdr_len: i64 = if starts_with(line, "strategy(") { 9 } else { 10 };
            let inner = line[hdr_len..(line.len - 1)];
            let c0 = find_char_outside_parens(inner, ',', 0);
            let title_raw = if c0 >= 0 { strip_quotes(inner[0..c0]) } else { strip_quotes(inner) };
            kt_model::copy_str64(inst.title, title_raw);
            kt_model::copy_str32(inst.short_title, title_raw);
        } else if starts_with(line, "plot(") && line[line.len - 1] == ')' {
            let inner = line[5..(line.len - 1)];
            let cm = find_char_outside_parens(inner, ',', 0);
            let expr_s = if cm >= 0 { trim_span(inner[0..cm]) } else { trim_span(inner) };
            var pool: f64[>..] = [];
            let off, eok = eval_pine_expr(expr_s, bars, env, pool, 16);
            if !eok {
                arena.series.resize(saved_ser); arena.points.resize(saved_pts); arena.levels.resize(saved_lvl); arena.trades.resize(saved_trd);
                var d = ScriptDiag { ok: false, line_num: line_num, .. };
                d.message.append("invalid plot expression");
                return d;
            }
            let pcol = kt_theme::categorical_at(plot_count);
            kt_ind::arena_push_series(arena, "Plot", kt_model::PlotKind.Line, pcol, pcol, 1.8, pool[off..(off + bars.len)]);
            plot_count += 1;
        } else if starts_with(line, "hline(") && line[line.len - 1] == ')' {
            let inner = line[6..(line.len - 1)];
            let cm = find_char_outside_parens(inner, ',', 0);
            let lv_v, ok = eval_scalar_const(if cm >= 0 { inner[0..cm] } else { inner }, env);
            if ok { kt_ind::arena_push_level(arena, lv_v, kt_theme::col_neutral(), kt_model::LineStyle.Dashed, ""); }
        } else if starts_with(line, "strategy.exit(") && line[line.len - 1] == ')' {
            let inner = line[14..(line.len - 1)];
            let sp, spok = parse_named_f64_arg(inner, "stop_pct", env);
            if spok && sp > 0.0 { cfg.stop_loss_pct = sp; }
            let lp, lpok = parse_named_f64_arg(inner, "limit_pct", env);
            if lpok && lp > 0.0 { cfg.take_profit_pct = lp; }
            let tp, tpok = parse_named_f64_arg(inner, "trail_pct", env);
            if tpok && tp > 0.0 { cfg.trailing_stop_pct = tp; }
        } else if starts_with(line, "strategy.entry(") && line[line.len - 1] == ')' {
            let inner = line[15..(line.len - 1)];
            let when_e = parse_when_arg(inner);
            var pool: f64[>..] = [];
            let off, eok = eval_pine_expr(when_e, bars, env, pool, 16);
            if !eok {
                arena.series.resize(saved_ser); arena.points.resize(saved_pts); arena.levels.resize(saved_lvl); arena.trades.resize(saved_trd);
                var d = ScriptDiag { ok: false, line_num: line_num, .. };
                d.message.append("invalid strategy.entry when expression");
                return d;
            }
            var is_short = false;
            var seg_start: i64 = 0;
            while seg_start <= inner.len {
                let cm = find_char_outside_parens(inner, ',', seg_start);
                let seg_end = if cm >= 0 { cm } else { inner.len };
                if trim_span(inner[seg_start..seg_end]) == "strategy.short" { is_short = true; }
                if cm < 0 { break; }
                seg_start = cm + 1;
            }
            if is_short {
                short_sig.clear();
                for i in 0..bars.len { short_sig.push(pool[off + i]); }
            } else {
                long_sig.clear();
                for i in 0..bars.len { long_sig.push(pool[off + i]); }
            }
        } else if (starts_with(line, "strategy.close(") || starts_with(line, "strategy.close_all(")) && line[line.len - 1] == ')' {
            let hdr_l: i64 = if starts_with(line, "strategy.close_all(") { 19 } else { 15 };
            let inner = line[hdr_l..(line.len - 1)];
            let when_e = parse_when_arg(inner);
            var pool: f64[>..] = [];
            let off, eok = eval_pine_expr(when_e, bars, env, pool, 16);
            if !eok {
                arena.series.resize(saved_ser); arena.points.resize(saved_pts); arena.levels.resize(saved_lvl); arena.trades.resize(saved_trd);
                var d = ScriptDiag { ok: false, line_num: line_num, .. };
                d.message.append("invalid strategy.close when expression");
                return d;
            }
            exit_sig.clear();
            for i in 0..bars.len { exit_sig.push(pool[off + i]); }
        } else {
            let eq = find_char_outside_parens(line, '=', 0);
            if eq > 0 && (eq + 1 < line.len && line[eq + 1] != '=') && (line[eq - 1] != '>' && line[eq - 1] != '<' && line[eq - 1] != '!') {
                let lhs = trim_span(line[0..eq]);
                let rhs = trim_span(line[(eq + 1)..line.len]);
                if is_valid_ident(lhs) && env.var_count < MAX_PINE_VARS {
                    if (starts_with(rhs, "input.int(") || starts_with(rhs, "input.float(")) && rhs[rhs.len - 1] == ')' {
                        let is_int = starts_with(rhs, "input.int(");
                        let pfx: i64 = if is_int { 10 } else { 12 };
                        let inner = rhs[pfx..(rhs.len - 1)];
                        let cm = find_char_outside_parens(inner, ',', 0);
                        let def_v_raw, dok = parse_simple_f64(if cm >= 0 { inner[0..cm] } else { inner });
                        if !dok || (is_int && floor(def_v_raw) != def_v_raw) {
                            arena.series.resize(saved_ser); arena.points.resize(saved_pts); arena.levels.resize(saved_lvl); arena.trades.resize(saved_trd);
                            var d = ScriptDiag { ok: false, line_num: line_num, .. };
                            d.message.append("invalid input default value");
                            return d;
                        }
                        var def_v = def_v_raw;
                        if ov0_name.len > 0 && lhs == ov0_name { def_v = if is_int { floor(ov0_val + 0.5) } else { ov0_val }; }
                        else if ov1_name.len > 0 && lhs == ov1_name { def_v = if is_int { floor(ov1_val + 0.5) } else { ov1_val }; }
                        let vi = env.var_count;
                        env.vars[vi].name.clear(); env.vars[vi].name.append(lhs);
                        env.vars[vi].is_scalar = true;
                        env.vars[vi].scalar = def_v;
                        env.var_count += 1;
                        if input_count < 8 {
                            inputs[input_count].name.clear(); inputs[input_count].name.append(lhs);
                            let ttl = if cm >= 0 { strip_quotes(inner[(cm + 1)..inner.len]) } else { lhs };
                            inputs[input_count].title.clear(); inputs[input_count].title.append(ttl[0..min(ttl.len, 40)]);
                            inputs[input_count].value = def_v;
                            inputs[input_count].is_int = is_int;
                            input_count += 1;
                        }
                        continue;
                    }
                    let sv, sok = eval_scalar_const(rhs, env);
                    if sok {
                        let vi = env.var_count;
                        env.vars[vi].name.clear(); env.vars[vi].name.append(lhs);
                        env.vars[vi].is_scalar = true;
                        env.vars[vi].scalar = sv;
                        env.var_count += 1;
                        continue;
                    }
                    var pool: f64[>..] = [];
                    let off, eok = eval_pine_expr(rhs, bars, env, pool, 16);
                    if !eok {
                        arena.series.resize(saved_ser); arena.points.resize(saved_pts); arena.levels.resize(saved_lvl); arena.trades.resize(saved_trd);
                        var d = ScriptDiag { ok: false, line_num: line_num, .. };
                        d.message.append("invalid variable expression");
                        return d;
                    }
                    let vi = env.var_count;
                    let poff = env.var_pool.len;
                    for i in 0..bars.len { env.var_pool.push(pool[off + i]); }
                    env.vars[vi].name.clear(); env.vars[vi].name.append(lhs);
                    env.vars[vi].is_scalar = false;
                    env.vars[vi].pool_off = poff;
                    env.var_count += 1;
                    continue;
                }
            }
            arena.series.resize(saved_ser); arena.points.resize(saved_pts); arena.levels.resize(saved_lvl); arena.trades.resize(saved_trd);
            var d = ScriptDiag { ok: false, line_num: line_num, .. };
            d.message.append("unknown Pine statement");
            return d;
        }
    }

    kt_backtest::run_institutional_backtest(bars, long_sig[..], short_sig[..], exit_sig[..], cfg, analytics);
    for tr in analytics.trades {
        var tm_in = kt_model::TradeMark {
            bar_idx: tr.entry_bar, time: tr.entry_time_ms, price: tr.entry_price,
            side: if tr.side == 1 { kt_model::TradeSide.LongEntry } else { kt_model::TradeSide.ShortEntry }, ..
        };
        kt_model::copy_str32(tm_in.label, if tr.side == 1 { "Long" } else { "Short" });
        arena.trades.push(tm_in);
        var tm_ex = kt_model::TradeMark { bar_idx: tr.exit_bar, time: tr.exit_time_ms, price: tr.exit_price, side: kt_model::TradeSide.Exit, .. };
        kt_model::copy_str32(tm_ex.label, tr.exit_reason[..]);
        arena.trades.push(tm_ex);
    }

    inst.series_len = arena.series.len - saved_ser;
    inst.level_len  = arena.levels.len - saved_lvl;
    inst.trade_len  = arena.trades.len - saved_trd;
    ScriptDiag { ok: true, line_num: 0, .. }
}
