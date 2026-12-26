// KTrade Renderer — Pixel-Accurate Vela Chart & Chrome Painter
// Renders Backdrop, Grid, Watermark, Session Shading, All 10 Price Styles, Volume, VPVR,
// Indicator Series/Fills/Levels/TradeMarks, Right Price Axis + Two-Row Countdown Chip,
// Bottom Time Axis, Crosshair + #595959 Axis Chips, Pane Separators, and Vela™ Logo.

namespace kt_render;

import std;
import math;
import ktrade_core;
import .coord_system;
import .scene_graph;
import .gpu_backend;

// Zero-allocation per-cell VPVR profile cache (avoids rebuilding VPVR on every stationary frame)
struct VpvrCache {
    valid:          bool = false,
    cache_i0:       i64 = -1,
    cache_i1:       i64 = -1,
    cache_len:      i64 = -1,
    cache_rows:     i64 = 0,
    cache_last_v:   f64 = -1.0,
    row_count:      i64 = 0,
    row_h:          f64 = 0.0,
    max_total:      f64 = 0.0,
    poc:            i64 = 0,
    va_from:        i64 = 0,
    va_to:          i64 = 0,
    prices:         f64[64] = [0.0; 64],
    ups:            f64[64] = [0.0; 64],
    downs:          f64[64] = [0.0; 64],
}

struct ChartPaintConfig {
    cell_idx:          i32 = -1,   // -1 = all arena instances; >=0 = filter strictly to cell_idx
    price_style:       kt_model::PriceStyle = kt_model::PriceStyle.Candles,
    show_grid_v:       bool = true,
    show_grid_h:       bool = true,
    show_watermark:    bool = true,
    show_price_line:   bool = true,
    show_countdown:    bool = true,
    show_volume:       bool = true,
    show_vpvr:         bool = false,
    show_session_bg:   bool = false,
    show_attribution:  bool = true,
    show_glow:         bool = false,
    vpvr_rows:         i64 = 24,
    vpvr_width_frac:   f32 = 0.22,
    tz_offset_sec:     i64 = 0,
    decimals:          i32 = 2,
    countdown_sec:     i64 = 24234, // e.g., 6:43:54
    crosshair_active:  bool = false,
    crosshair_x:       f32 = 0.0,
    crosshair_y:       f32 = 0.0,
    crosshair_bar_idx: i64 = -1,
    active_cell:       bool = true,
    is_multi_cell:     bool = false,
}

// Compute autoscale for main pane + every sub-pane from visible bars & visible indicators
fn update_pane_scales(
    pl: PaneLayout&,
    vp: const ViewportState&,
    display_bars: const kt_model::OHLCV[:],
    arena: const kt_model::IndicatorArena&,
    cell_idx: i32 = -1,
) {
    if display_bars.len == 0 { return; }
    let main_w = pl.panes[0].bounds.data_w;
    let i0, i1 = visible_bar_range(vp, display_bars.len, main_w);
    if i0 > i1 { return; }

    // O(1) autoscale cache hit when visible range & indicator/data revision are unchanged
    if pl.scale_cache_i0 == i0 && pl.scale_cache_i1 == i1 && pl.scale_cache_len == display_bars.len && pl.scale_cache_rev == pl.scale_rev {
        return;
    }
    pl.scale_cache_i0 = i0;
    pl.scale_cache_i1 = i1;
    pl.scale_cache_len = display_bars.len;
    pl.scale_cache_rev = pl.scale_rev;

    // Set Percent / Indexed100 baseline from first visible bar close
    pl.panes[0].scale.baseline = max(1e-9, display_bars[i0].close);

    // Main pane autoscale (bars + overlay indicators)
    if !pl.panes[0].scale.manual {
        var lo: f64 = 1e300;
        var hi: f64 = -1e300;
        for i in i0..(i1 + 1) {
            if display_bars[i].low < lo { lo = display_bars[i].low; }
            if display_bars[i].high > hi { hi = display_bars[i].high; }
        }
        // Include overlay indicator series in main scale
        for inst in arena.instances {
            if cell_idx >= 0 && inst.cell_idx != cell_idx { continue; }
            if !inst.visible || !inst.overlay || inst.is_volume || inst.is_vpvr || inst.is_compare { continue; }
            for si in inst.series_start..(inst.series_start + inst.series_len) {
                let ser = arena.series[si];
                for i in i0..(i1 + 1) {
                    if i < ser.point_len {
                        let pt = arena.points[ser.point_start + i];
                        if pt.valid {
                            if pt.value < lo { lo = pt.value; }
                            if pt.value > hi { hi = pt.value; }
                        }
                    }
                }
            }
        }
        if lo < hi { autoscale_range(pl.panes[0].scale, lo, hi); }
    }

    // Sub-panes autoscale
    for pi in 1..pl.pane_count {
        if pl.panes[pi].scale.manual { continue; }
        let pid = pl.panes[pi].pane_id;
        var lo: f64 = 1e300;
        var hi: f64 = -1e300;
        for inst in arena.instances {
            if cell_idx >= 0 && inst.cell_idx != cell_idx { continue; }
            if !inst.visible || inst.pane_id != pid { continue; }
            for si in inst.series_start..(inst.series_start + inst.series_len) {
                let ser = arena.series[si];
                for i in i0..(i1 + 1) {
                    if i < ser.point_len {
                        let pt = arena.points[ser.point_start + i];
                        if pt.valid {
                            if pt.value < lo { lo = pt.value; }
                            if pt.value > hi { hi = pt.value; }
                        }
                    }
                }
            }
            for li in inst.level_start..(inst.level_start + inst.level_len) {
                let lv = arena.levels[li];
                if lv.price < lo { lo = lv.price; }
                if lv.price > hi { hi = lv.price; }
            }
        }
        if lo < 1e200 && hi > -1e200 {
            autoscale_range(pl.panes[pi].scale, lo, hi);
        } else {
            autoscale_range(pl.panes[pi].scale, 0.0, 100.0);
        }
    }
}

// Choose visible time-axis tick bar indices with ~96px minimum spacing
fn compute_time_tick_indices(vp: const ViewportState&, bar_count: i64, data_w: f32, out: i64[>..]&) {
    out.clear();
    if bar_count <= 0 || data_w <= 20.0 { return; }
    let i0, i1 = visible_bar_range(vp, bar_count, data_w);
    if i0 > i1 { return; }
    let ppb = max(0.05, px_per_bar(vp));
    let min_px_gap: f32 = 96.0;
    var step = max(1, (ceil((min_px_gap / ppb) as f64)) as i64);
    // Round step to nice integer multiples for steady scrolling
    if step > 100 { step = ((step + 49) / 50) * 50; }
    else if step > 40 { step = ((step + 19) / 20) * 20; }
    else if step > 20 { step = ((step + 9) / 10) * 10; }
    else if step > 10 { step = ((step + 4) / 5) * 5; }
    else if step > 4 { step = ((step + 1) / 2) * 2; }

    let first = (i0 / step) * step;
    var idx = first;
    while idx <= i1 {
        if idx >= 0 && idx < bar_count {
            out.push(idx);
        }
        idx += step;
    }
}

// Paint background volume bars anchored to the bottom 18% of main pane (with pixel-column LOD when zoomed out)
fn paint_volume_bars(
    c: kt_gpu::KtCanvas&,
    tok: const kt_theme::VelaTokens&,
    vp: const ViewportState&,
    pane: PaneRect,
    bars: const kt_model::OHLCV[:],
    i0: i64,
    i1: i64,
) {
    var max_v: f64 = 0.0;
    for i in i0..(i1 + 1) {
        if bars[i].volume > max_v { max_v = bars[i].volume; }
    }
    if max_v <= 0.0 { return; }
    let vol_h = pane.h * 0.18;
    let base_y = pane.y + pane.h;
    let ppb = px_per_bar(vp);
    let up_c = kt_theme::with_alpha(tok.up, 0.45);
    let dn_c = kt_theme::with_alpha(tok.down, 0.45);

    if ppb < 1.5 {
        // Aggregate volume bars sharing a pixel column -> O(screen_width) even on 20,000 visible bars
        var cur_col: f32 = -1e9;
        var col_max_v: f64 = 0.0;
        var col_up = true;
        for i in i0..(i1 + 1) {
            let b = bars[i];
            let col = floor(logical_to_x(vp, bars.len, pane.x, pane.data_w, i) + 0.5);
            if col != cur_col {
                if cur_col > -1e8 && col_max_v > 0.0 {
                    let h = max(1.0, ((col_max_v / max_v) as f32) * vol_h);
                    kt_gpu::canvas_fill_rect(c, cur_col, base_y - h, 1.0, h, if col_up { up_c } else { dn_c });
                }
                cur_col = col;
                col_max_v = b.volume;
                col_up = b.close >= b.open;
            } else {
                if b.volume >= col_max_v {
                    col_max_v = b.volume;
                    col_up = b.close >= b.open;
                }
            }
        }
        if cur_col > -1e8 && col_max_v > 0.0 {
            let h = max(1.0, ((col_max_v / max_v) as f32) * vol_h);
            kt_gpu::canvas_fill_rect(c, cur_col, base_y - h, 1.0, h, if col_up { up_c } else { dn_c });
        }
        return;
    }

    let bw = kt_styles::candle_body_width(body_spacing(vp));
    for i in i0..(i1 + 1) {
        let b = bars[i];
        if b.volume <= 0.0 { continue; }
        let cx = logical_to_x(vp, bars.len, pane.x, pane.data_w, i);
        let h = max(1.0, ((b.volume / max_v) as f32) * vol_h);
        let col = if b.close >= b.open { up_c } else { dn_c };
        kt_gpu::canvas_fill_rect(c, floor(cx - bw * 0.5 + 0.5), base_y - h, bw, h, col);
    }
}

// Refresh zero-allocation fixed VPVR cache only when visible range or last bar volume changed
fn vpvr_cache_update(cache: VpvrCache&, bars: const kt_model::OHLCV[:], i0: i64, i1: i64, row_count: i64) {
    let rc = clamp(row_count, 8, 64);
    let last_v = if bars.len > 0 && i1 >= 0 && i1 < bars.len { bars[i1].volume } else { -1.0 };
    if cache.valid && cache.cache_i0 == i0 && cache.cache_i1 == i1 && cache.cache_len == bars.len
       && cache.cache_rows == rc && abs(cache.cache_last_v - last_v) < 1e-6 {
        return;
    }
    var prof = kt_ind::VpvrProfile { .. };
    kt_ind::build_vpvr_profile(bars, i0, i1, rc, 0.70, prof);
    cache.valid = prof.valid && prof.max_total > 0.0;
    cache.cache_i0 = i0;
    cache.cache_i1 = i1;
    cache.cache_len = bars.len;
    cache.cache_rows = rc;
    cache.cache_last_v = last_v;
    if !cache.valid { return; }
    cache.row_count = min(prof.rows.len, 64);
    cache.row_h = prof.row_h;
    cache.max_total = prof.max_total;
    cache.poc = prof.poc;
    cache.va_from = prof.va_from;
    cache.va_to = prof.va_to;
    for k in 0..cache.row_count {
        cache.prices[k] = prof.rows[k].price;
        cache.ups[k] = prof.rows[k].up;
        cache.downs[k] = prof.rows[k].down;
    }
}

fn paint_vpvr_from_cache(
    c: kt_gpu::KtCanvas&,
    tok: const kt_theme::VelaTokens&,
    pane: PaneRect,
    scale: const PriceScale&,
    cache: const VpvrCache&,
    width_frac: f32,
) {
    if !cache.valid || cache.max_total <= 0.0 || cache.row_count <= 0 { return; }
    let right_x = pane.x + pane.data_w;
    let max_w = pane.data_w * clamp(width_frac, 0.10, 0.50);
    let up_base = kt_theme::col_vpvr_up();
    let dn_base = kt_theme::col_vpvr_down();

    for k in 0..cache.row_count {
        let up = cache.ups[k];
        let dn = cache.downs[k];
        let total = up + dn;
        if total <= 0.0 { continue; }
        let y_top = price_to_y(cache.prices[k] + cache.row_h, scale, pane.y, pane.h);
        let y_bot = price_to_y(cache.prices[k], scale, pane.y, pane.h);
        let h = max(1.0, (y_bot - y_top) - 1.0);
        let w = ((total / cache.max_total) as f32) * max_w;
        let up_w = ((up / total) as f32) * w;
        let alpha = (if k >= cache.va_from && k <= cache.va_to { kt_ind::VPVR_VA_ALPHA } else { kt_ind::VPVR_OUTSIDE_ALPHA }) * 0.68;

        if up_w > 0.5 {
            kt_gpu::canvas_fill_rect(c, right_x - w, y_top, up_w, h, kt_theme::with_alpha(up_base, alpha));
        }
        if w - up_w > 0.5 {
            kt_gpu::canvas_fill_rect(c, right_x - w + up_w, y_top, w - up_w, h, kt_theme::with_alpha(dn_base, alpha));
        }
    }

    let poc = clamp(cache.poc, 0, cache.row_count - 1);
    let py_top = price_to_y(cache.prices[poc] + cache.row_h, scale, pane.y, pane.h);
    let py_bot = price_to_y(cache.prices[poc], scale, pane.y, pane.h);
    let ph = max(2.0, (py_bot - py_top) - 1.0);
    kt_gpu::canvas_stroke_rect(c, right_x - max_w, py_top, max_w - 1.0, ph, 1.0, kt_theme::with_alpha(tok.fg_bright, 0.55));
}

// Paint VPVR right-aligned horizontal histogram (exact match to Vela's paintVpvr.ts & screenshot)
fn paint_vpvr_overlay(
    c: kt_gpu::KtCanvas&,
    tok: const kt_theme::VelaTokens&,
    pane: PaneRect,
    scale: const PriceScale&,
    bars: const kt_model::OHLCV[:],
    i0: i64,
    i1: i64,
    row_count: i64,
    width_frac: f32,
) {
    var prof = kt_ind::VpvrProfile { .. };
    kt_ind::build_vpvr_profile(bars, i0, i1, row_count, 0.70, prof);
    if !prof.valid || prof.max_total <= 0.0 { return; }

    let right_x = pane.x + pane.data_w;
    let max_w = pane.data_w * clamp(width_frac, 0.10, 0.50);
    let up_base = kt_theme::col_vpvr_up();
    let dn_base = kt_theme::col_vpvr_down();

    for k in 0..prof.rows.len {
        let row = prof.rows[k];
        let total = row.up + row.down;
        if total <= 0.0 { continue; }
        let y_top = price_to_y(row.price + prof.row_h, scale, pane.y, pane.h);
        let y_bot = price_to_y(row.price, scale, pane.y, pane.h);
        let h = max(1.0, (y_bot - y_top) - 1.0);
        let w = ((total / prof.max_total) as f32) * max_w;
        let up_w = ((row.up / total) as f32) * w;
        let alpha = (if k >= prof.va_from && k <= prof.va_to { kt_ind::VPVR_VA_ALPHA } else { kt_ind::VPVR_OUTSIDE_ALPHA }) * 0.68;

        if up_w > 0.5 {
            kt_gpu::canvas_fill_rect(c, right_x - w, y_top, up_w, h, kt_theme::with_alpha(up_base, alpha));
        }
        if w - up_w > 0.5 {
            kt_gpu::canvas_fill_rect(c, right_x - w + up_w, y_top, w - up_w, h, kt_theme::with_alpha(dn_base, alpha));
        }
    }

    // Crisp subtle POC highlight outline
    let poc_row = prof.rows[prof.poc];
    let py_top = price_to_y(poc_row.price + prof.row_h, scale, pane.y, pane.h);
    let py_bot = price_to_y(poc_row.price, scale, pane.y, pane.h);
    let ph = max(2.0, (py_bot - py_top) - 1.0);
    kt_gpu::canvas_stroke_rect(c, right_x - max_w, py_top, max_w - 1.0, ph, 1.0, kt_theme::with_alpha(tok.fg_bright, 0.55));
}

// Snap CSS-px coordinate to the physical device-pixel grid (port of Vela candle-lod.ts snapY)
fn snap_dev(v: f32, dpr: f32) -> f32 {
    floor(v * dpr + 0.5) / dpr
}

// Paint primary price series in any of the 10 Vela price styles (with 3-tier Vela Candle LOD & exact Baseline split)
// A fractional number of bars per device pixel must be quantized
// before converting a stride to an integer.
fn sampling_stride(ppb: f32) -> i64 {
    if ppb < 0.75 { max(1, floor(1.0 / max(0.05, ppb)) as i64) } else { 1 }
}

fn paint_price_series(
    c: kt_gpu::KtCanvas&,
    tok: const kt_theme::VelaTokens&,
    vp: const ViewportState&,
    pane: PaneRect,
    scale: const PriceScale&,
    bars: const kt_model::OHLCV[:],
    style: kt_model::PriceStyle,
    i0: i64,
    i1: i64,
    show_glow: bool,
) {
    if bars.len == 0 || i0 > i1 { return; }
    let dpr = max(1.0, c.scale);
    let spacing = body_spacing(vp);
    let ppb = px_per_bar(vp);
    let bw = kt_styles::candle_body_width(spacing);
    let n = bars.len;

    let is_candles = match style { Candles => true, HeikinAshi => true, HollowCandles => true, Renko => true, RangeBars => true, VolumeBars => true, _ => false };
    let is_line_like = match style { Line => true, LineMarkers => true, StepLine => true, Area => true, _ => false };
    if is_candles {
        if spacing < 1.0 {
            // Tier 3 (Aggregate LOD — port of Vela candle-lod.ts): collapse bars sharing a pixel column
            // into per-direction sticks painted in latest-bar order -> O(screen_width) even at 20,000 bars!
            var cur_col: f32 = -1e9;
            var has_up = false; var up_hi: f64 = -1e300; var up_lo: f64 = 1e300; var last_up_i: i64 = -1;
            var has_dn = false; var dn_hi: f64 = -1e300; var dn_lo: f64 = 1e300; var last_dn_i: i64 = -1;
            for i in i0..(i1 + 1) {
                let b = bars[i];
                let col = floor(logical_to_x(vp, n, pane.x, pane.data_w, i) + 0.5);
                if col != cur_col {
                    if cur_col > -1e8 {
                        if has_up && has_dn {
                            if last_up_i > last_dn_i {
                                let y0 = snap_dev(price_to_y(dn_hi, scale, pane.y, pane.h), dpr);
                                let y1 = snap_dev(price_to_y(dn_lo, scale, pane.y, pane.h), dpr);
                                kt_gpu::canvas_fill_rect(c, cur_col, y0, 1.0, max(1.0, y1 - y0), tok.down);
                                let u0 = snap_dev(price_to_y(up_hi, scale, pane.y, pane.h), dpr);
                                let u1 = snap_dev(price_to_y(up_lo, scale, pane.y, pane.h), dpr);
                                kt_gpu::canvas_fill_rect(c, cur_col, u0, 1.0, max(1.0, u1 - u0), tok.up);
                            } else {
                                let u0 = snap_dev(price_to_y(up_hi, scale, pane.y, pane.h), dpr);
                                let u1 = snap_dev(price_to_y(up_lo, scale, pane.y, pane.h), dpr);
                                kt_gpu::canvas_fill_rect(c, cur_col, u0, 1.0, max(1.0, u1 - u0), tok.up);
                                let y0 = snap_dev(price_to_y(dn_hi, scale, pane.y, pane.h), dpr);
                                let y1 = snap_dev(price_to_y(dn_lo, scale, pane.y, pane.h), dpr);
                                kt_gpu::canvas_fill_rect(c, cur_col, y0, 1.0, max(1.0, y1 - y0), tok.down);
                            }
                        } else if has_up {
                            let u0 = snap_dev(price_to_y(up_hi, scale, pane.y, pane.h), dpr);
                            let u1 = snap_dev(price_to_y(up_lo, scale, pane.y, pane.h), dpr);
                            kt_gpu::canvas_fill_rect(c, cur_col, u0, 1.0, max(1.0, u1 - u0), tok.up);
                        } else if has_dn {
                            let y0 = snap_dev(price_to_y(dn_hi, scale, pane.y, pane.h), dpr);
                            let y1 = snap_dev(price_to_y(dn_lo, scale, pane.y, pane.h), dpr);
                            kt_gpu::canvas_fill_rect(c, cur_col, y0, 1.0, max(1.0, y1 - y0), tok.down);
                        }
                    }
                    cur_col = col;
                    has_up = false; up_hi = -1e300; up_lo = 1e300; last_up_i = -1;
                    has_dn = false; dn_hi = -1e300; dn_lo = 1e300; last_dn_i = -1;
                }
                if b.close >= b.open {
                    has_up = true;
                    if b.high > up_hi { up_hi = b.high; }
                    if b.low < up_lo { up_lo = b.low; }
                    last_up_i = i;
                } else {
                    has_dn = true;
                    if b.high > dn_hi { dn_hi = b.high; }
                    if b.low < dn_lo { dn_lo = b.low; }
                    last_dn_i = i;
                }
            }
            if cur_col > -1e8 {
                if has_up {
                    let u0 = snap_dev(price_to_y(up_hi, scale, pane.y, pane.h), dpr);
                    let u1 = snap_dev(price_to_y(up_lo, scale, pane.y, pane.h), dpr);
                    kt_gpu::canvas_fill_rect(c, cur_col, u0, 1.0, max(1.0, u1 - u0), tok.up);
                }
                if has_dn {
                    let y0 = snap_dev(price_to_y(dn_hi, scale, pane.y, pane.h), dpr);
                    let y1 = snap_dev(price_to_y(dn_lo, scale, pane.y, pane.h), dpr);
                    kt_gpu::canvas_fill_rect(c, cur_col, y0, 1.0, max(1.0, y1 - y0), tok.down);
                }
            }
        } else if spacing < 3.0 {
            // Tier 2 (Wick-only LOD): 1px high-low stick per bar
            for i in i0..(i1 + 1) {
                let b = bars[i];
                let col = if b.close >= b.open { tok.up } else { tok.down };
                let cx = snap_dev(logical_to_x(vp, n, pane.x, pane.data_w, i), dpr);
                let y_hi = snap_dev(price_to_y(b.high, scale, pane.y, pane.h), dpr);
                let y_lo = snap_dev(price_to_y(b.low, scale, pane.y, pane.h), dpr);
                kt_gpu::canvas_fill_rect(c, cx, y_hi, 1.0 / dpr, max(1.0 / dpr, y_lo - y_hi), col);
            }
        } else {
            // Tier 1 (Full Symmetric Device-Pixel Candles — port of Vela candleGeometry)
            let hollow = match style { HollowCandles => true, _ => false };
            let half_b = max(0.5, floor(spacing * 0.7) * 0.5);
            let wick_css = max(1.0, min(1.5, half_b));
            let wick_dev = max(1.0, floor(wick_css * dpr + 0.5));
            var body_dev = max(wick_dev, floor(floor(spacing * 0.7) * dpr + 0.5));
            let diff_i = (body_dev - wick_dev) as i64;
            if (diff_i & 1) != 0 { body_dev += 1.0; }
            let side_dev = (body_dev - wick_dev) * 0.5;
            let wick_w = wick_dev / dpr;
            let body_w = body_dev / dpr;
            let min_h = 1.0 / dpr;

            for i in i0..(i1 + 1) {
                let b = bars[i];
                let up = b.close >= b.open;
                let col = if up { tok.up } else { tok.down };
                let x_css = logical_to_x(vp, n, pane.x, pane.data_w, i);
                let wick_left_dev = floor(x_css * dpr - wick_dev * 0.5 + 0.5);
                let wx = wick_left_dev / dpr;
                let bx = (wick_left_dev - side_dev) / dpr;

                let y_hi = snap_dev(price_to_y(b.high, scale, pane.y, pane.h), dpr);
                let y_lo = snap_dev(price_to_y(b.low, scale, pane.y, pane.h), dpr);
                let y_o  = snap_dev(price_to_y(b.open, scale, pane.y, pane.h), dpr);
                let y_c  = snap_dev(price_to_y(b.close, scale, pane.y, pane.h), dpr);
                let body_top = min(y_o, y_c);
                let body_bot = max(y_o, y_c);
                let body_h = max(min_h, body_bot - body_top);

                if hollow && up {
                    if y_hi < body_top { kt_gpu::canvas_fill_rect(c, wx, y_hi, wick_w, body_top - y_hi, col); }
                    if y_lo > body_bot { kt_gpu::canvas_fill_rect(c, wx, body_bot, wick_w, y_lo - body_bot, col); }
                    kt_gpu::canvas_stroke_rect(c, bx, body_top, body_w, body_h, 1.0, col);
                } else {
                    kt_gpu::canvas_fill_rect(c, wx, y_hi, wick_w, max(min_h, y_lo - y_hi), col);
                    kt_gpu::canvas_fill_rect(c, bx, body_top, body_w, body_h, col);
                }
            }
        }
    } else if is_line_like {
        let line_col = kt_theme::col_series_line();
        let is_area = match style { Area => true, _ => false };
        let is_step = match style { StepLine => true, _ => false };
        let is_mark = match style { LineMarkers => true, _ => false };
        let bot_y = pane.y + pane.h;
        let grad_top = kt_theme::with_alpha(line_col, 0.28);
        let grad_bot = kt_theme::with_alpha(line_col, 0.01);
        let stride: i64 = sampling_stride(ppb);
        let do_joins = ppb >= 2.0;

        var prev_i = i0;
        var i = i0 + stride;
        while prev_i < i1 {
            if i > i1 { i = i1; }
            let x0 = logical_to_x(vp, n, pane.x, pane.data_w, prev_i);
            let y0 = price_to_y(bars[prev_i].close, scale, pane.y, pane.h);
            let x1 = logical_to_x(vp, n, pane.x, pane.data_w, i);
            let y1 = price_to_y(bars[i].close, scale, pane.y, pane.h);
            if is_area {
                kt_gpu::canvas_grad_quad_v(c, x0, y0, bot_y, x1, y1, bot_y, grad_top, grad_bot);
            }
            if is_step {
                kt_gpu::canvas_line(c, x0, y0, x1, y0, 1.75, line_col);
                kt_gpu::canvas_line(c, x1, y0, x1, y1, 1.75, line_col);
            } else {
                kt_gpu::canvas_line(c, x0, y0, x1, y1, 1.85, line_col);
                if do_joins && i < i1 { kt_gpu::canvas_line_join(c, x1, y1, 1.85, line_col); }
            }
            prev_i = i;
            i += stride;
        }
        if is_mark && ppb >= 3.0 {
            for k in i0..(i1 + 1) {
                let cx = logical_to_x(vp, n, pane.x, pane.data_w, k);
                let cy = price_to_y(bars[k].close, scale, pane.y, pane.h);
                kt_gpu::canvas_circle(c, cx, cy, 3.0, line_col, 12);
            }
        }
    } else {
        match style {
            Bars => {
                let tick_w = max(2.0, bw * 0.5);
                for i in i0..(i1 + 1) {
                    let b = bars[i];
                    let col = if b.close >= b.open { tok.up } else { tok.down };
                    let cx = floor(logical_to_x(vp, n, pane.x, pane.data_w, i) + 0.5);
                    let y_hi = price_to_y(b.high, scale, pane.y, pane.h);
                    let y_lo = price_to_y(b.low, scale, pane.y, pane.h);
                    let y_o  = price_to_y(b.open, scale, pane.y, pane.h);
                    let y_c  = price_to_y(b.close, scale, pane.y, pane.h);
                    kt_gpu::canvas_fill_rect(c, cx, y_hi, 1.0, max(1.0, y_lo - y_hi), col);
                    if spacing >= 2.5 {
                        kt_gpu::canvas_fill_rect(c, cx - tick_w, floor(y_o), tick_w, 1.0, col);
                        kt_gpu::canvas_fill_rect(c, cx, floor(y_c), tick_w + 1.0, 1.0, col);
                    }
                }
            },
            Columns => {
                let base_y = pane.y + pane.h;
                for i in i0..(i1 + 1) {
                    let b = bars[i];
                    let col = if b.close >= b.open { kt_theme::with_alpha(tok.up, 0.85) } else { kt_theme::with_alpha(tok.down, 0.85) };
                    let cx = logical_to_x(vp, n, pane.x, pane.data_w, i);
                    let yc = price_to_y(b.close, scale, pane.y, pane.h);
                    kt_gpu::canvas_fill_rect(c, floor(cx - bw * 0.5 + 0.5), yc, bw, max(1.0, base_y - yc), col);
                }
            },
            Baseline => {
                let base_price = (scale.min_v + scale.max_v) * 0.5;
                let base_y = price_to_y(base_price, scale, pane.y, pane.h);
                kt_gpu::canvas_dashed_line(c, pane.x, base_y, pane.x + pane.data_w, base_y, 1.0, kt_theme::with_alpha(tok.fg_muted, 0.5), 4.0, 4.0);
                let up_a = kt_theme::with_alpha(tok.up, 0.26);
                let up_b = kt_theme::with_alpha(tok.up, 0.02);
                let dn_a = kt_theme::with_alpha(tok.down, 0.26);
                let dn_b = kt_theme::with_alpha(tok.down, 0.02);
                let stride: i64 = sampling_stride(ppb);

                var prev_i = i0;
                var i = i0 + stride;
                while prev_i < i1 {
                    if i > i1 { i = i1; }
                    let c0 = bars[prev_i].close;
                    let c1 = bars[i].close;
                    let x0 = logical_to_x(vp, n, pane.x, pane.data_w, prev_i);
                    let y0 = price_to_y(c0, scale, pane.y, pane.h);
                    let x1 = logical_to_x(vp, n, pane.x, pane.data_w, i);
                    let y1 = price_to_y(c1, scale, pane.y, pane.h);
                    let ab0 = c0 >= base_price;
                    let ab1 = c1 >= base_price;
                    if ab0 == ab1 {
                        if ab0 {
                            kt_gpu::canvas_grad_quad_v(c, x0, y0, base_y, x1, y1, base_y, up_a, up_b);
                            kt_gpu::canvas_line(c, x0, y0, x1, y1, 1.85, tok.up);
                        } else {
                            kt_gpu::canvas_grad_quad_v(c, x0, base_y, y0, x1, base_y, y1, dn_b, dn_a);
                            kt_gpu::canvas_line(c, x0, y0, x1, y1, 1.85, tok.down);
                        }
                    } else {
                        // Exact zero-crossing split right on base_y!
                        let denom = c1 - c0;
                        let frac = if abs(denom) > 1e-12 { clamp(((base_price - c0) / denom) as f32, 0.0, 1.0) } else { 0.5 };
                        let xm = x0 + (x1 - x0) * frac;
                        if ab0 {
                            kt_gpu::canvas_grad_quad_v(c, x0, y0, base_y, xm, base_y, base_y, up_a, up_b);
                            kt_gpu::canvas_line(c, x0, y0, xm, base_y, 1.85, tok.up);
                            kt_gpu::canvas_grad_quad_v(c, xm, base_y, base_y, x1, base_y, y1, dn_b, dn_a);
                            kt_gpu::canvas_line(c, xm, base_y, x1, y1, 1.85, tok.down);
                        } else {
                            kt_gpu::canvas_grad_quad_v(c, x0, base_y, y0, xm, base_y, base_y, dn_b, dn_a);
                            kt_gpu::canvas_line(c, x0, y0, xm, base_y, 1.85, tok.down);
                            kt_gpu::canvas_grad_quad_v(c, xm, base_y, base_y, x1, y1, base_y, up_a, up_b);
                            kt_gpu::canvas_line(c, xm, base_y, x1, y1, 1.85, tok.up);
                        }
                    }
                    prev_i = i;
                    i += stride;
                }
            },
            _ => {},
        }
    }

    // Optional soft glow on the live candle tip
    if show_glow && i1 == n - 1 {
        let last = bars[n - 1];
        let lx = logical_to_x(vp, n, pane.x, pane.data_w, (n - 1));
        let ly = price_to_y(last.close, scale, pane.y, pane.h);
        let gcol = if last.close >= last.open { tok.up } else { tok.down };
        kt_gpu::canvas_glow(c, lx, ly, 16.0, 16.0, kt_theme::with_alpha(gcol, 0.45));
    }
}

// Paint indicator outputs for a specific pane_id (filtered by cell_idx if >= 0)
fn paint_pane_indicators(
    c: kt_gpu::KtCanvas&,
    vp: const ViewportState&,
    pane: PaneRect,
    scale: const PriceScale&,
    bar_count: i64,
    pane_id: i32,
    arena: const kt_model::IndicatorArena&,
    i0: i64,
    i1: i64,
    cell_idx: i32 = -1,
) {
    let ppb = px_per_bar(vp);
    let bw = kt_styles::candle_body_width(body_spacing(vp));
    let stride: i64 = sampling_stride(ppb);
    let do_joins = ppb >= 2.0;

    for inst in arena.instances {
        if cell_idx >= 0 && inst.cell_idx != cell_idx { continue; }
        if !inst.visible || inst.pane_id != pane_id || inst.is_volume || inst.is_vpvr { continue; }

        // 1. Background tints
        for ti in inst.tint_start..(inst.tint_start + inst.tint_len) {
            let bt = arena.tints[ti];
            if bt.bar_idx >= i0 && bt.bar_idx <= i1 {
                let cx = logical_to_x(vp, bar_count, pane.x, pane.data_w, bt.bar_idx);
                let ppb = px_per_bar(vp);
                kt_gpu::canvas_fill_rect(c, cx - ppb * 0.5, pane.y, ppb, pane.h, bt.color);
            }
        }

        // 2. Band fills between two series (Bollinger / Ichimoku Cloud / Keltner / Donchian)
        for fi in inst.fill_start..(inst.fill_start + inst.fill_len) {
            let fl = arena.fills[fi];
            let sa_idx = inst.series_start + (fl.series_a);
            let sb_idx = inst.series_start + (fl.series_b);
            if sa_idx >= inst.series_start + inst.series_len || sb_idx >= inst.series_start + inst.series_len { continue; }
            let sa = arena.series[sa_idx];
            let sb = arena.series[sb_idx];
            var prev_i = i0;
            var i = i0 + stride;
            while prev_i < i1 {
                if i > i1 { i = i1; }
                if i < sa.point_len && i < sb.point_len {
                    let a0 = arena.points[sa.point_start + prev_i];
                    let a1 = arena.points[sa.point_start + i];
                    let b0 = arena.points[sb.point_start + prev_i];
                    let b1 = arena.points[sb.point_start + i];
                    if a0.valid && a1.valid && b0.valid && b1.valid {
                        let x0 = logical_to_x(vp, bar_count, pane.x, pane.data_w, prev_i);
                        let x1 = logical_to_x(vp, bar_count, pane.x, pane.data_w, i);
                        let ya0 = price_to_y(a0.value, scale, pane.y, pane.h);
                        let ya1 = price_to_y(a1.value, scale, pane.y, pane.h);
                        let yb0 = price_to_y(b0.value, scale, pane.y, pane.h);
                        let yb1 = price_to_y(b1.value, scale, pane.y, pane.h);
                        let fcol = if (a0.value + a1.value) >= (b0.value + b1.value) { fl.color_above } else { fl.color_below };
                        kt_gpu::canvas_tri(c, x0, ya0, x1, ya1, x1, yb1, fcol);
                        kt_gpu::canvas_tri(c, x0, ya0, x1, yb1, x0, yb0, fcol);
                    }
                }
                prev_i = i;
                i += stride;
            }
        }

        // 3. Horizontal reference levels (RSI 70/30, MACD 0, Elder Ray 0, etc.)
        for li in inst.level_start..(inst.level_start + inst.level_len) {
            let lv = arena.levels[li];
            let ly = price_to_y(lv.price, scale, pane.y, pane.h);
            if ly >= pane.y && ly <= pane.y + pane.h {
                match lv.style {
                    Solid  => kt_gpu::canvas_line(c, pane.x, ly, pane.x + pane.data_w, ly, 1.0, lv.color),
                    Dotted => kt_gpu::canvas_dashed_line(c, pane.x, ly, pane.x + pane.data_w, ly, 1.0, lv.color, 2.0, 3.0),
                    Dashed => kt_gpu::canvas_dashed_line(c, pane.x, ly, pane.x + pane.data_w, ly, 1.0, lv.color, 5.0, 4.0),
                }
            }
        }

        // 4. Plot series
        for si in inst.series_start..(inst.series_start + inst.series_len) {
            let ser = arena.series[si];
            let is_hist = match ser.kind { Histogram => true, Columns => true, _ => false };
            if is_hist {
                let zero_y = clamp(price_to_y(0.0, scale, pane.y, pane.h), pane.y, pane.y + pane.h);
                let is_elder_bull = (ser.name[..] == "Bull");
                let is_elder_bear = (ser.name[..] == "Bear");
                if ppb < 1.5 {
                    // Pixel-column LOD for indicator histograms when zoomed out (bounds 10k-bar histo to screen width!)
                    var cur_col: f32 = -1e9;
                    var has_pos = false; var max_pos: f64 = 0.0; var pos_col = ser.color;
                    var has_neg = false; var min_neg: f64 = 0.0; var neg_col = if ser.color_down.a > 0.01 { ser.color_down } else { ser.color };
                    for i in i0..(i1 + 1) {
                        if i >= ser.point_len { continue; }
                        let pt = arena.points[ser.point_start + i];
                        if !pt.valid { continue; }
                        if is_elder_bull && pt.value < 0.0 { continue; }
                        if is_elder_bear && pt.value > 0.0 { continue; }
                        let col = floor(logical_to_x(vp, bar_count, pane.x, pane.data_w, i) + 0.5);
                        if col != cur_col {
                            if cur_col > -1e8 {
                                if has_pos {
                                    let py = price_to_y(max_pos, scale, pane.y, pane.h);
                                    kt_gpu::canvas_fill_rect(c, cur_col, min(py, zero_y), 1.0, max(1.0, abs(py - zero_y)), pos_col);
                                }
                                if has_neg {
                                    let py = price_to_y(min_neg, scale, pane.y, pane.h);
                                    kt_gpu::canvas_fill_rect(c, cur_col, min(py, zero_y), 1.0, max(1.0, abs(py - zero_y)), neg_col);
                                }
                            }
                            cur_col = col;
                            has_pos = false; max_pos = 0.0;
                            has_neg = false; min_neg = 0.0;
                        }
                        if pt.value >= 0.0 {
                            if !has_pos || pt.value > max_pos {
                                has_pos = true; max_pos = pt.value;
                                pos_col = if pt.has_color { pt.color } else { ser.color };
                            }
                        } else {
                            if !has_neg || pt.value < min_neg {
                                has_neg = true; min_neg = pt.value;
                                neg_col = if pt.has_color { pt.color } else if ser.color_down.a > 0.01 { ser.color_down } else { ser.color };
                            }
                        }
                    }
                    if cur_col > -1e8 {
                        if has_pos {
                            let py = price_to_y(max_pos, scale, pane.y, pane.h);
                            kt_gpu::canvas_fill_rect(c, cur_col, min(py, zero_y), 1.0, max(1.0, abs(py - zero_y)), pos_col);
                        }
                        if has_neg {
                            let py = price_to_y(min_neg, scale, pane.y, pane.h);
                            kt_gpu::canvas_fill_rect(c, cur_col, min(py, zero_y), 1.0, max(1.0, abs(py - zero_y)), neg_col);
                        }
                    }
                } else {
                    for i in i0..(i1 + 1) {
                        if i >= ser.point_len { continue; }
                        let pt = arena.points[ser.point_start + i];
                        if !pt.valid { continue; }
                        // Clean Vela Elder Ray presentation: teal above zero, red below zero without noisy red-over-green overlap
                        if is_elder_bull && pt.value < 0.0 { continue; }
                        if is_elder_bear && pt.value > 0.0 { continue; }
                        let cx = logical_to_x(vp, bar_count, pane.x, pane.data_w, i);
                        let py = price_to_y(pt.value, scale, pane.y, pane.h);
                        let col = if pt.has_color { pt.color }
                                  else if pt.value >= 0.0 { ser.color }
                                  else if ser.color_down.a > 0.01 { ser.color_down }
                                  else { ser.color };
                        let top_y = min(py, zero_y);
                        let h = max(1.0, abs(py - zero_y));
                        kt_gpu::canvas_fill_rect(c, floor(cx - bw * 0.5 + 0.5), top_y, bw, h, col);
                    }
                }
            } else {
            match ser.kind {
                Circles => {
                    for i in i0..(i1 + 1) {
                        if i >= ser.point_len { continue; }
                        let pt = arena.points[ser.point_start + i];
                        if !pt.valid { continue; }
                        let cx = logical_to_x(vp, bar_count, pane.x, pane.data_w, i);
                        let py = price_to_y(pt.value, scale, pane.y, pane.h);
                        let col = if pt.has_color { pt.color } else { ser.color };
                        kt_gpu::canvas_circle(c, cx, py, max(2.0, ser.line_width * 1.4), col, 8);
                    }
                },
                Cross => {
                    for i in i0..(i1 + 1) {
                        if i >= ser.point_len { continue; }
                        let pt = arena.points[ser.point_start + i];
                        if !pt.valid { continue; }
                        let cx = logical_to_x(vp, bar_count, pane.x, pane.data_w, i);
                        let py = price_to_y(pt.value, scale, pane.y, pane.h);
                        let col = if pt.has_color { pt.color } else { ser.color };
                        kt_gpu::canvas_line(c, cx - 3.0, py, cx + 3.0, py, 1.5, col);
                        kt_gpu::canvas_line(c, cx, py - 3.0, cx, py + 3.0, 1.5, col);
                    }
                },
                StepLine => {
                    for i in (i0 + 1)..(i1 + 1) {
                        if i >= ser.point_len { continue; }
                        let p0 = arena.points[ser.point_start + i - 1];
                        let p1 = arena.points[ser.point_start + i];
                        if !p0.valid || !p1.valid { continue; }
                        let x0 = logical_to_x(vp, bar_count, pane.x, pane.data_w, (i - 1));
                        let x1 = logical_to_x(vp, bar_count, pane.x, pane.data_w, i);
                        let y0 = price_to_y(p0.value, scale, pane.y, pane.h);
                        let y1 = price_to_y(p1.value, scale, pane.y, pane.h);
                        let col = if p1.has_color { p1.color } else { ser.color };
                        kt_gpu::canvas_line(c, x0, y0, x1, y0, ser.line_width, col);
                        kt_gpu::canvas_line(c, x1, y0, x1, y1, ser.line_width, col);
                    }
                },
                _ => {
                    // Line / Area (with LOD stride when zoomed far out & round AA joins at bends)
                    let is_area = match ser.kind { Area => true, _ => false };
                    let bot_y = pane.y + pane.h;
                    var prev_i = i0;
                    var i = i0 + stride;
                    while prev_i < i1 {
                        if i > i1 { i = i1; }
                        if i < ser.point_len {
                            let p0 = arena.points[ser.point_start + prev_i];
                            let p1 = arena.points[ser.point_start + i];
                            if p0.valid && p1.valid {
                                let x0 = logical_to_x(vp, bar_count, pane.x, pane.data_w, prev_i);
                                let x1 = logical_to_x(vp, bar_count, pane.x, pane.data_w, i);
                                let y0 = price_to_y(p0.value, scale, pane.y, pane.h);
                                let y1 = price_to_y(p1.value, scale, pane.y, pane.h);
                                let col = if p1.has_color { p1.color } else { ser.color };
                                if is_area {
                                    kt_gpu::canvas_grad_quad_v(c, x0, y0, bot_y, x1, y1, bot_y, kt_theme::with_alpha(col, 0.22), kt_theme::with_alpha(col, 0.01));
                                }
                                kt_gpu::canvas_line(c, x0, y0, x1, y1, ser.line_width, col);
                                if do_joins && ser.line_width >= 1.4 && i < i1 {
                                    kt_gpu::canvas_line_join(c, x1, y1, ser.line_width, col);
                                }
                            }
                        }
                        prev_i = i;
                        i += stride;
                    }
                },
            }
            }
        }

        // 5. Strategy trade markers (Long / Short / Exit)
        for ti in inst.trade_start..(inst.trade_start + inst.trade_len) {
            let tm = arena.trades[ti];
            if tm.bar_idx < i0 || tm.bar_idx > i1 { continue; }
            let cx = logical_to_x(vp, bar_count, pane.x, pane.data_w, tm.bar_idx);
            let py = price_to_y(tm.price, scale, pane.y, pane.h);
            match tm.side {
                LongEntry => {
                    let col = kt_theme::col_trade_long();
                    kt_gpu::canvas_tri(c, cx, py + 4.0, cx - 5.0, py + 13.0, cx + 5.0, py + 13.0, col);
                },
                ShortEntry => {
                    let col = kt_theme::col_trade_short();
                    kt_gpu::canvas_tri(c, cx, py - 4.0, cx - 5.0, py - 13.0, cx + 5.0, py - 13.0, col);
                },
                Exit => {
                    let col = kt_theme::col_trade_exit();
                    kt_gpu::canvas_tri(c, cx, py - 5.0, cx + 5.0, py, cx, py + 5.0, col);
                    kt_gpu::canvas_tri(c, cx, py - 5.0, cx, py + 5.0, cx - 5.0, py, col);
                },
            }
        }
    }
}

// Master Cell Painter: draws complete Vela chart cell (all panes, axes, chips, crosshair, watermark, logo)
fn paint_chart_cell(
    c: kt_gpu::KtCanvas&,
    tok: const kt_theme::VelaTokens&,
    pl: const PaneLayout&,
    vp: const ViewportState&,
    raw_bars: const kt_model::OHLCV[:],
    display_bars: const kt_model::OHLCV[:],
    arena: const kt_model::IndicatorArena&,
    symbol: const u8[:],
    tf_label: const u8[:],
    cfg: const ChartPaintConfig&,
    vpvr_cache: const VpvrCache& = VpvrCache { .. },
    use_vpvr_cache: bool = false,
) {
    let cell_x = pl.cell_x;
    let cell_y = pl.cell_y;
    let cell_w = pl.cell_w;
    let cell_h = pl.cell_h;
    let data_w = pl.panes[0].bounds.data_w;

    kt_gpu::canvas_push_clip(c, cell_x, cell_y, cell_w, cell_h);

    // Cell base background (#151619 dark / #ffffff light)
    kt_gpu::canvas_fill_rect(c, cell_x, cell_y, cell_w, cell_h, tok.bg);

    let bar_count = display_bars.len;
    let i0, i1 = visible_bar_range(vp, bar_count, data_w);

    var time_ticks: i64[>..] = [];
    compute_time_tick_indices(vp, bar_count, data_w, time_ticks);

    // ── Render Each Pane (Main + Sub-Panes) ──
    for pi in 0..pl.pane_count {
        let ps = pl.panes[pi];
        let b = ps.bounds;
        if b.h <= 0.0 { continue; }

        kt_gpu::canvas_push_clip(c, b.x, b.y, b.data_w, b.h);

        // Optional session background shading (Pre/Post/Overnight)
        if pi == 0 && cfg.show_session_bg && bar_count > 0 && i0 <= i1 {
            let ppb = px_per_bar(vp);
            for i in i0..(i1 + 1) {
                let d = kt_format::epoch_ms_to_date(display_bars[i].time, cfg.tz_offset_sec);
                let cx = logical_to_x(vp, bar_count, b.x, b.data_w, i);
                if d.hour >= 4 && d.hour < 9 {
                    kt_gpu::canvas_fill_rect(c, cx - ppb * 0.5, b.y, ppb, b.h, kt_theme::col_session_pre());
                } else if d.hour >= 16 && d.hour < 20 {
                    kt_gpu::canvas_fill_rect(c, cx - ppb * 0.5, b.y, ppb, b.h, kt_theme::col_session_post());
                } else if d.hour >= 20 || d.hour < 4 {
                    kt_gpu::canvas_fill_rect(c, cx - ppb * 0.5, b.y, ppb, b.h, kt_theme::col_session_night());
                }
            }
        }

        // Price axis ticks (shared by gridlines and right-axis labels!)
        var pticks: f64[>..] = [];
        let is_log = match ps.scale.mode { Log => true, _ => false };
        let t_cnt = kt_format::tick_count_for_height(b.h);
        kt_format::generate_price_ticks(pticks, ps.scale.min_v, ps.scale.max_v, t_cnt, is_log);

        // Horizontal gridlines (#20222c)
        if cfg.show_grid_h {
            for pv in pticks {
                let gy = floor(price_to_y(pv, ps.scale, b.y, b.h) + 0.5);
                if gy > b.y + 1.0 && gy < b.y + b.h - 1.0 {
                    kt_gpu::canvas_fill_rect(c, b.x, gy, b.data_w, 1.0, tok.chart.grid_color);
                }
            }
        }

        // Vertical gridlines synced to time axis ticks
        if cfg.show_grid_v {
            for tidx in time_ticks {
                let gx = floor(logical_to_x(vp, bar_count, b.x, b.data_w, tidx) + 0.5);
                if gx > b.x + 1.0 && gx < b.x + b.data_w - 1.0 {
                    kt_gpu::canvas_fill_rect(c, gx, b.y, 1.0, b.h, tok.chart.grid_color);
                }
            }
        }

        // Centered subtle Watermark inside main pane (matching Vela `BTCUSDT · 1D`!)
        if pi == 0 && cfg.show_watermark && b.h > 100.0 {
            let wm_sz: f32 = if b.w > 700.0 { 40.0 } else { 26.0 };
            let wm_cx = b.x + b.data_w * 0.5;
            let wm_y = b.y + b.h * 0.42;
            let sym_w = (symbol.len) * wm_sz * 0.62;
            let tf_w = (tf_label.len) * wm_sz * 0.58;
            let gap_w = wm_sz * 0.72;
            let start_x = wm_cx - (sym_w + gap_w + tf_w) * 0.5;
            kt_gpu::canvas_text(c, start_x, wm_y, symbol, wm_sz, kt_gpu::FontWeight.Bold, false, tok.watermark);
            kt_gpu::canvas_circle(c, start_x + sym_w + gap_w * 0.5, wm_y + wm_sz * 0.54, max(2.5, wm_sz * 0.09), tok.watermark, 12);
            kt_gpu::canvas_text(c, start_x + sym_w + gap_w, wm_y, tf_label, wm_sz, kt_gpu::FontWeight.Bold, false, tok.watermark);
        }

        // Main pane layers: Volume -> VPVR -> Price Series -> Overlay Indicators -> Current Price Line
        if pi == 0 && bar_count > 0 && i0 <= i1 {
            if cfg.show_volume {
                paint_volume_bars(c, tok, vp, b, raw_bars, i0, i1);
            }
            if cfg.show_vpvr {
                if use_vpvr_cache {
                    paint_vpvr_from_cache(c, tok, b, ps.scale, vpvr_cache, cfg.vpvr_width_frac);
                } else {
                    paint_vpvr_overlay(c, tok, b, ps.scale, raw_bars, i0, i1, cfg.vpvr_rows, cfg.vpvr_width_frac);
                }
            }
            paint_price_series(c, tok, vp, b, ps.scale, display_bars, cfg.price_style, i0, i1, cfg.show_glow);
            paint_pane_indicators(c, vp, b, ps.scale, bar_count, 0, arena, i0, i1, cfg.cell_idx);

            // Current Price dashed horizontal line
            if cfg.show_price_line {
                let last = display_bars[bar_count - 1];
                let py = floor(price_to_y(last.close, ps.scale, b.y, b.h) + 0.5);
                if py >= b.y && py <= b.y + b.h {
                    let pcol = if last.close >= last.open { tok.up } else { tok.down };
                    kt_gpu::canvas_dashed_line(c, b.x, py, b.x + b.data_w, py, 1.0, kt_theme::with_alpha(pcol, 0.78), 2.0, 2.0);
                }
            }
        } else if pi > 0 && bar_count > 0 && i0 <= i1 {
            paint_pane_indicators(c, vp, b, ps.scale, bar_count, ps.pane_id, arena, i0, i1, cfg.cell_idx);
        }

        // Crosshair vertical & horizontal dashed lines inside plot clip
        if cfg.crosshair_active {
            let ch_col = kt_theme::with_alpha(tok.crosshair, 0.65);
            if cfg.crosshair_x >= b.x && cfg.crosshair_x <= b.x + b.data_w {
                kt_gpu::canvas_dashed_line(c, floor(cfg.crosshair_x + 0.5), b.y, floor(cfg.crosshair_x + 0.5), b.y + b.h, 1.0, ch_col, 4.0, 4.0);
            }
            if cfg.crosshair_y >= b.y && cfg.crosshair_y <= b.y + b.h {
                kt_gpu::canvas_dashed_line(c, b.x, floor(cfg.crosshair_y + 0.5), b.x + b.data_w, floor(cfg.crosshair_y + 0.5), 1.0, ch_col, 4.0, 4.0);
            }
        }

        kt_gpu::canvas_pop_clip(c);

        // ── Right Price Axis Gutter (64px master column) ──
        let ax_x = b.x + b.data_w;
        kt_gpu::canvas_fill_rect(c, ax_x, b.y, b.right_axis_w, b.h, tok.bg);
        kt_gpu::canvas_fill_rect(c, ax_x, b.y, 1.0, b.h, tok.border_soft);

        // Precompute active pill bands so regular axis ticks never collide or get half-clipped
        var has_cur_pill = false;
        var cur_pill_top: f32 = -1000.0;
        var cur_pill_bot: f32 = -1000.0;
        if pi == 0 && cfg.show_price_line && bar_count > 0 {
            let last = display_bars[bar_count - 1];
            let py = price_to_y(last.close, ps.scale, b.y, b.h);
            let pill_h: f32 = if cfg.show_countdown { 32.0 } else { 19.0 };
            cur_pill_top = clamp(py - (if cfg.show_countdown { 10.0 } else { 9.5 }), b.y + 2.0, b.y + b.h - pill_h - 2.0);
            cur_pill_bot = cur_pill_top + pill_h;
            has_cur_pill = true;
        }
        var has_ch_pill = false;
        var ch_pill_top: f32 = -1000.0;
        var ch_pill_bot: f32 = -1000.0;
        if cfg.crosshair_active && cfg.crosshair_y >= b.y && cfg.crosshair_y <= b.y + b.h {
            ch_pill_top = clamp(cfg.crosshair_y - 9.5, b.y + 1.0, b.y + b.h - 20.0);
            ch_pill_bot = ch_pill_top + 19.0;
            has_ch_pill = true;
        }

        kt_gpu::canvas_push_clip(c, ax_x, b.y, b.right_axis_w, b.h);
        var pbuf: u8[>..] = [];
        let dec = if pi == 0 { cfg.decimals } else { kt_format::price_decimals_for_range(ps.scale.min_v, ps.scale.max_v, t_cnt) };
        for pv in pticks {
            let gy = price_to_y(pv, ps.scale, b.y, b.h);
            // Keep clean margin from pane top/bottom borders
            if gy < b.y + 13.0 || gy > b.y + b.h - 13.0 { continue; }
            // Suppress ticks colliding with current-price pill or crosshair chip (with >=4px clearance)
            if has_cur_pill && (gy + 8.0) >= (cur_pill_top - 4.0) && (gy - 8.0) <= (cur_pill_bot + 4.0) { continue; }
            if has_ch_pill  && (gy + 8.0) >= (ch_pill_top  - 4.0) && (gy - 8.0) <= (ch_pill_bot  + 4.0) { continue; }
            pbuf.clear();
            match ps.scale.mode {
                Percent => {
                    let pct = to_scale_value(pv, ps.scale);
                    kt_format::format_pct(pbuf, pct, true);
                },
                Indexed100 => {
                    let iv = to_scale_value(pv, ps.scale);
                    kt_format::format_price(pbuf, iv, 2, false);
                },
                _ => {
                    kt_format::format_price(pbuf, pv, dec, false);
                },
            }
            kt_gpu::canvas_text_vcenter(
                c, ax_x + 7.0, gy - 8.0, 16.0, pbuf[..], 11.0, kt_gpu::FontWeight.Regular, false,
                tok.fg, kt_gpu::TextAlign.Left, 0.0
            );
        }

        // Vela Iconic Two-Row Current Price + Countdown Pill (flush to axis left edge)
        if has_cur_pill {
            let last = display_bars[bar_count - 1];
            let pcol = if last.close >= last.open { tok.up } else { tok.down };
            let pill_h = cur_pill_bot - cur_pill_top;
            let pill_w = b.right_axis_w - 4.0;
            kt_gpu::canvas_rounded_rect(c, ax_x + 2.0, cur_pill_top, pill_w, pill_h, 3.0, pcol);

            pbuf.clear();
            match ps.scale.mode {
                Percent => kt_format::format_pct(pbuf, to_scale_value(last.close, ps.scale), true),
                Indexed100 => kt_format::format_price(pbuf, to_scale_value(last.close, ps.scale), 2, false),
                _ => kt_format::format_price(pbuf, last.close, cfg.decimals, false),
            }
            if cfg.show_countdown {
                kt_gpu::canvas_text_vcenter(c, ax_x + 6.0, cur_pill_top + 1.0, 15.0, pbuf[..], 11.0, kt_gpu::FontWeight.SemiBold, false, tok.fg_on_fill, kt_gpu::TextAlign.Left, 0.0);
                pbuf.clear();
                kt_format::format_countdown(pbuf, cfg.countdown_sec);
                kt_gpu::canvas_text_vcenter(c, ax_x + 6.0, cur_pill_top + 15.0, 15.0, pbuf[..], 10.5, kt_gpu::FontWeight.Regular, false, kt_theme::with_alpha(tok.fg_on_fill, 0.92), kt_gpu::TextAlign.Left, 0.0);
            } else {
                kt_gpu::canvas_text_vcenter(c, ax_x + 6.0, cur_pill_top, pill_h, pbuf[..], 11.0, kt_gpu::FontWeight.SemiBold, false, tok.fg_on_fill, kt_gpu::TextAlign.Left, 0.0);
            }
        }

        // Crosshair Price Axis Chip (#595959)
        if has_ch_pill {
            let cprice = y_to_price(cfg.crosshair_y, ps.scale, b.y, b.h);
            pbuf.clear();
            match ps.scale.mode {
                Percent => kt_format::format_pct(pbuf, to_scale_value(cprice, ps.scale), true),
                Indexed100 => kt_format::format_price(pbuf, to_scale_value(cprice, ps.scale), 2, false),
                _ => kt_format::format_price(pbuf, cprice, dec, false),
            }
            kt_gpu::canvas_rounded_rect(c, ax_x + 2.0, ch_pill_top, b.right_axis_w - 4.0, 19.0, 3.0, tok.chip_plate);
            kt_gpu::canvas_text_vcenter(c, ax_x + 6.0, ch_pill_top, 19.0, pbuf[..], 11.0, kt_gpu::FontWeight.Medium, false, tok.fg_on_fill, kt_gpu::TextAlign.Left, 0.0);
        }

        kt_gpu::canvas_pop_clip(c);

        // Pane horizontal separator (3px with Vela hover wash + 2px solid center line!)
        if pi > 0 {
            let sep_top = b.y - kt_theme::PANE_SEPARATOR_PX;
            if pl.hovered_sep_idx == pi || pl.dragging_sep_idx == pi {
                kt_gpu::canvas_fill_rect(c, cell_x, sep_top, cell_w, kt_theme::PANE_SEPARATOR_PX, tok.separator_hover_band);
                kt_gpu::canvas_fill_rect(c, cell_x, sep_top + 0.5, cell_w, 2.0, tok.separator_hover_line);
            } else {
                kt_gpu::canvas_fill_rect(c, cell_x, sep_top + 1.0, cell_w, 1.0, tok.border_soft);
            }
        }
    }

    // ── Bottom Time Axis (22px height) ──
    let ty = pl.time_axis_y;
    let th = pl.time_axis_h;
    kt_gpu::canvas_fill_rect(c, cell_x, ty, cell_w, th, tok.bg);
    kt_gpu::canvas_fill_rect(c, cell_x, ty, cell_w, 1.0, tok.border_soft);
    // Corner intersection border
    kt_gpu::canvas_fill_rect(c, cell_x + data_w, ty, 1.0, th, tok.border_soft);

    if bar_count > 0 {
        let span_ms = if i1 > i0 { display_bars[i1].time - display_bars[i0].time } else { 86400000 };
        var tbuf: u8[>..] = [];
        var prev_day: i64 = -1;
        var prev_month: i64 = -1;
        var prev_year: i64 = -1;
        // Precompute crosshair time chip span so regular time-axis ticks never collide or get clipped
        let has_ch_time = cfg.crosshair_active && cfg.crosshair_x >= cell_x && cfg.crosshair_x <= cell_x + data_w;
        let ch_cw: f32 = 104.0;
        let ch_cx = clamp(cfg.crosshair_x - ch_cw * 0.5, cell_x + 2.0, cell_x + data_w - ch_cw - 2.0);
        let ch_x0 = ch_cx - 6.0;
        let ch_x1 = ch_cx + ch_cw + 6.0;

        kt_gpu::canvas_push_clip(c, cell_x, ty, data_w, th);
        for tidx in time_ticks {
            let gx = logical_to_x(vp, bar_count, cell_x, data_w, tidx);
            if gx < cell_x + 24.0 || gx > cell_x + data_w - 24.0 { continue; }
            let bt = display_bars[tidx].time;
            let dt = kt_format::epoch_ms_to_date(bt, cfg.tz_offset_sec);
            let is_y = prev_year >= 0 && dt.year != prev_year;
            let is_m = prev_month >= 0 && dt.month != prev_month;
            let is_d = prev_day >= 0 && dt.day != prev_day;
            tbuf.clear();
            kt_format::format_time_tick(tbuf, bt, span_ms, cfg.tz_offset_sec, is_d, is_m, is_y);
            let half_tw = (tbuf.len as f32) * 3.2 + 4.0;
            let collides_ch = has_ch_time && ((gx + half_tw) >= ch_x0) && ((gx - half_tw) <= ch_x1);
            if !collides_ch {
                kt_gpu::canvas_text_vcenter(
                    c, gx, ty + 1.0, th - 1.0, tbuf[..], 11.0,
                    if is_d || is_m || is_y { kt_gpu::FontWeight.SemiBold } else { kt_gpu::FontWeight.Regular },
                    false, tok.fg, kt_gpu::TextAlign.Center, 0.0
                );
            }
            prev_day = dt.day;
            prev_month = dt.month;
            prev_year = dt.year;
        }

        // Crosshair Bottom Time Axis Chip (#595959, centered vertically inside 22px time axis)
        if has_ch_time {
            let cl = x_to_logical(vp, bar_count, cell_x, data_w, cfg.crosshair_x);
            let interval_ms = if bar_count >= 2 { display_bars[1].time - display_bars[0].time } else { 3600000 };
            let ct = logical_to_time(display_bars, interval_ms, cl);
            tbuf.clear();
            kt_format::format_crosshair_time(tbuf, ct, cfg.tz_offset_sec, interval_ms < 86400000);
            kt_gpu::canvas_rounded_rect(c, ch_cx, ty + 2.0, ch_cw, th - 4.0, 3.0, tok.chip_plate);
            kt_gpu::canvas_text_vcenter(c, ch_cx + ch_cw * 0.5, ty + 2.0, th - 4.0, tbuf[..], 11.0, kt_gpu::FontWeight.Medium, false, tok.fg_on_fill, kt_gpu::TextAlign.Center, 0.0);
        }
        kt_gpu::canvas_pop_clip(c);
    }

    // Kense OS Brand Mark in bottom-left with subtle backdrop scrim so bars never cut through it
    if cfg.show_attribution {
        let logo_sz: f32 = 20.0;
        let logo_y = pl.time_axis_y - 29.0;
        kt_gpu::canvas_rounded_rect(c, cell_x + 7.0, logo_y - 4.0, 28.0, 28.0, 5.0, kt_theme::with_alpha(tok.bg, 0.86));
        kt_gpu::draw_kense_logo(c, cell_x + 11.0, logo_y, logo_sz, tok.dark);
    }

    // Multi-cell active highlight ring
    if cfg.is_multi_cell && cfg.active_cell {
        kt_gpu::canvas_stroke_rect(c, cell_x, cell_y, cell_w, cell_h, 1.5, kt_theme::with_alpha(tok.accent, 0.72));
    }

    kt_gpu::canvas_pop_clip(c);
}
