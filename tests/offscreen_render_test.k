import gfx;
import os;
import std;
import ktrade_core;
import kense_plugin_protocol;
import ktrade_render from "..";

fn main() {
    assert(gfx::open_headless(640, 360));
    defer gfx::close();

    var renderer = kt_gpu::KtGpuRenderer { .. };
    var canvas = kt_gpu::KtCanvas { .. };
    var arena = kt_model::IndicatorArena { .. };
    var drawings = kt_draw::DrawingStore { .. };
    var host = kt_render::EmbeddedChartHost { .. };
    assert(kt_render::embedded_init(host, renderer, 1.0));
    defer kt_render::embedded_destroy(host);
    defer kt_gpu::gpu_destroy(renderer);

    var recipe = kplugin::TradeRecipe { .. };
    kplugin::copy_trunc_str32(recipe.symbol, "BTCUSDT");
    kplugin::copy_trunc_str16(recipe.timeframe, "1h");
    assert(kplugin::recipe_add_indicator(recipe, "ema"));
    assert(kplugin::recipe_add_indicator(recipe, "rsi"));

    var empty_bars: kt_model::OHLCV[>..] = [];
    kt_render::embedded_apply_recipe(host, arena, recipe, empty_bars[..], "DEMO FIXTURE");
    assert(host.display_bars.len == 240);
    assert(arena.instances.len == 2);

    let script = "strategy(\"EMA Cross\", overlay=true)\nfast = ta.ema(close, 9)\nslow = ta.ema(close, 21)\nplot(fast, color=#22C55E)\nstrategy.entry(\"L\", strategy.long, when=ta.crossover(fast, slow))\nstrategy.close(\"L\", when=ta.crossunder(fast, slow))";
    let diag = kt_render::embedded_run_pine(host, arena, script);
    assert(diag.ok && host.last_backtest.total_trades > 0);

    // First offscreen render
    assert(kt_render::embedded_render_if_dirty(host, renderer, canvas, arena, drawings, 640.0, 360.0, 1.0));
    assert(host.rt.id != 0 && host.rt_w == 640 && host.rt_h == 360 && host.rt_version == 1);
    // Stationary frame skips GPU re-render
    assert(!kt_render::embedded_render_if_dirty(host, renderer, canvas, arena, drawings, 640.0, 360.0, 1.0));

    // Verify offscreen texture has non-uniform chart pixels (candles + grid + HUD)
    let pixels = gfx::read_pixels(host.rt);
    assert(pixels.len == 640 * 360 * 4);
    var non_bg: i64 = 0;
    let bg_r = pixels[0];
    let bg_g = pixels[1];
    let bg_b = pixels[2];
    var i: i64 = 0;
    while i < pixels.len {
        if pixels[i] != bg_r || pixels[i + 1] != bg_g || pixels[i + 2] != bg_b {
            non_bg += 1;
        }
        i += 4;
    }
    assert(non_bg > 5000);

    // Zoom + pan trigger re-render
    kt_render::embedded_on_wheel(host, 300.0, 1.0);
    assert(kt_render::embedded_render_if_dirty(host, renderer, canvas, arena, drawings, 640.0, 360.0, 1.0));
    assert(host.rt_version == 2);

    // Export offscreen render target directly to PNG
    let out_path = "/tmp/ktrade_render_offscreen_test.png";
    assert(kt_render::embedded_export_png(host, out_path));
    var raw: u8[>..] = [];
    let ok = os::read_file(out_path, raw);
    assert(ok && raw.len > 1000 && raw[0] == 0x89 && raw[1] == 'P' && raw[2] == 'N' && raw[3] == 'G');

    // Exercise GPU Orderflow painters (DOM Ladder, Footprint Cells, TimelineMarks, Derivatives Strip)
    var ob = kt_orderflow::OrderBookL2 { .. };
    let ref_px = host.display_bars[host.display_bars.len - 1].close;
    var bids: kt_orderflow::OrderBookLevel[>..] = [
        kt_orderflow::OrderBookLevel { price: ref_px * 0.999, qty: 14.5, orders: 4 },
        kt_orderflow::OrderBookLevel { price: ref_px * 0.996, qty: 42.0, orders: 11 },
    ];
    var asks: kt_orderflow::OrderBookLevel[>..] = [
        kt_orderflow::OrderBookLevel { price: ref_px * 1.001, qty: 8.0, orders: 2 },
        kt_orderflow::OrderBookLevel { price: ref_px * 1.004, qty: 29.0, orders: 7 },
    ];
    assert(kt_orderflow::ob_apply_snapshot(ob, "BTCUSDT", 100, host.display_bars[host.display_bars.len - 1].time, bids[..], asks[..]));
    var marks: kt_model::TimelineMark[>..] = [];
    var mk = kt_model::TimelineMark { id: 1, time: host.display_bars[host.display_bars.len - 10].time, kind: kt_model::TimelineEventKind.Filing10Q, color: kt_theme::col_info(), .. };
    mk.label.append("10-Q");
    marks.push(mk);
    let deriv = kt_model::DerivativePoint { funding_rate: 0.0001, open_interest: 50200.0, basis_bps: -1.5, .. };
    let tok = kt_theme::tokens_for_mode(kt_theme::ThemeMode.Dark);
    let main_pane = host.pl.panes[0].bounds;
    kt_gpu::canvas_begin(canvas, 640.0, 360.0, 1.0, tok.bg);
    kt_render::paint_dom_ladder(canvas, tok, main_pane, host.pl.panes[0].scale, ob);
    kt_render::paint_timeline_marks(canvas, tok, host.vp, main_pane, host.display_bars[..], marks[..]);
    kt_render::paint_microstructure_strip(canvas, tok, main_pane, deriv, true, true, true);
    kt_gpu::gpu_render_to(renderer, canvas, host.rt, 640, 360);
    print("ktrade-render offscreen Metal GPU & Orderflow/DOM/TimelineMark test passed!\n");
}
