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

fn test_p2_verified_risk_portfolio_backtest_wfo_and_pine_v2() {
    // 1. Formally verified position sizer, Kelly clamp, liquidation & circuit breaker
    assert(kt_risk::risk_budget_cents(1000000, 100) == 10000); // $10,000 * 1% = $100
    assert(kt_risk::kelly_fraction_bps(0.40, 1.0, 0.5, 2500) == 0); // negative edge -> 0
    assert(kt_risk::kelly_fraction_bps(0.60, 2.0, 0.5, 2500) == 2000); // full=0.40, half=0.20 = 2000bp
    assert(kt_risk::circuit_breaker_allow(100, 300, 400, 1000, 200, 500));
    assert(!kt_risk::circuit_breaker_allow(300, 300, 400, 1000, 200, 500)); // daily loss tripped
    assert(!kt_risk::circuit_breaker_allow(100, 300, 1000, 1000, 200, 500)); // max dd tripped

    let plan = kt_risk::compute_fixed_risk_size(10000.0, 100, 100.0, 98.0, 106.0, 2.0, 0.005, true);
    assert(plan.allowed && abs(plan.qty - 50.0) < 1e-6 && abs(plan.risk_amount - 100.0) < 1e-6 && abs(plan.rr_ratio - 3.0) < 1e-6);
    // Reject stop placed beyond isolated liquidation price at 20x leverage
    let bad_plan = kt_risk::compute_fixed_risk_size(10000.0, 100, 100.0, 90.0, 120.0, 20.0, 0.005, true);
    assert(!bad_plan.allowed);

    // 2. Multi-asset Portfolio Risk: Correlation Matrix, Beta, Historical VaR & CVaR
    var b_btc: kt_model::OHLCV[>..] = [];
    var b_eth: kt_model::OHLCV[>..] = [];
    var b_nvda: kt_model::OHLCV[>..] = [];
    kt_data::generate_fixture_bars("BTCUSDT", "1D", 180, b_btc);
    kt_data::generate_fixture_bars("ETHUSDT", "1D", 180, b_eth);
    kt_data::generate_fixture_bars("NVDA", "1D", 180, b_nvda);
    var r0: f64[>..] = []; var r1: f64[>..] = []; var r2: f64[>..] = [];
    kt_risk::compute_returns_from_bars(b_btc[..], r0);
    kt_risk::compute_returns_from_bars(b_eth[..], r1);
    kt_risk::compute_returns_from_bars(b_nvda[..], r2);
    var flat: f64[>..] = [];
    var offs: i64[>..] = [0, r0.len, r0.len + r1.len];
    var lens: i64[>..] = [r0.len, r1.len, r2.len];
    var wts: f64[>..] = [0.5, 0.3, 0.2];
    for v in r0 { flat.push(v); }
    for v in r1 { flat.push(v); }
    for v in r2 { flat.push(v); }
    var pr = kt_risk::PortfolioRiskReport { .. };
    kt_risk::compute_portfolio_risk(flat[..], offs[..], lens[..], wts[..], 0, 365.0, pr);
    assert(pr.asset_count == 3 && pr.corr_matrix.len == 9);
    assert(abs(pr.corr_matrix[0] - 1.0) < 1e-9 && abs(pr.corr_matrix[4] - 1.0) < 1e-9);
    assert(abs(pr.corr_matrix[1] - pr.corr_matrix[3]) < 1e-9); // symmetric
    assert(abs(pr.betas[0] - 1.0) < 1e-9);
    assert(pr.cvar_95_pct >= pr.var_95_pct && pr.var_95_pct > 0.0);
    assert(pr.cvar_99_pct >= pr.var_99_pct && pr.var_99_pct >= pr.var_95_pct);

    // 3. Pine v2 (lookback close[1], logical and/or/not, ta.cvd, ta.bb_upper, request.security, strategy.exit)
    //    + Institutional friction Backtester v2
    var bars: kt_model::OHLCV[>..] = [];
    kt_data::generate_fixture_bars("BTCUSDT", "1h", 360, bars);
    let pine_v2 = """
strategy("Pine v2 MTF Institutional", overlay=true)
fast = ta.ema(close, 5)
slow = ta.ema(close, 14)
htf_c = request.security("4h", close)
mom = close > close[1] and ta.delta() > 0
bb_u = ta.bb_upper(close, 20, 2.0)
bb_l = ta.bb_lower(close, 20, 2.0)
cv = ta.cvd()
plot(fast, color=#22C55E)
plot(htf_c, color=#38BDF8)
strategy.exit("XL", stop_pct=2.5, limit_pct=5.0, trail_pct=3.0)
strategy.entry("Long", strategy.long, when=ta.crossover(fast, slow) and not (close < bb_l))
strategy.close("Long", when=ta.crossunder(fast, slow) or close < close[2])
""";
    var arena = kt_model::IndicatorArena { .. };
    var inst = kt_model::IndicatorInstance { .. };
    var an = kt_backtest::BacktestAnalytics { .. };
    var ins: kt_script::PineInputSpec[8] = [kt_script::PineInputSpec { .. }; 8];
    var inc: i64 = 0;
    let cfg = kt_backtest::BacktestConfig {
        initial_capital: 10000.0,
        taker_fee_bps: 5.0,
        slippage_bps: 3.0,
        risk_per_trade_bps: 100,
        ..
    };
    let diag = kt_script::run_pine_strategy_institutional(pine_v2, bars[..], cfg, kt_script::PineLimits { .. }, inst, arena, an, ins, inc);
    assert(diag.ok);
    assert(inst.series_len == 2);
    assert(an.equity_curve.len == bars.len);
    assert(an.drawdown_curve.len == bars.len);
    assert(an.total_trades >= 1);
    assert(an.total_fees > 0.0);
    assert(an.exposure_pct > 0.0);
    // Verify request.security("4h", close) is strictly causal: initial bars before first completed 4h bar are invalid, later bars valid
    let htf_ser = arena.series[1];
    assert(htf_ser.point_len == bars.len);
    assert(!arena.points[htf_ser.point_start].valid);
    assert(arena.points[htf_ser.point_start + bars.len - 1].valid);

    // 4. 2D Parameter Grid + Walk-Forward OOS + Monte Carlo Resampling
    var fasts: i64[>..] = [5, 9, 13];
    var slows: i64[>..] = [18, 25, 35];
    var grid = kt_backtest::ParamGrid2D { .. };
    kt_backtest::run_ema_param_grid_2d(bars[..], fasts[..], slows[..], cfg, grid);
    assert(grid.rows == 3 && grid.cols == 3 && grid.sharpe_grid.len == 9);
    assert(grid.plateau_score >= 0.0 && grid.plateau_score <= 1.0);

    var wfo = kt_backtest::WalkForwardReport { .. };
    kt_backtest::run_ema_walk_forward(bars[..], 3, 70, fasts[..], slows[..], cfg, wfo);
    assert(wfo.folds.len == 3);
    for fld in wfo.folds {
        assert(fld.is_end == fld.oos_start && fld.oos_end > fld.oos_start);
    }

    var mc_trades: kt_backtest::TradeRecord[>..] = [];
    for k in 0..12 {
        mc_trades.push(kt_backtest::TradeRecord { net_pnl: if (k % 3) == 0 { -220.0 } else { 190.0 }, .. });
    }
    let mc = kt_backtest::run_monte_carlo_trades(mc_trades[..], 10000.0, 200, 25.0, 42);
    assert(mc.runs == 200 && mc.dd_p99_pct >= mc.dd_p95_pct && mc.dd_p95_pct >= mc.dd_p50_pct);
}

fn test_p3_paper_oms_formula_spread_and_screener() {
    // 1. Formally verified Paper & Replay OMS (Bracket OCO + SL drag + Replay lookahead guard + Journal)
    assert(kt_exec::oms_can_lock_margin(1000000, 500000, 500));
    assert(!kt_exec::oms_can_lock_margin(100000, 500000, 500));
    assert(kt_exec::oms_cash_after_lock(1000000, 500000, 500) == 499500);
    assert(kt_exec::oms_oco_sibling_should_cancel(2, 1, 7, 7, true));
    assert(!kt_exec::oms_oco_sibling_should_cancel(1, 1, 7, 7, true));
    assert(!kt_exec::oms_replay_bar_allowed(15, true, 10));
    assert(kt_exec::oms_replay_bar_allowed(10, true, 10));

    var acc = kt_exec::PaperAccount { .. };
    kt_exec::oms_reset_account(acc, 10000.0);
    let oid = kt_exec::oms_submit_bracket_sized(acc, "BTCUSDT", "1h", true, 100.0, 98.0, 104.0, 5, 1700000000000);
    assert(oid > 0 && acc.positions.len == 1 && acc.positions[0].side == 1);
    assert(acc.orders.len == 3); // 1 filled market + 2 working OCO (SL & TP)
    // Modify SL price (simulating chart drag)
    assert(kt_exec::oms_modify_order_price(acc, acc.orders[0].id, 98.5));
    // Replay lookahead guard: bar_idx 12 > cut 8 must NOT trigger SL even if low hits 90
    let future_b = kt_model::OHLCV { time: 1700003600000, open: 100.0, high: 101.0, low: 90.0, close: 95.0, volume: 100.0, .. };
    kt_exec::oms_step_bar(acc, "BTCUSDT", "1h", future_b, 12, true, 8);
    assert(acc.positions[0].side == 1 && acc.journal.len == 0);
    // Conservative SL-first when both SL (98.5) and TP (104.0) hit on allowed bar -> OCO TP auto-cancelled + Journal logged!
    let both_hit = kt_model::OHLCV { time: 1700003600000, open: 100.0, high: 106.0, low: 97.0, close: 102.0, volume: 120.0, .. };
    kt_exec::oms_step_bar(acc, "BTCUSDT", "1h", both_hit, 6, true, 8);
    assert(acc.positions[0].side == 0 && acc.journal.len == 1 && acc.margin_cents == 0);
    assert(acc.journal[0].exit_reason[..] == "SL");
    assert(acc.journal[0].recipe_uri.len > 20);
    let tp_cancelled = match acc.orders[1].status { Cancelled => true, _ => false };
    assert(tp_cancelled);

    // 2. Synthetic Formula / Spread / Ratio Chart Engine
    assert(!kt_model::is_formula_symbol("BTC-USD"));
    assert(!kt_model::is_formula_symbol("BTC-PERP"));
    let sp = kt_model::parse_formula_expr("ETHUSDT/BTCUSDT");
    assert(sp.valid && sp.op == kt_model::FORMULA_OP_DIV && sp.lhs[..] == "ETHUSDT" && sp.rhs[..] == "BTCUSDT");
    let sp2 = kt_model::parse_formula_expr("BTC-PERP-BTCUSDT");
    assert(sp2.valid && sp2.op == kt_model::FORMULA_OP_SUB && sp2.lhs[..] == "BTC-PERP" && sp2.rhs[..] == "BTCUSDT");

    var ba: kt_model::OHLCV[>..] = [];
    var bb: kt_model::OHLCV[>..] = [];
    kt_data::generate_fixture_bars("ETHUSDT", "1h", 120, ba);
    kt_data::generate_fixture_bars("BTCUSDT", "1h", 120, bb);
    var synth: kt_model::OHLCV[>..] = [];
    kt_model::synthesize_formula_bars(ba[..], bb[..], sp.op, synth);
    assert(synth.len == 120 && synth[0].close > 0.0 && synth[0].high >= synth[0].low);

    // 3. Cross-Market Multi-Factor Screener & 5-TF MTF Confluence
    let flt = kt_screen::ScanFilter { .. };
    var rows: kt_screen::ScanResultRow[>..] = [];
    let r_btc, ok_btc = kt_screen::scan_symbol_bars("BTCUSDT", "1h", bb[..], 0.0001, flt);
    let r_eth, ok_eth = kt_screen::scan_symbol_bars("ETHUSDT", "1h", ba[..], -0.0002, flt);
    assert(ok_btc && ok_eth);
    assert(r_btc.mtf_score >= -5 && r_btc.mtf_score <= 5);
    rows.push(r_btc);
    rows.push(r_eth);
    kt_screen::sort_scan_rows(rows);
    assert(rows.len == 2 && abs(rows[0].composite_score) >= abs(rows[1].composite_score));
}
