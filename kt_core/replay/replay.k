// KTrade Core — Bar-by-Bar Replay Controller
// Ported from LuxAlgo/Vela (`src/core/ReplayControl.ts` & `src/workspace/WorkspaceReplay.ts`).
// Guarantees zero future-bar leakage into indicators, scales, or drawings during replay.

namespace kt_replay;

import std;
import math;
import kt_core.model.ohlcv;

struct ReplayState {
    active:         bool = false,
    picking_cut:    bool = false,
    playing:        bool = false,
    cut_bar_idx:    i64 = 0,       // Inclusive index of last revealed bar
    total_bars:     i64 = 0,
    speed_bars_sec: f32 = 2.0,     // 0.5x .. 10x
    accum_sec:      f32 = 0.0,
}

fn replay_enter(r: ReplayState&, total: i64, default_cut_idx: i64) {
    r.active = true;
    r.picking_cut = false;
    r.playing = false;
    r.total_bars = max(0, total);
    r.cut_bar_idx = clamp(default_cut_idx, 0, max(0, total - 1));
    r.accum_sec = 0.0;
}

fn replay_exit(r: ReplayState&) {
    r.active = false;
    r.picking_cut = false;
    r.playing = false;
    r.accum_sec = 0.0;
}

fn replay_step_forward(r: ReplayState&) -> bool {
    if !r.active || r.total_bars <= 0 { return false; }
    if r.cut_bar_idx + 1 < r.total_bars {
        r.cut_bar_idx += 1;
        return true;
    }
    r.playing = false;
    false
}

fn replay_step_back(r: ReplayState&) -> bool {
    if !r.active || r.total_bars <= 0 { return false; }
    if r.cut_bar_idx > 1 {
        r.cut_bar_idx -= 1;
        return true;
    }
    false
}

fn replay_tick(r: ReplayState&, dt_sec: f32) -> bool {
    if !r.active || !r.playing { return false; }
    r.accum_sec += clamp(dt_sec, 0.0, 0.25);
    let interval = 1.0 / max(0.25, r.speed_bars_sec);
    var stepped = false;
    while r.accum_sec >= interval {
        r.accum_sec -= interval;
        if replay_step_forward(r) {
            stepped = true;
        } else {
            break;
        }
    }
    stepped
}

// Slice bars cleanly up to replay cut index (enforces zero future-data leakage)
fn replay_visible_slice(r: const ReplayState&, all_bars: const kt_model::OHLCV[:]) -> const kt_model::OHLCV[:] {
    if !r.active || all_bars.len == 0 { return all_bars; }
    let end_excl = clamp(r.cut_bar_idx + 1, 1, all_bars.len);
    all_bars[0..end_excl]
}
