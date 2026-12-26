import ktrade_core from "..";

fn test_indicators_and_pine_sandbox() {
    var bars: kt_model::OHLCV[>..] = [];
    kt_data::generate_fixture_bars("BTCUSDT", "1h", 260, bars);
    assert(bars.len == 260);

    var arena = kt_model::IndicatorArena { .. };
    var inst = kt_model::IndicatorInstance { param0: 14.0, param1: 70.0, param2: 30.0, .. };
    inst.spec_id.append("rsi");
    kt_ind::evaluate_indicator_instance(inst, bars[..], arena);
    assert(inst.series_len == 2 && inst.level_len == 3);

    let script = "strategy(\"EMA Cross\", overlay=true)\nfast = ta.ema(close, 9)\nslow = ta.ema(close, 21)\nplot(fast, color=#22C55E)\nstrategy.entry(\"L\", strategy.long, when=ta.crossover(fast, slow))\nstrategy.close(\"L\", when=ta.crossunder(fast, slow))";
    var s_inst = kt_model::IndicatorInstance { .. };
    var rep = kt_script::BacktestReport { .. };
    var ins: kt_script::PineInputSpec[8] = [kt_script::PineInputSpec { .. }; 8];
    var inc: i64 = 0;
    let diag = kt_script::run_pine_script_sandboxed(script, bars[..], kt_script::PineLimits { .. }, s_inst, arena, rep, ins, inc);
    assert(diag.ok && rep.is_strategy && rep.total_trades > 0);

    // Reject oversize script & empty script cleanly
    var tiny = kt_script::PineLimits { max_bytes: 16, .. };
    let bad = kt_script::run_pine_script_sandboxed(script, bars[..], tiny, s_inst, arena, rep, ins, inc);
    assert(!bad.ok);
    let empty_d = kt_script::run_pine_script_sandboxed("", bars[..], kt_script::PineLimits { .. }, s_inst, arena, rep, ins, inc);
    assert(!empty_d.ok);

    // Drawing JSON round-trip
    var ds = kt_draw::DrawingStore { .. };
    var ob = kt_draw::Drawing { anchor_count: 2, visible: true, .. };
    kt_model::copy_str32(ob.kind_id, "orderblock");
    ob.anchors[0] = kt_draw::DrawingAnchor { time_ms: bars[100].time, price: bars[100].low };
    ob.anchors[1] = kt_draw::DrawingAnchor { time_ms: bars[120].time, price: bars[100].high };
    let _ = kt_draw::store_add(ds, ob);
    var js: u8[>..] = [];
    kt_draw::serialize_drawings_json(ds, js);
    var ds2 = kt_draw::DrawingStore { .. };
    assert(kt_draw::deserialize_drawings_json(js[..], ds2) == 1);
}

fn test_orderbook_footprint_heatmap_and_styles() {
    // 1. L2 OrderBook snapshot, sorting, crossed-book rejection, diff & gap detection
    var ob = kt_orderflow::OrderBookL2 { .. };
    var bids: kt_orderflow::OrderBookLevel[>..] = [];
    bids.push(kt_orderflow::OrderBookLevel { price: 100.0, qty: 2.0, orders: 1 });
    bids.push(kt_orderflow::OrderBookLevel { price: 100.5, qty: 5.0, orders: 3 });
    bids.push(kt_orderflow::OrderBookLevel { price: 99.5,  qty: 40.0, orders: 9 });
    var asks: kt_orderflow::OrderBookLevel[>..] = [];
    asks.push(kt_orderflow::OrderBookLevel { price: 101.5, qty: 4.0, orders: 2 });
    asks.push(kt_orderflow::OrderBookLevel { price: 101.0, qty: 1.5, orders: 1 });
    asks.push(kt_orderflow::OrderBookLevel { price: 102.0, qty: 3.0, orders: 2 });

    assert(kt_orderflow::ob_apply_snapshot(ob, "BTCUSDT", 1000, 1700000000000, bids[..], asks[..]));
    assert(ob.synced && ob.bid_count == 3 && ob.ask_count == 3);
    assert(kt_orderflow::ob_best_bid(ob) == 100.5);
    assert(kt_orderflow::ob_best_ask(ob) == 101.0);
    assert(abs(kt_orderflow::ob_spread(ob) - 0.5) < 1e-9);
    assert(kt_orderflow::ob_imbalance(ob, 10) > 0.5);

    var walls: kt_orderflow::LiquidityWall[>..] = [];
    assert(kt_orderflow::ob_detect_walls(ob, 2.0, walls) >= 1);
    assert(walls[0].is_bid && walls[0].price == 99.5);

    // Reject crossed snapshot
    var bad_ob = kt_orderflow::OrderBookL2 { .. };
    var x_bids: kt_orderflow::OrderBookLevel[>..] = [kt_orderflow::OrderBookLevel { price: 102.0, qty: 1.0, orders: 1 }];
    assert(!kt_orderflow::ob_apply_snapshot(bad_ob, "BTCUSDT", 1001, 1700000000000, x_bids[..], asks[..]));

    // Contiguous diff update + stale drop + gap resync detection
    var bdiff: kt_orderflow::OrderBookLevel[>..] = [kt_orderflow::OrderBookLevel { price: 100.5, qty: 0.0, orders: 1 }];
    var adiff: kt_orderflow::OrderBookLevel[>..] = [kt_orderflow::OrderBookLevel { price: 100.8, qty: 2.5, orders: 2 }];
    assert(kt_orderflow::ob_apply_diff(ob, 1001, 1002, 1700000001000, bdiff[..], adiff[..]));
    assert(kt_orderflow::ob_best_bid(ob) == 100.0);
    assert(kt_orderflow::ob_best_ask(ob) == 100.8);
    assert(kt_orderflow::ob_apply_diff(ob, 999, 1000, 1700000001100, bdiff[..], adiff[..])); // stale drop stays synced
    assert(!kt_orderflow::ob_apply_diff(ob, 1010, 1012, 1700000002000, bdiff[..], adiff[..])); // gap triggers resync
    assert(!ob.synced && ob.seq_gaps == 1);

    // 2. Real L2 GPU Heatmap rasterization
    assert(kt_orderflow::ob_apply_snapshot(ob, "BTCUSDT", 2000, 1700000003000, bids[..], asks[..]));
    var ring = kt_heatmap::DepthHistoryRing { .. };
    kt_heatmap::depth_ring_record(ring, ob);
    kt_heatmap::depth_ring_record(ring, ob);
    var hm = kt_heatmap::HeatmapSurface { enabled: true, width: 32, height: 24, .. };
    var dummy_bars: kt_model::OHLCV[>..] = [kt_model::OHLCV { time: 1700000000000, open: 100.0, high: 102.0, low: 99.0, close: 101.0, volume: 100.0, .. }];
    kt_heatmap::rebuild_heatmap_from_l2(hm, ring, dummy_bars[..], 0, 0, 99.0, 102.5);
    assert(hm.is_live_l2 && hm.pixels.len == 32 * 24 * 4);
    var non_zero: i64 = 0;
    for b in hm.pixels { if b > 0 { non_zero += 1; } }
    assert(non_zero > 0);

    // 3. Footprint Bid x Ask aggregation, diagonal imbalance, CVD & TPO Profile
    var trades: kt_model::AggTrade[>..] = [];
    trades.push(kt_model::AggTrade { time_ms: 1700000001000, price: 100.0, qty: 2.0, is_buyer_maker: true,  trade_id: 1 });
    trades.push(kt_model::AggTrade { time_ms: 1700000002000, price: 101.0, qty: 12.0, is_buyer_maker: false, trade_id: 2 });
    trades.push(kt_model::AggTrade { time_ms: 1700000003000, price: 101.0, qty: 1.0, is_buyer_maker: true,  trade_id: 3 });
    var fp = kt_orderflow::FootprintStore { .. };
    kt_orderflow::build_footprints_from_trades(dummy_bars[..], 60000, trades[..], 1.0, 3.0, fp);
    assert(fp.bars.len == 1);
    assert(abs(fp.bars[0].delta - 9.0) < 1e-9);
    assert(fp.bars[0].imb_buys >= 1 && fp.bars[0].poc_price == 101.0);

    // 4. Non-time activity bars (Renko, RangeBars, VolumeBars) + new indicators (vol_delta, tpo_profile, cvd)
    var bars: kt_model::OHLCV[>..] = [];
    kt_data::generate_fixture_bars("BTCUSDT", "1h", 200, bars);
    var renko: kt_model::OHLCV[>..] = [];
    var rbars: kt_model::OHLCV[>..] = [];
    var vbars: kt_model::OHLCV[>..] = [];
    kt_styles::resolve_display_bars(kt_model::PriceStyle.Renko, bars[..], renko);
    kt_styles::resolve_display_bars(kt_model::PriceStyle.RangeBars, bars[..], rbars);
    kt_styles::resolve_display_bars(kt_model::PriceStyle.VolumeBars, bars[..], vbars);
    assert(renko.len > 0 && rbars.len > 0 && vbars.len > 0);

    var arena = kt_model::IndicatorArena { .. };
    var vd = kt_model::IndicatorInstance { .. }; vd.spec_id.append("vol_delta");
    kt_ind::evaluate_indicator_instance(vd, bars[..], arena);
    assert(vd.series_len == 1);
    var tpo = kt_model::IndicatorInstance { param0: 24.0, param1: 6.0, .. }; tpo.spec_id.append("tpo_profile");
    kt_ind::evaluate_indicator_instance(tpo, bars[..], arena);
    assert(tpo.series_len == 3);
}
