// KTrade Renderer — P3 GPU Paper/Replay Trade Overlays, Screener Table & Journal Panel
// Renders:
//   1. Chart position line + draggable Limit/Stop/SL/TP working order lines with live $ and R badges
//   2. Cross-Market Multi-Factor Screener Table with 5-TF MTF confluence dots
//   3. Automated Trade Journal Ledger + Execution Capture Efficiency summary

namespace kt_render;

import std;
import math;
import ktrade_core;
import .coord_system;
import .scene_graph;
import .gpu_backend;

struct OrderLineHit {
    order_id: i64 = 0,
    y:        f32 = 0.0,
    tag_x:    f32 = 0.0,
    tag_w:    f32 = 0.0,
    cancel_x: f32 = 0.0,
    cancel_w: f32 = 18.0,
    price:    f64 = 0.0,
}

// Paint open position line and draggable working orders (Limit/Stop/SL/TP) on the main price pane.
fn paint_position_and_order_lines(
    c: kt_gpu::KtCanvas&,
    tok: const kt_theme::VelaTokens&,
    pane: PaneRect,
    scale: const PriceScale&,
    symbol: const u8[:],
    positions: const kt_exec::PaperPosition[:],
    orders: const kt_exec::PaperOrder[:],
    mark_px: f64,
    decimals: i32,
    hits_out: OrderLineHit[>..]&,
) {
    hits_out.clear();
    if pane.data_w < 120.0 || pane.h < 40.0 { return; }

    var active_pos_idx: i64 = -1;
    for i in 0..positions.len {
        if positions[i].side != 0 && positions[i].symbol[..] == symbol {
            active_pos_idx = i;
            break;
        }
    }

    // 1. Open Position Line + live $ PnL & R badge
    if active_pos_idx >= 0 {
        let p = positions[active_pos_idx];
        let py = price_to_y(p.avg_entry, scale, pane.y, pane.h);
        if py >= pane.y + 8.0 && py <= pane.y + pane.h - 8.0 {
            let pcol = if p.side == 1 { tok.up } else { tok.down };
            kt_gpu::canvas_dashed_line(c, pane.x, py, pane.x + pane.data_w, py, 1.4, pcol, 5.0, 3.0);
            let live_pnl = if p.side == 1 { (mark_px - p.avg_entry) * p.qty - p.entry_fee }
                           else { (p.avg_entry - mark_px) * p.qty - p.entry_fee };
            let r_val = if p.init_risk_amt > 1e-9 { live_pnl / p.init_risk_amt } else { 0.0 };
            var lbl: u8[>..] = [];
            lbl.append(if p.side == 1 { "LONG " } else { "SHORT " });
            kt_format::format_fixed(lbl, p.qty, 4, false, false);
            lbl.append(" @ ");
            kt_format::format_fixed(lbl, p.avg_entry, decimals, false, false);
            lbl.append(" | ");
            kt_format::format_fixed(lbl, live_pnl, 2, false, true);
            lbl.append("$ (");
            kt_format::format_fixed(lbl, r_val, 2, false, true);
            lbl.append("R)");
            let tw = clamp(lbl.len * 6.4 + 16.0, 140.0, min(320.0, pane.data_w - 24.0));
            let tx = pane.x + 12.0;
            let pnl_col = if live_pnl >= 0.0 { tok.up } else { tok.down };
            kt_gpu::canvas_rounded_rect(c, tx, py - 10.0, tw, 20.0, 4.0, tok.surface_elev, pnl_col, 1.2);
            kt_gpu::canvas_text_vcenter(c, tx + 6.0, py - 10.0, 20.0, lbl[..], 10.0, kt_gpu::FontWeight.SemiBold, true, pnl_col, kt_gpu::TextAlign.Left, tw - 12.0);
        }
    }

    // 2. Working Limit / Stop / SL / TP Orders (draggable handles + cancel button)
    for o in orders {
        let is_w = match o.status { Working => true, _ => false };
        if !is_w || o.symbol[..] != symbol { continue; }
        let px = match o.kind {
            Stop => o.stop_price,
            StopLimit => o.stop_price,
            _ => o.limit_price,
        };
        if px <= 0.0 { continue; }
        let py = price_to_y(px, scale, pane.y, pane.h);
        if py < pane.y + 8.0 || py > pane.y + pane.h - 8.0 { continue; }

        let is_sl = (o.tag[..] == "SL");
        let is_tp = (o.tag[..] == "TP");
        let lcol = if is_sl { tok.down }
                   else if is_tp { tok.up }
                   else { match o.side { Buy => tok.accent_bright, Sell => kt_theme::col_warning() } };

        kt_gpu::canvas_dashed_line(c, pane.x, py, pane.x + pane.data_w, py, 1.2, lcol, 3.0, 3.0);

        var lbl: u8[>..] = [];
        if o.tag.len > 0 { lbl.append(o.tag[..]); }
        else { lbl.append(match o.side { Buy => "BUY", Sell => "SELL" }); }
        lbl.push(' ');
        kt_format::format_fixed(lbl, px, decimals, false, false);
        if active_pos_idx >= 0 && o.reduce_only {
            let p = positions[active_pos_idx];
            let est_pnl = if p.side == 1 { (px - p.avg_entry) * o.qty } else { (p.avg_entry - px) * o.qty };
            let est_r = if p.init_risk_amt > 1e-9 { est_pnl / p.init_risk_amt } else { 0.0 };
            lbl.append(" (");
            kt_format::format_fixed(lbl, est_pnl, 1, false, true);
            lbl.append("$ / ");
            kt_format::format_fixed(lbl, est_r, 1, false, true);
            lbl.append("R)");
        }

        let tw = clamp(lbl.len * 6.2 + 16.0, 96.0, min(250.0, pane.data_w - 40.0));
        let cancel_w: f32 = 18.0;
        let rx = pane.x + pane.data_w - tw - cancel_w - 10.0;
        kt_gpu::canvas_rounded_rect(c, rx, py - 9.5, tw, 19.0, 3.5, tok.surface_elev, lcol, 1.0);
        kt_gpu::canvas_text_vcenter(c, rx + 6.0, py - 9.5, 19.0, lbl[..], 9.5, kt_gpu::FontWeight.SemiBold, true, lcol, kt_gpu::TextAlign.Left, tw - 10.0);

        let cx = rx + tw + 2.0;
        kt_gpu::canvas_rounded_rect(c, cx, py - 9.5, cancel_w, 19.0, 3.5, tok.surface_sunken, tok.border_soft, 1.0);
        kt_gpu::canvas_text_vcenter(c, cx, py - 9.5, 19.0, "x", 9.5, kt_gpu::FontWeight.SemiBold, true, tok.fg_muted, kt_gpu::TextAlign.Center, cancel_w);

        hits_out.push(OrderLineHit {
            order_id: o.id,
            y: py,
            tag_x: rx,
            tag_w: tw,
            cancel_x: cx,
            cancel_w: cancel_w,
            price: px,
        });
    }
}

// Paint Cross-Market Multi-Factor Screener Table with 5-TF MTF confluence dots.
fn paint_screener_table(
    c: kt_gpu::KtCanvas&,
    tok: const kt_theme::VelaTokens&,
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    rows: const kt_screen::ScanResultRow[:],
    selected_idx: i64 = -1,
) {
    if w < 160.0 || h < 60.0 { return; }
    kt_gpu::canvas_fill_rect(c, x, y, w, h, tok.surface);
    kt_gpu::canvas_stroke_rect(c, x, y, w, h, 1.0, tok.border_soft);

    let hdr_h: f32 = 22.0;
    kt_gpu::canvas_fill_rect(c, x + 1.0, y + 1.0, w - 2.0, hdr_h, tok.surface_sunken);
    kt_gpu::canvas_fill_rect(c, x, y + hdr_h, w, 1.0, tok.border_soft);

    let c0 = x + 10.0;
    let c1 = x + w * 0.17;
    let c2 = x + w * 0.31;
    let c3 = x + w * 0.43;
    let c4 = x + w * 0.54;
    let c5 = x + w * 0.65;
    let c6 = x + w * 0.78;
    let c7 = x + w * 0.89;

    kt_gpu::canvas_text_vcenter(c, c0, y + 1.0, hdr_h, "SYMBOL", 9.5, kt_gpu::FontWeight.SemiBold, true, tok.fg_muted);
    kt_gpu::canvas_text_vcenter(c, c1, y + 1.0, hdr_h, "LAST", 9.5, kt_gpu::FontWeight.SemiBold, true, tok.fg_muted);
    kt_gpu::canvas_text_vcenter(c, c2, y + 1.0, hdr_h, "CHG%", 9.5, kt_gpu::FontWeight.SemiBold, true, tok.fg_muted);
    kt_gpu::canvas_text_vcenter(c, c3, y + 1.0, hdr_h, "RSI14", 9.5, kt_gpu::FontWeight.SemiBold, true, tok.fg_muted);
    kt_gpu::canvas_text_vcenter(c, c4, y + 1.0, hdr_h, "RVOL", 9.5, kt_gpu::FontWeight.SemiBold, true, tok.fg_muted);
    kt_gpu::canvas_text_vcenter(c, c5, y + 1.0, hdr_h, "POC%", 9.5, kt_gpu::FontWeight.SemiBold, true, tok.fg_muted);
    kt_gpu::canvas_text_vcenter(c, c6, y + 1.0, hdr_h, "MTF 5-TF", 9.5, kt_gpu::FontWeight.SemiBold, true, tok.fg_muted);
    kt_gpu::canvas_text_vcenter(c, c7, y + 1.0, hdr_h, "SIGNAL", 9.5, kt_gpu::FontWeight.SemiBold, true, tok.fg_muted);

    let row_h: f32 = 22.0;
    let max_rows = max(1, floor((h - hdr_h - 4.0) / row_h) as i64);
    let show_n = min(rows.len, max_rows);

    for i in 0..show_n {
        let ry = y + hdr_h + 2.0 + i * row_h;
        let r = rows[i];
        if i == selected_idx {
            kt_gpu::canvas_fill_rect(c, x + 1.0, ry, w - 2.0, row_h - 1.0, kt_theme::with_alpha(tok.accent, 0.16));
        } else if (i % 2) == 1 {
            kt_gpu::canvas_fill_rect(c, x + 1.0, ry, w - 2.0, row_h - 1.0, kt_theme::with_alpha(tok.surface_sunken, 0.5));
        }

        kt_gpu::canvas_text_vcenter(c, c0, ry, row_h, r.symbol[..], 10.0, kt_gpu::FontWeight.SemiBold, true, tok.fg_bright);

        var pbuf: u8[>..] = []; kt_format::format_fixed(pbuf, r.last_close, 2, false, false);
        kt_gpu::canvas_text_vcenter(c, c1, ry, row_h, pbuf[..], 10.0, kt_gpu::FontWeight.Regular, true, tok.fg);

        var chg: u8[>..] = []; kt_format::format_fixed(chg, r.change_24_pct, 2, false, true); chg.push('%');
        let chg_col = if r.change_24_pct >= 0.0 { tok.up } else { tok.down };
        kt_gpu::canvas_text_vcenter(c, c2, ry, row_h, chg[..], 10.0, kt_gpu::FontWeight.Medium, true, chg_col);

        var rbuf: u8[>..] = []; kt_format::format_fixed(rbuf, r.rsi_14, 1, false, false);
        let rsi_col = if r.rsi_14 >= 70.0 { tok.down } else if r.rsi_14 <= 30.0 { tok.up } else { tok.fg };
        kt_gpu::canvas_text_vcenter(c, c3, ry, row_h, rbuf[..], 10.0, kt_gpu::FontWeight.Medium, true, rsi_col);

        var vbuf: u8[>..] = []; kt_format::format_fixed(vbuf, r.rvol, 2, false, false); vbuf.push('x');
        kt_gpu::canvas_text_vcenter(c, c4, ry, row_h, vbuf[..], 10.0, kt_gpu::FontWeight.Regular, true, if r.rvol >= 1.5 { tok.accent_bright } else { tok.fg_muted });

        var pocb: u8[>..] = []; kt_format::format_fixed(pocb, r.poc_dist_pct, 2, false, true); pocb.push('%');
        kt_gpu::canvas_text_vcenter(c, c5, ry, row_h, pocb[..], 10.0, kt_gpu::FontWeight.Regular, true, tok.fg_muted);

        // 5-TF Confluence dots
        for k in 0..5 {
            let d = r.mtf_dirs[k];
            let dc = if d > 0 { tok.up } else if d < 0 { tok.down } else { tok.border_strong };
            kt_gpu::canvas_fill_rect(c, c6 + k * 11.0, ry + 7.0, 8.0, 8.0, dc);
        }

        let scol = if r.mtf_score >= 3 { tok.up } else if r.mtf_score <= -3 { tok.down } else { kt_theme::col_warning() };
        kt_gpu::canvas_text_vcenter(c, c7, ry, row_h, r.signal_label[..], 9.5, kt_gpu::FontWeight.SemiBold, true, scol);
    }
}

// Paint Automated Trade Journal Ledger + Account KPI & Execution Capture Efficiency Header.
fn paint_journal_panel(
    c: kt_gpu::KtCanvas&,
    tok: const kt_theme::VelaTokens&,
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    entries: const kt_exec::JournalEntry[:],
    equity_usd: f64,
    cash_usd: f64,
    margin_usd: f64,
) {
    if w < 160.0 || h < 60.0 { return; }
    kt_gpu::canvas_fill_rect(c, x, y, w, h, tok.surface);
    kt_gpu::canvas_stroke_rect(c, x, y, w, h, 1.0, tok.border_soft);

    let hdr_h: f32 = 24.0;
    kt_gpu::canvas_fill_rect(c, x + 1.0, y + 1.0, w - 2.0, hdr_h, tok.surface_sunken);
    kt_gpu::canvas_fill_rect(c, x, y + hdr_h, w, 1.0, tok.border_soft);

    var wins: i64 = 0;
    var sum_r: f64 = 0.0;
    var sum_eff: f64 = 0.0;
    for e in entries {
        if e.net_pnl >= 0.0 { wins += 1; }
        sum_r += e.r_multiple;
        sum_eff += e.capture_eff;
    }
    let wr = if entries.len > 0 { ((wins as f64) / entries.len) * 100.0 } else { 0.0 };
    let avg_r = if entries.len > 0 { sum_r / entries.len } else { 0.0 };
    let avg_eff = if entries.len > 0 { (sum_eff / entries.len) * 100.0 } else { 0.0 };

    var hdr: u8[>..] = [];
    hdr.append("PAPER EQUITY $"); kt_format::format_fixed(hdr, equity_usd, 2, false, false);
    hdr.append("  |  Cash $"); kt_format::format_fixed(hdr, cash_usd, 2, false, false);
    hdr.append("  |  Margin $"); kt_format::format_fixed(hdr, margin_usd, 2, false, false);
    hdr.append("  |  Closed "); format(hdr, entries.len);
    hdr.append(" (WR "); kt_format::format_fixed(hdr, wr, 1, false, false);
    hdr.append("%, AvgR "); kt_format::format_fixed(hdr, avg_r, 2, false, true);
    hdr.append("R, Eff "); kt_format::format_fixed(hdr, avg_eff, 0, false, false);
    hdr.append("%)");
    kt_gpu::canvas_text_vcenter(c, x + 10.0, y + 1.0, hdr_h, hdr[..], 10.0, kt_gpu::FontWeight.SemiBold, true, tok.fg_bright, kt_gpu::TextAlign.Left, w - 20.0);

    if entries.len == 0 {
        kt_gpu::canvas_text_vcenter(c, x + 12.0, y + hdr_h + 8.0, h - hdr_h - 16.0, "No closed Paper/Replay trades yet. Submit a Bracket order or click DOM ladder to start logging.", 11.0, kt_gpu::FontWeight.Regular, false, tok.fg_muted, kt_gpu::TextAlign.Center, w - 24.0);
        return;
    }

    let row_h: f32 = 21.0;
    let max_rows = max(1, floor((h - hdr_h - 6.0) / row_h) as i64);
    let show_n = min(entries.len, max_rows);
    for k in 0..show_n {
        let e = entries[entries.len - 1 - k];
        let ry = y + hdr_h + 3.0 + k * row_h;
        if (k % 2) == 1 {
            kt_gpu::canvas_fill_rect(c, x + 1.0, ry, w - 2.0, row_h - 1.0, kt_theme::with_alpha(tok.surface_sunken, 0.5));
        }
        var line: u8[>..] = [];
        line.push('#'); format(line, e.trade_id);
        line.push(' '); line.append(e.symbol[..]);
        line.push(' '); line.append(if e.side == 1 { "LONG" } else { "SHORT" });
        line.append("  Entry "); kt_format::format_fixed(line, e.entry_price, 2, false, false);
        line.append(" -> Exit "); kt_format::format_fixed(line, e.exit_price, 2, false, false);
        line.append(" ["); line.append(e.exit_reason[..]); line.append("]");
        line.append("  PnL "); kt_format::format_fixed(line, e.net_pnl, 2, false, true); line.push('$');
        line.append(" ("); kt_format::format_fixed(line, e.r_multiple, 2, false, true); line.append("R)");
        line.append("  MAE "); kt_format::format_fixed(line, e.mae_pct, 2, false, false);
        line.append("% / MFE "); kt_format::format_fixed(line, e.mfe_pct, 2, false, false); line.push('%');
        let col = if e.net_pnl >= 0.0 { tok.up } else { tok.down };
        kt_gpu::canvas_text_vcenter(c, x + 10.0, ry, row_h, line[..], 10.0, kt_gpu::FontWeight.Medium, true, col, kt_gpu::TextAlign.Left, w - 20.0);
    }
}
