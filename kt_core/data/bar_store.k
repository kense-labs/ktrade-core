// KTrade Data — Canonical Sorted Deduplicated OHLCV BarStore
// Ported from LuxAlgo/Vela (`src/data/BarStore.ts`).

namespace kt_data;

import std;
import math;
import kt_core.model.ohlcv;

root struct BarStore {
    bars:        kt_model::OHLCV[>..] = [],
    interval_ms: i64 = 3600000,
    revision:    i64 = 0,
}

fn bar_store_clear(s: BarStore&) {
    s.bars.clear();
    s.revision += 1;
}

// Binary search for first bar index with time >= target_ms
fn bar_store_lower_bound(s: const BarStore&, target_ms: i64) -> i64 {
    var lo: i64 = 0;
    var hi: i64 = s.bars.len;
    while lo < hi {
        let mid = lo + (hi - lo) / 2;
        if s.bars[mid].time < target_ms {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    lo
}

// Compute robust median bar interval (ms)
fn compute_interval_ms(bars: const kt_model::OHLCV[:]) -> i64 {
    if bars.len < 2 { return 3600000; }
    let sample_n = min(bars.len - 1, 64);
    var diffs: i64[64] = [0; 64];
    var cnt: i64 = 0;
    let start = bars.len - 1 - sample_n;
    for i in start..(bars.len - 1) {
        let d = bars[i + 1].time - bars[i].time;
        if d > 0 {
            diffs[cnt] = d;
            cnt += 1;
        }
    }
    if cnt == 0 { return 3600000; }
    // Insertion sort small sample
    for i in 1..cnt {
        let key = diffs[i];
        var j = i - 1;
        while j >= 0 && diffs[j] > key {
            diffs[j + 1] = diffs[j];
            j -= 1;
        }
        diffs[j + 1] = key;
    }
    diffs[cnt / 2]
}

// Replace full dataset, ensuring ascending sort by time and deduplication (later wins)
fn bar_store_set(s: BarStore&, incoming: const kt_model::OHLCV[:]) {
    s.bars.clear();
    if incoming.len == 0 {
        s.revision += 1;
        return;
    }
    // Copy and check if already strictly sorted
    var sorted = true;
    for i in 0..incoming.len {
        if i > 0 && incoming[i].time <= incoming[i - 1].time {
            sorted = false;
        }
        s.bars.push(incoming[i]);
    }
    if !sorted {
        // Stable shell sort by time ascending
        var gap = s.bars.len / 2;
        while gap > 0 {
            for i in gap..s.bars.len {
                let tmp = s.bars[i];
                var j = i;
                while j >= gap && s.bars[j - gap].time > tmp.time {
                    s.bars[j] = s.bars[j - gap];
                    j -= gap;
                }
                s.bars[j] = tmp;
            }
            gap /= 2;
        }
        // Deduplicate by time (incoming / later wins)
        var w: i64 = 0;
        for i in 0..s.bars.len {
            if w > 0 && s.bars[i].time == s.bars[w - 1].time {
                s.bars[w - 1] = s.bars[i];
            } else {
                s.bars[w] = s.bars[i];
                w += 1;
            }
        }
        s.bars.resize(w);
    }
    s.interval_ms = compute_interval_ms(s.bars);
    s.revision += 1;
}

// Upsert a single live bar (O(1) fast path for tail update or append)
fn bar_store_upsert(s: BarStore&, bar: kt_model::OHLCV) -> bool {
    let n = s.bars.len;
    if n == 0 {
        s.bars.push(bar);
        s.revision += 1;
        return true;
    }
    let last_t = s.bars[n - 1].time;
    if bar.time == last_t {
        s.bars[n - 1] = bar;
        s.revision += 1;
        return false; // updated in place
    }
    if bar.time > last_t {
        s.bars.push(bar);
        if n == 1 {
            s.interval_ms = compute_interval_ms(s.bars);
        }
        s.revision += 1;
        return true; // appended new bar
    }
    // Historical upsert
    let idx = bar_store_lower_bound(s, bar.time);
    if idx < n && s.bars[idx].time == bar.time {
        s.bars[idx] = bar;
        s.revision += 1;
        return false;
    }
    s.bars.push(bar);
    var j = s.bars.len - 1;
    while j > idx {
        s.bars[j] = s.bars[j - 1];
        j -= 1;
    }
    s.bars[idx] = bar;
    s.revision += 1;
    true
}

// Prepend strictly older historical bars (for left-edge infinite scrollback).
// Enforces strict ascending timestamp order, deduplicates, and returns number of bars prepended.
fn bar_store_prepend(s: BarStore&, older: const kt_model::OHLCV[:]) -> i64 {
    if older.len == 0 { return 0; }
    var tmp = BarStore { .. };
    bar_store_set(tmp, older);
    if tmp.bars.len == 0 { return 0; }
    if s.bars.len == 0 {
        for b in tmp.bars { s.bars.push(b); }
        s.interval_ms = compute_interval_ms(s.bars);
        s.revision += 1;
        return s.bars.len;
    }
    let first_t = s.bars[0].time;
    var keep: i64 = 0;
    while keep < tmp.bars.len && tmp.bars[keep].time < first_t {
        keep += 1;
    }
    if keep == 0 { return 0; }
    var merged: kt_model::OHLCV[>..] = [];
    for i in 0..keep { merged.push(tmp.bars[i]); }
    for i in 0..s.bars.len { merged.push(s.bars[i]); }
    s.bars.clear();
    for b in merged { s.bars.push(b); }
    s.interval_ms = compute_interval_ms(s.bars);
    s.revision += 1;
    keep
}

// Aggregate bars into larger epoch-aligned buckets (e.g., 1m -> 5m / 1h)
fn aggregate_bars(src: const kt_model::OHLCV[:], bucket_ms: i64, dst: kt_model::OHLCV[>..]&) {
    dst.clear();
    if src.len == 0 || bucket_ms <= 0 { return; }
    var cur = kt_model::OHLCV { .. };
    var has_cur = false;
    for i in 0..src.len {
        let b = src[i];
        let bt = (b.time / bucket_ms) * bucket_ms;
        if !has_cur || bt != cur.time {
            if has_cur { dst.push(cur); }
            cur = kt_model::OHLCV {
                time:   bt,
                open:   b.open,
                high:   b.high,
                low:    b.low,
                close:  b.close,
                volume: b.volume,
            };
            has_cur = true;
        } else {
            if b.high > cur.high { cur.high = b.high; }
            if b.low < cur.low { cur.low = b.low; }
            cur.close = b.close;
            cur.volume += b.volume;
        }
    }
    if has_cur { dst.push(cur); }
}
