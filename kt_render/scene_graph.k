// KTrade Renderer — Multi-Pane SceneGraph Layout
// Manages vertical stacking of Main Price Pane + N Sub-Panes (RSI, MACD, Elder Ray, etc.),
// draggable 3px pane separators, and right price-axis gutter layout (64px master + 56px merged).

namespace kt_render;

import std;
import math;
import ktrade_core;
import .coord_system;

const MAX_PANES: i64 = 8;

struct PaneState {
    pane_id:     i32 = 0,          // 0 = main price pane, >0 = sub-pane
    weight:      f32 = 1.0,        // Relative vertical height share
    collapsed:   bool = false,
    maximized:   bool = false,
    scale:       PriceScale = PriceScale { .. },
    bounds:      PaneRect = PaneRect { .. },
    title:       u8[..48] = "",
    merged_cols: i32 = 0,
}

struct PaneLayout {
    panes:            PaneState[8] = [PaneState { .. }; 8],
    pane_count:       i64 = 1,
    maximized_idx:    i64 = -1,
    hovered_sep_idx:  i64 = -1,    // Separator index [1..pane_count-1] hovered
    dragging_sep_idx: i64 = -1,
    time_axis_y:      f32 = 0.0,
    time_axis_h:      f32 = kt_theme::TIME_AXIS_H,
    cell_x:           f32 = 0.0,
    cell_y:           f32 = 0.0,
    cell_w:           f32 = 800.0,
    cell_h:           f32 = 500.0,
    right_axis_w:     f32 = kt_theme::AXIS_MASTER_W,
    scale_rev:        u64 = 1,
    scale_cache_i0:   i64 = -1,
    scale_cache_i1:   i64 = -1,
    scale_cache_len:  i64 = -1,
    scale_cache_rev:  u64 = 0,
}

fn pane_layout_init() -> PaneLayout {
    var pl = PaneLayout { .. };
    pl.pane_count = 1;
    pl.panes[0].pane_id = 0;
    pl.panes[0].weight = 0.74;
    pl
}

fn pane_layout_ensure_pane(pl: PaneLayout&, pane_id: i32, title: const u8[:]) -> i64 {
    for i in 0..pl.pane_count {
        if pl.panes[i].pane_id == pane_id { return i; }
    }
    if pl.pane_count >= MAX_PANES { return pl.pane_count - 1; }
    let idx = pl.pane_count;
    pl.panes[idx] = PaneState {
        pane_id: pane_id,
        weight:  0.24,
        ..
    };
    pl.panes[idx].title.clear();
    let n = min(title.len, 48);
    if n > 0 { pl.panes[idx].title.append(title[0..n]); }
    pl.pane_count += 1;
    idx
}

fn pane_layout_remove_pane(pl: PaneLayout&, pane_id: i32) {
    if pane_id == 0 { return; } // never remove main pane
    var found: i64 = -1;
    for i in 0..pl.pane_count {
        if pl.panes[i].pane_id == pane_id { found = i; break; }
    }
    if found < 0 { return; }
    for i in found..(pl.pane_count - 1) {
        pl.panes[i] = pl.panes[i + 1];
    }
    pl.pane_count -= 1;
    if pl.maximized_idx == found { pl.maximized_idx = -1; }
    else if pl.maximized_idx > found { pl.maximized_idx -= 1; }
}

// Move a study pane up (delta = -1) or down (delta = +1) within [1..pane_count-1]
fn pane_layout_move_pane(pl: PaneLayout&, pane_idx: i64, delta: i64) -> bool {
    let target = pane_idx + delta;
    if pane_idx < 1 || pane_idx >= pl.pane_count || target < 1 || target >= pl.pane_count { return false; }
    let tmp = pl.panes[pane_idx];
    pl.panes[pane_idx] = pl.panes[target];
    pl.panes[target] = tmp;
    if pl.maximized_idx == pane_idx { pl.maximized_idx = target; }
    else if pl.maximized_idx == target { pl.maximized_idx = pane_idx; }
    true
}

fn pane_layout_compute(pl: PaneLayout&, x: f32, y: f32, w: f32, h: f32) {
    pl.cell_x = x;
    pl.cell_y = y;
    pl.cell_w = max(80.0, w);
    pl.cell_h = max(60.0, h);
    pl.time_axis_h = kt_theme::TIME_AXIS_H;
    let total_data_h = max(30.0, pl.cell_h - pl.time_axis_h);
    pl.time_axis_y = pl.cell_y + total_data_h;

    var max_merged: i32 = 0;
    for i in 0..pl.pane_count {
        if pl.panes[i].merged_cols > max_merged { max_merged = pl.panes[i].merged_cols; }
    }
    pl.right_axis_w = kt_theme::AXIS_MASTER_W + kt_theme::AXIS_MERGED_W * (max_merged);
    let data_w = max(20.0, pl.cell_w - pl.right_axis_w);

    if pl.maximized_idx >= 0 && pl.maximized_idx < pl.pane_count {
        for i in 0..pl.pane_count {
            if i == pl.maximized_idx {
                pl.panes[i].bounds = PaneRect { x: x, y: y, w: pl.cell_w, h: total_data_h, data_w: data_w, right_axis_w: pl.right_axis_w };
            } else {
                pl.panes[i].bounds = PaneRect { x: x, y: y, w: pl.cell_w, h: 0.0, data_w: data_w, right_axis_w: pl.right_axis_w };
            }
        }
        return;
    }

    // Reserve collapsed panes (26px header strip) + separators (3px each)
    let sep_total = if pl.pane_count > 1 { ((pl.pane_count - 1)) * kt_theme::PANE_SEPARATOR_PX } else { 0.0 };
    var collapsed_h: f32 = 0.0;
    var active_w_sum: f32 = 0.0;
    for i in 0..pl.pane_count {
        if pl.panes[i].collapsed {
            collapsed_h += 24.0;
        } else {
            active_w_sum += max(0.08, pl.panes[i].weight);
        }
    }
    let avail_h = max(30.0, total_data_h - sep_total - collapsed_h);

    var cur_y = y;
    for i in 0..pl.pane_count {
        if i > 0 { cur_y += kt_theme::PANE_SEPARATOR_PX; }
        let ph = if pl.panes[i].collapsed {
            24.0
        } else if active_w_sum > 0.0 {
            avail_h * (max(0.08, pl.panes[i].weight) / active_w_sum)
        } else {
            avail_h / (pl.pane_count)
        };
        pl.panes[i].bounds = PaneRect {
            x:            x,
            y:            cur_y,
            w:            pl.cell_w,
            h:            max(20.0, ph),
            data_w:       data_w,
            right_axis_w: pl.right_axis_w,
        };
        cur_y += ph;
    }
}

// Hit-test separator index (returns >=1 if y is within +-4px of separator top)
fn hit_test_pane_separator(pl: const PaneLayout&, mx: f32, my: f32) -> i64 {
    if mx < pl.cell_x || mx > pl.cell_x + pl.cell_w { return -1; }
    for i in 1..pl.pane_count {
        let sep_y = pl.panes[i].bounds.y - kt_theme::PANE_SEPARATOR_PX * 0.5;
        if abs(my - sep_y) <= 4.5 { return i; }
    }
    -1
}

// Adjust adjacent pane weights when dragging separator `sep_idx`
fn drag_pane_separator(pl: PaneLayout&, sep_idx: i64, dy_px: f32) {
    if sep_idx < 1 || sep_idx >= pl.pane_count { return; }
    let total_h = max(60.0, pl.cell_h - pl.time_axis_h);
    var sum_w: f32 = 0.0;
    for i in 0..pl.pane_count {
        if !pl.panes[i].collapsed { sum_w += max(0.08, pl.panes[i].weight); }
    }
    let dw = (dy_px / total_h) * sum_w;
    let a = sep_idx - 1;
    let b = sep_idx;
    if pl.panes[a].weight + dw >= 0.10 && pl.panes[b].weight - dw >= 0.10 {
        pl.panes[a].weight += dw;
        pl.panes[b].weight -= dw;
    }
}

// Find which pane contains (mx, my), returning index or -1
fn pane_at_point(pl: const PaneLayout&, mx: f32, my: f32) -> i64 {
    if mx < pl.cell_x || mx > pl.cell_x + pl.cell_w { return -1; }
    for i in 0..pl.pane_count {
        let b = pl.panes[i].bounds;
        if b.h > 0.0 && my >= b.y && my <= b.y + b.h { return i; }
    }
    -1
}
