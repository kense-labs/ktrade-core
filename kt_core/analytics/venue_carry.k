// KTrade Core — Cross-Venue Microstructure Basis & Annualized Carry Yield Engine (P5)
// Computes Coinbase Institutional USD Premium, Perp-Spot Basis & Annualized Funding Carry APY.

namespace kt_analytics;

import std;
import math;

const CARRY_NEUTRAL:        i32 = 0;
const CARRY_CASH_AND_CARRY: i32 = 1;
const CARRY_REVERSE_CARRY:  i32 = 2;

struct VenueCarryReport {
    symbol:          u8[..32] = "",
    source_label:    u8[..32] = "",
    binance_px:      f64 = 0.0,
    coinbase_px:     f64 = 0.0,
    perp_px:         f64 = 0.0,
    cb_premium_bps:  f64 = 0.0,
    perp_basis_bps:  f64 = 0.0,
    funding_8h_pct:  f64 = 0.0,
    ann_funding_pct: f64 = 0.0,
    signal_code:     i32 = CARRY_NEUTRAL,
    signal_label:    u8[..24] = "NEUTRAL",
}

// Formally verified carry signal classifier (`k verify --solver builtin`).
fn carry_signal_code(ann_funding_bps: i64, perp_basis_bps: i64) -> i32
    ensures valid_code: result >= 0 && result <= 2
{
    if ann_funding_bps >= 1500 && perp_basis_bps >= 0 { return CARRY_CASH_AND_CARRY; }
    if ann_funding_bps <= -1000 && perp_basis_bps <= 0 { return CARRY_REVERSE_CARRY; }
    CARRY_NEUTRAL
}

fn carry_signal_label(code: i32) -> const u8[:] {
    if code == CARRY_CASH_AND_CARRY { return "CASH_AND_CARRY"; }
    if code == CARRY_REVERSE_CARRY { return "REVERSE_CARRY"; }
    "NEUTRAL"
}

fn compute_venue_carry(
    symbol: const u8[:],
    binance_px: f64,
    coinbase_px: f64,
    perp_px: f64,
    funding_8h_rate: f64,
    source_label: const u8[:],
) -> VenueCarryReport {
    var rep = VenueCarryReport {
        binance_px: binance_px,
        coinbase_px: coinbase_px,
        perp_px: perp_px,
        funding_8h_pct: funding_8h_rate * 100.0,
        ann_funding_pct: funding_8h_rate * 3.0 * 365.0 * 100.0,
        ..
    };
    rep.symbol.append(symbol[0..min(symbol.len, 32)]);
    rep.source_label.append(source_label[0..min(source_label.len, 32)]);
    if binance_px > 1e-12 {
        if coinbase_px > 0.0 {
            rep.cb_premium_bps = ((coinbase_px - binance_px) / binance_px) * 10000.0;
        }
        if perp_px > 0.0 {
            rep.perp_basis_bps = ((perp_px - binance_px) / binance_px) * 10000.0;
        }
    }
    let ann_bps = floor(rep.ann_funding_pct * 100.0) as i64;
    let bas_bps = floor(rep.perp_basis_bps) as i64;
    rep.signal_code = carry_signal_code(ann_bps, bas_bps);
    rep.signal_label.clear();
    rep.signal_label.append(carry_signal_label(rep.signal_code));
    rep
}
