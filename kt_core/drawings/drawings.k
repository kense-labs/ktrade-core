// KTrade Core — Interactive Drawings Engine (79 Vela Drawing Types)
// Ported from LuxAlgo/Vela (`src/core/drawings/`):
//   - Canonical time_ms + price anchors (invariant across zoom/pan/timeframe)
//   - Complete 79-tool registry across 7 toolbar groups
//   - DrawingStore + Undo/Redo History + JSON round-trip serialization
//   - Weak & Strong OHLC Magnet snapping + pixel-space Hit-Testing

namespace kt_draw;

import std;
import json;
import math;
import kt_core.theme.palette;
import kt_core.model.ohlcv;

const MAX_DRAWING_ANCHORS: i64 = 16;
const MAX_DRAWINGS:        i64 = 256;
const MAX_HISTORY_STEPS:   i64 = 32;

enum SnapMode {
    Off,
    Weak,
    Strong,
}

enum ToolGroupId {
    Lines,       // 0: Lines, Channels, Pitchforks
    FibGann,     // 1: Fibonacci, Price Action, Gann, Geometry
    Patterns,    // 2: Patterns, Elliott Waves, Harmonics
    Shapes,      // 3: Shapes, Brush, Highlighter
    Annotations, // 4: Text, Callouts, Price Labels, Arrows, Stamps
    MeasurePos,  // 5: Position (Long/Short), Measure, DatePriceRange, AVWAP, FRVP, Magnifier
}

struct DrawingToolSpec {
    id:          u8[..32] = "",
    label:       u8[..40] = "",
    group:       ToolGroupId = ToolGroupId.Lines,
    section:     u8[..24] = "",
    anchors_req: i32 = 2,
    shortcut:    u8[..16] = "",
    def_color:   kt_theme::Rgba = kt_theme::Rgba { .. },
}

struct DrawingAnchor {
    time_ms: i64 = 0,
    price:   f64 = 0.0,
}

struct Drawing {
    id:           i64 = 0,
    kind_id:      u8[..32] = "",
    pane_id:      i32 = 0,
    anchors:      DrawingAnchor[16] = [DrawingAnchor { .. }; 16],
    anchor_count: i32 = 0,
    color:        kt_theme::Rgba = kt_theme::Rgba { .. },
    fill_color:   kt_theme::Rgba = kt_theme::Rgba { .. },
    line_width:   f32 = 1.6,
    line_style:   kt_model::LineStyle = kt_model::LineStyle.Solid,
    fill_alpha:   f32 = 0.14,
    visible:      bool = true,
    locked:       bool = false,
    selected:     bool = false,
    text:         u8[..64] = "",
}

struct DrawingSnapshot {
    count: i64 = 0,
    selected_id: i64 = 0,
}

root struct DrawingStore {
    items:            Drawing[>..] = [],
    next_id:          i64 = 1,
    armed_tool:       u8[..32] = "",
    is_drawing:       bool = false,
    draft:            Drawing = Drawing { .. },
    selected_id:      i64 = 0,
    snap_mode:        SnapMode = SnapMode.Off,
    stay_in_mode:     bool = false,
    all_locked:       bool = false,
    all_hidden:       bool = false,
    eraser_armed:     bool = false,
    measure_armed:    bool = false,
    undo_stack:       DrawingSnapshot[>..] = [],
    redo_stack:       DrawingSnapshot[>..] = [],
    undo_items:       Drawing[>..] = [],
    redo_items:       Drawing[>..] = [],
    favorites:        u8[..32][>..] = [],
    revision:         i64 = 0,
}

fn push_tool(out: DrawingToolSpec[>..]&, id: const u8[:], lbl: const u8[:], grp: ToolGroupId, sec: const u8[:], req: i32, sc: const u8[:], col: kt_theme::Rgba) {
    var t = DrawingToolSpec { group: grp, anchors_req: req, def_color: col, .. };
    kt_model::copy_str32(t.id, id);
    t.label.clear(); t.label.append(lbl[0..min(lbl.len, 40)]);
    kt_model::copy_str24(t.section, sec);
    t.shortcut.clear(); t.shortcut.append(sc[0..min(sc.len, 16)]);
    out.push(t);
}

// Complete 79-tool catalog matching LuxAlgo/Vela (`src/core/drawings/Drawing.ts` & `toolbar.ts`)
fn drawing_catalog(out: DrawingToolSpec[>..]&) {
    out.clear();
    let blue   = kt_theme::hex(0x2962FF);
    let teal   = kt_theme::col_bullish();
    let red    = kt_theme::col_bearish();
    let orange = kt_theme::hex(0xFF9800);
    let purple = kt_theme::hex(0x9C27B0);
    let yellow = kt_theme::hex(0xE0B400);
    let sky    = kt_theme::hex(0x5B9CF6);
    let cyan   = kt_theme::hex(0x00BCD4);
    let gray   = kt_theme::hex(0x9AA0AD);

    // ── Group 0: Lines, Channels & Pitchforks (17) ──
    push_tool(out, "trendline",              "Trend Line",               ToolGroupId.Lines, "Lines",      2, "Alt+T", blue);
    push_tool(out, "ray",                    "Ray",                      ToolGroupId.Lines, "Lines",      2, "",      blue);
    push_tool(out, "infoline",               "Info Line",                ToolGroupId.Lines, "Lines",      2, "",      sky);
    push_tool(out, "extendedline",           "Extended Line",            ToolGroupId.Lines, "Lines",      2, "",      blue);
    push_tool(out, "trendangle",             "Trend Angle",              ToolGroupId.Lines, "Lines",      2, "",      cyan);
    push_tool(out, "hline",                  "Horizontal Line",          ToolGroupId.Lines, "Lines",      1, "Alt+H", blue);
    push_tool(out, "hray",                   "Horizontal Ray",           ToolGroupId.Lines, "Lines",      1, "Alt+J", blue);
    push_tool(out, "vline",                  "Vertical Line",            ToolGroupId.Lines, "Lines",      1, "Alt+V", blue);
    push_tool(out, "crossline",              "Cross Line",               ToolGroupId.Lines, "Lines",      1, "Alt+C", gray);
    push_tool(out, "parallelchannel",        "Parallel Channel",         ToolGroupId.Lines, "Channels",   3, "",      blue);
    push_tool(out, "regressionchannel",      "Regression Trend",         ToolGroupId.Lines, "Channels",   2, "",      sky);
    push_tool(out, "flattopbottom",          "Flat Top/Bottom",          ToolGroupId.Lines, "Channels",   3, "",      blue);
    push_tool(out, "disjointchannel",        "Disjoint Channel",         ToolGroupId.Lines, "Channels",   3, "",      purple);
    push_tool(out, "pitchfork",              "Pitchfork",                ToolGroupId.Lines, "Pitchforks", 3, "",      blue);
    push_tool(out, "schiffpitchfork",        "Schiff Pitchfork",         ToolGroupId.Lines, "Pitchforks", 3, "",      sky);
    push_tool(out, "modifiedschiffpitchfork","Modified Schiff Pitchfork",ToolGroupId.Lines, "Pitchforks", 3, "",      cyan);
    push_tool(out, "insidepitchfork",        "Inside Pitchfork",         ToolGroupId.Lines, "Pitchforks", 3, "",      purple);

    // ── Group 1: Fibonacci, Price Action, Gann & Geometry (22) ──
    push_tool(out, "fibretracement",         "Fib Retracement",          ToolGroupId.FibGann, "Fibonacci",    2, "Alt+F", sky);
    push_tool(out, "fibextension",           "Trend-Based Fib Ext",      ToolGroupId.FibGann, "Fibonacci",    3, "",      sky);
    push_tool(out, "fibextensiontrend",      "Fib Extension",            ToolGroupId.FibGann, "Fibonacci",    2, "",      blue);
    push_tool(out, "fibchannel",             "Fib Channel",              ToolGroupId.FibGann, "Fibonacci",    3, "",      cyan);
    push_tool(out, "fibtimezones",           "Fib Time Zones",           ToolGroupId.FibGann, "Fibonacci",    2, "",      yellow);
    push_tool(out, "trendfibtime",           "Trend-Based Fib Time",     ToolGroupId.FibGann, "Fibonacci",    3, "",      yellow);
    push_tool(out, "fibfan",                 "Fib Speed Resistance Fan", ToolGroupId.FibGann, "Fibonacci",    2, "",      orange);
    push_tool(out, "fibspeedfan",            "Fib Fan",                  ToolGroupId.FibGann, "Fibonacci",    2, "",      orange);
    push_tool(out, "fibcircles",             "Fib Circles",              ToolGroupId.FibGann, "Fibonacci",    2, "",      purple);
    push_tool(out, "fibarcs",                "Fib Speed Resistance Arcs",ToolGroupId.FibGann, "Fibonacci",    2, "",      purple);
    push_tool(out, "fibwedge",               "Fib Wedge",                ToolGroupId.FibGann, "Fibonacci",    3, "",      teal);
    push_tool(out, "fibspiral",              "Fib Spiral",               ToolGroupId.FibGann, "Fibonacci",    2, "",      sky);
    push_tool(out, "radialfib",              "Radial Fib",               ToolGroupId.FibGann, "Fibonacci",    2, "",      cyan);
    push_tool(out, "orderblock",             "Order Block",              ToolGroupId.FibGann, "Price Action", 2, "",      teal);
    push_tool(out, "fairvaluegap",           "Fair Value Gap (FVG)",     ToolGroupId.FibGann, "Price Action", 2, "",      blue);
    push_tool(out, "liquidity",              "Liquidity Level",          ToolGroupId.FibGann, "Price Action", 2, "",      yellow);
    push_tool(out, "gannbox",                "Gann Box",                 ToolGroupId.FibGann, "Gann",         2, "",      orange);
    push_tool(out, "gannsquare",             "Gann Square",              ToolGroupId.FibGann, "Gann",         2, "",      orange);
    push_tool(out, "gannfan",                "Gann Fan",                 ToolGroupId.FibGann, "Gann",         2, "",      yellow);
    push_tool(out, "dedekind",               "Dedekind Tessellation",    ToolGroupId.FibGann, "Geometry",     2, "",      purple);
    push_tool(out, "sonic",                  "Mach Figure",              ToolGroupId.FibGann, "Geometry",     2, "",      cyan);
    push_tool(out, "goldensonic",            "Golden Mach",              ToolGroupId.FibGann, "Geometry",     2, "",      yellow);

    // ── Group 2: Patterns, Elliott Waves & Harmonics (11) ──
    push_tool(out, "xabcd",                  "XABCD Pattern",            ToolGroupId.Patterns, "Patterns",      5, "", blue);
    push_tool(out, "abcd",                   "ABCD Pattern",             ToolGroupId.Patterns, "Patterns",      4, "", sky);
    push_tool(out, "headshoulders",          "Head and Shoulders",       ToolGroupId.Patterns, "Patterns",      5, "", orange);
    push_tool(out, "elliottimpulse",         "Elliott Impulse (12345)",  ToolGroupId.Patterns, "Elliott Waves", 6, "", cyan);
    push_tool(out, "elliottcorrection",      "Elliott Correction (ABC)", ToolGroupId.Patterns, "Elliott Waves", 4, "", purple);
    push_tool(out, "gartley",                "Gartley Harmonic",         ToolGroupId.Patterns, "Harmonics",     5, "", teal);
    push_tool(out, "bat",                    "Bat Harmonic",             ToolGroupId.Patterns, "Harmonics",     5, "", blue);
    push_tool(out, "butterfly",              "Butterfly Harmonic",       ToolGroupId.Patterns, "Harmonics",     5, "", purple);
    push_tool(out, "crab",                   "Crab Harmonic",            ToolGroupId.Patterns, "Harmonics",     5, "", red);
    push_tool(out, "cypher",                 "Cypher Pattern",           ToolGroupId.Patterns, "Harmonics",     5, "", orange);
    push_tool(out, "shark",                  "Shark Harmonic",           ToolGroupId.Patterns, "Harmonics",     5, "", cyan);

    // ── Group 3: Shapes, Brush & Highlighter (11) ──
    push_tool(out, "box",                    "Rectangle",                ToolGroupId.Shapes, "Shapes", 2, "", blue);
    push_tool(out, "rotatedrect",            "Rotated Rectangle",        ToolGroupId.Shapes, "Shapes", 3, "", sky);
    push_tool(out, "ellipse",                "Ellipse",                  ToolGroupId.Shapes, "Shapes", 2, "", blue);
    push_tool(out, "circle",                 "Circle",                   ToolGroupId.Shapes, "Shapes", 2, "", cyan);
    push_tool(out, "triangle",               "Triangle",                 ToolGroupId.Shapes, "Shapes", 3, "", orange);
    push_tool(out, "arc",                    "Arc",                      ToolGroupId.Shapes, "Shapes", 3, "", sky);
    push_tool(out, "curve",                  "Curve",                    ToolGroupId.Shapes, "Shapes", 3, "", purple);
    push_tool(out, "polyline",               "Polyline",                 ToolGroupId.Shapes, "Shapes", 4, "", blue);
    push_tool(out, "path",                   "Path",                     ToolGroupId.Shapes, "Shapes", 4, "", teal);
    push_tool(out, "freehand",               "Brush",                    ToolGroupId.Shapes, "Brush",  2, "", yellow);
    push_tool(out, "highlighter",            "Highlighter",              ToolGroupId.Shapes, "Brush",  2, "", kt_theme::with_alpha(yellow, 0.45));

    // ── Group 4: Annotations, Callouts & Marks (12) ──
    push_tool(out, "text",                   "Text",                     ToolGroupId.Annotations, "Text",   1, "", kt_theme::hex(0xF0F3FA));
    push_tool(out, "pinnedlabel",            "Anchored Text",            ToolGroupId.Annotations, "Text",   1, "", kt_theme::hex(0xF0F3FA));
    push_tool(out, "note",                   "Note",                     ToolGroupId.Annotations, "Text",   1, "", yellow);
    push_tool(out, "pricenote",              "Price Note",               ToolGroupId.Annotations, "Text",   2, "", blue);
    push_tool(out, "comment",                "Comment",                  ToolGroupId.Annotations, "Text",   1, "", sky);
    push_tool(out, "pricelabel",             "Price Label",              ToolGroupId.Annotations, "Text",   1, "", blue);
    push_tool(out, "callout",                "Callout",                  ToolGroupId.Annotations, "Text",   2, "", blue);
    push_tool(out, "signpost",               "Signpost",                 ToolGroupId.Annotations, "Text",   1, "", orange);
    push_tool(out, "arrow",                  "Arrow",                    ToolGroupId.Annotations, "Arrows", 2, "", blue);
    push_tool(out, "arrowmarkup",            "Arrow Mark Up",            ToolGroupId.Annotations, "Marks",  1, "", teal);
    push_tool(out, "arrowmarkdown",          "Arrow Mark Down",          ToolGroupId.Annotations, "Marks",  1, "", red);
    push_tool(out, "flagmark",               "Flag Mark",                ToolGroupId.Annotations, "Marks",  1, "", orange);

    // ── Group 5: Forecasting, Measurement & Volume (6 -> total 79!) ──
    push_tool(out, "position",               "Long Position (R:R)",      ToolGroupId.MeasurePos, "Forecasting", 3, "", teal);
    push_tool(out, "position_short",         "Short Position (R:R)",     ToolGroupId.MeasurePos, "Forecasting", 3, "", red);
    push_tool(out, "datepricerange",         "Date and Price Range",     ToolGroupId.MeasurePos, "Measurement", 2, "", sky);
    push_tool(out, "measurebox",             "Measure",                  ToolGroupId.MeasurePos, "Measurement", 2, "Shift", blue);
    push_tool(out, "anchoredvwap",           "Anchored VWAP",            ToolGroupId.MeasurePos, "Volume",      1, "", blue);
    push_tool(out, "fixedrangevp",           "Fixed Range Volume Profile",ToolGroupId.MeasurePos,"Volume",      2, "", blue);
}

fn find_tool_spec(id: const u8[:]) -> DrawingToolSpec, bool {
    var cat: DrawingToolSpec[>..] = [];
    drawing_catalog(cat);
    for sp in cat {
        if sp.id[..] == id { return sp, true; }
    }
    return DrawingToolSpec { .. }, false;
}

// ── Undo / Redo History & Store Operations ───────────────────────────────────

// Store the complete payload of each snapshot contiguously. The limit
// applies to history depth, independently of the number of drawings.
fn push_history(stack: DrawingSnapshot[>..]&, payload: Drawing[>..]&,
                items: const Drawing[:], selected_id: i64) {
    if stack.len >= MAX_HISTORY_STEPS {
        let discard = stack[0].count;
        if discard > 0 {
            for i in 0..(payload.len - discard) { payload[i] = payload[i + discard]; }
            payload.resize(payload.len - discard);
        }
        for i in 0..(stack.len - 1) { stack[i] = stack[i + 1]; }
        stack.resize(MAX_HISTORY_STEPS - 1);
    }
    payload.append(items);
    stack.push(DrawingSnapshot { count: items.len, selected_id: selected_id });
}

fn pop_history(stack: DrawingSnapshot[>..]&, payload: Drawing[>..]&, items: Drawing[>..]&) -> i64 {
    let snapshot = stack[stack.len - 1];
    let start = payload.len - snapshot.count;
    items.clear();
    items.append(payload[start..]);
    payload.resize(start);
    stack.resize(stack.len - 1);
    snapshot.selected_id
}

fn store_push_undo(st: DrawingStore&) {
    push_history(st.undo_stack, st.undo_items, st.items[..], st.selected_id);
    st.redo_stack.clear();
    st.redo_items.clear();
}

fn store_undo(st: DrawingStore&) -> bool {
    if st.undo_stack.len == 0 { return false; }
    push_history(st.redo_stack, st.redo_items, st.items[..], st.selected_id);
    st.selected_id = pop_history(st.undo_stack, st.undo_items, st.items);
    st.revision += 1;
    true
}

fn store_redo(st: DrawingStore&) -> bool {
    if st.redo_stack.len == 0 { return false; }
    push_history(st.undo_stack, st.undo_items, st.items[..], st.selected_id);
    st.selected_id = pop_history(st.redo_stack, st.redo_items, st.items);
    st.revision += 1;
    true
}

fn store_add(st: DrawingStore&, d: Drawing) -> i64 {
    if st.items.len >= MAX_DRAWINGS || st.next_id >= 9223372036854775807 || d.id >= 9223372036854775807 { return 0; }
    if d.id > 0 {
        for existing in st.items {
            if existing.id == d.id { return 0; }
        }
    }
    store_push_undo(st);
    var item = d;
    if item.id <= 0 {
        item.id = st.next_id;
        st.next_id += 1;
    } else if item.id >= st.next_id {
        st.next_id = item.id + 1;
    }
    st.items.push(item);
    st.revision += 1;
    item.id
}

fn store_remove(st: DrawingStore&, id: i64) -> bool {
    var idx: i64 = -1;
    for i in 0..st.items.len {
        if st.items[i].id == id { idx = i; break; }
    }
    if idx < 0 { return false; }
    store_push_undo(st);
    for i in idx..(st.items.len - 1) {
        st.items[i] = st.items[i + 1];
    }
    st.items.resize(st.items.len - 1);
    if st.selected_id == id { st.selected_id = 0; }
    st.revision += 1;
    true
}

fn store_clear_all(st: DrawingStore&) {
    if st.items.len == 0 { return; }
    store_push_undo(st);
    st.items.clear();
    st.selected_id = 0;
    st.revision += 1;
}

fn store_select(st: DrawingStore&, id: i64) {
    st.selected_id = id;
    for i in 0..st.items.len {
        st.items[i].selected = (st.items[i].id == id);
    }
}

// OHLC Magnet Snapping (Weak snaps within 14px; Strong always snaps to nearest OHLC)
fn snap_price_to_bar(bar: kt_model::OHLCV, raw_price: f64, y_raw: f32, y_o: f32, y_h: f32, y_l: f32, y_c: f32, mode: SnapMode) -> f64, bool {
    let is_off = match mode { Off => true, _ => false };
    if is_off { return raw_price, false; }
    let thresh: f32 = match mode { Weak => 16.0, Strong => 1e9, Off => 0.0 };
    var best_d = abs(y_raw - y_h);
    var best_p = bar.high;
    if abs(y_raw - y_l) < best_d { best_d = abs(y_raw - y_l); best_p = bar.low; }
    if abs(y_raw - y_o) < best_d { best_d = abs(y_raw - y_o); best_p = bar.open; }
    if abs(y_raw - y_c) < best_d { best_d = abs(y_raw - y_c); best_p = bar.close; }
    if best_d <= thresh { return best_p, true; }
    return raw_price, false;
}

// Distance from point (px, py) to segment (x0, y0)-(x1, y1)
fn point_to_segment_dist(px: f32, py: f32, x0: f32, y0: f32, x1: f32, y1: f32) -> f32 {
    let dx = x1 - x0;
    let dy = y1 - y0;
    let l2 = dx * dx + dy * dy;
    if l2 < 0.0001 {
        return sqrt(((px - x0) * (px - x0) + (py - y0) * (py - y0)) as f64) as f32;
    }
    let t = clamp(((px - x0) * dx + (py - y0) * dy) / l2, 0.0, 1.0);
    let proj_x = x0 + t * dx;
    let proj_y = y0 + t * dy;
    sqrt(((px - proj_x) * (px - proj_x) + (py - proj_y) * (py - proj_y)) as f64) as f32
}

// JSON serialization for DrawingStore persistence & round-trip verification
fn serialize_drawings_json(st: const DrawingStore&, out: u8[>..]&) {
    out.clear();
    out.append("{\"version\":1,\"drawings\":[");
    for i in 0..st.items.len {
        if i > 0 { out.push(','); }
        let d = st.items[i];
        out.append("{\"id\":");
        format(out, d.id);
        out.append(",\"type\":");
        json::format_string(out, d.kind_id[..]);
        out.append(",\"pane\":");
        format(out, d.pane_id);
        out.append(",\"anchors\":[");
        for a in 0..(d.anchor_count as i64) {
            if a > 0 { out.push(','); }
            out.append("{\"t\":");
            format(out, d.anchors[a].time_ms);
            out.append(",\"p\":");
            format(out, d.anchors[a].price);
            out.push('}');
        }
        out.append("],\"visible\":");
        out.append(if d.visible { "true" } else { "false" });
        out.append(",\"locked\":");
        out.append(if d.locked { "true" } else { "false" });
        out.append(",\"text\":");
        json::format_string(out, d.text[..]);
        out.push('}');
    }
    out.append("]}");
}

// Version 1 has a fixed set of required fields. Checking both the count
// and every typed member rejects duplicate keys and partially decoded records.
fn object_fields(n: json::Node?) -> i64 {
    guard n else { return -1; }
    match n.val { Obj o => o.count, _ => -1 }
}

fn array_size(n: json::Node?) -> i64 {
    guard n else { return -1; }
    match n.val { Arr a => a.count, _ => -1 }
}

fn load_drawings_node(root: json::Node?, st: DrawingStore&) -> bool {
    let version, ok = json::as_i64(json::member(root, "version"));
    if !ok || version != 1 || object_fields(root) != 2 { return false; }
    let arr = json::member(root, "drawings");
    guard arr else { return false; }
    if array_size(arr) < 0 || array_size(arr) > MAX_DRAWINGS { return false; }
    var pending: Drawing[>..] = [];
    var next_id: i64 = 1;
    var row = arr.first;
    while row {
        if object_fields(row) != 7 { return false; }
        let id, id_ok = json::as_i64(json::member(row, "id"));
        if !id_ok || id <= 0 || id >= 9223372036854775807 { return false; }
        for prior in pending {
            if prior.id == id { return false; }
        }
        let kind, kind_ok = json::as_string(json::member(row, "type"));
        let text, text_ok = json::as_string(json::member(row, "text"));
        let pane, pane_ok = json::as_i64(json::member(row, "pane"));
        let visible, vis_ok = json::as_bool(json::member(row, "visible"));
        let locked, lock_ok = json::as_bool(json::member(row, "locked"));
        if !kind_ok || kind.len == 0 || kind.len > 32 || !text_ok || text.len > 64 { return false; }
        if !pane_ok || pane < 0 || pane > 2147483647 || !vis_ok || !lock_ok { return false; }
        var d = Drawing { id: id, pane_id: pane as i32, visible: visible, locked: locked, .. };
        d.kind_id.append(kind);
        d.text.append(text);
        let spec, known = find_tool_spec(kind);
        if known { d.color = spec.def_color; d.fill_color = spec.def_color; }
        let anchors = json::member(row, "anchors");
        guard anchors else { return false; }
        if array_size(anchors) < 1 || array_size(anchors) > MAX_DRAWING_ANCHORS { return false; }
        var point = anchors.first;
        while point {
            let t, t_ok = json::as_i64(json::member(point, "t"));
            let price, p_ok = json::as_f64(json::member(point, "p"));
            if object_fields(point) != 2 || !t_ok || !p_ok || !is_finite(price) { return false; }
            d.anchors[d.anchor_count] = DrawingAnchor { time_ms: t, price: price };
            d.anchor_count += 1;
            point .= point.next;
        }
        next_id = max(next_id, id + 1);
        pending.push(d);
        row .= row.next;
    }

    // Commit only after validating every row. History belongs to the old document.
    st.items.clear();
    st.items.append(pending[..]);
    st.next_id = next_id;
    st.selected_id = 0;
    st.undo_stack.clear();
    st.redo_stack.clear();
    st.undo_items.clear();
    st.redo_items.clear();
    st.is_drawing = false;
    st.revision += 1;
    true
}

fn deserialize_drawings_json(raw: const u8[:], st: DrawingStore&) -> i64 {
    var nodes: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root, _ = json::parse(raw, nodes, decoded);
    if !load_drawings_node(root, st) { return 0; }
    st.items.len
}
