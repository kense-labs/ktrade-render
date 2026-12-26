// KTrade Renderer — P5 GPU Multi-Asset Portfolio Rebalancer, Market Regime Attribution,
// Cross-Venue Carry Yield & DeFiLlama On-Chain Stablecoin M2 Panel.

namespace kt_render;

import std;
import math;
import ktrade_core;
import .gpu_backend;

// Formally verified regime badge color selector (`k verify --solver builtin`).
fn regime_badge_bucket(code: i32) -> i32
    ensures valid_bucket: result >= 0 && result <= 3
{
    if code == kt_analytics::REGIME_TREND_BULL { return 0; }
    if code == kt_analytics::REGIME_TREND_BEAR { return 1; }
    if code == kt_analytics::REGIME_HIGH_VOL_CRISIS { return 3; }
    2
}

// Paint P5 Portfolio + Regime + Carry + On-Chain M2 panel.
// Left 52%: Portfolio Equity vs Benchmark curve + KPI strip + Final Asset Weights pills.
// Right 48%: Top Market Regime KPIs (Hurst / Vol%ile / ER), Middle 4-Row Regime Attribution,
// Bottom Cross-Venue Carry (CB Prem / Basis / Carry APY) + DeFiLlama Stablecoin M2 / TVL strip.
fn paint_portfolio_rebalancer_panel(
    c: kt_gpu::KtCanvas&,
    tok: const kt_theme::VelaTokens&,
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    rep: const kt_portfolio::PortfolioBacktestReport&,
    scheme_lbl: const u8[:],
    asset_lbls: const u8[..16][:],
    reg: const kt_analytics::RegimeSnapshot&,
    attr: const kt_analytics::RegimeAttributionRow[4]&,
    carry: const kt_analytics::VenueCarryReport&,
    m2_stable_b: f64,
    m2_usdt_pct: f64,
    m2_tvl_b: f64,
    m2_src: const u8[:],
) {
    if w < 280.0 || h < 100.0 { return; }
    kt_gpu::canvas_fill_rect(c, x, y, w, h, tok.surface);
    kt_gpu::canvas_stroke_rect(c, x, y, w, h, 1.0, tok.border_soft);

    let left_w = (w - 14.0) * 0.52;
    let right_x = x + 6.0 + left_w + 4.0;
    let right_w = max(120.0, w - left_w - 16.0);

    // ── LEFT: Multi-Asset Portfolio Rebalancer Equity vs Benchmark ──
    let hdr_h: f32 = 22.0;
    kt_gpu::canvas_fill_rect(c, x + 1.0, y + 1.0, left_w + 5.0, hdr_h, tok.surface_sunken);
    kt_gpu::canvas_fill_rect(c, x, y + hdr_h, left_w + 6.0, 1.0, tok.border_soft);

    var lhdr: u8[>..] = [];
    lhdr.append("PORTFOLIO ["); lhdr.append(scheme_lbl); lhdr.append("]  Net ");
    kt_format::format_fixed(lhdr, rep.net_pnl_pct, 2, false, true);
    lhdr.append("%  Alpha "); kt_format::format_fixed(lhdr, rep.alpha_pct, 2, false, true);
    lhdr.append("%  Sh "); kt_format::format_fixed(lhdr, rep.sharpe_ratio, 2, false, false);
    lhdr.append("  DD -"); kt_format::format_fixed(lhdr, rep.max_drawdown_pct, 1, false, false);
    lhdr.append("%  Rebal "); format(lhdr, rep.rebalance_count);
    let p_col = if rep.net_pnl_pct >= 0.0 { tok.up } else { tok.down };
    kt_gpu::canvas_text_vcenter(c, x + 8.0, y + 1.0, hdr_h, lhdr[..], 9.5, kt_gpu::FontWeight.SemiBold, true, p_col, kt_gpu::TextAlign.Left, left_w - 10.0);

    let foot_h: f32 = 24.0;
    let y_lbl_w: f32 = 54.0;
    let plot_x = x + 8.0;
    let plot_y = y + hdr_h + 6.0;
    let plot_w = max(60.0, left_w - 14.0 - y_lbl_w);
    let plot_h = max(32.0, h - hdr_h - foot_h - 14.0);

    let n = min(rep.equity_curve.len, rep.bench_curve.len);
    if n >= 2 {
        var lo = rep.equity_curve[0];
        var hi = rep.equity_curve[0];
        for i in 0..n {
            let e = rep.equity_curve[i];
            let b = rep.bench_curve[i];
            if e < lo { lo = e; } if e > hi { hi = e; }
            if b < lo { lo = b; } if b > hi { hi = b; }
        }
        let span = max(1e-3, hi - lo);
        let step_x = plot_w / max(1, n - 1);
        for i in 1..n {
            let x0 = plot_x + (i - 1) * step_x;
            let x1 = plot_x + i * step_x;
            let by0 = plot_y + plot_h - (clamp((rep.bench_curve[i - 1] - lo) / span, 0.0, 1.0) as f32) * plot_h;
            let by1 = plot_y + plot_h - (clamp((rep.bench_curve[i] - lo) / span, 0.0, 1.0) as f32) * plot_h;
            kt_gpu::canvas_dashed_line(c, x0, by0, x1, by1, 1.1, tok.fg_muted, 3.0, 2.0);

            let ey0 = plot_y + plot_h - (clamp((rep.equity_curve[i - 1] - lo) / span, 0.0, 1.0) as f32) * plot_h;
            let ey1 = plot_y + plot_h - (clamp((rep.equity_curve[i] - lo) / span, 0.0, 1.0) as f32) * plot_h;
            kt_gpu::canvas_line(c, x0, ey0, x1, ey1, 1.8, tok.up);
        }

        // Secondary KPIs (CAGR / Calmar / Turnover / Fees) overlaid top-left of curve
        var sub: u8[>..] = [];
        sub.append("CAGR "); kt_format::format_fixed(sub, rep.cagr_pct, 1, false, true);
        sub.append("%  Calmar "); kt_format::format_fixed(sub, rep.calmar_ratio, 2, false, false);
        sub.append("  Turn "); kt_format::format_fixed(sub, rep.total_turnover * 100.0, 0, false, false);
        sub.append("%  Fees $"); kt_format::format_fixed(sub, rep.total_fees, 2, false, false);
        sub.append("  (Green=Port / Dashed=Bench)");
        kt_gpu::canvas_text_vcenter(c, plot_x + 2.0, plot_y, 13.0, sub[..], 8.5, kt_gpu::FontWeight.Regular, true, tok.fg_muted, kt_gpu::TextAlign.Left, plot_w - 4.0);

        // Y-axis max / min equity labels on right edge of equity curve
        var hi_l: u8[>..] = []; hi_l.push('$'); kt_format::format_fixed(hi_l, hi, 0, false, false);
        var lo_l: u8[>..] = []; lo_l.push('$'); kt_format::format_fixed(lo_l, lo, 0, false, false);
        kt_gpu::canvas_text_vcenter(c, plot_x + plot_w + 4.0, plot_y, 13.0, hi_l[..], 8.5, kt_gpu::FontWeight.Medium, true, tok.up, kt_gpu::TextAlign.Left, y_lbl_w - 4.0);
        kt_gpu::canvas_text_vcenter(c, plot_x + plot_w + 4.0, plot_y + plot_h - 13.0, 13.0, lo_l[..], 8.5, kt_gpu::FontWeight.Medium, true, tok.fg_muted, kt_gpu::TextAlign.Left, y_lbl_w - 4.0);
    } else {
        kt_gpu::canvas_text_vcenter(c, plot_x, plot_y, plot_h, "Portfolio rebalance curves unavailable", 10.5, kt_gpu::FontWeight.Regular, false, tok.fg_muted, kt_gpu::TextAlign.Center, plot_w);
    }

    // Bottom Final Weight Pills
    let wy = y + h - foot_h - 2.0;
    kt_gpu::canvas_fill_rect(c, x + 2.0, wy - 2.0, left_w + 2.0, 1.0, tok.border_soft);
    let m = min(rep.final_weights_pct.len, asset_lbls.len);
    if m > 0 {
        let pw = max(40.0, (left_w - 8.0) / m);
        for a in 0..m {
            let px = x + 6.0 + a * pw;
            kt_gpu::canvas_rounded_rect(c, px + 1.0, wy + 2.0, pw - 4.0, foot_h - 4.0, 3.0, tok.surface_sunken, tok.border_soft, 0.8);
            var wtxt: u8[>..] = [];
            wtxt.append(asset_lbls[a][..]); wtxt.push(' ');
            kt_format::format_fixed(wtxt, rep.final_weights_pct[a], 1, false, false); wtxt.push('%');
            kt_gpu::canvas_text_vcenter(c, px + 3.0, wy + 2.0, foot_h - 4.0, wtxt[..], 9.0, kt_gpu::FontWeight.SemiBold, true, tok.fg_bright, kt_gpu::TextAlign.Center, pw - 8.0);
        }
    }

    // Vertical divider
    kt_gpu::canvas_fill_rect(c, right_x - 2.0, y + 2.0, 1.0, h - 4.0, tok.border_soft);

    // ── RIGHT TOP: Non-Stationary Market Regime Strip ──
    kt_gpu::canvas_fill_rect(c, right_x, y + 1.0, right_w + 5.0, hdr_h, tok.surface_sunken);
    kt_gpu::canvas_fill_rect(c, right_x, y + hdr_h, right_w + 5.0, 1.0, tok.border_soft);
    let rb = regime_badge_bucket(reg.current_regime);
    let reg_col = if rb == 0 { tok.up } else if rb == 1 || rb == 3 { tok.down } else { kt_theme::col_warning() };
    var rhdr: u8[>..] = [];
    rhdr.append("REGIME: "); rhdr.append(reg.current_label[..]);
    rhdr.append("  |  H="); kt_format::format_fixed(rhdr, reg.hurst, 2, false, false);
    rhdr.append("  Vol%ile="); kt_format::format_fixed(rhdr, reg.vol_percentile, 0, false, false);
    rhdr.append("%  ER="); kt_format::format_fixed(rhdr, reg.efficiency_ratio, 2, false, false);
    kt_gpu::canvas_text_vcenter(c, right_x + 6.0, y + 1.0, hdr_h, rhdr[..], 9.5, kt_gpu::FontWeight.SemiBold, true, reg_col, kt_gpu::TextAlign.Left, right_w - 6.0);

    // ── RIGHT MIDDLE: 4-Regime Strategy Attribution Table ──
    let strip_h: f32 = 38.0;
    let tbl_y = y + hdr_h + 4.0;
    let tbl_h = max(44.0, h - hdr_h - strip_h - 14.0);
    let row_h = tbl_h / 5.0;

    let c0 = right_x + 6.0;
    let c1 = right_x + right_w * 0.44;
    let c2 = right_x + right_w * 0.60;
    let c3 = right_x + right_w * 0.78;
    kt_gpu::canvas_text_vcenter(c, c0, tbl_y, row_h, "REGIME", 8.5, kt_gpu::FontWeight.SemiBold, true, tok.fg_muted);
    kt_gpu::canvas_text_vcenter(c, c1, tbl_y, row_h, "TRADES", 8.5, kt_gpu::FontWeight.SemiBold, true, tok.fg_muted);
    kt_gpu::canvas_text_vcenter(c, c2, tbl_y, row_h, "WIN%", 8.5, kt_gpu::FontWeight.SemiBold, true, tok.fg_muted);
    kt_gpu::canvas_text_vcenter(c, c3, tbl_y, row_h, "NET PNL", 8.5, kt_gpu::FontWeight.SemiBold, true, tok.fg_muted);

    for r in 0..4 {
        let ry = tbl_y + (r + 1) * row_h;
        if r % 2 == 1 {
            kt_gpu::canvas_fill_rect(c, right_x + 2.0, ry, right_w, row_h, kt_theme::with_alpha(tok.surface_sunken, 0.55));
        }
        let row = attr[r];
        let rc = if row.net_pnl > 0.0 { tok.up } else if row.net_pnl < 0.0 { tok.down } else { tok.fg_muted };
        var b0: u8[>..] = [];
        b0.append(row.label[..]); b0.append(" ("); kt_format::format_fixed(b0, reg.pct_time[r], 0, false, false); b0.append("%)");
        var b1: u8[>..] = []; format(b1, row.trades);
        var b2: u8[>..] = []; kt_format::format_fixed(b2, row.win_rate_pct, 1, false, false); b2.push('%');
        var b3: u8[>..] = []; kt_format::format_fixed(b3, row.net_pnl, 2, false, true);
        kt_gpu::canvas_text_vcenter(c, c0, ry, row_h, b0[..], 8.8, kt_gpu::FontWeight.Medium, true, tok.fg_bright);
        kt_gpu::canvas_text_vcenter(c, c1, ry, row_h, b1[..], 8.8, kt_gpu::FontWeight.Regular, true, tok.fg_bright);
        kt_gpu::canvas_text_vcenter(c, c2, ry, row_h, b2[..], 8.8, kt_gpu::FontWeight.Regular, true, tok.fg_bright);
        kt_gpu::canvas_text_vcenter(c, c3, ry, row_h, b3[..], 8.8, kt_gpu::FontWeight.SemiBold, true, rc);
    }

    // ── RIGHT BOTTOM: Cross-Venue Carry + DeFiLlama Stablecoin M2 Strip ──
    let sy = y + h - strip_h - 4.0;
    kt_gpu::canvas_fill_rect(c, right_x + 2.0, sy, right_w, strip_h, tok.surface_sunken);
    kt_gpu::canvas_stroke_rect(c, right_x + 2.0, sy, right_w, strip_h, 0.8, tok.border_soft);

    var cl1: u8[>..] = [];
    cl1.append("CARRY ["); cl1.append(carry.signal_label[..]); cl1.append("]  CB ");
    kt_format::format_fixed(cl1, carry.cb_premium_bps, 1, false, true);
    cl1.append("bp  Basis "); kt_format::format_fixed(cl1, carry.perp_basis_bps, 1, false, true);
    cl1.append("bp  APY "); kt_format::format_fixed(cl1, carry.ann_funding_pct, 1, false, true); cl1.push('%');
    let carry_col = if carry.signal_code == kt_analytics::CARRY_CASH_AND_CARRY { tok.up }
                    else if carry.signal_code == kt_analytics::CARRY_REVERSE_CARRY { tok.down }
                    else { tok.fg_bright };
    kt_gpu::canvas_text_vcenter(c, right_x + 6.0, sy + 2.0, 16.0, cl1[..], 8.8, kt_gpu::FontWeight.SemiBold, true, carry_col, kt_gpu::TextAlign.Left, right_w - 10.0);

    var cl2: u8[>..] = [];
    cl2.append("ON-CHAIN M2 ["); cl2.append(m2_src); cl2.append("]  Stable $");
    kt_format::format_fixed(cl2, m2_stable_b, 1, false, false);
    cl2.append("B  USDT "); kt_format::format_fixed(cl2, m2_usdt_pct, 1, false, false);
    cl2.append("%  DeFi TVL $"); kt_format::format_fixed(cl2, m2_tvl_b, 1, false, false); cl2.push('B');
    kt_gpu::canvas_text_vcenter(c, right_x + 6.0, sy + 19.0, 16.0, cl2[..], 8.8, kt_gpu::FontWeight.Medium, true, tok.fg, kt_gpu::TextAlign.Left, right_w - 10.0);
}
