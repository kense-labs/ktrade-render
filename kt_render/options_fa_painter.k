// KTrade Renderer — P4 GPU Options Surface (Dealer GEX + IV Smile), Fundamentals/Yield Curve,
// 12-Month Calendar Seasonality Heatmap, Black-Swan Stress Cards & Trade Jump Markers.

namespace kt_render;

import std;
import math;
import ktrade_core;
import .coord_system;
import .scene_graph;
import .gpu_backend;

// Paint Options Volatility Surface: Left = Dealer Net GEX Histogram (Spot + Zero-Gamma Flip + Max Pain),
// Right = Call & Put IV Smile curves across strikes.
fn paint_options_gex_and_smile(
    c: kt_gpu::KtCanvas&,
    tok: const kt_theme::VelaTokens&,
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    surf: const kt_options::OptionSurfaceSummary&,
    source_lbl: const u8[:],
) {
    if w < 220.0 || h < 80.0 { return; }
    kt_gpu::canvas_fill_rect(c, x, y, w, h, tok.surface);
    kt_gpu::canvas_stroke_rect(c, x, y, w, h, 1.0, tok.border_soft);

    let hdr_h: f32 = 24.0;
    kt_gpu::canvas_fill_rect(c, x + 1.0, y + 1.0, w - 2.0, hdr_h, tok.surface_sunken);
    kt_gpu::canvas_fill_rect(c, x, y + hdr_h, w, 1.0, tok.border_soft);

    var hdr: u8[>..] = [];
    hdr.append("OPTIONS "); hdr.append(surf.underlying[..]);
    hdr.append(" ["); hdr.append(source_lbl); hdr.append("]");
    hdr.append("  |  DVOL "); kt_format::format_fixed(hdr, surf.dvol, 1, false, false);
    hdr.append("%  ATM "); kt_format::format_fixed(hdr, surf.atm_iv * 100.0, 1, false, false);
    hdr.append("%  25D Skew "); kt_format::format_fixed(hdr, surf.skew_25d, 1, false, true);
    hdr.append("%  P/C "); kt_format::format_fixed(hdr, surf.put_call_oi_rat, 2, false, false);
    hdr.append("  MaxPain "); kt_format::format_fixed(hdr, surf.max_pain, 0, false, false);
    hdr.append("  Flip "); kt_format::format_fixed(hdr, surf.zero_gamma_flip, 0, false, false);
    kt_gpu::canvas_text_vcenter(c, x + 10.0, y + 1.0, hdr_h, hdr[..], 9.5, kt_gpu::FontWeight.SemiBold, true, tok.fg_bright, kt_gpu::TextAlign.Left, w - 20.0);

    let n = surf.rows.len;
    if n == 0 {
        kt_gpu::canvas_text_vcenter(c, x + 10.0, y + hdr_h + 10.0, h - hdr_h - 20.0, "No option contracts available", 11.0, kt_gpu::FontWeight.Regular, false, tok.fg_muted, kt_gpu::TextAlign.Center, w - 20.0);
        return;
    }

    let left_w = (w - 18.0) * 0.54;
    let right_x = x + 6.0 + left_w + 6.0;
    let right_w = max(80.0, w - left_w - 18.0);
    let plot_y = y + hdr_h + 18.0;
    let axis_h: f32 = 14.0;
    let plot_h = max(32.0, h - hdr_h - 22.0 - axis_h);

    // ── Left: Dealer Net GEX Histogram ──
    kt_gpu::canvas_text_vcenter(c, x + 10.0, y + hdr_h + 2.0, 14.0, "DEALER NET GEX (+Long / -Short)  [Blue=Spot  Amber=Flip]", 8.8, kt_gpu::FontWeight.SemiBold, true, tok.fg_muted, kt_gpu::TextAlign.Left, left_w - 12.0);
    var max_gex: f64 = 1.0;
    for r in surf.rows {
        let ag = abs(r.net_gex_usd);
        if ag > max_gex { max_gex = ag; }
    }
    let zero_y = plot_y + plot_h * 0.5;
    kt_gpu::canvas_fill_rect(c, x + 8.0, zero_y, left_w - 8.0, 1.0, tok.border_strong);

    let bar_slot = (left_w - 12.0) / n;
    let bw = clamp(bar_slot * 0.72, 2.0, 22.0);
    for i in 0..n {
        let r = surf.rows[i];
        let bx = x + 10.0 + i * bar_slot;
        let frac = clamp(abs(r.net_gex_usd) / max_gex, 0.02, 1.0) as f32;
        let bh = frac * (plot_h * 0.46);
        let col = if r.net_gex_usd >= 0.0 { tok.up } else { tok.down };
        let by = if r.net_gex_usd >= 0.0 { zero_y - bh } else { zero_y };
        kt_gpu::canvas_fill_rect(c, bx, by, bw, bh, kt_theme::with_alpha(col, 0.78));
    }

    // Spot & Zero-Gamma Flip markers on GEX X-axis
    let min_k = surf.rows[0].strike;
    let max_k = surf.rows[n - 1].strike;
    let k_span = max(1e-6, max_k - min_k);
    let sx_spot = x + 10.0 + (clamp((surf.spot - min_k) / k_span, 0.0, 1.0) as f32) * (left_w - 16.0);
    kt_gpu::canvas_dashed_line(c, sx_spot, plot_y, sx_spot, plot_y + plot_h, 1.2, tok.accent_bright, 3.0, 2.0);
    let sx_flip = x + 10.0 + (clamp((surf.zero_gamma_flip - min_k) / k_span, 0.0, 1.0) as f32) * (left_w - 16.0);
    kt_gpu::canvas_dashed_line(c, sx_flip, plot_y, sx_flip, plot_y + plot_h, 1.2, kt_theme::col_warning(), 2.0, 2.0);

    // Strike X-axis ticks (Min / Spot / Max) under GEX chart
    let ax_y = plot_y + plot_h + 2.0;
    var k_lo: u8[>..] = []; kt_format::format_fixed(k_lo, min_k, 0, false, false);
    var k_md: u8[>..] = []; k_md.append("Spot "); kt_format::format_fixed(k_md, surf.spot, 0, false, false);
    var k_hi: u8[>..] = []; kt_format::format_fixed(k_hi, max_k, 0, false, false);
    kt_gpu::canvas_text_vcenter(c, x + 10.0, ax_y, axis_h, k_lo[..], 8.2, kt_gpu::FontWeight.Regular, true, tok.fg_muted);
    kt_gpu::canvas_text_vcenter(c, x + 10.0, ax_y, axis_h, k_md[..], 8.2, kt_gpu::FontWeight.SemiBold, true, tok.accent_bright, kt_gpu::TextAlign.Center, left_w - 16.0);
    kt_gpu::canvas_text_vcenter(c, x + left_w - 6.0, ax_y, axis_h, k_hi[..], 8.2, kt_gpu::FontWeight.Regular, true, tok.fg_muted, kt_gpu::TextAlign.Right, 0.0);

    // Divider
    kt_gpu::canvas_fill_rect(c, right_x - 3.0, y + hdr_h + 4.0, 1.0, h - hdr_h - 8.0, tok.border_soft);

    // ── Right: Call & Put IV Smile Curves ──
    kt_gpu::canvas_text_vcenter(c, right_x + 4.0, y + hdr_h + 2.0, 14.0, "IV SMILE (Call Blue / Put Amber)", 9.0, kt_gpu::FontWeight.SemiBold, true, tok.fg_muted);
    var min_iv: f64 = 1e9;
    var max_iv: f64 = 0.0;
    for r in surf.rows {
        if r.call_iv > 0.0 { min_iv = min(min_iv, r.call_iv); max_iv = max(max_iv, r.call_iv); }
        if r.put_iv  > 0.0 { min_iv = min(min_iv, r.put_iv);  max_iv = max(max_iv, r.put_iv); }
    }
    if max_iv <= min_iv + 1e-4 { min_iv = 0.1; max_iv = 1.0; }
    let iv_span = max_iv - min_iv;

    var prev_cx: f32 = 0.0; var prev_cy: f32 = 0.0; var has_c = false;
    var prev_px: f32 = 0.0; var prev_py: f32 = 0.0; var has_p = false;
    for i in 0..n {
        let r = surf.rows[i];
        let px_x = right_x + 8.0 + (clamp((r.strike - min_k) / k_span, 0.0, 1.0) as f32) * (right_w - 16.0);
        if r.call_iv > 0.0 {
            let cy = plot_y + plot_h - (clamp((r.call_iv - min_iv) / iv_span, 0.0, 1.0) as f32) * plot_h;
            if has_c { kt_gpu::canvas_line(c, prev_cx, prev_cy, px_x, cy, 1.6, tok.accent_bright); }
            prev_cx = px_x; prev_cy = cy; has_c = true;
        }
        if r.put_iv > 0.0 {
            let py = plot_y + plot_h - (clamp((r.put_iv - min_iv) / iv_span, 0.0, 1.0) as f32) * plot_h;
            if has_p { kt_gpu::canvas_line(c, prev_px, prev_py, px_x, py, 1.6, kt_theme::col_warning()); }
            prev_px = px_x; prev_py = py; has_p = true;
        }
    }
    // Strike X-axis ticks under IV Smile chart
    kt_gpu::canvas_text_vcenter(c, right_x + 8.0, ax_y, axis_h, k_lo[..], 8.2, kt_gpu::FontWeight.Regular, true, tok.fg_muted);
    kt_gpu::canvas_text_vcenter(c, right_x + 8.0, ax_y, axis_h, k_md[..], 8.2, kt_gpu::FontWeight.SemiBold, true, tok.accent_bright, kt_gpu::TextAlign.Center, right_w - 16.0);
    kt_gpu::canvas_text_vcenter(c, right_x + right_w - 8.0, ax_y, axis_h, k_hi[..], 8.2, kt_gpu::FontWeight.Regular, true, tok.fg_muted, kt_gpu::TextAlign.Right, 0.0);
}

// Paint 12-Month Calendar Seasonality Heatmap (6x2 grid with average return % and win-rate %).
fn paint_seasonality_grid(
    c: kt_gpu::KtCanvas&,
    tok: const kt_theme::VelaTokens&,
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    sea: const kt_analytics::SeasonalityReport&,
) {
    if w < 160.0 || h < 70.0 { return; }
    kt_gpu::canvas_fill_rect(c, x, y, w, h, tok.surface);
    kt_gpu::canvas_stroke_rect(c, x, y, w, h, 1.0, tok.border_soft);

    let hdr_h: f32 = 22.0;
    kt_gpu::canvas_fill_rect(c, x + 1.0, y + 1.0, w - 2.0, hdr_h, tok.surface_sunken);
    kt_gpu::canvas_fill_rect(c, x, y + hdr_h, w, 1.0, tok.border_soft);
    kt_gpu::canvas_text_vcenter(c, x + 8.0, y + 1.0, hdr_h, "12-MONTH SEASONALITY (Avg Ret% / Win%)", 9.5, kt_gpu::FontWeight.SemiBold, true, tok.fg_bright);

    let m_names: (const u8[:])[12] = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"];
    let cols: i64 = 6;
    let rows: i64 = 2;
    let cw = (w - 16.0) / cols;
    let ch = (h - hdr_h - 12.0) / rows;

    for i in 0..12 {
        let r = i / cols;
        let col = i % cols;
        let tx = x + 8.0 + col * cw;
        let ty = y + hdr_h + 6.0 + r * ch;
        let b = sea.months[i];
        let alpha = clamp(0.14 + (abs(b.avg_ret_pct) as f32) * 0.10, 0.14, 0.52);
        let bg = if b.count == 0 { tok.surface_sunken }
                 else if b.avg_ret_pct >= 0.0 { kt_theme::with_alpha(tok.up, alpha) }
                 else { kt_theme::with_alpha(tok.down, alpha) };
        kt_gpu::canvas_rounded_rect(c, tx + 2.0, ty + 2.0, cw - 4.0, ch - 4.0, 4.0, bg, tok.border_soft, 0.8);
        kt_gpu::canvas_text_vcenter(c, tx + 4.0, ty + 4.0, 14.0, m_names[i], 9.0, kt_gpu::FontWeight.Bold, true, tok.fg_bright, kt_gpu::TextAlign.Center, cw - 8.0);
        var l1: u8[>..] = [];
        if b.count > 0 {
            kt_format::format_fixed(l1, b.avg_ret_pct, 2, false, true); l1.push('%');
        } else {
            l1.append("--");
        }
        kt_gpu::canvas_text_vcenter(c, tx + 4.0, ty + 18.0, 14.0, l1[..], 9.5, kt_gpu::FontWeight.SemiBold, true, if b.avg_ret_pct >= 0.0 { tok.up } else { tok.down }, kt_gpu::TextAlign.Center, cw - 8.0);
        if ch >= 46.0 && b.count > 0 {
            var l2: u8[>..] = [];
            l2.append("W "); kt_format::format_fixed(l2, b.win_rate_pct, 0, false, false); l2.push('%');
            kt_gpu::canvas_text_vcenter(c, tx + 4.0, ty + 32.0, 12.0, l2[..], 8.5, kt_gpu::FontWeight.Regular, true, tok.fg_muted, kt_gpu::TextAlign.Center, cw - 8.0);
        }
    }
}

// Paint 4 Institutional Black-Swan Stress Test Cards (for Risk & VaR dock).
fn paint_stress_test_strip(
    c: kt_gpu::KtCanvas&,
    tok: const kt_theme::VelaTokens&,
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    scenarios: const kt_risk::StressScenarioResult[4]&,
) {
    if w < 180.0 || h < 42.0 { return; }
    let cw = (w - 12.0) / 4.0;
    for i in 0..4 {
        let sc = scenarios[i];
        let cx = x + i * (cw + 4.0);
        let bcol = if sc.breaches_cb { tok.danger } else { tok.border_soft };
        kt_gpu::canvas_rounded_rect(c, cx, y, cw, h, 4.0, tok.surface_sunken, bcol, 1.0);
        kt_gpu::canvas_text_vcenter(c, cx + 6.0, y + 2.0, 16.0, sc.name[..], 8.5, kt_gpu::FontWeight.SemiBold, true, tok.fg_muted, kt_gpu::TextAlign.Left, cw - 12.0);
        var pbuf: u8[>..] = [];
        kt_format::format_fixed(pbuf, sc.shock_pnl_pct, 1, false, true); pbuf.push('%');
        pbuf.append(" ($"); kt_format::format_fixed(pbuf, sc.shock_pnl_usd, 0, false, false); pbuf.push(')');
        kt_gpu::canvas_text_vcenter(c, cx + 6.0, y + 18.0, 16.0, pbuf[..], 9.5, kt_gpu::FontWeight.Bold, true, if sc.breaches_cb { tok.danger } else { kt_theme::col_warning() }, kt_gpu::TextAlign.Left, cw - 12.0);
        if h >= 48.0 {
            let tag: const u8[:] = if sc.breaches_cb { "CB BREACH" } else { "WITHIN CB" };
            kt_gpu::canvas_text_vcenter(c, cx + 6.0, y + 34.0, 14.0, tag, 8.5, kt_gpu::FontWeight.SemiBold, true, if sc.breaches_cb { tok.danger } else { tok.up }, kt_gpu::TextAlign.Left, cw - 12.0);
        }
    }
}

// Paint SEC EDGAR XBRL Fundamentals Card OR US Treasury Yield Curve + Stat-Arb Cointegration summary.
fn paint_fundamentals_or_macro_panel(
    c: kt_gpu::KtCanvas&,
    tok: const kt_theme::VelaTokens&,
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    symbol: const u8[:],
    fa_valid: bool,
    fa_src: const u8[:],
    ttm_rev_b: f64,
    ttm_fcf_b: f64,
    rev_yoy_pct: f64,
    net_margin_pct: f64,
    pe_ratio: f64,
    ps_ratio: f64,
    fcf_yield_pct: f64,
    net_cash_b: f64,
    q_count: i64,
    q_revs_m: const f64[:],
    q_fcfs_m: const f64[:],
    yc_count: i64,
    yc_labels: const u8[..12][:],
    yc_rates: const f64[:],
    yc_spread_bps: f64,
    yc_regime: const u8[:],
    arb: const kt_analytics::StatArbReport&,
) {
    if w < 180.0 || h < 70.0 { return; }
    kt_gpu::canvas_fill_rect(c, x, y, w, h, tok.surface);
    kt_gpu::canvas_stroke_rect(c, x, y, w, h, 1.0, tok.border_soft);

    let hdr_h: f32 = 22.0;
    kt_gpu::canvas_fill_rect(c, x + 1.0, y + 1.0, w - 2.0, hdr_h, tok.surface_sunken);
    kt_gpu::canvas_fill_rect(c, x, y + hdr_h, w, 1.0, tok.border_soft);

    if fa_valid {
        var hdr: u8[>..] = [];
        hdr.append("SEC XBRL "); hdr.append(symbol); hdr.append(" ["); hdr.append(fa_src); hdr.append("]");
        kt_gpu::canvas_text_vcenter(c, x + 8.0, y + 1.0, hdr_h, hdr[..], 9.5, kt_gpu::FontWeight.SemiBold, true, tok.fg_bright);
        kt_gpu::canvas_text_vcenter(c, x + w - 10.0, y + 1.0, hdr_h, "Blue=Rev  Green=FCF", 8.5, kt_gpu::FontWeight.Medium, true, tok.fg_muted, kt_gpu::TextAlign.Right, 0.0);

        var kpi1: u8[>..] = [];
        kpi1.append("TTM Rev $"); kt_format::format_fixed(kpi1, ttm_rev_b, 1, false, false);
        kpi1.append("B (YoY "); kt_format::format_fixed(kpi1, rev_yoy_pct, 1, false, true);
        kpi1.append("%)  |  Margin "); kt_format::format_fixed(kpi1, net_margin_pct, 1, false, false);
        kpi1.append("%  |  FCF $"); kt_format::format_fixed(kpi1, ttm_fcf_b, 1, false, false); kpi1.push('B');
        kt_gpu::canvas_text_vcenter(c, x + 10.0, y + hdr_h + 4.0, 18.0, kpi1[..], 10.0, kt_gpu::FontWeight.SemiBold, true, tok.fg_bright, kt_gpu::TextAlign.Left, w - 20.0);

        var kpi2: u8[>..] = [];
        kpi2.append("P/E "); kt_format::format_fixed(kpi2, pe_ratio, 1, false, false);
        kpi2.append("x  |  P/S "); kt_format::format_fixed(kpi2, ps_ratio, 1, false, false);
        kpi2.append("x  |  FCF Yield "); kt_format::format_fixed(kpi2, fcf_yield_pct, 2, false, false);
        kpi2.append("%  |  Net Cash ");
        if net_cash_b < 0.0 { kpi2.append("-$"); kt_format::format_fixed(kpi2, abs(net_cash_b), 1, false, false); }
        else { kpi2.append("+$"); kt_format::format_fixed(kpi2, net_cash_b, 1, false, false); }
        kpi2.push('B');
        kt_gpu::canvas_text_vcenter(c, x + 10.0, y + hdr_h + 22.0, 18.0, kpi2[..], 9.5, kt_gpu::FontWeight.Medium, true, tok.accent_bright, kt_gpu::TextAlign.Left, w - 20.0);

        // Quarterly Revenue (blue) + FCF (green) twin bars + Q-axis labels
        let qn = min(q_count, min(q_revs_m.len, q_fcfs_m.len));
        if qn > 0 {
            let gy = y + hdr_h + 44.0;
            let qlbl_h: f32 = 14.0;
            let gh = max(20.0, h - hdr_h - 48.0 - qlbl_h);
            var max_v: f64 = 1.0;
            for i in 0..qn { max_v = max(max_v, max(abs(q_revs_m[i]), abs(q_fcfs_m[i]))); }
            let slot = (w - 20.0) / qn;
            let bw = clamp(slot * 0.36, 4.0, 18.0);
            for i in 0..qn {
                let bx = x + 10.0 + i * slot;
                let rh = (clamp(max(0.0, q_revs_m[i]) / max_v, 0.04, 1.0) as f32) * gh;
                let fh = (clamp(max(0.0, q_fcfs_m[i]) / max_v, 0.04, 1.0) as f32) * gh;
                kt_gpu::canvas_fill_rect(c, bx, gy + gh - rh, bw, rh, kt_theme::with_alpha(tok.accent, 0.80));
                kt_gpu::canvas_fill_rect(c, bx + bw + 2.0, gy + gh - fh, bw, fh, kt_theme::with_alpha(tok.up, 0.80));
                var ql: u8[>..] = [];
                ql.push('Q'); format(ql, i + 1);
                kt_gpu::canvas_text_vcenter(c, bx, gy + gh + 1.0, qlbl_h, ql[..], 8.0, kt_gpu::FontWeight.Regular, true, tok.fg_muted, kt_gpu::TextAlign.Center, bw * 2.0 + 2.0);
            }
        }
    } else {
        var hdr: u8[>..] = [];
        hdr.append("US TREASURY YIELD CURVE ["); hdr.append(yc_regime);
        hdr.append(" "); kt_format::format_fixed(hdr, yc_spread_bps, 0, false, true);
        hdr.append("bp]  |  STAT-ARB Z="); kt_format::format_fixed(hdr, arb.current_zscore, 2, false, true);
        if arb.half_life_bars > 0.0 {
            hdr.append(" HL="); kt_format::format_fixed(hdr, arb.half_life_bars, 1, false, false); hdr.push('b');
        }
        kt_gpu::canvas_text_vcenter(c, x + 8.0, y + 1.0, hdr_h, hdr[..], 9.0, kt_gpu::FontWeight.SemiBold, true, tok.fg_bright, kt_gpu::TextAlign.Left, w - 16.0);

        let cn = min(yc_count, min(yc_labels.len, yc_rates.len));
        if cn > 0 {
            let gy = y + hdr_h + 12.0;
            let gh = max(32.0, h - hdr_h - 34.0);
            var max_r: f64 = 1.0;
            for i in 0..cn { if yc_rates[i] > max_r { max_r = yc_rates[i]; } }
            let slot = (w - 24.0) / cn;
            let bw = clamp(slot * 0.56, 12.0, 44.0);
            for i in 0..cn {
                let bx = x + 12.0 + i * slot + (slot - bw) * 0.5;
                let bh = (clamp(yc_rates[i] / (max_r * 1.15), 0.08, 1.0) as f32) * gh;
                let bcol = if yc_spread_bps < -15.0 { kt_theme::col_warning() } else { tok.accent };
                kt_gpu::canvas_fill_rect(c, bx, gy + gh - bh, bw, bh, kt_theme::with_alpha(bcol, 0.78));
                var rbuf: u8[>..] = []; kt_format::format_fixed(rbuf, yc_rates[i], 2, false, false); rbuf.push('%');
                kt_gpu::canvas_text_vcenter(c, bx - 6.0, gy + gh - bh - 14.0, 14.0, rbuf[..], 8.5, kt_gpu::FontWeight.SemiBold, true, tok.fg_bright, kt_gpu::TextAlign.Center, bw + 12.0);
                kt_gpu::canvas_text_vcenter(c, bx - 6.0, gy + gh + 2.0, 14.0, yc_labels[i][..], 8.5, kt_gpu::FontWeight.Regular, true, tok.fg_muted, kt_gpu::TextAlign.Center, bw + 12.0);
            }
        }
    }
}

// Highlight a clicked trade's Entry & Exit markers directly on the main price pane.
fn paint_trade_jump_markers(
    c: kt_gpu::KtCanvas&,
    tok: const kt_theme::VelaTokens&,
    vp: const ViewportState&,
    pane: PaneRect,
    scale: const PriceScale&,
    bars: const kt_model::OHLCV[:],
    interval_ms: i64,
    entry_ms: i64,
    exit_ms: i64,
    entry_px: f64,
    exit_px: f64,
    side: i32,
) {
    if bars.len == 0 || entry_ms <= 0 || entry_px <= 0.0 { return; }
    let l0 = time_to_logical(bars, interval_ms, entry_ms);
    let x0 = logical_to_x(vp, bars.len, pane.x, pane.data_w, l0);
    let y0 = price_to_y(entry_px, scale, pane.y, pane.h);
    let ecol = if side >= 0 { tok.up } else { tok.down };
    if x0 >= pane.x && x0 <= pane.x + pane.data_w && y0 >= pane.y && y0 <= pane.y + pane.h {
        kt_gpu::canvas_circle(c, x0, y0, 5.5, ecol, 16);
        kt_gpu::canvas_rounded_rect(c, x0 - 22.0, y0 - 22.0, 44.0, 16.0, 3.0, tok.surface_elev, ecol, 1.0);
        kt_gpu::canvas_text_vcenter(c, x0 - 22.0, y0 - 22.0, 16.0, "ENTRY", 8.5, kt_gpu::FontWeight.Bold, true, ecol, kt_gpu::TextAlign.Center, 44.0);
    }
    if exit_ms > 0 && exit_px > 0.0 {
        let l1 = time_to_logical(bars, interval_ms, exit_ms);
        let x1 = logical_to_x(vp, bars.len, pane.x, pane.data_w, l1);
        let y1 = price_to_y(exit_px, scale, pane.y, pane.h);
        let win = if side >= 0 { exit_px >= entry_px } else { exit_px <= entry_px };
        let xcol = if win { tok.up } else { tok.down };
        kt_gpu::canvas_dashed_line(c, x0, y0, x1, y1, 1.4, xcol, 4.0, 3.0);
        if x1 >= pane.x && x1 <= pane.x + pane.data_w && y1 >= pane.y && y1 <= pane.y + pane.h {
            kt_gpu::canvas_circle(c, x1, y1, 5.5, xcol, 16);
            kt_gpu::canvas_rounded_rect(c, x1 - 18.0, y1 + 8.0, 36.0, 16.0, 3.0, tok.surface_elev, xcol, 1.0);
            kt_gpu::canvas_text_vcenter(c, x1 - 18.0, y1 + 8.0, 16.0, "EXIT", 8.5, kt_gpu::FontWeight.Bold, true, xcol, kt_gpu::TextAlign.Center, 36.0);
        }
    }
}
