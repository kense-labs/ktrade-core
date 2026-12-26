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
