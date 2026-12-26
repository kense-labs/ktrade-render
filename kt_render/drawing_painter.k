// KTrade Renderer — Interactive Drawing Painter (All 79 Vela Drawing Tools)
// Projects canonical (time_ms, price) anchors into pixel space and paints lines, channels,
// pitchforks, multi-colored Fib retracements/extensions/fans/arcs/spirals, institutional
// Price Action zones (OrderBlock, FVG, Liquidity), Long/Short Position R:R tools,
// Anchored VWAP, Fixed Range Volume Profile, Harmonics, Elliott Waves, Shapes, and Callouts.

namespace kt_render;

import std;
import math;
import ktrade_core;
import .coord_system;
import .gpu_backend;

fn anchor_to_xy(
    a: kt_draw::DrawingAnchor,
    bars: const kt_model::OHLCV[:],
    interval_ms: i64,
    vp: const ViewportState&,
    pane: PaneRect,
    scale: const PriceScale&,
) -> f32, f32 {
    let l = time_to_logical(bars, interval_ms, a.time_ms);
    let x = logical_to_x(vp, bars.len, pane.x, pane.data_w, l);
    let y = price_to_y(a.price, scale, pane.y, pane.h);
    return x, y;
}

fn draw_styled_line(c: kt_gpu::KtCanvas&, x0: f32, y0: f32, x1: f32, y1: f32, w: f32, col: kt_theme::Rgba, style: kt_model::LineStyle) {
    match style {
        Solid  => kt_gpu::canvas_line(c, x0, y0, x1, y1, w, col),
        Dashed => kt_gpu::canvas_dashed_line(c, x0, y0, x1, y1, w, col, 6.0, 4.0),
        Dotted => kt_gpu::canvas_dashed_line(c, x0, y0, x1, y1, w, col, 2.0, 3.0),
    }
}

fn draw_arrowhead(c: kt_gpu::KtCanvas&, x0: f32, y0: f32, x1: f32, y1: f32, sz: f32, col: kt_theme::Rgba) {
    let dx = x1 - x0;
    let dy = y1 - y0;
    let len = sqrt((dx * dx + dy * dy) as f64) as f32;
    if len < 1.0 { return; }
    let ux = dx / len;
    let uy = dy / len;
    let px = -uy;
    let py = ux;
    kt_gpu::canvas_tri(
        c,
        x1, y1,
        x1 - ux * sz + px * (sz * 0.55), y1 - uy * sz + py * (sz * 0.55),
        x1 - ux * sz - px * (sz * 0.55), y1 - uy * sz - py * (sz * 0.55),
        col
    );
}

// Fib palette matching Vela's official screenshot (gray, red, orange, green, teal, blue, gray)
fn fib_level_color(idx: i64) -> kt_theme::Rgba {
    if idx == 0 { return kt_theme::hex(0x787B86); } // 0
    if idx == 1 { return kt_theme::hex(0xF23645); } // 0.236
    if idx == 2 { return kt_theme::hex(0xFF9800); } // 0.382
    if idx == 3 { return kt_theme::hex(0x4CAF50); } // 0.5
    if idx == 4 { return kt_theme::hex(0x089981); } // 0.618
    if idx == 5 { return kt_theme::hex(0x2962FF); } // 0.786
    kt_theme::hex(0x787B86)                        // 1
}

fn paint_single_drawing(
    c: kt_gpu::KtCanvas&,
    tok: const kt_theme::VelaTokens&,
    d: const kt_draw::Drawing&,
    bars: const kt_model::OHLCV[:],
    interval_ms: i64,
    vp: const ViewportState&,
    pane: PaneRect,
    scale: const PriceScale&,
    decimals: i32,
) {
    if !d.visible || d.anchor_count <= 0 { return; }
    let kind = d.kind_id[..];
    var xs: f32[16] = [0.0; 16];
    var ys: f32[16] = [0.0; 16];
    let ac = min(d.anchor_count as i64, 16);
    for i in 0..ac {
        let ax, ay = anchor_to_xy(d.anchors[i], bars, interval_ms, vp, pane, scale);
        xs[i] = ax;
        ys[i] = ay;
    }

    let x0 = xs[0]; let y0 = ys[0];
    let x1 = if ac > 1 { xs[1] } else { x0 + 80.0 };
    let y1 = if ac > 1 { ys[1] } else { y0 };
    let x2 = if ac > 2 { xs[2] } else { x1 };
    let y2 = if ac > 2 { ys[2] } else { y1 };
    let col = d.color;
    let lw = max(1.0, d.line_width);
    let left_x = pane.x;
    let right_x = pane.x + pane.data_w;

    // ── Horizontal / Vertical / Cross Lines ──
    if kind == "hline" {
        draw_styled_line(c, left_x, y0, right_x, y0, lw, col, d.line_style);
        if d.text.len > 0 {
            kt_gpu::canvas_text_vcenter(c, left_x + 12.0, y0 - 18.0, 16.0, d.text[..], 11.0, kt_gpu::FontWeight.Medium, false, col);
        }
    } else if kind == "hray" {
        draw_styled_line(c, x0, y0, right_x, y0, lw, col, d.line_style);
    } else if kind == "vline" {
        draw_styled_line(c, x0, pane.y, x0, pane.y + pane.h, lw, col, d.line_style);
    } else if kind == "crossline" {
        draw_styled_line(c, left_x, y0, right_x, y0, lw, col, d.line_style);
        draw_styled_line(c, x0, pane.y, x0, pane.y + pane.h, lw, col, d.line_style);

    // ── Fib Retracement / Extension (Exact Vela Official Screenshot Styling!) ──
    } else if kind == "fibretracement" || kind == "fibextension" || kind == "fibextensiontrend" {
        let ratios: f64[7] = [0.0, 0.236, 0.382, 0.5, 0.618, 0.786, 1.0];
        let r_labels: (const u8[:])[7] = ["0", "0.236", "0.382", "0.5", "0.618", "0.786", "1"];
        let rx0 = min(x0, x1);
        let rx1 = max(x0, x1);
        let p_lo = d.anchors[0].price;
        let p_hi = if ac > 1 { d.anchors[1].price } else { p_lo };
        let span = p_hi - p_lo;

        // Diagonal dashed guide between anchor 0 and anchor 1
        kt_gpu::canvas_dashed_line(c, x0, y0, x1, y1, 1.0, kt_theme::with_alpha(tok.fg_muted, 0.45), 3.0, 3.0);

        var prev_y: f32 = 0.0;
        var lbl_buf: u8[>..] = [];
        for k in 0..7 {
            let lv_price = p_lo + span * ratios[k];
            let ly = price_to_y(lv_price, scale, pane.y, pane.h);
            let lcol = fib_level_color(k);
            if k > 0 {
                let top_y = min(prev_y, ly);
                let bh = abs(ly - prev_y);
                kt_gpu::canvas_fill_rect(c, rx0, top_y, max(20.0, rx1 - rx0), bh, kt_theme::with_alpha(lcol, 0.11));
            }
            kt_gpu::canvas_line(c, rx0, ly, rx1, ly, 1.15, lcol);
            lbl_buf.clear();
            lbl_buf.append(r_labels[k]);
            lbl_buf.append(" (");
            kt_format::format_price(lbl_buf, lv_price, decimals, false);
            lbl_buf.push(')');
            let lbl_w = (lbl_buf.len as f32) * 5.6 + 8.0;
            let pill_h: f32 = 13.0;
            // Respect single-row OHLC statusline height (~26px) without flipping onto the 0.786 band below
            let top_clear = if d.pane_id == 0 { pane.y + 26.0 } else { pane.y + 14.0 };
            let pill_y = if ly - pill_h - 1.5 < top_clear { ly + 2.0 } else { ly - pill_h - 1.5 };
            kt_gpu::canvas_rounded_rect(c, rx0 + 2.0, pill_y, lbl_w, pill_h, 3.0, kt_theme::with_alpha(tok.bg, 0.80));
            kt_gpu::canvas_text_vcenter(c, rx0 + 6.0, pill_y, pill_h, lbl_buf[..], 10.0, kt_gpu::FontWeight.SemiBold, false, lcol);
            prev_y = ly;
        }

    // ── Institutional Price Action: Order Block / Fair Value Gap / Liquidity ──
    } else if kind == "orderblock" || kind == "fairvaluegap" || kind == "liquidity" {
        let bx = min(x0, x1);
        let bw = max(40.0, max(x0, x1) - bx);
        let by = min(y0, y1);
        let bh = max(8.0, abs(y1 - y0));
        if kind == "liquidity" {
            kt_gpu::canvas_dashed_line(c, bx, y0, right_x, y0, 1.5, col, 5.0, 3.0);
            let tag = if d.text.len > 0 { d.text[..] } else { "$$$ Liquidity" };
            kt_gpu::canvas_text_vcenter(c, bx + 6.0, y0 - 16.0, 14.0, tag, 10.5, kt_gpu::FontWeight.SemiBold, false, col);
        } else {
            kt_gpu::canvas_fill_rect(c, bx, by, bw, bh, kt_theme::with_alpha(col, 0.18));
            kt_gpu::canvas_stroke_rect(c, bx, by, bw, bh, 1.0, kt_theme::with_alpha(col, 0.78));
            // 50% Equilibrium midline
            let mid_y = by + bh * 0.5;
            kt_gpu::canvas_dashed_line(c, bx, mid_y, bx + bw, mid_y, 1.0, kt_theme::with_alpha(col, 0.45), 3.0, 3.0);
            let tag = if d.text.len > 0 { d.text[..] } else if kind == "orderblock" { "OB" } else { "FVG" };
            let tw = (tag.len as f32) * 6.2 + 10.0;
            kt_gpu::canvas_rounded_rect(c, bx + 4.0, by + 3.0, tw, 15.0, 3.0, kt_theme::with_alpha(tok.bg, 0.80));
            kt_gpu::canvas_text_vcenter(c, bx + 9.0, by + 3.0, 15.0, tag, 10.5, kt_gpu::FontWeight.SemiBold, false, col);
        }

    // ── Long / Short Position Tool (Risk-Reward Box) ──
    } else if kind == "position" || kind == "position_short" {
        let is_long = kind == "position";
        let bx = min(x0, x1);
        let bw = max(80.0, abs(x1 - x0));
        let entry_p = d.anchors[0].price;
        let tp_p = if ac > 1 { d.anchors[1].price } else if is_long { entry_p * 1.04 } else { entry_p * 0.96 };
        let sl_p = if ac > 2 { d.anchors[2].price } else if is_long { entry_p * 0.98 } else { entry_p * 1.02 };
        let y_en = price_to_y(entry_p, scale, pane.y, pane.h);
        let y_tp = price_to_y(tp_p, scale, pane.y, pane.h);
        let y_sl = price_to_y(sl_p, scale, pane.y, pane.h);

        // Profit zone (green) & Stop zone (red)
        kt_gpu::canvas_fill_rect(c, bx, min(y_en, y_tp), bw, abs(y_tp - y_en), kt_theme::with_alpha(tok.up, 0.20));
        kt_gpu::canvas_fill_rect(c, bx, min(y_en, y_sl), bw, abs(y_sl - y_en), kt_theme::with_alpha(tok.down, 0.20));
        kt_gpu::canvas_line(c, bx, y_en, bx + bw, y_en, 1.25, tok.fg_bright);
        kt_gpu::canvas_line(c, bx, y_tp, bx + bw, y_tp, 1.0, tok.up);
        kt_gpu::canvas_line(c, bx, y_sl, bx + bw, y_sl, 1.0, tok.down);

        let risk = abs(entry_p - sl_p);
        let reward = abs(tp_p - entry_p);
        let rr = if risk > 1e-9 { reward / risk } else { 0.0 };
        var rr_buf: u8[>..] = [];
        rr_buf.append(if is_long { "Long  R:R " } else { "Short  R:R " });
        kt_format::format_fixed(rr_buf, rr, 2, false, false);
        let pill_w: f32 = 108.0;
        let px = bx + (bw - pill_w) * 0.5;
        kt_gpu::canvas_rounded_rect(c, px, y_en - 10.0, pill_w, 20.0, 4.0, tok.surface_overlay, tok.border_strong, 1.0);
        kt_gpu::canvas_text_vcenter(c, px, y_en - 10.0, 20.0, rr_buf[..], 10.5, kt_gpu::FontWeight.SemiBold, false, tok.fg_bright, kt_gpu::TextAlign.Center, pill_w);

    // ── Measure / Date & Price Range Box ──
    } else if kind == "measurebox" || kind == "datepricerange" {
        let bx = min(x0, x1);
        let by = min(y0, y1);
        let bw = abs(x1 - x0);
        let bh = abs(y1 - y0);
        let dp = (if ac > 1 { d.anchors[1].price } else { d.anchors[0].price }) - d.anchors[0].price;
        let pct = if abs(d.anchors[0].price) > 1e-9 { (dp / d.anchors[0].price) * 100.0 } else { 0.0 };
        let mcol = if dp >= 0.0 { tok.accent } else { tok.down };
        kt_gpu::canvas_fill_rect(c, bx, by, bw, bh, kt_theme::with_alpha(mcol, 0.16));
        kt_gpu::canvas_stroke_rect(c, bx, by, bw, bh, 1.0, mcol);
        // Center cross arrows
        let mx = bx + bw * 0.5;
        let my = by + bh * 0.5;
        kt_gpu::canvas_line(c, bx, my, bx + bw, my, 1.0, mcol);
        kt_gpu::canvas_line(c, mx, by, mx, by + bh, 1.0, mcol);

        var mbuf: u8[>..] = [];
        kt_format::format_fixed(mbuf, dp, decimals, false, true);
        mbuf.append(" (");
        kt_format::format_pct(mbuf, pct, true);
        mbuf.push(')');
        let card_w: f32 = 152.0;
        let card_y = if dp >= 0.0 { by - 26.0 } else { by + bh + 6.0 };
        kt_gpu::canvas_rounded_rect(c, mx - card_w * 0.5, card_y, card_w, 22.0, 4.0, mcol);
        kt_gpu::canvas_text_vcenter(c, mx - card_w * 0.5, card_y, 22.0, mbuf[..], 10.5, kt_gpu::FontWeight.SemiBold, false, tok.fg_on_fill, kt_gpu::TextAlign.Center, card_w);

    // ── Anchored VWAP (computed live from anchor bar forward!) ──
    } else if kind == "anchoredvwap" {
        let start_l = clamp(floor(time_to_logical(bars, interval_ms, d.anchors[0].time_ms) + 0.5) as i64, 0, max(0, bars.len - 1));
        var cum_pv: f64 = 0.0;
        var cum_v: f64 = 0.0;
        var prev_x: f32 = 0.0;
        var prev_y: f32 = 0.0;
        for i in start_l..bars.len {
            let b = bars[i];
            let tp = (b.high + b.low + b.close) / 3.0;
            cum_pv += tp * b.volume;
            cum_v += b.volume;
            let vwap = if cum_v > 0.0 { cum_pv / cum_v } else { tp };
            let cx = logical_to_x(vp, bars.len, pane.x, pane.data_w, i);
            let cy = price_to_y(vwap, scale, pane.y, pane.h);
            if i > start_l {
                kt_gpu::canvas_line(c, prev_x, prev_y, cx, cy, 1.8, col);
            }
            prev_x = cx; prev_y = cy;
        }

    // ── Fixed Range Volume Profile ──
    } else if kind == "fixedrangevp" {
        let l0 = clamp(floor(time_to_logical(bars, interval_ms, d.anchors[0].time_ms)) as i64, 0, max(0, bars.len - 1));
        let l1 = clamp(floor(time_to_logical(bars, interval_ms, if ac > 1 { d.anchors[1].time_ms } else { d.anchors[0].time_ms })) as i64, 0, max(0, bars.len - 1));
        let i0 = min(l0, l1);
        let i1 = max(l0, l1);
        var prof = kt_ind::VpvrProfile { .. };
        kt_ind::build_vpvr_profile(bars, i0, i1, 20, 0.70, prof);
        if prof.valid && prof.max_total > 0.0 {
            let rx0 = min(x0, x1);
            let rx1 = max(x0, x1);
            let max_w = max(24.0, (rx1 - rx0) * 0.45);
            kt_gpu::canvas_fill_rect(c, rx0, pane.y, max(2.0, rx1 - rx0), pane.h, kt_theme::with_alpha(col, 0.04));
            for k in 0..prof.rows.len {
                let row = prof.rows[k];
                let tot = row.up + row.down;
                if tot <= 0.0 { continue; }
                let yt = price_to_y(row.price + prof.row_h, scale, pane.y, pane.h);
                let yb = price_to_y(row.price, scale, pane.y, pane.h);
                let rh = max(1.0, (yb - yt) - 1.0);
                let rw = ((tot / prof.max_total) as f32) * max_w;
                let uw = ((row.up / tot) as f32) * rw;
                let a = if k >= prof.va_from && k <= prof.va_to { 0.62 as f32 } else { 0.25 as f32 };
                kt_gpu::canvas_fill_rect(c, rx0, yt, uw, rh, kt_theme::with_alpha(kt_theme::col_vpvr_up(), a));
                kt_gpu::canvas_fill_rect(c, rx0 + uw, yt, rw - uw, rh, kt_theme::with_alpha(kt_theme::col_vpvr_down(), a));
            }
            let poc_y = price_to_y(prof.rows[prof.poc].price + prof.row_h * 0.5, scale, pane.y, pane.h);
            kt_gpu::canvas_line(c, rx0, poc_y, rx1, poc_y, 1.5, tok.down);
        }

    // ── Channels & Pitchforks ──
    } else if kind == "parallelchannel" || kind == "disjointchannel" || kind == "flattopbottom" || kind == "fibchannel" {
        let dy_off = if ac > 2 { y2 - y1 } else { 48.0 };
        let dx_off = if ac > 2 && kind == "disjointchannel" { x2 - x1 } else { 0.0 };
        let fill_c = kt_theme::with_alpha(col, 0.12);
        kt_gpu::canvas_tri(c, x0, y0, x1, y1, x1 + dx_off, y1 + dy_off, fill_c);
        kt_gpu::canvas_tri(c, x0, y0, x1 + dx_off, y1 + dy_off, x0, y0 + dy_off, fill_c);
        draw_styled_line(c, x0, y0, x1, y1, lw, col, d.line_style);
        draw_styled_line(c, x0, y0 + dy_off, x1 + dx_off, y1 + dy_off, lw, col, d.line_style);
        // Dashed midline
        kt_gpu::canvas_dashed_line(c, x0, y0 + dy_off * 0.5, x1 + dx_off * 0.5, y1 + dy_off * 0.5, 1.0, kt_theme::with_alpha(col, 0.7), 4.0, 4.0);
    } else if kind == "pitchfork" || kind == "schiffpitchfork" || kind == "modifiedschiffpitchfork" || kind == "insidepitchfork" {
        let mid_x = (x1 + x2) * 0.5;
        let mid_y = (y1 + y2) * 0.5;
        let ox = if kind == "modifiedschiffpitchfork" { (x0 + x1) * 0.5 } else { x0 };
        let oy = if kind == "schiffpitchfork" || kind == "modifiedschiffpitchfork" { (y0 + y1) * 0.5 } else { y0 };
        let dx = mid_x - ox;
        let dy = mid_y - oy;
        kt_gpu::canvas_line(c, ox, oy, ox + dx * 2.5, oy + dy * 2.5, lw, col);
        kt_gpu::canvas_line(c, x1, y1, x1 + dx * 2.0, y1 + dy * 2.0, lw, kt_theme::with_alpha(col, 0.85));
        kt_gpu::canvas_line(c, x2, y2, x2 + dx * 2.0, y2 + dy * 2.0, lw, kt_theme::with_alpha(col, 0.85));
        kt_gpu::canvas_line(c, x1, y1, x2, y2, 1.0, kt_theme::with_alpha(col, 0.5));

    // ── Gann Fan / Fib Fan / Gann Box / Gann Square ──
    } else if kind == "gannfan" || kind == "fibfan" || kind == "fibspeedfan" {
        let ratios: f32[5] = [0.25, 0.5, 1.0, 1.5, 2.0];
        let dx = x1 - x0;
        let dy = y1 - y0;
        for k in 0..5 {
            let lcol = fib_level_color(k + 1);
            kt_gpu::canvas_line(c, x0, y0, x0 + dx * 1.8, y0 + dy * ratios[k] * 1.8, 1.15, lcol);
        }
    } else if kind == "gannbox" || kind == "gannsquare" || kind == "dedekind" || kind == "sonic" || kind == "goldensonic" {
        let bx = min(x0, x1); let by = min(y0, y1);
        let bw = max(16.0, abs(x1 - x0)); let bh = max(16.0, abs(y1 - y0));
        kt_gpu::canvas_fill_rect(c, bx, by, bw, bh, kt_theme::with_alpha(col, 0.08));
        kt_gpu::canvas_stroke_rect(c, bx, by, bw, bh, 1.2, col);
        let fracs: f32[3] = [0.25, 0.5, 0.75];
        for f in fracs {
            kt_gpu::canvas_line(c, bx + bw * f, by, bx + bw * f, by + bh, 1.0, kt_theme::with_alpha(col, 0.45));
            kt_gpu::canvas_line(c, bx, by + bh * f, bx + bw, by + bh * f, 1.0, kt_theme::with_alpha(col, 0.45));
        }
        kt_gpu::canvas_line(c, bx, by, bx + bw, by + bh, 1.0, kt_theme::with_alpha(col, 0.6));
        kt_gpu::canvas_line(c, bx, by + bh, bx + bw, by, 1.0, kt_theme::with_alpha(col, 0.6));

    // ── Fib Time Zones / Circles / Arcs / Spiral ──
    } else if kind == "fibtimezones" || kind == "trendfibtime" {
        let fibs: f32[7] = [0.0, 1.0, 2.0, 3.0, 5.0, 8.0, 13.0];
        let step_x = if abs(x1 - x0) > 4.0 { x1 - x0 } else { 24.0 };
        for k in 0..7 {
            let vx = x0 + step_x * fibs[k];
            if vx >= left_x && vx <= right_x {
                kt_gpu::canvas_line(c, vx, pane.y, vx, pane.y + pane.h, 1.0, fib_level_color(k));
            }
        }
    } else if kind == "fibcircles" || kind == "fibarcs" || kind == "fibspiral" || kind == "radialfib" {
        let base_r = max(12.0, sqrt(((x1 - x0) * (x1 - x0) + (y1 - y0) * (y1 - y0)) as f64) as f32);
        let mults: f32[4] = [0.382, 0.618, 1.0, 1.618];
        for k in 0..4 {
            kt_gpu::canvas_stroke_circle(c, x0, y0, base_r * mults[k], 1.15, fib_level_color(k + 1), 36);
        }

    // ── Shapes (Box, Ellipse, Circle, Triangle) ──
    } else if kind == "box" || kind == "rotatedrect" {
        let bx = min(x0, x1); let by = min(y0, y1);
        let bw = max(4.0, abs(x1 - x0)); let bh = max(4.0, abs(y1 - y0));
        kt_gpu::canvas_fill_rect(c, bx, by, bw, bh, kt_theme::with_alpha(col, d.fill_alpha));
        kt_gpu::canvas_stroke_rect(c, bx, by, bw, bh, lw, col);
    } else if kind == "ellipse" || kind == "circle" {
        let cx = (x0 + x1) * 0.5;
        let cy = (y0 + y1) * 0.5;
        let rx = max(6.0, abs(x1 - x0) * 0.5);
        let ry = if kind == "circle" { rx } else { max(6.0, abs(y1 - y0) * 0.5) };
        kt_gpu::canvas_fill_ellipse(c, cx, cy, rx, ry, kt_theme::with_alpha(col, d.fill_alpha), 36);
        kt_gpu::canvas_stroke_ellipse(c, cx, cy, rx, ry, lw, col, 36);
    } else if kind == "triangle" || kind == "fibwedge" {
        kt_gpu::canvas_tri(c, x0, y0, x1, y1, x2, y2, kt_theme::with_alpha(col, d.fill_alpha));
        kt_gpu::canvas_line(c, x0, y0, x1, y1, lw, col);
        kt_gpu::canvas_line(c, x1, y1, x2, y2, lw, col);
        kt_gpu::canvas_line(c, x2, y2, x0, y0, lw, col);

    // ── Harmonics, Patterns & Elliott Waves ──
    } else if kind == "xabcd" || kind == "abcd" || kind == "gartley" || kind == "bat" || kind == "butterfly" || kind == "crab" || kind == "cypher" || kind == "shark" || kind == "headshoulders" || kind == "elliottimpulse" || kind == "elliottcorrection" {
        let is_elliott = kind == "elliottimpulse" || kind == "elliottcorrection";
        if !is_elliott && ac >= 3 {
            kt_gpu::canvas_tri(c, xs[0], ys[0], xs[1], ys[1], xs[2], ys[2], kt_theme::with_alpha(col, 0.16));
        }
        if !is_elliott && ac >= 5 {
            kt_gpu::canvas_tri(c, xs[2], ys[2], xs[3], ys[3], xs[4], ys[4], kt_theme::with_alpha(col, 0.16));
        }
        for i in 1..ac {
            kt_gpu::canvas_line(c, xs[i - 1], ys[i - 1], xs[i], ys[i], lw, col);
        }
        let h_lbls: (const u8[:])[6] = ["X", "A", "B", "C", "D", "E"];
        let e_lbls: (const u8[:])[6] = ["0", "1", "2", "3", "4", "5"];
        for i in 0..min(ac, 6) {
            let lbl = if is_elliott { e_lbls[i] } else { h_lbls[i] };
            kt_gpu::canvas_circle(c, xs[i], ys[i], 8.0, tok.surface_overlay, 12);
            kt_gpu::canvas_text_vcenter(c, xs[i], ys[i] - 7.0, 14.0, lbl, 10.0, kt_gpu::FontWeight.SemiBold, false, col, kt_gpu::TextAlign.Center, 0.0);
        }

    // ── Annotations, Callouts, Price Labels & Marks ──
    } else if kind == "text" || kind == "pinnedlabel" || kind == "note" || kind == "comment" || kind == "pricelabel" || kind == "callout" || kind == "pricenote" || kind == "signpost" {
        let tx = if ac > 1 { x1 } else { x0 };
        let ty = if ac > 1 { y1 } else { y0 };
        if ac > 1 { kt_gpu::canvas_line(c, x0, y0, tx, ty, 1.25, col); }
        let msg_txt = if d.text.len > 0 { d.text[..] } else if kind == "pricelabel" { "Price" } else { "Note" };
        let bw = max(56.0, (msg_txt.len as f32) * 7.2 + 16.0);
        kt_gpu::canvas_rounded_rect(c, tx - 4.0, ty - 11.0, bw, 22.0, 4.0, tok.surface_overlay, col, 1.0);
        kt_gpu::canvas_text_vcenter(c, tx + 4.0, ty - 11.0, 22.0, msg_txt, 11.0, kt_gpu::FontWeight.Medium, false, tok.fg_bright);
    } else if kind == "arrow" {
        draw_styled_line(c, x0, y0, x1, y1, lw, col, d.line_style);
        draw_arrowhead(c, x0, y0, x1, y1, 10.0, col);
    } else if kind == "arrowmarkup" {
        kt_gpu::canvas_tri(c, x0, y0 - 8.0, x0 - 7.0, y0 + 6.0, x0 + 7.0, y0 + 6.0, tok.up);
    } else if kind == "arrowmarkdown" {
        kt_gpu::canvas_tri(c, x0, y0 + 8.0, x0 - 7.0, y0 - 6.0, x0 + 7.0, y0 - 6.0, tok.down);
    } else if kind == "flagmark" {
        kt_gpu::canvas_line(c, x0, y0, x0, y0 - 18.0, 1.5, col);
        kt_gpu::canvas_tri(c, x0, y0 - 18.0, x0 + 14.0, y0 - 13.0, x0, y0 - 8.0, col);

    // ── Rays, Extended Lines, Info Line, Trend Angle, Freehand, Polyline, Trendline ──
    } else if kind == "ray" || kind == "extendedline" {
        let dx = x1 - x0;
        let dy = y1 - y0;
        let len = max(1.0, sqrt((dx * dx + dy * dy) as f64) as f32);
        let ux = dx / len;
        let uy = dy / len;
        let ext: f32 = 2400.0;
        let sx = if kind == "extendedline" { x0 - ux * ext } else { x0 };
        let sy = if kind == "extendedline" { y0 - uy * ext } else { y0 };
        draw_styled_line(c, sx, sy, x0 + ux * ext, y0 + uy * ext, lw, col, d.line_style);
    } else if kind == "polyline" || kind == "path" || kind == "freehand" || kind == "highlighter" || kind == "arc" || kind == "curve" {
        let w = if kind == "highlighter" { 10.0 } else { lw };
        for i in 1..ac {
            kt_gpu::canvas_line(c, xs[i - 1], ys[i - 1], xs[i], ys[i], w, col);
        }
        if kind == "path" && ac >= 2 {
            draw_arrowhead(c, xs[ac - 2], ys[ac - 2], xs[ac - 1], ys[ac - 1], 9.0, col);
        }
    } else {
        // Default: Trendline / InfoLine / TrendAngle / RegressionChannel
        draw_styled_line(c, x0, y0, x1, y1, lw, col, d.line_style);
        if kind == "infoline" || kind == "trendangle" {
            let dp = (if ac > 1 { d.anchors[1].price } else { d.anchors[0].price }) - d.anchors[0].price;
            var ibuf: u8[>..] = [];
            kt_format::format_fixed(ibuf, dp, decimals, false, true);
            kt_gpu::canvas_text_vcenter(c, (x0 + x1) * 0.5 + 6.0, (y0 + y1) * 0.5 - 16.0, 14.0, ibuf[..], 10.5, kt_gpu::FontWeight.Medium, false, col);
        }
    }

    // Selection anchor handles (crisp white-center, accent-bordered circles)
    if d.selected {
        for i in 0..ac {
            kt_gpu::canvas_circle(c, xs[i], ys[i], 5.0, tok.accent, 14);
            kt_gpu::canvas_circle(c, xs[i], ys[i], 3.0, tok.bg, 12);
        }
    }
}

fn paint_all_drawings(
    c: kt_gpu::KtCanvas&,
    tok: const kt_theme::VelaTokens&,
    store: const kt_draw::DrawingStore&,
    bars: const kt_model::OHLCV[:],
    interval_ms: i64,
    vp: const ViewportState&,
    pane: PaneRect,
    scale: const PriceScale&,
    pane_id: i32,
    decimals: i32,
) {
    if store.all_hidden { return; }
    kt_gpu::canvas_push_clip(c, pane.x, pane.y, pane.data_w, pane.h);
    for d in store.items {
        if d.pane_id == pane_id {
            paint_single_drawing(c, tok, d, bars, interval_ms, vp, pane, scale, decimals);
        }
    }
    if store.is_drawing && store.draft.pane_id == pane_id {
        paint_single_drawing(c, tok, store.draft, bars, interval_ms, vp, pane, scale, decimals);
    }
    kt_gpu::canvas_pop_clip(c);
}
