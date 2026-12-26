// KTrade Renderer — CoordinateSystem, ViewportState & Smooth Animator
// Exact port of LuxAlgo/Vela (`CoordinateSystem.ts`, `ViewportState.ts`, `autoscale.ts`, `Animator.ts`).

namespace kt_render;

import std;
import math;
import ktrade_core;

const MIN_BAR_SPACING: f32 = 0.08;
const MAX_BAR_SPACING: f32 = 80.0;
const DEFAULT_BAR_SPACING: f32 = 8.0;
const DEFAULT_RIGHT_OFFSET: f32 = 8.0;
const MIN_VISIBLE_BARS: f32 = 5.0;

struct ViewportState {
    bar_spacing:        f32 = DEFAULT_BAR_SPACING,
    right_offset:       f32 = DEFAULT_RIGHT_OFFSET,
    pitch_scale:        f32 = 1.0,
    // Animation targets & inertia velocity
    target_bar_spacing: f32 = DEFAULT_BAR_SPACING,
    target_right_offset:f32 = DEFAULT_RIGHT_OFFSET,
    vel_bars_per_sec:   f32 = 0.0,
    animating:          bool = false,
}

struct PriceScale {
    min_v:      f64 = 0.0,
    max_v:      f64 = 100.0,
    mode:       kt_model::ScaleMode = kt_model::ScaleMode.Normal,
    invert:     bool = false,
    manual:     bool = false,
    baseline:   f64 = 1.0, // First visible bar close for Percent / Indexed100 modes
    margin_top: f32 = 0.10,
    margin_bot: f32 = 0.10,
}

struct PaneRect {
    x:            f32 = 0.0,
    y:            f32 = 0.0,
    w:            f32 = 800.0, // Total cell width including right price axis
    h:            f32 = 400.0,
    data_w:       f32 = 736.0, // Plot area width excluding right price axis
    right_axis_w: f32 = 64.0,
}

fn default_viewport() -> ViewportState {
    ViewportState {
        bar_spacing:         DEFAULT_BAR_SPACING,
        right_offset:        DEFAULT_RIGHT_OFFSET,
        pitch_scale:         1.0,
        target_bar_spacing:  DEFAULT_BAR_SPACING,
        target_right_offset: DEFAULT_RIGHT_OFFSET,
        vel_bars_per_sec:    0.0,
        animating:           false,
    }
}

fn px_per_bar(vp: const ViewportState&) -> f32 {
    max(0.05, vp.bar_spacing * vp.pitch_scale)
}

fn body_spacing(vp: const ViewportState&) -> f32 {
    vp.bar_spacing * min(1.0, vp.pitch_scale)
}

fn right_edge_logical(vp: const ViewportState&, bar_count: i64) -> f64 {
    ((bar_count - 1) as f64) + (vp.right_offset)
}

// Convert logical bar index -> X pixel inside pane data area [pane.x .. pane.x + pane.data_w]
fn logical_to_x(vp: const ViewportState&, bar_count: i64, pane_x: f32, data_w: f32, logical: f64) -> f32 {
    let re = right_edge_logical(vp, bar_count);
    let ppb = px_per_bar(vp) as f64;
    (pane_x as f64 + (data_w) - (re - logical) * ppb) as f32
}

// Convert X pixel -> fractional logical bar index
fn x_to_logical(vp: const ViewportState&, bar_count: i64, pane_x: f32, data_w: f32, x: f32) -> f64 {
    let re = right_edge_logical(vp, bar_count);
    let ppb = px_per_bar(vp) as f64;
    re - ((pane_x as f64 + (data_w)) - (x)) / ppb
}

// Convert bar timestamp (ms) -> fractional logical index via binary search + linear extrapolation
fn time_to_logical(bars: const kt_model::OHLCV[:], interval_ms: i64, ms: i64) -> f64 {
    let n = bars.len;
    if n == 0 { return 0.0; }
    let step = if interval_ms > 0 { interval_ms as f64 } else { 3600000.0 };
    if ms <= bars[0].time {
        return ((ms - bars[0].time)) / step;
    }
    if ms >= bars[n - 1].time {
        return ((n - 1)) + ((ms - bars[n - 1].time)) / step;
    }
    var lo: i64 = 0;
    var hi: i64 = n - 1;
    while lo + 1 < hi {
        let mid = lo + (hi - lo) / 2;
        if bars[mid].time <= ms { lo = mid; } else { hi = mid; }
    }
    let dt = (bars[hi].time - bars[lo].time) as f64;
    if dt <= 0.0 { return lo as f64; }
    (lo) + ((ms - bars[lo].time)) / dt
}

// Convert logical index -> bar timestamp (ms)
fn logical_to_time(bars: const kt_model::OHLCV[:], interval_ms: i64, logical: f64) -> i64 {
    let n = bars.len;
    if n == 0 { return 0; }
    let step = if interval_ms > 0 { interval_ms as f64 } else { 3600000.0 };
    if logical <= 0.0 {
        return bars[0].time + (trunc(logical * step) as i64);
    }
    if logical >= ((n - 1)) {
        return bars[n - 1].time + (trunc((logical - (n - 1)) * step) as i64);
    }
    let i0 = floor(logical) as i64;
    let i1 = min(n - 1, i0 + 1);
    let frac = logical - (i0);
    bars[i0].time + (trunc((bars[i1].time - bars[i0].time) * frac) as i64)
}

// Compute inclusive visible bar index range [i0, i1]
fn visible_bar_range(vp: const ViewportState&, bar_count: i64, data_w: f32) -> i64, i64 {
    if bar_count <= 0 { return 0, -1; }
    let l_left = x_to_logical(vp, bar_count, 0.0, data_w, 0.0);
    let l_right = x_to_logical(vp, bar_count, 0.0, data_w, data_w);
    let i0 = clamp((floor(l_left) as i64) - 1, 0, bar_count - 1);
    let i1 = clamp((ceil(l_right) as i64) + 1, 0, bar_count - 1);
    return i0, i1;
}

// Map raw price into display space according to scale mode
fn to_scale_value(price: f64, scale: const PriceScale&) -> f64 {
    match scale.mode {
        Percent => {
            if scale.baseline > 0.0 { (price / scale.baseline - 1.0) * 100.0 } else { 0.0 }
        },
        Indexed100 => {
            if scale.baseline > 0.0 { (price / scale.baseline) * 100.0 } else { 100.0 }
        },
        _ => price,
    }
}

fn from_scale_value(val: f64, scale: const PriceScale&) -> f64 {
    match scale.mode {
        Percent => {
            if scale.baseline > 0.0 { scale.baseline * (1.0 + val / 100.0) } else { val }
        },
        Indexed100 => {
            if scale.baseline > 0.0 { scale.baseline * (val / 100.0) } else { val }
        },
        _ => val,
    }
}

// Price -> Y pixel inside pane [pane_y .. pane_y + pane_h]
fn price_to_y(price: f64, scale: const PriceScale&, pane_y: f32, pane_h: f32) -> f32 {
    if pane_h <= 0.0 { return pane_y; }
    let is_log = match scale.mode { Log => true, _ => false };
    if is_log && scale.min_v > 0.0 && scale.max_v > scale.min_v && price > 0.0 {
        let lo = log(scale.min_v);
        let hi = log(scale.max_v);
        let t = (log(price) - lo) / (hi - lo);
        let frac = if scale.invert { t } else { 1.0 - t };
        return (pane_y + (pane_h) * frac) as f32;
    }
    let v = to_scale_value(price, scale);
    let lo = to_scale_value(scale.min_v, scale);
    let hi = to_scale_value(scale.max_v, scale);
    let span = hi - lo;
    if abs(span) <= 1e-12 { return pane_y + pane_h * 0.5; }
    let t = (v - lo) / span;
    let frac = if scale.invert { t } else { 1.0 - t };
    (pane_y + (pane_h) * frac) as f32
}

// Y pixel -> raw price
fn y_to_price(y: f32, scale: const PriceScale&, pane_y: f32, pane_h: f32) -> f64 {
    if pane_h <= 0.0 { return scale.min_v; }
    let u = ((y - pane_y) / pane_h) as f64;
    let t = if scale.invert { u } else { 1.0 - u };
    let is_log = match scale.mode { Log => true, _ => false };
    if is_log && scale.min_v > 0.0 && scale.max_v > scale.min_v {
        let lo = log(scale.min_v);
        let hi = log(scale.max_v);
        return exp(lo + t * (hi - lo));
    }
    let lo = to_scale_value(scale.min_v, scale);
    let hi = to_scale_value(scale.max_v, scale);
    from_scale_value(lo + t * (hi - lo), scale)
}

// Apply Vela's autoscale with top/bottom percentage margins
fn autoscale_range(scale: PriceScale&, data_min: f64, data_max: f64) {
    if scale.manual { return; }
    var lo = data_min;
    var hi = data_max;
    if hi <= lo {
        let p = max(abs(lo) * 0.02, 0.5);
        lo -= p;
        hi += p;
    }
    let mt = clamp(scale.margin_top, 0.01, 0.40) as f64;
    let mb = clamp(scale.margin_bot, 0.01, 0.40) as f64;
    let is_log = match scale.mode { Log => true, _ => false };
    if is_log && lo > 0.0 && hi > lo {
        let llo = log(lo);
        let lhi = log(hi);
        let span = (lhi - llo) / max(0.2, 1.0 - mt - mb);
        scale.min_v = exp(llo - span * mb);
        scale.max_v = exp(lhi + span * mt);
    } else {
        let span = (hi - lo) / max(0.2, 1.0 - mt - mb);
        scale.min_v = lo - span * mb;
        scale.max_v = hi + span * mt;
    }
}

// Rescale manual price axis around midpoint by vertical drag delta
fn rescale_manual(scale: PriceScale&, dy_px: f32) {
    scale.manual = true;
    let factor = exp((dy_px as f64) * 0.006);
    let is_log = match scale.mode { Log => true, _ => false };
    if is_log && scale.min_v > 0.0 && scale.max_v > scale.min_v {
        let llo = log(scale.min_v);
        let lhi = log(scale.max_v);
        let mid = (llo + lhi) * 0.5;
        let half = max(0.001, (lhi - llo) * 0.5 * factor);
        scale.min_v = exp(mid - half);
        scale.max_v = exp(mid + half);
    } else {
        let mid = (scale.min_v + scale.max_v) * 0.5;
        let half = max(1e-6, (scale.max_v - scale.min_v) * 0.5 * factor);
        scale.min_v = mid - half;
        scale.max_v = mid + half;
    }
}

// Clamp right_offset so bars cannot scroll completely off screen
fn clamp_viewport(vp: ViewportState&, bar_count: i64, data_w: f32) {
    let max_bs = if bar_count > 0 && data_w > 0.0 {
        min(MAX_BAR_SPACING, data_w / min(MIN_VISIBLE_BARS, bar_count))
    } else {
        MAX_BAR_SPACING
    };
    vp.bar_spacing = clamp(vp.bar_spacing, MIN_BAR_SPACING, max(MIN_BAR_SPACING, max_bs));
    vp.target_bar_spacing = clamp(vp.target_bar_spacing, MIN_BAR_SPACING, max(MIN_BAR_SPACING, max_bs));

    let visible_bars = data_w / max(0.05, px_per_bar(vp));
    let min_off = -((bar_count as f32) - 2.0);
    let max_off = max(DEFAULT_RIGHT_OFFSET, visible_bars * 0.85);
    vp.right_offset = clamp(vp.right_offset, min_off, max_off);
    vp.target_right_offset = clamp(vp.target_right_offset, min_off, max_off);
}

// Cursor-anchored zoom (preserves exact logical bar under cursor X; accumulates rapid wheel ticks cleanly)
fn zoom_at_x(vp: ViewportState&, bar_count: i64, pane_x: f32, data_w: f32, cursor_x: f32, zoom_factor: f32, instant: bool = false) {
    let anchor_logical = x_to_logical(vp, bar_count, pane_x, data_w, cursor_x);
    let base_bs = if instant { vp.bar_spacing } else { vp.target_bar_spacing };
    let next_bs = clamp(base_bs * zoom_factor, MIN_BAR_SPACING, MAX_BAR_SPACING);
    let next_ppb = max(0.05, next_bs * vp.pitch_scale) as f64;
    let dist_from_right = (pane_x as f64 + (data_w)) - (cursor_x);
    let next_re = anchor_logical + dist_from_right / next_ppb;
    let next_off = (next_re - ((bar_count - 1))) as f32;

    if instant {
        vp.bar_spacing = next_bs;
        vp.right_offset = next_off;
        vp.target_bar_spacing = next_bs;
        vp.target_right_offset = next_off;
        vp.animating = false;
    } else {
        vp.target_bar_spacing = next_bs;
        vp.target_right_offset = next_off;
        vp.animating = true;
    }
    clamp_viewport(vp, bar_count, data_w);
}

// Horizontal pan by pixel delta (positive dx drags chart right -> shows earlier bars)
fn pan_by_dx(vp: ViewportState&, bar_count: i64, data_w: f32, dx_px: f32) {
    let delta_bars = dx_px / max(0.05, px_per_bar(vp));
    vp.right_offset -= delta_bars;
    vp.target_right_offset = vp.right_offset;
    clamp_viewport(vp, bar_count, data_w);
}

// Fit last `visible_count` bars cleanly in view with default right whitespace
fn fit_bars(vp: ViewportState&, bar_count: i64, data_w: f32, visible_count: i64, right_pad_bars: f32 = 8.0) {
    if bar_count <= 0 || data_w <= 20.0 { return; }
    let show_n = min(bar_count, max(10, visible_count)) as f32;
    let bs = clamp(data_w / (show_n + right_pad_bars), MIN_BAR_SPACING, MAX_BAR_SPACING);
    vp.bar_spacing = bs;
    vp.target_bar_spacing = bs;
    vp.right_offset = right_pad_bars;
    vp.target_right_offset = right_pad_bars;
    vp.vel_bars_per_sec = 0.0;
    vp.animating = false;
    clamp_viewport(vp, bar_count, data_w);
}

// Center viewport directly on a target logical bar index (used by Click-to-Bar Trade Ledger/Journal).
fn center_viewport_on_bar(vp: ViewportState&, bar_count: i64, data_w: f32, target_bar_idx: i64) {
    if bar_count <= 0 || data_w <= 20.0 { return; }
    let t = clamp(target_bar_idx, 0, bar_count - 1) as f32;
    let half_bars = (data_w * 0.5) / max(0.5, px_per_bar(vp));
    let ro = (t + half_bars) - ((bar_count - 1) as f32);
    vp.right_offset = ro;
    vp.target_right_offset = ro;
    vp.vel_bars_per_sec = 0.0;
    vp.animating = false;
    clamp_viewport(vp, bar_count, data_w);
}

// Step smooth exponential animation + pan inertia (returns true if still animating)
fn step_viewport_anim(vp: ViewportState&, bar_count: i64, data_w: f32, dt_sec: f32) -> bool {
    let dt = clamp(dt_sec, 0.001, 0.05);
    var active = false;

    if abs(vp.vel_bars_per_sec) > 0.05 {
        vp.right_offset -= vp.vel_bars_per_sec * dt;
        vp.target_right_offset = vp.right_offset;
        vp.vel_bars_per_sec *= exp(-dt * 8.5);
        active = true;
    } else {
        vp.vel_bars_per_sec = 0.0;
    }

    let k = (1.0 - exp(-(dt as f64) * 18.0)) as f32;
    if abs(vp.target_bar_spacing - vp.bar_spacing) > 0.01 {
        vp.bar_spacing += (vp.target_bar_spacing - vp.bar_spacing) * k;
        active = true;
    } else {
        vp.bar_spacing = vp.target_bar_spacing;
    }
    if abs(vp.target_right_offset - vp.right_offset) > 0.005 {
        vp.right_offset += (vp.target_right_offset - vp.right_offset) * k;
        active = true;
    } else {
        vp.right_offset = vp.target_right_offset;
    }
    clamp_viewport(vp, bar_count, data_w);
    vp.animating = active;
    active
}
