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

    // Exercise P2 GPU Analytics painters (Equity+DD, 2D Param Heatmap, Correlation Matrix)
    var fasts: i64[>..] = [5, 9, 13];
    var slows: i64[>..] = [18, 25, 35];
    var grid = kt_backtest::ParamGrid2D { .. };
    let bcfg = kt_backtest::BacktestConfig { initial_capital: 10000.0, taker_fee_bps: 5.0, slippage_bps: 3.0, .. };
    kt_backtest::run_ema_param_grid_2d(host.display_bars[..], fasts[..], slows[..], bcfg, grid);
    var an = kt_backtest::BacktestAnalytics { .. };
    var lsig: f64[>..] = []; var ssig: f64[>..] = []; var xsig: f64[>..] = [];
    kt_backtest::eval_ema_cross_signals(host.display_bars[..], 5, 18, lsig, xsig);
    kt_backtest::run_institutional_backtest(host.display_bars[..], lsig[..], ssig[..], xsig[..], bcfg, an);

    var b_eth: kt_model::OHLCV[>..] = [];
    kt_data::generate_fixture_bars("ETHUSDT", "1h", 240, b_eth);
    var r0: f64[>..] = []; var r1: f64[>..] = [];
    kt_risk::compute_returns_from_bars(host.display_bars[..], r0);
    kt_risk::compute_returns_from_bars(b_eth[..], r1);
    var flat: f64[>..] = [];
    for v in r0 { flat.push(v); }
    for v in r1 { flat.push(v); }
    var offs: i64[>..] = [0, r0.len];
    var lens: i64[>..] = [r0.len, r1.len];
    var wts: f64[>..] = [0.6, 0.4];
    var pr = kt_risk::PortfolioRiskReport { .. };
    kt_risk::compute_portfolio_risk(flat[..], offs[..], lens[..], wts[..], 0, 365.0, pr);
    var lbls: u8[..16][2] = ["BTC", "ETH"];

    kt_gpu::canvas_begin(canvas, 640.0, 360.0, 1.0, tok.bg);
    kt_render::paint_equity_drawdown_panel(canvas, tok, 0.0, 0.0, 640.0, 180.0, an, true, 4.2, 0.82, true, 1.5, 12.4);
    kt_render::paint_param_heatmap_2d(canvas, tok, 0.0, 180.0, 320.0, 180.0, grid);
    kt_render::paint_correlation_matrix(canvas, tok, 320.0, 180.0, 320.0, 180.0, pr, lbls[..]);
    kt_gpu::gpu_render_to(renderer, canvas, host.rt, 640, 360);
    let px2 = gfx::read_pixels(host.rt);
    assert(px2.len == 640 * 360 * 4);

    // Exercise P3 GPU Paper/Replay Trade Overlays, Click-DOM Hit, Screener Table & Journal Panel
    var acc = kt_exec::PaperAccount { .. };
    kt_exec::oms_reset_account(acc, 10000.0);
    let p_oid = kt_exec::oms_submit_bracket_sized(acc, "BTCUSDT", "1h", true, ref_px, ref_px * 0.99, ref_px * 1.01, 10, host.display_bars[host.display_bars.len - 1].time);
    assert(p_oid > 0);
    var ol_hits: kt_render::OrderLineHit[>..] = [];
    var srows: kt_screen::ScanResultRow[>..] = [];
    let srow, sok = kt_screen::scan_symbol_bars("BTCUSDT", "1h", host.display_bars[..], 0.0001, kt_screen::ScanFilter { .. });
    assert(sok);
    srows.push(srow);
    let dpx, _, dhit = kt_render::dom_hit_price_at_y(main_pane, host.pl.panes[0].scale, ob, main_pane.x + main_pane.data_w - 20.0, main_pane.y + main_pane.h * 0.5);
    assert(dhit && dpx > 0.0);

    kt_gpu::canvas_begin(canvas, 640.0, 360.0, 1.0, tok.bg);
    kt_render::paint_position_and_order_lines(canvas, tok, main_pane, host.pl.panes[0].scale, "BTCUSDT", acc.positions[..], acc.orders[..], ref_px, 2, ol_hits);
    assert(ol_hits.len == 2); // SL & TP order lines registered
    kt_render::paint_screener_table(canvas, tok, 0.0, 180.0, 320.0, 180.0, srows[..], 0);
    kt_render::paint_journal_panel(canvas, tok, 320.0, 180.0, 320.0, 180.0, acc.journal[..], kt_exec::oms_equity_usd(acc), acc.cash_cents / 100.0, acc.margin_cents / 100.0);
    kt_gpu::gpu_render_to(renderer, canvas, host.rt, 640, 360);

    // Exercise P4 GPU Options GEX/IV Smile, Seasonality Heatmap, Stress Cards & Fundamentals/Macro
    var cts: kt_options::OptionContract[>..] = [];
    let exp_ms = host.display_bars[host.display_bars.len - 1].time + 30 * 86400000;
    for si in -3..4 {
        let sk = ref_px * (1.0 + si * 0.05);
        cts.push(kt_options::OptionContract { strike: sk, expiry_ms: exp_ms, is_call: true,  mark_iv: 0.55 + abs(si) * 0.02, open_int: 200.0 + si * 30.0, .. });
        cts.push(kt_options::OptionContract { strike: sk, expiry_ms: exp_ms, is_call: false, mark_iv: 0.58 + abs(si) * 0.02, open_int: 220.0 - si * 30.0, .. });
    }
    var surf = kt_options::OptionSurfaceSummary { .. };
    kt_options::analyze_option_chain("BTC", ref_px, 56.0, host.display_bars[host.display_bars.len - 1].time, 0.045, cts[..], surf);
    let sea = kt_analytics::compute_seasonality(host.display_bars[..]);
    var stress: kt_risk::StressScenarioResult[4] = [kt_risk::StressScenarioResult { .. }; 4];
    kt_risk::run_stress_scenarios(10000.0, 0.7, 0.3, 2.0, 4.0, 15.0, stress);
    let arb = kt_analytics::compute_stat_arb_report(b_eth[..], host.display_bars[..]);
    var qrevs: f64[>..] = [26000.0, 30000.0, 35000.0, 39000.0];
    var qfcfs: f64[>..] = [12000.0, 14000.0, 16000.0, 18000.0];
    var ycl: u8[..12][3] = ["T-Bills", "T-Notes", "T-Bonds"];
    var ycr: f64[>..] = [4.48, 3.82, 4.16];
    kt_render::center_viewport_on_bar(host.vp, host.display_bars.len, main_pane.data_w, 60);

    kt_gpu::canvas_begin(canvas, 640.0, 360.0, 1.0, tok.bg);
    kt_render::paint_options_gex_and_smile(canvas, tok, 0.0, 0.0, 640.0, 140.0, surf, "BSM SYNTHETIC");
    kt_render::paint_fundamentals_or_macro_panel(canvas, tok, 0.0, 140.0, 320.0, 160.0, "NVDA", true, "SEC XBRL DEMO", 182.0, 84.0, 46.8, 52.0, 32.0, 18.0, 2.4, 28.8, 4, qrevs[..], qfcfs[..], 3, ycl[..], ycr[..], -32.0, "INVERTED", arb);
    kt_render::paint_seasonality_grid(canvas, tok, 320.0, 140.0, 320.0, 160.0, sea);
    kt_render::paint_stress_test_strip(canvas, tok, 0.0, 304.0, 640.0, 52.0, stress);
    kt_gpu::gpu_render_to(renderer, canvas, host.rt, 640, 360);

    // Exercise P5 GPU Portfolio Rebalancer + Regime Attribution + Carry + On-Chain M2 painter
    var flat_bars: kt_model::OHLCV[>..] = [];
    for b in host.display_bars { flat_bars.push(b); }
    for b in b_eth { flat_bars.push(b); }
    var poffs: i64[>..] = [0, host.display_bars.len];
    var plens: i64[>..] = [host.display_bars.len, b_eth.len];
    var prep = kt_portfolio::PortfolioBacktestReport { .. };
    let pcfg = kt_portfolio::PortfolioBacktestConfig { scheme: kt_portfolio::AllocScheme.RiskParityInvVol, rebal_cadence_bars: 24, .. };
    kt_portfolio::run_portfolio_rebalance(flat_bars[..], poffs[..], plens[..], 0, 8760.0, pcfg, prep);
    let reg = kt_analytics::analyze_market_regime(host.display_bars[..], 8760.0);
    var rattr: kt_analytics::RegimeAttributionRow[4] = [kt_analytics::RegimeAttributionRow { .. }; 4];
    kt_analytics::compute_regime_attribution(host.display_bars[..], an.trades[..], rattr);
    let vcarry = kt_analytics::compute_venue_carry("BTCUSDT", ref_px, ref_px * 1.0005, ref_px * 1.0008, 0.00018, "DEMO CARRY");
    kt_gpu::canvas_begin(canvas, 640.0, 360.0, 1.0, tok.bg);
    kt_render::paint_portfolio_rebalancer_panel(canvas, tok, 0.0, 0.0, 640.0, 220.0, prep, kt_portfolio::scheme_name(pcfg.scheme), lbls[..], reg, rattr, vcarry, 226.4, 62.5, 114.2, "DEFILLAMA DEMO");
    kt_gpu::gpu_render_to(renderer, canvas, host.rt, 640, 360);
    let px5 = gfx::read_pixels(host.rt);
    assert(px5.len == 640 * 360 * 4);
    print("ktrade-render offscreen Metal GPU & Orderflow/P2/P3/P4/P5 test passed!\n");
}
