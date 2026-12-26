// KTrade Render — Reusable Zero-Copy Offscreen EmbeddedChartHost
// Shared by KChat Desktop (`kgpui::desktop::bind_external_asset`) and KStudio Desktop (`gpu_host::ExternalSurface`).
// Note: Caller owns root structs (`KtGpuRenderer`, `KtCanvas`, `IndicatorArena`, `DrawingStore`) at top level,
// allowing one GPU pipeline/font-atlas (`KtGpuRenderer`) to drive multiple embedded charts with zero duplication.
namespace kt_render;

import std;
import math;
import gfx;
import ktrade_core;
import kense_plugin_protocol;
import .coord_system;
import .scene_graph;
import .gpu_backend;
import .chart_painter;
import .drawing_painter;

root struct EmbeddedChartHost {
    rt:             gfx::Texture = gfx::Texture { id: 0 },
    rt_w:           i32 = 0,
    rt_h:           i32 = 0,
    rt_version:     u64 = 0,
    logical_w:      f32 = 0.0,
    logical_h:      f32 = 0.0,
    dpr:            f32 = 1.0,
    dark_theme:     bool = true,
    symbol:         u8[..32] = "BTCUSDT",
    timeframe:      u8[..16] = "1h",
    source_badge:   u8[..32] = "DEMO FIXTURE",
    raw_bars:       kt_model::OHLCV[>..] = [],
    display_bars:   kt_model::OHLCV[>..] = [],
    vp:             ViewportState = ViewportState { .. },
    pl:             PaneLayout = PaneLayout { .. },
    cfg:            ChartPaintConfig = ChartPaintConfig { .. },
    vpvr_cache:     VpvrCache = VpvrCache { .. },
    next_uid:       i64 = 1,
    next_pane_id:   i32 = 1,
    dirty:          bool = true,
    dragging:       bool = false,
    drag_last_x:    f32 = 0.0,
    drag_last_y:    f32 = 0.0,
    last_script_ok: bool = false,
    last_backtest:  kt_script::BacktestReport = kt_script::BacktestReport { .. },
    pine_inputs:    kt_script::PineInputSpec[8] = [kt_script::PineInputSpec { .. }; 8],
    pine_in_count:  i64 = 0,
}

fn embedded_init(h: EmbeddedChartHost&, renderer: kt_gpu::KtGpuRenderer&, dpr: f32 = 1.0) -> bool {
    h.dpr = max(1.0, dpr);
    h.vp = default_viewport();
    h.pl = pane_layout_init();
    h.cfg = ChartPaintConfig {
        cell_idx: -1,
        show_attribution: false,
        show_watermark: true,
        show_volume: true,
        ..
    };
    h.dirty = true;
    if !renderer.initialized {
        return kt_gpu::gpu_init(renderer, h.dpr);
    }
    true
}

fn embedded_destroy(h: EmbeddedChartHost&) {
    if h.rt.id != 0 {
        gfx::release(h.rt);
        h.rt = gfx::Texture { id: 0 };
        h.rt_w = 0;
        h.rt_h = 0;
    }
}

fn embedded_set_theme(h: EmbeddedChartHost&, dark: bool) {
    if h.dark_theme != dark {
        h.dark_theme = dark;
        h.dirty = true;
    }
}

fn embedded_recompute_all(h: EmbeddedChartHost&, arena: kt_model::IndicatorArena&) {
    h.display_bars.clear();
    if h.raw_bars.len > 0 {
        kt_styles::resolve_display_bars(h.cfg.price_style, h.raw_bars[..], h.display_bars);
    }
    kt_model::indicator_arena_clear_outputs(arena);
    for i in 0..arena.instances.len {
        if !arena.instances[i].is_script {
            kt_ind::evaluate_indicator_instance(arena.instances[i], h.display_bars[..], arena);
        }
    }
    h.pl.scale_rev += 1;
    h.vpvr_cache.valid = false;
    h.dirty = true;
}

fn embedded_set_bars(
    h: EmbeddedChartHost&,
    arena: kt_model::IndicatorArena&,
    symbol: const u8[:],
    tf: const u8[:],
    source_badge: const u8[:],
    bars: const kt_model::OHLCV[:],
) {
    kt_model::copy_str32(h.symbol, symbol);
    h.timeframe.clear();
    let tn = min(tf.len, 16);
    if tn > 0 { h.timeframe.append(tf[0..tn]); } else { h.timeframe.append("1h"); }
    kt_model::copy_str32(h.source_badge, source_badge);

    h.raw_bars.clear();
    for b in bars { h.raw_bars.push(b); }
    let info = kt_data::find_symbol_info(h.symbol[..]);
    h.cfg.decimals = info.decimals;
    embedded_recompute_all(h, arena);
    let fit_w = if h.logical_w > 120.0 { h.logical_w - h.pl.right_axis_w } else { 640.0 };
    fit_bars(h.vp, h.display_bars.len, fit_w, min(h.display_bars.len, 96), 8.0);
    h.dirty = true;
}

fn embedded_load_demo_bars(h: EmbeddedChartHost&, arena: kt_model::IndicatorArena&, symbol: const u8[:], tf: const u8[:], count: i64 = 240) {
    var bars: kt_model::OHLCV[>..] = [];
    kt_data::generate_fixture_bars(symbol, tf, max(32, count), bars);
    embedded_set_bars(h, arena, symbol, tf, "DEMO FIXTURE", bars[..]);
}

fn embedded_clear_indicators(h: EmbeddedChartHost&, arena: kt_model::IndicatorArena&) {
    arena.instances.clear();
    kt_model::indicator_arena_clear_outputs(arena);
    h.pl = pane_layout_init();
    h.next_pane_id = 1;
    h.cfg.show_vpvr = false;
    h.pl.scale_rev += 1;
    h.dirty = true;
}

fn embedded_add_indicator(h: EmbeddedChartHost&, arena: kt_model::IndicatorArena&, spec_id: const u8[:]) -> bool {
    if spec_id == "vpvr" {
        h.cfg.show_vpvr = true;
        h.dirty = true;
        return true;
    }
    let spec, ok = kt_ind::find_indicator_spec(spec_id);
    if !ok { return false; }

    var inst = kt_model::IndicatorInstance {
        uid: h.next_uid,
        cell_idx: 0,
        overlay: spec.overlay,
        pane_id: 0,
        visible: true,
        param0: spec.p0,
        param1: spec.p1,
        param2: spec.p2,
        color0: spec.color0,
        color1: spec.color1,
        color2: spec.color2,
        ..
    };
    h.next_uid += 1;
    inst.spec_id.append(spec.id[..]);
    kt_model::copy_str64(inst.title, spec.name[..]);
    kt_model::copy_str32(inst.short_title, spec.short_name[..]);

    if !spec.overlay {
        let pid = h.next_pane_id;
        h.next_pane_id += 1;
        inst.pane_id = pid;
        let _ = pane_layout_ensure_pane(h.pl, pid, spec.short_name[..]);
    }

    if h.display_bars.len > 0 {
        kt_ind::evaluate_indicator_instance(inst, h.display_bars[..], arena);
    }
    arena.instances.push(inst);
    h.pl.scale_rev += 1;
    h.dirty = true;
    true
}

fn parse_price_style(s: const u8[:]) -> kt_model::PriceStyle {
    if s == "heikin_ashi" || s == "ha" { return kt_model::PriceStyle.HeikinAshi; }
    if s == "line" { return kt_model::PriceStyle.Line; }
    if s == "area" { return kt_model::PriceStyle.Area; }
    if s == "bars" { return kt_model::PriceStyle.Bars; }
    if s == "hollow" { return kt_model::PriceStyle.HollowCandles; }
    if s == "renko" { return kt_model::PriceStyle.Renko; }
    if s == "range" || s == "range_bars" { return kt_model::PriceStyle.RangeBars; }
    if s == "volume" || s == "volume_bars" { return kt_model::PriceStyle.VolumeBars; }
    kt_model::PriceStyle.Candles
}

fn embedded_apply_recipe(
    h: EmbeddedChartHost&,
    arena: kt_model::IndicatorArena&,
    recipe: const kplugin::TradeRecipe&,
    bars: const kt_model::OHLCV[:],
    source_badge: const u8[:],
) {
    h.dark_theme = recipe.theme[..] != "light";
    h.cfg.price_style = parse_price_style(recipe.price_style[..]);
    embedded_clear_indicators(h, arena);
    if bars.len > 0 {
        embedded_set_bars(h, arena, recipe.symbol[..], recipe.timeframe[..], source_badge, bars);
    } else {
        embedded_load_demo_bars(h, arena, recipe.symbol[..], recipe.timeframe[..], 240);
    }
    let ic = clamp(recipe.indicator_count, 0, kplugin::MAX_RECIPE_INDICATORS);
    for i in 0..ic {
        let _ = embedded_add_indicator(h, arena, recipe.indicators[i][..]);
    }
    h.dirty = true;
}

fn embedded_run_pine(
    h: EmbeddedChartHost&,
    arena: kt_model::IndicatorArena&,
    script_src: const u8[:],
    limits: kt_script::PineLimits = kt_script::PineLimits { .. },
) -> kt_script::ScriptDiag {
    var inst = kt_model::IndicatorInstance {
        uid: h.next_uid,
        cell_idx: 0,
        overlay: true,
        pane_id: 0,
        visible: true,
        is_script: true,
        ..
    };
    h.next_uid += 1;
    inst.spec_id.append("pine_strategy");
    kt_model::copy_str64(inst.title, "Pine Strategy");
    kt_model::copy_str32(inst.short_title, "Pine");

    var rep = kt_script::BacktestReport { .. };
    var inc: i64 = 0;
    let diag = kt_script::run_pine_script_sandboxed(
        script_src, h.display_bars[..], limits, inst, arena, rep, h.pine_inputs, inc
    );
    h.pine_in_count = inc;
    h.last_script_ok = diag.ok;
    h.last_backtest = rep;
    if diag.ok {
        if !inst.overlay {
            let pid = h.next_pane_id;
            h.next_pane_id += 1;
            inst.pane_id = pid;
            let _ = pane_layout_ensure_pane(h.pl, pid, inst.short_title[..]);
        }
        arena.instances.push(inst);
        h.pl.scale_rev += 1;
        h.dirty = true;
    }
    diag
}

fn embedded_on_pointer_move(h: EmbeddedChartHost&, local_x: f32, local_y: f32, inside: bool) {
    if h.dragging && inside {
        let dx = local_x - h.drag_last_x;
        h.drag_last_x = local_x;
        h.drag_last_y = local_y;
        if abs(dx) > 0.01 {
            pan_by_dx(h.vp, h.display_bars.len, h.pl.panes[0].bounds.data_w, dx);
            h.dirty = true;
        }
    }
    if !inside {
        if h.cfg.crosshair_active {
            h.cfg.crosshair_active = false;
            h.dirty = true;
        }
        return;
    }
    let data_w = h.pl.panes[0].bounds.data_w;
    let log_i = x_to_logical(h.vp, h.display_bars.len, 0.0, data_w, local_x);
    let idx = clamp(floor(log_i + 0.5) as i64, 0, max(0, h.display_bars.len - 1));
    if !h.cfg.crosshair_active || abs(h.cfg.crosshair_x - local_x) > 0.5 || abs(h.cfg.crosshair_y - local_y) > 0.5 {
        h.cfg.crosshair_active = true;
        h.cfg.crosshair_x = local_x;
        h.cfg.crosshair_y = local_y;
        h.cfg.crosshair_bar_idx = idx;
        h.dirty = true;
    }
}

fn embedded_on_pointer_button(h: EmbeddedChartHost&, local_x: f32, local_y: f32, pressed: bool) {
    h.dragging = pressed;
    h.drag_last_x = local_x;
    h.drag_last_y = local_y;
}

fn embedded_on_wheel(h: EmbeddedChartHost&, local_x: f32, delta_y: f32) {
    if abs(delta_y) < 0.001 || h.display_bars.len == 0 { return; }
    let factor: f32 = if delta_y > 0.0 { 1.12 } else { 0.89 };
    zoom_at_x(h.vp, h.display_bars.len, 0.0, h.pl.panes[0].bounds.data_w, local_x, factor, true);
    h.dirty = true;
}

fn embedded_reset_view(h: EmbeddedChartHost&) {
    for i in 0..h.pl.pane_count {
        h.pl.panes[i].scale.manual = false;
    }
    fit_bars(h.vp, h.display_bars.len, max(120.0, h.pl.panes[0].bounds.data_w), min(h.display_bars.len, 96), 8.0);
    h.pl.scale_rev += 1;
    h.dirty = true;
}

fn embedded_render_if_dirty(
    h: EmbeddedChartHost&,
    renderer: kt_gpu::KtGpuRenderer&,
    canvas: kt_gpu::KtCanvas&,
    arena: const kt_model::IndicatorArena&,
    drawings: const kt_draw::DrawingStore&,
    logical_w: f32,
    logical_h: f32,
    dpr: f32,
) -> bool {
    if !renderer.initialized { return false; }
    let w = max(64.0, logical_w);
    let hh = max(64.0, logical_h);
    let sc = max(1.0, dpr);
    let px_w = max(64, floor(w * sc + 0.5) as i32);
    let px_h = max(64, floor(hh * sc + 0.5) as i32);

    let size_changed = px_w != h.rt_w || px_h != h.rt_h || h.rt.id == 0
        || abs(w - h.logical_w) > 0.5 || abs(hh - h.logical_h) > 0.5;
    if size_changed {
        if h.rt.id != 0 { gfx::release(h.rt); }
        h.rt = gfx::render_target(px_w, px_h, gfx::RGBA8);
        if h.rt.id == 0 { return false; }
        h.rt_w = px_w;
        h.rt_h = px_h;
        h.logical_w = w;
        h.logical_h = hh;
        h.dpr = sc;
        h.dirty = true;
    }
    if !h.dirty { return false; }

    let mode = if h.dark_theme { kt_theme::ThemeMode.Dark } else { kt_theme::ThemeMode.Light };
    let tok = kt_theme::tokens_for_mode(mode);

    pane_layout_compute(h.pl, 0.0, 0.0, w, hh);
    if h.display_bars.len > 0 {
        update_pane_scales(h.pl, h.vp, h.display_bars[..], arena, -1);
    }

    kt_gpu::canvas_begin(canvas, w, hh, sc, tok.bg);
    let tf_lbl = kt_model::timeframe_label(h.timeframe[..]);
    if h.display_bars.len > 0 {
        let i0, i1 = visible_bar_range(h.vp, h.display_bars.len, h.pl.panes[0].bounds.data_w);
        if h.cfg.show_vpvr {
            vpvr_cache_update(h.vpvr_cache, h.display_bars[..], i0, i1, h.cfg.vpvr_rows);
        }
        paint_chart_cell(
            canvas, tok, h.pl, h.vp,
            h.raw_bars[..], h.display_bars[..], arena,
            h.symbol[..], tf_lbl, h.cfg,
            h.vpvr_cache, h.cfg.show_vpvr && h.vpvr_cache.valid,
        );
        let interval_ms = kt_model::timeframe_ms(h.timeframe[..]);
        for pi in 0..h.pl.pane_count {
            let ps = h.pl.panes[pi];
            if ps.bounds.h > 0.0 {
                paint_all_drawings(
                    canvas, tok, drawings, h.display_bars[..], interval_ms,
                    h.vp, ps.bounds, ps.scale, ps.pane_id, h.cfg.decimals,
                );
            }
        }
    }

    // Compact institutional HUD header inside chart top-left (symbol + TF + last close + source badge)
    var hdr: u8[>..] = [];
    hdr.append(h.symbol[..]);
    hdr.append(" · ");
    hdr.append(tf_lbl);
    if h.display_bars.len > 0 {
        let idx = if h.cfg.crosshair_active && h.cfg.crosshair_bar_idx >= 0 && h.cfg.crosshair_bar_idx < h.display_bars.len {
            h.cfg.crosshair_bar_idx
        } else {
            h.display_bars.len - 1
        };
        let b = h.display_bars[idx];
        var pbuf: u8[>..] = [];
        kt_format::format_price(pbuf, b.close, h.cfg.decimals);
        hdr.append("  C ");
        hdr.append(pbuf[..]);
    }
    kt_gpu::canvas_rounded_rect(canvas, 8.0, 8.0, min(w - 84.0, 320.0), 22.0, 5.0, kt_theme::with_alpha(tok.surface_elev, 0.86), tok.border, 1.0);
    kt_gpu::canvas_text(canvas, 15.0, 12.0, hdr[..], 11.5, kt_gpu::FontWeight.SemiBold, true, tok.fg_bright);
    if h.source_badge.len > 0 && w > 380.0 {
        let bx = min(w - 84.0, 320.0) + 14.0;
        let is_live = h.source_badge[..] == "BINANCE LIVE" || h.source_badge[..] == "COINBASE LIVE" || h.source_badge[..] == "HYPERLIQUID LIVE";
        let bcol = if is_live { kt_theme::hex(0x22C55E) } else { kt_theme::hex(0xF59E0B) };
        kt_gpu::canvas_rounded_rect(canvas, bx, 8.0, 96.0, 22.0, 5.0, kt_theme::with_alpha(bcol, 0.16), kt_theme::with_alpha(bcol, 0.45), 1.0);
        kt_gpu::canvas_text(canvas, bx + 8.0, 12.0, h.source_badge[..], 10.0, kt_gpu::FontWeight.SemiBold, true, bcol);
    }

    kt_gpu::gpu_render_to(renderer, canvas, h.rt, px_w, px_h);
    h.rt_version += 1;
    h.dirty = false;
    true
}

fn embedded_export_png(h: const EmbeddedChartHost&, path: const u8[:]) -> bool {
    if h.rt.id == 0 || path.len == 0 { return false; }
    gfx::save_png(h.rt, path)
}
