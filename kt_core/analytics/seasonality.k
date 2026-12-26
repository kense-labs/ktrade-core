// KTrade Core — Calendar Seasonality Matrix & Stat-Arb Cointegration Diagnostics (P4)
// Zero-I/O pure-K analytics:
//   1. 12-Month x 7-Weekday x 24-UTC-Hour seasonality average return & win-rate matrix
//   2. Stat-Arb pair diagnostics: OLS hedge ratio beta, spread Z-Score & OU half-life

namespace kt_analytics;

import std;
import math;
import kt_core.model.ohlcv;

struct SeasonalityBucket {
    count:        i64 = 0,
    wins:         i64 = 0,
    avg_ret_pct:  f64 = 0.0,
    win_rate_pct: f64 = 0.0,
}

struct SeasonalityReport {
    total_samples: i64 = 0,
    months:        SeasonalityBucket[12] = [SeasonalityBucket { .. }; 12],
    weekdays:      SeasonalityBucket[7]  = [SeasonalityBucket { .. }; 7],
    hours:         SeasonalityBucket[24] = [SeasonalityBucket { .. }; 24],
}

struct StatArbReport {
    sample_len:        i64 = 0,
    hedge_beta:        f64 = 1.0,
    intercept:         f64 = 0.0,
    current_zscore:    f64 = 0.0,
    spread_mean:       f64 = 0.0,
    spread_std:        f64 = 0.0,
    ar1_phi:           f64 = 1.0,
    half_life_bars:    f64 = 0.0,
    is_mean_reverting: bool = false,
}

// ── Formally Verified Bucket Bounds (`k verify --solver builtin`) ──

fn season_month_bucket(m: i64) -> i64
    ensures bounded: result >= 0 && result < 12
{
    if m < 0 { return 0; }
    if m >= 12 { return 11; }
    m
}

fn season_weekday_bucket(d: i64) -> i64
    ensures bounded: result >= 0 && result < 7
{
    if d < 0 { return 0; }
    if d >= 7 { return 6; }
    d
}

fn season_hour_bucket(h: i64) -> i64
    ensures bounded: result >= 0 && result < 24
{
    if h < 0 { return 0; }
    if h >= 24 { return 23; }
    h
}

// Pure-K Howard Hinnant civil_from_days: epoch ms -> (year, month 0..11, weekday 0..6 Sun..Sat, hour 0..23)
fn epoch_ms_to_ymd_wd_hr(ms: i64) -> i64, i64, i64, i64 {
    let sec = ms / 1000;
    let days = sec / 86400;
    let rem_s = sec - days * 86400;
    let hr = season_hour_bucket(rem_s / 3600);
    // 1970-01-01 was Thursday (4)
    let wd_raw = (days + 4) % 7;
    let wd = season_weekday_bucket(if wd_raw < 0 { wd_raw + 7 } else { wd_raw });

    let z = days + 719468;
    let era = (if z >= 0 { z } else { z - 146096 }) / 146097;
    let doe = z - era * 146097;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let m_1based = mp + (if mp < 10 { 3 } else { -9 });
    let yr = y + (if m_1based <= 2 { 1 } else { 0 });
    return yr, season_month_bucket(m_1based - 1), wd, hr;
}

fn compute_seasonality(bars: const kt_model::OHLCV[:]) -> SeasonalityReport {
    var rep = SeasonalityReport { .. };
    if bars.len < 2 { return rep; }

    var m_sum: f64[12] = [0.0; 12];
    var w_sum: f64[7]  = [0.0; 7];
    var h_sum: f64[24] = [0.0; 24];

    for i in 1..bars.len {
        let p0 = bars[i - 1].close;
        let p1 = bars[i].close;
        if p0 <= 1e-12 || !is_finite(p0) || !is_finite(p1) { continue; }
        let ret_pct = ((p1 - p0) / p0) * 100.0;
        let _, mo, wd, hr = epoch_ms_to_ymd_wd_hr(bars[i].time);

        rep.total_samples += 1;
        rep.months[mo].count += 1;
        m_sum[mo] += ret_pct;
        if ret_pct > 0.0 { rep.months[mo].wins += 1; }

        rep.weekdays[wd].count += 1;
        w_sum[wd] += ret_pct;
        if ret_pct > 0.0 { rep.weekdays[wd].wins += 1; }

        rep.hours[hr].count += 1;
        h_sum[hr] += ret_pct;
        if ret_pct > 0.0 { rep.hours[hr].wins += 1; }
    }

    for i in 0..12 {
        if rep.months[i].count > 0 {
            rep.months[i].avg_ret_pct = m_sum[i] / rep.months[i].count;
            rep.months[i].win_rate_pct = ((rep.months[i].wins as f64) / rep.months[i].count) * 100.0;
        }
    }
    for i in 0..7 {
        if rep.weekdays[i].count > 0 {
            rep.weekdays[i].avg_ret_pct = w_sum[i] / rep.weekdays[i].count;
            rep.weekdays[i].win_rate_pct = ((rep.weekdays[i].wins as f64) / rep.weekdays[i].count) * 100.0;
        }
    }
    for i in 0..24 {
        if rep.hours[i].count > 0 {
            rep.hours[i].avg_ret_pct = h_sum[i] / rep.hours[i].count;
            rep.hours[i].win_rate_pct = ((rep.hours[i].wins as f64) / rep.hours[i].count) * 100.0;
        }
    }
    rep
}

// Stat-Arb Cointegration Diagnostics: log-OLS hedge beta, rolling Z-Score & OU Half-Life.
fn compute_stat_arb_report(
    bars_a: const kt_model::OHLCV[:],
    bars_b: const kt_model::OHLCV[:],
) -> StatArbReport {
    var rep = StatArbReport { .. };
    var la: f64[>..] = [];
    var lb: f64[>..] = [];

    var i: i64 = 0;
    var j: i64 = 0;
    while i < bars_a.len && j < bars_b.len {
        let ta = bars_a[i].time;
        let tb = bars_b[j].time;
        if ta == tb {
            if bars_a[i].close > 1e-12 && bars_b[j].close > 1e-12 {
                la.push(log(bars_a[i].close));
                lb.push(log(bars_b[j].close));
            }
            i += 1;
            j += 1;
        } else if ta < tb {
            i += 1;
        } else {
            j += 1;
        }
    }

    let n = la.len;
    if n < 10 { return rep; }
    rep.sample_len = n;

    // 1. OLS: log(A) = alpha + beta * log(B)
    var ma: f64 = 0.0;
    var mb: f64 = 0.0;
    for k in 0..n { ma += la[k]; mb += lb[k]; }
    ma /= n;
    mb /= n;

    var cov: f64 = 0.0;
    var vb: f64 = 0.0;
    for k in 0..n {
        let da = la[k] - ma;
        let db = lb[k] - mb;
        cov += da * db;
        vb += db * db;
    }
    let beta = if vb > 1e-15 { cov / vb } else { 1.0 };
    let alpha = ma - beta * mb;
    rep.hedge_beta = beta;
    rep.intercept = alpha;

    // 2. Residual spread series + Z-Score
    var sp: f64[>..] = [];
    var sm: f64 = 0.0;
    for k in 0..n {
        let e = la[k] - beta * lb[k] - alpha;
        sp.push(e);
        sm += e;
    }
    sm /= n;
    var sv: f64 = 0.0;
    for e in sp {
        let d = e - sm;
        sv += d * d;
    }
    let sstd = sqrt(sv / max(1, n - 1));
    rep.spread_mean = sm;
    rep.spread_std = sstd;
    if sstd > 1e-12 {
        rep.current_zscore = (sp[n - 1] - sm) / sstd;
    }

    // 3. AR(1) Ornstein-Uhlenbeck fit: (e_t - mu) = phi * (e_{t-1} - mu)
    var num: f64 = 0.0;
    var den: f64 = 0.0;
    for k in 1..n {
        let x0 = sp[k - 1] - sm;
        let x1 = sp[k] - sm;
        num += x0 * x1;
        den += x0 * x0;
    }
    let phi = if den > 1e-15 { clamp(num / den, -0.999, 1.05) } else { 1.0 };
    rep.ar1_phi = phi;
    if phi > 0.01 && phi < 0.999 {
        let hl = -log(2.0) / log(phi);
        if is_finite(hl) && hl > 0.0 {
            rep.half_life_bars = hl;
            rep.is_mean_reverting = hl >= 0.5 && hl <= 120.0;
        }
    }
    rep
}
