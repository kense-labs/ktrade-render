// KTrade Renderer — GPU Quantitative Analytics Painters (P2)
// Renders:
//   1. Institutional Equity Curve + Underwater Drawdown dual plot + KPI telemetry strip
//   2. 2D Parameter Sensitivity Plateau Heatmap (anti-overfitting visual check)
//   3. Multi-Asset Correlation Matrix + Historical VaR/CVaR Risk Strip

namespace kt_render;

import std;
import math;
import ktrade_core;
import .gpu_backend;

// Proved flat row-major cell offset helper for 2D heatmaps and correlation matrices.
fn analytics_cell_offset(row: i64, col: i64, cols: i64) -> i64
    requires cols >= 1 && cols <= 64
    requires row >= 0 && row < 64
    requires col >= 0 && col < cols
    ensures result >= 0 && result < 4096
{
    let idx = row * cols + col;
    if idx < 0 { return 0; }
    if idx >= 4096 { return 4095; }
    idx
}

fn fmt_signed_2dp(buf: u8[>..]&, val: f64, suffix: const u8[:]) {
    if val >= 0.0 { buf.push('+'); }
    else { buf.push('-'); }
    let a = abs(val);
    let scaled = floor(a * 100.0 + 0.5) as i64;
    let whole = scaled / 100;
    let frac = scaled % 100;
    format(buf, whole);
    buf.push('.');
    if frac < 10 { buf.push('0'); }
    format(buf, frac);
    buf.append(suffix);
}

fn fmt_plain_2dp(buf: u8[>..]&, val: f64, suffix: const u8[:]) {
    if val < 0.0 { buf.push('-'); }
    let a = abs(val);
    let scaled = floor(a * 100.0 + 0.5) as i64;
    let whole = scaled / 100;
    let frac = scaled % 100;
    format(buf, whole);
    buf.push('.');
    if frac < 10 { buf.push('0'); }
    format(buf, frac);
    buf.append(suffix);
}

// Paint institutional Equity Curve (upper) + Underwater Drawdown (lower) + KPI header strip.
fn paint_equity_drawdown_panel(
    c: kt_gpu::KtCanvas&,
    tok: const kt_theme::VelaTokens&,
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    an: const kt_backtest::BacktestAnalytics&,
    wfo_has: bool = false,
    wfo_oos_pnl: f64 = 0.0,
    wfo_eff: f64 = 0.0,
    mc_has: bool = false,
    mc_ruin_pct: f64 = 0.0,
    mc_dd95: f64 = 0.0,
) {
    if w < 120.0 || h < 70.0 { return; }

    kt_gpu::canvas_fill_rect(c, x, y, w, h, tok.surface);
    kt_gpu::canvas_stroke_rect(c, x, y, w, h, 1.0, tok.border_soft);

    // Top KPI header bar (34px two-row compact telemetry -> zero clipping at 1024px..1920px)
    let hdr_h: f32 = 34.0;
    kt_gpu::canvas_fill_rect(c, x + 1.0, y + 1.0, w - 2.0, hdr_h, tok.surface_sunken);
    kt_gpu::canvas_fill_rect(c, x, y + hdr_h, w, 1.0, tok.border_soft);

    let narrow = w < 580.0;
    var hdr1: u8[>..] = [];
    hdr1.append("Net ");
    fmt_signed_2dp(hdr1, an.net_pnl_pct, "% | Sh ");
    fmt_plain_2dp(hdr1, an.sharpe_ratio, "");
    if !narrow {
        hdr1.append(" | So ");
        fmt_plain_2dp(hdr1, an.sortino_ratio, "");
    }
    hdr1.append(" | DD -");
    fmt_plain_2dp(hdr1, an.max_drawdown_pct, "% | PF ");
    fmt_plain_2dp(hdr1, an.profit_factor, "");
    if !narrow {
        hdr1.append(" | SQN ");
        fmt_plain_2dp(hdr1, an.sqn, "");
    }
    hdr1.append(" | Tr ");
    format(hdr1, an.total_trades);
    hdr1.append(if narrow { " (" } else { " (WR " });
    fmt_plain_2dp(hdr1, an.win_rate_pct, "%)");
    let hdr_col = if an.net_pnl_pct >= 0.0 { tok.up } else { tok.down };
    let h1_fs: f32 = if narrow { 9.0 } else { 9.5 };
    kt_gpu::canvas_text_vcenter(c, x + 10.0, y + 1.0, 17.0, hdr1[..], h1_fs, kt_gpu::FontWeight.SemiBold, true, hdr_col, kt_gpu::TextAlign.Left, w - 20.0);

    var hdr2: u8[>..] = [];
    if narrow {
        hdr2.append("So ");
        fmt_plain_2dp(hdr2, an.sortino_ratio, " | SQN ");
        fmt_plain_2dp(hdr2, an.sqn, "");
        if wfo_has {
            hdr2.append(" | WFO ");
            fmt_signed_2dp(hdr2, wfo_oos_pnl, "%");
        }
        if mc_has {
            hdr2.append(" | DD95 -");
            fmt_plain_2dp(hdr2, mc_dd95, "% Ruin ");
            fmt_plain_2dp(hdr2, mc_ruin_pct, "%");
        }
    } else {
        hdr2.append("Fees $");
        fmt_plain_2dp(hdr2, an.total_fees, "");
        if wfo_has {
            hdr2.append(" | WFO OOS ");
            fmt_signed_2dp(hdr2, wfo_oos_pnl, "% (Eff ");
            fmt_plain_2dp(hdr2, wfo_eff, ")");
        }
        if mc_has {
            hdr2.append(" | MC DD95 -");
            fmt_plain_2dp(hdr2, mc_dd95, "%  Ruin ");
            fmt_plain_2dp(hdr2, mc_ruin_pct, "%");
        }
    }
    let h2_fs: f32 = if narrow { 8.6 } else { 9.0 };
    kt_gpu::canvas_text_vcenter(c, x + 10.0, y + 17.0, 16.0, hdr2[..], h2_fs, kt_gpu::FontWeight.Medium, true, tok.fg_muted, kt_gpu::TextAlign.Left, w - 20.0);

    let n = an.equity_curve.len;
    if n < 2 {
        kt_gpu::canvas_text_vcenter(c, x + 12.0, y + hdr_h + 12.0, h - hdr_h - 24.0, "Run a Pine v2 strategy to populate institutional equity & drawdown curves.", 11.0, kt_gpu::FontWeight.Regular, false, tok.fg_muted, kt_gpu::TextAlign.Center, w - 24.0);
        return;
    }

    let pad_l: f32 = 10.0;
    let pad_r: f32 = 58.0;
    let pad_t: f32 = 6.0;
    let pad_b: f32 = 6.0;
    let body_y = y + hdr_h + pad_t;
    let body_h = max(32.0, h - hdr_h - pad_t - pad_b);
    let eq_h = body_h * 0.66;
    let dd_y = body_y + eq_h + 4.0;
    let dd_h = max(14.0, body_h - eq_h - 4.0);
    let px0 = x + pad_l;
    let pw = max(24.0, w - pad_l - pad_r);

    // Find equity min/max & drawdown max
    var eq_min = an.equity_curve[0];
    var eq_max = an.equity_curve[0];
    var dd_max: f64 = 1.0;
    for i in 0..n {
        let ev = an.equity_curve[i];
        if ev < eq_min { eq_min = ev; }
        if ev > eq_max { eq_max = ev; }
        if i < an.drawdown_curve.len && an.drawdown_curve[i] > dd_max {
            dd_max = an.drawdown_curve[i];
        }
    }
    let eq_rng = max(1.0, eq_max - eq_min);
    let eq_lo = eq_min - eq_rng * 0.08;
    let eq_hi = eq_max + eq_rng * 0.08;
    let eq_span = max(1.0, eq_hi - eq_lo);

    // Baseline dashed line at starting capital
    let base_eq = an.equity_curve[0];
    let base_y = body_y + eq_h - (((base_eq - eq_lo) / eq_span) as f32) * eq_h;
    kt_gpu::canvas_dashed_line(c, px0, base_y, px0 + pw, base_y, 1.0, tok.border_soft, 4.0, 3.0);

    // Divider between equity and underwater drawdown
    kt_gpu::canvas_fill_rect(c, px0, dd_y - 2.0, pw + pad_r - 6.0, 1.0, tok.border_soft);

    let max_pts = max(2, floor(pw / 2.0) as i64);
    let step = max(1, (n - 1) / max_pts);
    let eq_col = if an.final_equity >= base_eq { tok.up } else { tok.down };
    let eq_top = kt_theme::with_alpha(eq_col, 0.24);
    let eq_bot = kt_theme::with_alpha(eq_col, 0.02);
    let dd_top = kt_theme::with_alpha(tok.down, 0.08);
    let dd_bot = kt_theme::with_alpha(tok.down, 0.36);

    kt_gpu::canvas_push_clip(c, px0, body_y, pw, body_h);
    var prev_x = px0;
    var prev_ey = body_y + eq_h - (((an.equity_curve[0] - eq_lo) / eq_span) as f32) * eq_h;
    var prev_dy = dd_y + (if an.drawdown_curve.len > 0 { clamp((an.drawdown_curve[0] / dd_max) as f32, 0.0, 1.0) * dd_h } else { 0.0 });
    var idx = step;
    while idx < n {
        let frac = (idx as f32) / (n - 1);
        let cx = px0 + frac * pw;
        let ey = body_y + eq_h - (((an.equity_curve[idx] - eq_lo) / eq_span) as f32) * eq_h;
        kt_gpu::canvas_grad_quad_v(c, prev_x, prev_ey, body_y + eq_h, cx, ey, body_y + eq_h, eq_top, eq_bot);
        kt_gpu::canvas_line(c, prev_x, prev_ey, cx, ey, 1.6, eq_col);

        if idx < an.drawdown_curve.len {
            let dy = dd_y + clamp((an.drawdown_curve[idx] / dd_max) as f32, 0.0, 1.0) * dd_h;
            kt_gpu::canvas_grad_quad_v(c, prev_x, dd_y, prev_dy, cx, dd_y, dy, dd_top, dd_bot);
            kt_gpu::canvas_line(c, prev_x, prev_dy, cx, dy, 1.2, tok.down);
            prev_dy = dy;
        }
        prev_x = cx;
        prev_ey = ey;
        if idx == n - 1 { break; }
        idx = min(n - 1, idx + step);
    }
    kt_gpu::canvas_pop_clip(c);

    // Right-edge equity & drawdown scale labels
    var eq_lbl: u8[>..] = [];
    eq_lbl.push('$');
    fmt_plain_2dp(eq_lbl, an.final_equity, "");
    kt_gpu::canvas_text_vcenter(c, px0 + pw + 4.0, body_y, 16.0, eq_lbl[..], 9.5, kt_gpu::FontWeight.Medium, true, eq_col, kt_gpu::TextAlign.Left, pad_r - 6.0);

    var dd_lbl: u8[>..] = [];
    dd_lbl.push('-');
    fmt_plain_2dp(dd_lbl, dd_max, "%");
    kt_gpu::canvas_text_vcenter(c, px0 + pw + 4.0, dd_y + dd_h - 14.0, 14.0, dd_lbl[..], 9.5, kt_gpu::FontWeight.Medium, true, tok.down, kt_gpu::TextAlign.Left, pad_r - 6.0);
}

// Paint 2D Parameter Sensitivity Plateau Heatmap (Red -> Amber -> Emerald by Sharpe).
fn paint_param_heatmap_2d(
    c: kt_gpu::KtCanvas&,
    tok: const kt_theme::VelaTokens&,
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    grid: const kt_backtest::ParamGrid2D&,
) {
    if w < 100.0 || h < 70.0 { return; }
    kt_gpu::canvas_fill_rect(c, x, y, w, h, tok.surface);
    kt_gpu::canvas_stroke_rect(c, x, y, w, h, 1.0, tok.border_soft);

    let hdr_h: f32 = 24.0;
    kt_gpu::canvas_fill_rect(c, x + 1.0, y + 1.0, w - 2.0, hdr_h, tok.surface_sunken);
    kt_gpu::canvas_fill_rect(c, x, y + hdr_h, w, 1.0, tok.border_soft);

    var hdr: u8[>..] = [];
    hdr.append("PARAM PLATEAU  ");
    format(hdr, floor(grid.plateau_score * 100.0 + 0.5) as i64);
    hdr.append("%  Best ");
    let bf = if grid.best_r >= 0 && grid.best_r < grid.p1_vals.len { grid.p1_vals[grid.best_r] } else { 0 };
    let bs = if grid.best_c >= 0 && grid.best_c < grid.p2_vals.len { grid.p2_vals[grid.best_c] } else { 0 };
    format(hdr, bf);
    hdr.push('/');
    format(hdr, bs);
    kt_gpu::canvas_text_vcenter(c, x + 8.0, y + 1.0, hdr_h, hdr[..], 10.0, kt_gpu::FontWeight.SemiBold, true, tok.fg, kt_gpu::TextAlign.Left, w - 16.0);

    let rows = clamp(grid.rows, 0, 16);
    let cols = clamp(grid.cols, 0, 16);
    if rows <= 0 || cols <= 0 || grid.sharpe_grid.len < rows * cols { return; }

    let lbl_w: f32 = 28.0;
    let lbl_h: f32 = 16.0;
    let gx = x + lbl_w + 4.0;
    let gy = y + hdr_h + lbl_h + 4.0;
    let gw = max(24.0, w - lbl_w - 10.0);
    let gh = max(24.0, h - hdr_h - lbl_h - 14.0);
    let cw = gw / cols;
    let ch = gh / rows;
    let warn_col = kt_theme::col_warning();

    // Corner axis hint (Fast \ Slow) + Column slow EMA labels
    kt_gpu::canvas_text_vcenter(c, x + 2.0, y + hdr_h + 2.0, lbl_h, "F\\S", 8.5, kt_gpu::FontWeight.SemiBold, true, tok.fg_muted, kt_gpu::TextAlign.Center, lbl_w);
    for ci in 0..cols {
        var lb: u8[>..] = [];
        if ci < grid.p2_vals.len { format(lb, grid.p2_vals[ci]); }
        kt_gpu::canvas_text_vcenter(c, gx + ci * cw, y + hdr_h + 2.0, lbl_h, lb[..], 9.0, kt_gpu::FontWeight.Medium, true, tok.fg_muted, kt_gpu::TextAlign.Center, cw);
    }

    for ri in 0..rows {
        let cy = gy + ri * ch;
        var rl: u8[>..] = [];
        if ri < grid.p1_vals.len { format(rl, grid.p1_vals[ri]); }
        kt_gpu::canvas_text_vcenter(c, x + 2.0, cy, ch, rl[..], 9.0, kt_gpu::FontWeight.Medium, true, tok.fg_muted, kt_gpu::TextAlign.Right, lbl_w - 2.0);

        for ci in 0..cols {
            let cx = gx + ci * cw;
            let idx = analytics_cell_offset(ri, ci, cols);
            let sh = grid.sharpe_grid[idx];
            let norm = clamp(((sh + 1.0) / 3.0) as f32, 0.0, 1.0);
            let cell_col = if norm >= 0.5 {
                kt_theme::mix_color(kt_theme::with_alpha(warn_col, 0.45), kt_theme::with_alpha(tok.up, 0.72), (norm - 0.5) * 2.0)
            } else {
                kt_theme::mix_color(kt_theme::with_alpha(tok.down, 0.68), kt_theme::with_alpha(warn_col, 0.45), norm * 2.0)
            };
            kt_gpu::canvas_fill_rect(c, cx + 1.0, cy + 1.0, max(2.0, cw - 2.0), max(2.0, ch - 2.0), cell_col);
            if ri == grid.best_r && ci == grid.best_c {
                kt_gpu::canvas_stroke_rect(c, cx + 1.0, cy + 1.0, max(2.0, cw - 2.0), max(2.0, ch - 2.0), 1.5, tok.accent);
            }
            if cw >= 28.0 && ch >= 14.0 {
                var sb: u8[>..] = [];
                fmt_plain_2dp(sb, sh, "");
                kt_gpu::canvas_text_vcenter(c, cx + 1.0, cy + 1.0, ch - 2.0, sb[..], 9.0, kt_gpu::FontWeight.Medium, true, tok.fg, kt_gpu::TextAlign.Center, cw - 2.0);
            }
        }
    }
}

// Paint Multi-Asset Correlation Matrix Heatmap + Historical VaR/CVaR Risk Telemetry.
fn paint_correlation_matrix(
    c: kt_gpu::KtCanvas&,
    tok: const kt_theme::VelaTokens&,
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    rep: const kt_risk::PortfolioRiskReport&,
    labels: const u8[..16][:],
) {
    if w < 120.0 || h < 70.0 { return; }
    kt_gpu::canvas_fill_rect(c, x, y, w, h, tok.surface);
    kt_gpu::canvas_stroke_rect(c, x, y, w, h, 1.0, tok.border_soft);

    let hdr_h: f32 = 24.0;
    kt_gpu::canvas_fill_rect(c, x + 1.0, y + 1.0, w - 2.0, hdr_h, tok.surface_sunken);
    kt_gpu::canvas_fill_rect(c, x, y + hdr_h, w, 1.0, tok.border_soft);

    var hdr: u8[>..] = [];
    hdr.append("CORR & VAR  |  VaR95 -");
    fmt_plain_2dp(hdr, rep.var_95_pct, "%  CVaR95 -");
    fmt_plain_2dp(hdr, rep.cvar_95_pct, "%  VaR99 -");
    fmt_plain_2dp(hdr, rep.var_99_pct, "%  Vol ");
    fmt_plain_2dp(hdr, rep.ann_vol_pct, "%");
    kt_gpu::canvas_text_vcenter(c, x + 8.0, y + 1.0, hdr_h, hdr[..], 10.0, kt_gpu::FontWeight.SemiBold, true, tok.fg, kt_gpu::TextAlign.Left, w - 16.0);

    let m = clamp(rep.asset_count, 0, 16);
    if m <= 0 || rep.corr_matrix.len < m * m { return; }

    let lbl_w: f32 = 52.0;
    let lbl_h: f32 = 16.0;
    let gx = x + lbl_w + 4.0;
    let gy = y + hdr_h + lbl_h + 4.0;
    let gw = max(24.0, w - lbl_w - 10.0);
    let gh = max(24.0, h - hdr_h - lbl_h - 10.0);
    let cw = gw / m;
    let ch = gh / m;

    for ci in 0..m {
        if ci < labels.len {
            kt_gpu::canvas_text_vcenter(c, gx + ci * cw, y + hdr_h + 2.0, lbl_h, labels[ci][..], 9.0, kt_gpu::FontWeight.Medium, true, tok.fg_muted, kt_gpu::TextAlign.Center, cw);
        }
    }

    for ri in 0..m {
        let cy = gy + ri * ch;
        if ri < labels.len {
            kt_gpu::canvas_text_vcenter(c, x + 4.0, cy, ch, labels[ri][..], 9.0, kt_gpu::FontWeight.Medium, true, tok.fg_muted, kt_gpu::TextAlign.Right, lbl_w - 4.0);
        }
        for ci in 0..m {
            let cx = gx + ci * cw;
            let idx = analytics_cell_offset(ri, ci, m);
            let corr = clamp(rep.corr_matrix[idx], -1.0, 1.0) as f32;
            let col = if ri == ci {
                kt_theme::with_alpha(tok.accent, 0.32)
            } else if corr >= 0.0 {
                kt_theme::mix_color(kt_theme::with_alpha(tok.surface_sunken, 0.9), kt_theme::with_alpha(tok.up, 0.68), corr)
            } else {
                kt_theme::mix_color(kt_theme::with_alpha(tok.surface_sunken, 0.9), kt_theme::with_alpha(tok.down, 0.68), -corr)
            };
            kt_gpu::canvas_fill_rect(c, cx + 1.0, cy + 1.0, max(2.0, cw - 2.0), max(2.0, ch - 2.0), col);
            if cw >= 32.0 && ch >= 14.0 {
                var cb: u8[>..] = [];
                fmt_plain_2dp(cb, rep.corr_matrix[idx], "");
                kt_gpu::canvas_text_vcenter(c, cx + 1.0, cy + 1.0, ch - 2.0, cb[..], 9.0, kt_gpu::FontWeight.Medium, true, tok.fg, kt_gpu::TextAlign.Center, cw - 2.0);
            }
        }
    }
}
