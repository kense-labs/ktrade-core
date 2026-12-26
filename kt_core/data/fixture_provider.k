// KTrade Data — Deterministic Market Fixture Catalog & Realistic Tick Simulator
// Generates authentic, deterministic OHLCV series for BTCUSDT, ETHUSDT, BNBUSDT,
// HYPEUSDT.P, SOLUSDT, NVDA, AAPL, EURUSD so both offline demos and pixel-parity
// screenshot comparisons produce crisp, realistic market structure (trends, pullbacks,
// breakouts, consolidations, and volume clusters).

namespace kt_data;

import std;
import math;
import kt_core.model.ohlcv;

fn push_symbol(out: kt_model::SymbolInfo[>..]&, ticker: const u8[:], desc: const u8[:], exch: const u8[:], cat: const u8[:], prov: const u8[:], mintick: f64, dec: i32, last_p: f64, chg: f64) {
    var s = kt_model::SymbolInfo {
        mintick:    mintick,
        decimals:   dec,
        is_24_7:    cat != "Stocks",
        last_price: last_p,
        change_pct: chg,
        ..
    };
    kt_model::copy_str32(s.ticker, ticker);
    kt_model::copy_str64(s.description, desc);
    kt_model::copy_str24(s.exchange, exch);
    kt_model::copy_str24(s.category, cat);
    kt_model::copy_str24(s.provider, prov);
    out.push(s);
}

fn default_symbols(out: kt_model::SymbolInfo[>..]&) {
    out.clear();
    push_symbol(out, "BTCUSDT",    "Bitcoin / TetherUS",      "BINANCE",     "Crypto",  "binance",     0.01,   2, 81133.97,  4.91);
    push_symbol(out, "ETHUSDT",    "Ethereum / TetherUS",     "BINANCE",     "Crypto",  "binance",     0.01,   2,  2499.32,  0.21);
    push_symbol(out, "BNBUSDT",    "BNB / TetherUS",          "BINANCE",     "Crypto",  "binance",     0.01,   2,   722.01, -0.02);
    push_symbol(out, "HYPEUSDT.P", "Hyperliquid Perpetual",   "BINANCE",     "Futures", "binance",     0.001,  3,    84.251, 0.22);
    push_symbol(out, "SOLUSDT",    "Solana / TetherUS",       "BINANCE",     "Crypto",  "binance",     0.01,   2,   186.45,  3.18);
    push_symbol(out, "XRPUSDT",    "Ripple / TetherUS",       "BINANCE",     "Crypto",  "binance",     0.0001, 4,     2.4180,-1.14);
    push_symbol(out, "BTC-USD",    "Bitcoin / US Dollar",     "COINBASE",    "Crypto",  "coinbase",    0.01,   2, 81120.50,  4.85);
    push_symbol(out, "HYPE-PERP",  "HYPE Perpetual",          "HYPERLIQUID", "Futures", "hyperliquid", 0.001,  3,    84.240, 0.24);
    push_symbol(out, "NVDA",       "NVIDIA Corporation",      "NASDAQ",      "Stocks",  "fixture",     0.01,   2,   142.85,  2.64);
    push_symbol(out, "AAPL",       "Apple Inc.",              "NASDAQ",      "Stocks",  "fixture",     0.01,   2,   234.60,  0.88);
}

fn find_symbol_info(ticker: const u8[:]) -> kt_model::SymbolInfo {
    var list: kt_model::SymbolInfo[>..] = [];
    default_symbols(list);
    for s in list {
        if s.ticker[..] == ticker { return s; }
    }
    var fallback = kt_model::SymbolInfo {
        mintick: 0.01,
        decimals: 2,
        is_24_7: true,
        last_price: 100.0,
        change_pct: 0.0,
        ..
    };
    kt_model::copy_str32(fallback.ticker, ticker);
    kt_model::copy_str64(fallback.description, ticker);
    kt_model::copy_str24(fallback.exchange, "BINANCE");
    kt_model::copy_str24(fallback.category, "Crypto");
    kt_model::copy_str24(fallback.provider, "binance");
    fallback
}

// Deterministic xorshift64* PRNG
fn next_rand(state: u64&) -> f64 {
    var x = state;
    x ^= x >> 12;
    x ^= x << 25;
    x ^= x >> 27;
    state = x;
    let mixed = x * 2685821657736338717;
    ((mixed >> 11)) / 9007199254740992.0
}

fn seed_for_symbol(sym: const u8[:], tf: const u8[:]) -> u64 {
    var h: u64 = 14695981039346656037;
    for i in 0..sym.len {
        h ^= sym[i];
        h *= 1099511628211;
    }
    h ^= 0x9E3779B97F4A7C15;
    for i in 0..tf.len {
        h ^= tf[i];
        h *= 1099511628211;
    }
    if h == 0 { h = 1; }
    h
}

// Generate realistic, deterministic OHLCV series ending near 2026-09-04 17:16:06 UTC
// (matching Vela's iconic showcase layout) or current timeframe cadence.
fn generate_fixture_bars(sym: const u8[:], tf: const u8[:], count: i64, out: kt_model::OHLCV[>..]&) {
    out.clear();
    let n = clamp(count, 20, 20000);
    let step_ms = kt_model::timeframe_ms(tf);
    let end_ms: i64 = 1788542400000; // 2026-09-04 16:00:00 UTC aligned
    let start_ms = end_ms - (n - 1) * step_ms;

    let info = find_symbol_info(sym);
    var base_price = info.last_price;
    if base_price <= 0.0 { base_price = 100.0; }

    var rng = seed_for_symbol(sym, tf);
    // Start slightly lower so the overall series has an engaging breakout structure
    var price = base_price * 0.84;
    let vol_scale = if starts_with(sym, "BTC") { 0.014 }
                    else if starts_with(sym, "ETH") { 0.016 }
                    else if starts_with(sym, "HYPE") { 0.022 }
                    else if starts_with(sym, "NVDA") || starts_with(sym, "AAPL") { 0.011 }
                    else { 0.015 };
    let base_vol = if starts_with(sym, "BTC") { 18500.0 }
                   else if starts_with(sym, "ETH") { 42000.0 }
                   else if starts_with(sym, "BNB") { 95000.0 }
                   else if starts_with(sym, "HYPE") { 320000.0 }
                   else { 50000.0 };

    // Multi-regime macro wave: pullback -> accumulation base -> strong breakout -> consolidation
    for i in 0..n {
        let p = (i as f64) / (n);
        var drift: f64 = 0.0;
        var regime_vol: f64 = 1.0;
        if p < 0.22 {
            drift = -0.0020;
            regime_vol = 1.15;
        } else if p < 0.58 {
            drift = 0.0005 + 0.0012 * sin(p * 28.0);
            regime_vol = 0.72;
        } else if p < 0.84 {
            drift = 0.0034;
            regime_vol = 1.25;
        } else {
            drift = 0.0003 + 0.0016 * cos(p * 34.0);
            regime_vol = 0.95;
        }

        // Box-Muller-ish sum of 3 uniforms for realistic fat-tailed candle returns
        let r1 = next_rand(rng) + next_rand(rng) + next_rand(rng) - 1.5;
        let ret = drift + r1 * vol_scale * regime_vol;
        let open_p = price;
        var close_p = max(base_price * 0.15, open_p * (1.0 + ret));
        let body_hi = max(open_p, close_p);
        let body_lo = min(open_p, close_p);
        let body_sz = abs(close_p - open_p);
        let wick_base = max(body_sz * 0.45, open_p * vol_scale * 0.32 * regime_vol);
        let upper_wick = wick_base * (0.15 + next_rand(rng) * 1.45);
        let lower_wick = wick_base * (0.15 + next_rand(rng) * 1.45);
        let high_p = body_hi + upper_wick;
        let low_p = max(base_price * 0.05, body_lo - lower_wick);

        // Volume correlates with absolute move + breakout regime
        let move_boost = 1.0 + min(3.5, (body_sz / max(0.0001, open_p * vol_scale)) * 1.1);
        let vol = base_vol * regime_vol * move_boost * (0.45 + next_rand(rng) * 1.15);

        out.push(kt_model::OHLCV {
            time:   start_ms + i * step_ms,
            open:   open_p,
            high:   high_p,
            low:    low_p,
            close:  close_p,
            volume: vol,
        });
        price = close_p;
    }

    // Rescale final curve so the ending close lands cleanly near info.last_price
    if out.len > 0 && out[out.len - 1].close > 0.0 {
        let factor = base_price / out[out.len - 1].close;
        for i in 0..out.len {
            out[i].open  *= factor;
            out[i].high  *= factor;
            out[i].low   *= factor;
            out[i].close *= factor;
        }
    }
}

// Simulate one realistic live tick on the forming candle
fn apply_simulated_tick(store: BarStore&, rng: u64&) {
    if store.bars.len == 0 { return; }
    let idx = store.bars.len - 1;
    var b = store.bars[idx];
    let delta_frac = (next_rand(rng) - 0.495) * 0.0014;
    let next_c = max(0.0001, b.close * (1.0 + delta_frac));
    b.close = next_c;
    if next_c > b.high { b.high = next_c; }
    if next_c < b.low { b.low = next_c; }
    b.volume += abs(delta_frac) * 120000.0 + next_rand(rng) * 18.0;
    store.bars[idx] = b;
    store.revision += 1;
}
