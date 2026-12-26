// KTrade Renderer — GPU Orderflow, DOM Ladder, Footprint Cells,
// Derivatives Telemetry Strip & Timeline Event Markers Painter.

namespace kt_render;

import std;
import math;
import ktrade_core;
import .coord_system;
import .scene_graph;
import .gpu_backend;

// Paint GPU Depth-of-Market (DOM) Ladder overlaid on the right edge of the main pane,
// aligned directly to price coordinates with resting wall highlights and OBI badge.
fn paint_dom_ladder(
    c: kt_gpu::KtCanvas&,
    tok: const kt_theme::VelaTokens&,
    pane: PaneRect,
    scale: const PriceScale&,
    ob: const kt_orderflow::OrderBookL2&,
    ladder_w: f32 = 84.0,
) {
    if !ob.synced || (ob.bid_count == 0 && ob.ask_count == 0) || pane.data_w < ladder_w + 120.0 {
        return;
    }
    let rx = pane.x + pane.data_w - ladder_w;
    // Semi-transparent subtle rail backdrop
    kt_gpu::canvas_fill_rect(c, rx, pane.y, ladder_w, pane.h, kt_theme::with_alpha(tok.surface, 0.76));
    kt_gpu::canvas_fill_rect(c, rx, pane.y, 1.0, pane.h, tok.border_soft);

    var max_q: f64 = 1e-9;
    let bc = clamp(ob.bid_count, 0, kt_orderflow::MAX_BOOK_LEVELS);
    let ac = clamp(ob.ask_count, 0, kt_orderflow::MAX_BOOK_LEVELS);
    for i in 0..bc { if ob.bids[i].qty > max_q { max_q = ob.bids[i].qty; } }
    for i in 0..ac { if ob.asks[i].qty > max_q { max_q = ob.asks[i].qty; } }

    let bar_h: f32 = 12.0;
    let bid_fill = kt_theme::with_alpha(tok.up, 0.28);
    let bid_wall = kt_theme::with_alpha(tok.up, 0.58);
    let ask_fill = kt_theme::with_alpha(tok.down, 0.28);
    let ask_wall = kt_theme::with_alpha(tok.down, 0.58);

    // Paint Bids aligned to their true price Y coordinate
    for i in 0..bc {
        let lv = ob.bids[i];
        let py = price_to_y(lv.price, scale, pane.y, pane.h);
        if py < pane.y + 18.0 || py > pane.y + pane.h - 14.0 { continue; }
        let frac = clamp((lv.qty / max_q) as f32, 0.04, 1.0);
        let bw = max(3.0, frac * (ladder_w - 6.0));
        let col = if frac >= 0.65 { bid_wall } else { bid_fill };
        kt_gpu::canvas_fill_rect(c, rx + ladder_w - bw, py - bar_h * 0.5, bw, bar_h - 1.0, col);
        var qbuf: u8[>..] = [];
        kt_format::format_compact_vol(qbuf, lv.qty);
        kt_gpu::canvas_text_vcenter(c, rx + 4.0, py - bar_h * 0.5, bar_h, qbuf[..], 9.5, kt_gpu::FontWeight.Regular, true, tok.up, kt_gpu::TextAlign.Right, ladder_w - 8.0);
    }

    // Paint Asks aligned to their true price Y coordinate
    for i in 0..ac {
        let lv = ob.asks[i];
        let py = price_to_y(lv.price, scale, pane.y, pane.h);
        if py < pane.y + 18.0 || py > pane.y + pane.h - 14.0 { continue; }
        let frac = clamp((lv.qty / max_q) as f32, 0.04, 1.0);
        let bw = max(3.0, frac * (ladder_w - 6.0));
        let col = if frac >= 0.65 { ask_wall } else { ask_fill };
        kt_gpu::canvas_fill_rect(c, rx + ladder_w - bw, py - bar_h * 0.5, bw, bar_h - 1.0, col);
        var qbuf: u8[>..] = [];
        kt_format::format_compact_vol(qbuf, lv.qty);
        kt_gpu::canvas_text_vcenter(c, rx + 4.0, py - bar_h * 0.5, bar_h, qbuf[..], 9.5, kt_gpu::FontWeight.Regular, true, tok.down, kt_gpu::TextAlign.Right, ladder_w - 8.0);
    }

    // Top compact OBI + Spread header badge inside the DOM rail
    let obi = kt_orderflow::ob_imbalance(ob, 10);
    let obi_pct = floor(obi * 100.0 + 0.5) as i64;
    var hdr: u8[>..] = [];
    hdr.append("DOM ");
    if obi_pct >= 0 { hdr.push('+'); }
    format(hdr, obi_pct);
    hdr.push('%');
    let hcol = if obi >= 0.0 { tok.up } else { tok.down };
    kt_gpu::canvas_fill_rect(c, rx + 1.0, pane.y, ladder_w - 1.0, 17.0, tok.surface_sunken);
    kt_gpu::canvas_text_vcenter(c, rx + 4.0, pane.y, 17.0, hdr[..], 9.5, kt_gpu::FontWeight.SemiBold, true, hcol, kt_gpu::TextAlign.Center, ladder_w - 8.0);
}

// Hit-test Click-to-Trade DOM rail: returns (price, is_bid, hit).
fn dom_hit_price_at_y(
    pane: PaneRect,
    scale: const PriceScale&,
    ob: const kt_orderflow::OrderBookL2&,
    mx: f32,
    my: f32,
    ladder_w: f32 = 84.0,
) -> f64, bool, bool {
    if !ob.synced || pane.data_w < ladder_w + 120.0 { return 0.0, true, false; }
    let rx = pane.x + pane.data_w - ladder_w;
    if mx < rx || mx > rx + ladder_w || my < pane.y + 18.0 || my > pane.y + pane.h - 14.0 {
        return 0.0, true, false;
    }
    let clicked_px = y_to_price(my, scale, pane.y, pane.h);
    if !is_finite(clicked_px) || clicked_px <= 0.0 { return 0.0, true, false; }
    let mid = kt_orderflow::ob_weighted_mid(ob);
    let is_bid = if mid > 0.0 { clicked_px <= mid } else { true };
    return clicked_px, is_bid, true;
}

// LOD-aware Bid x Ask Footprint / Cluster cell painter.
// Automatically skips cell text when bar spacing < 28px to preserve <= 0.50ms 10k-bar budgets.
fn paint_footprint_cells(
    c: kt_gpu::KtCanvas&,
    tok: const kt_theme::VelaTokens&,
    vp: const ViewportState&,
    pane: PaneRect,
    scale: const PriceScale&,
    bar_count: i64,
    fp: const kt_orderflow::FootprintStore&,
    i0: i64,
    i1: i64,
) {
    if fp.bars.len == 0 || bar_count <= 0 { return; }
    let spacing = body_spacing(vp);
    if spacing < 26.0 { return; }

    let cell_w = clamp(spacing * 0.86, 26.0, 88.0);
    let half_w = cell_w * 0.5;
    for fi in 0..fp.bars.len {
        let fb = fp.bars[fi];
        if fb.bar_idx < i0 || fb.bar_idx > i1 { continue; }
        let cx = logical_to_x(vp, bar_count, pane.x, pane.data_w, fb.bar_idx);
        if cx + half_w < pane.x || cx - half_w > pane.x + pane.data_w { continue; }

        let row_h = max(10.0, abs(price_to_y(fb.poc_price + fb.tick_size, scale, pane.y, pane.h) - price_to_y(fb.poc_price, scale, pane.y, pane.h)));
        if row_h < 9.0 { continue; }

        let end_lv = fb.level_start + fb.level_len;
        for li in fb.level_start..end_lv {
            let lv = fp.levels[li];
            let py = price_to_y(lv.price, scale, pane.y, pane.h);
            if py < pane.y + 12.0 || py > pane.y + pane.h - 14.0 { continue; }

            let is_poc = abs(lv.price - fb.poc_price) <= fb.tick_size * 0.25;
            let row_y = py - min(row_h, 14.0) * 0.5;
            let rh = min(row_h, 14.0) - 1.0;

            let bg_l = if lv.sell_imbalance { kt_theme::with_alpha(tok.down, 0.42) }
                       else { kt_theme::with_alpha(tok.down, 0.14) };
            let bg_r = if lv.buy_imbalance { kt_theme::with_alpha(tok.up, 0.42) }
                       else { kt_theme::with_alpha(tok.up, 0.14) };
            kt_gpu::canvas_fill_rect(c, cx - half_w, row_y, half_w - 0.5, rh, bg_l);
            kt_gpu::canvas_fill_rect(c, cx + 0.5,    row_y, half_w - 0.5, rh, bg_r);
            if is_poc {
                kt_gpu::canvas_stroke_rect(c, cx - half_w, row_y, cell_w, rh, 1.0, kt_theme::col_warning());
            }

            if spacing >= 44.0 {
                var bbuf: u8[>..] = [];
                var abuf: u8[>..] = [];
                kt_format::format_compact_vol(bbuf, lv.bid_vol);
                kt_format::format_compact_vol(abuf, lv.ask_vol);
                let lcol = if lv.sell_imbalance { tok.fg_bright } else { tok.down };
                let rcol = if lv.buy_imbalance  { tok.fg_bright } else { tok.up };
                kt_gpu::canvas_text_vcenter(c, cx - half_w + 2.0, row_y, rh, bbuf[..], 8.5, kt_gpu::FontWeight.Regular, true, lcol, kt_gpu::TextAlign.Right, half_w - 4.0);
                kt_gpu::canvas_text_vcenter(c, cx + 2.0,          row_y, rh, abuf[..], 8.5, kt_gpu::FontWeight.Regular, true, rcol, kt_gpu::TextAlign.Left,  half_w - 4.0);
            }
        }
    }
}

// Paint bottom-of-chart TimelineMark badges (SEC 10-K / 10-Q / 8-K, Macro, Earnings, Funding).
fn paint_timeline_marks(
    c: kt_gpu::KtCanvas&,
    tok: const kt_theme::VelaTokens&,
    vp: const ViewportState&,
    pane: PaneRect,
    bars: const kt_model::OHLCV[:],
    marks: const kt_model::TimelineMark[:],
) {
    if bars.len == 0 || marks.len == 0 { return; }
    let n = bars.len;
    let first_t = bars[0].time;
    let last_t = bars[n - 1].time;
    let by = pane.y + pane.h - 22.0;

    for mi in 0..marks.len {
        let mk = marks[mi];
        if mk.time < first_t || mk.time > last_t + 86400000 * 7 { continue; }
        // Binary search closest bar index
        var lo: i64 = 0;
        var hi: i64 = n - 1;
        while lo < hi {
            let mid = lo + (hi - lo) / 2;
            if bars[mid].time < mk.time { lo = mid + 1; } else { hi = mid; }
        }
        let cx = logical_to_x(vp, n, pane.x, pane.data_w, lo);
        if cx < pane.x + 18.0 || cx > pane.x + pane.data_w - 18.0 { continue; }
        let pw: f32 = max(28.0, (mk.label.len * 6.5) + 10.0);
        let fill = kt_theme::with_alpha(mk.color, if tok.dark { 0.22 } else { 0.16 });
        let brd  = kt_theme::with_alpha(mk.color, 0.72);
        kt_gpu::canvas_rounded_rect(c, cx - pw * 0.5, by, pw, 16.0, 8.0, fill, brd, 1.0);
        kt_gpu::canvas_text_vcenter(c, cx - pw * 0.5, by, 16.0, mk.label[..], 9.0, kt_gpu::FontWeight.SemiBold, true, mk.color, kt_gpu::TextAlign.Center, pw);
    }
}

// Paint compact live Derivatives & Orderflow telemetry pill strip (Funding, OI, Basis, Heatmap source).
fn paint_microstructure_strip(
    c: kt_gpu::KtCanvas&,
    tok: const kt_theme::VelaTokens&,
    pane: PaneRect,
    deriv: const kt_model::DerivativePoint&,
    has_deriv: bool,
    heatmap_enabled: bool,
    heatmap_live_l2: bool,
) {
    if !has_deriv && !heatmap_enabled { return; }
    var sx = pane.x + pane.data_w - 10.0;
    let sy = pane.y + 8.0;

    if heatmap_enabled {
        let lbl: const u8[:] = if heatmap_live_l2 { "L2 HEATMAP LIVE" } else { "HEATMAP SIMULATED" };
        let col = if heatmap_live_l2 { tok.up } else { kt_theme::col_warning() };
        let pw: f32 = if heatmap_live_l2 { 98.0 } else { 114.0 };
        sx -= pw;
        kt_gpu::canvas_rounded_rect(c, sx, sy, pw, 18.0, 4.0, kt_theme::with_alpha(col, 0.16), kt_theme::with_alpha(col, 0.52), 1.0);
        kt_gpu::canvas_text_vcenter(c, sx, sy, 18.0, lbl, 9.5, kt_gpu::FontWeight.SemiBold, true, col, kt_gpu::TextAlign.Center, pw);
        sx -= 6.0;
    }

    if has_deriv {
        var txt: u8[>..] = [];
        txt.append("FUND ");
        kt_format::format_fixed(txt, deriv.funding_rate * 100.0, 4);
        txt.append("%  OI ");
        kt_format::format_compact_vol(txt, deriv.open_interest);
        txt.append("  BASIS ");
        kt_format::format_fixed(txt, deriv.basis_bps, 1);
        txt.append("bp");
        let pw: f32 = clamp(((txt.len as f32) * 6.0) + 14.0, 150.0, 290.0);
        sx -= pw;
        if sx > pane.x + 220.0 {
            let fcol = if deriv.funding_rate >= 0.0 { tok.up } else { tok.down };
            kt_gpu::canvas_rounded_rect(c, sx, sy, pw, 18.0, 4.0, kt_theme::with_alpha(tok.surface, 0.85), tok.border_soft, 1.0);
            kt_gpu::canvas_text_vcenter(c, sx + 6.0, sy, 18.0, txt[..], 9.5, kt_gpu::FontWeight.Medium, true, fcol, kt_gpu::TextAlign.Left, pw - 12.0);
        }
    }
}
