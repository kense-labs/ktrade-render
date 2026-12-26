// KTrade Renderer — Native Metal/Vulkan/D3D12 GPU Backend & High-Density Chart Canvas
// Compiles 5 GLSL 450 shaders via `embed_shader` on top of `gfx` + `ui::FontAtlas`:
//   1. SDF Rounded Rectangle + Per-Side Border + Linear Gradient (analytical subpixel AA)
//   2. Analytical Gaussian Box Shadow SDF (popovers, dialogs, floating toolbars)
//   3. Batched Anti-Aliased Triangle Mesh (10,000+ candles, wicks, polylines, VPVR, drawings, icons, Vela logo)
//   4. TrueType Glyph Atlas + RGBA8 Texture Quads (Inter Regular/Medium/SemiBold/Bold + FiraCode Mono + Heatmap)
//   5. Soft Radial Glow (live price dot & Vela glow effects)

namespace kt_gpu;

import std;
import os;
import vec;
import math;
import gfx;
import ui;
import ktrade_core;

// Embedded Inter & FiraCode fonts (OFL/MIT licensed, local to ktrade-render/assets/fonts/)
let FONT_INTER_REGULAR:  const u8[:] = embed_file("../assets/fonts/LatinRegular.ttf");
let FONT_INTER_MEDIUM:   const u8[:] = embed_file("../assets/fonts/LatinMedium.ttf");
let FONT_INTER_SEMIBOLD: const u8[:] = embed_file("../assets/fonts/LatinSemiBold.ttf");
let FONT_INTER_BOLD:     const u8[:] = embed_file("../assets/fonts/LatinBold.ttf");
let FONT_FIRA_MONO:      const u8[:] = embed_file("../assets/fonts/FiraCode-Regular.ttf");

enum FontWeight {
    Regular,
    Medium,
    SemiBold,
    Bold,
}

enum TextAlign {
    Left,
    Center,
    Right,
}

enum DrawOpKind {
    ClipPush,
    ClipPop,
    Quad,
    Shadow,
    Glow,
    TriRange,
    Text,
    Raster,
}

struct ClipRect {
    x: f32 = 0.0,
    y: f32 = 0.0,
    w: f32 = 0.0,
    h: f32 = 0.0,
}

struct QuadCmd {
    x:            f32 = 0.0,
    y:            f32 = 0.0,
    w:            f32 = 0.0,
    h:            f32 = 0.0,
    r_tl:         f32 = 0.0,
    r_tr:         f32 = 0.0,
    r_br:         f32 = 0.0,
    r_bl:         f32 = 0.0,
    fill:         kt_theme::Rgba = kt_theme::Rgba { .. },
    fill_end:     kt_theme::Rgba = kt_theme::Rgba { .. },
    border_color: kt_theme::Rgba = kt_theme::Rgba { .. },
    bw_top:       f32 = 0.0,
    bw_right:     f32 = 0.0,
    bw_bottom:    f32 = 0.0,
    bw_left:      f32 = 0.0,
    has_grad:     bool = false,
    grad_angle:   f32 = 1.5707963,
    opacity:      f32 = 1.0,
}

struct ShadowCmd {
    x:      f32 = 0.0,
    y:      f32 = 0.0,
    w:      f32 = 0.0,
    h:      f32 = 0.0,
    radius: f32 = 6.0,
    ox:     f32 = 0.0,
    oy:     f32 = 8.0,
    blur:   f32 = 24.0,
    spread: f32 = 0.0,
    color:  kt_theme::Rgba = kt_theme::Rgba { .. },
}

struct GlowCmd {
    cx:    f32 = 0.0,
    cy:    f32 = 0.0,
    rx:    f32 = 12.0,
    ry:    f32 = 12.0,
    color: kt_theme::Rgba = kt_theme::Rgba { .. },
}

struct TriVert {
    pos:   float2 = float2 { 0.0, 0.0 },
    aa:    float2 = float2 { 0.0, -1.0 },
    color: float4 = float4 { 1.0, 1.0, 1.0, 1.0 },
}

struct TriRangeCmd {
    first: i32 = 0,
    count: i32 = 0,
}

struct TextCmd {
    x:        f32 = 0.0,
    y:        f32 = 0.0,
    max_w:    f32 = 0.0,
    size:     f32 = 12.0,
    weight:   FontWeight = FontWeight.Regular,
    mono:     bool = false,
    align:    TextAlign = TextAlign.Left,
    color:    kt_theme::Rgba = kt_theme::Rgba { .. },
    start:    i64 = 0,
    len:      i64 = 0,
}

struct RasterCmd {
    x:       f32 = 0.0,
    y:       f32 = 0.0,
    w:       f32 = 0.0,
    h:       f32 = 0.0,
    tex_w:   i32 = 0,
    tex_h:   i32 = 0,
    offset:  i64 = 0,
    opacity: f32 = 1.0,
    version: u64 = 0,
}

struct DrawOp {
    kind:  DrawOpKind = DrawOpKind.Quad,
    index: i32 = 0,
    clip:  ClipRect = ClipRect { .. },
}

// Frame-owned flat DrawList (zero allocations per frame after warm-up!)
root struct KtCanvas {
    viewport_w:   f32 = 1440.0,
    viewport_h:   f32 = 900.0,
    scale:        f32 = 1.0,
    clear_color:  kt_theme::Rgba = kt_theme::Rgba { .. },
    ops:          DrawOp[>..] = [],
    quads:        QuadCmd[>..] = [],
    shadows:      ShadowCmd[>..] = [],
    glows:        GlowCmd[>..] = [],
    tri_ranges:   TriRangeCmd[>..] = [],
    tri_verts:    TriVert[>..] = [],
    texts:        TextCmd[>..] = [],
    text_bytes:   u8[>..] = [],
    rasters:      RasterCmd[>..] = [],
    raster_bytes: u8[>..] = [],
    active_tri_op:i32 = -1,
}

fn canvas_begin(c: KtCanvas&, w: f32, h: f32, scale: f32, clear: kt_theme::Rgba) {
    c.viewport_w = w;
    c.viewport_h = h;
    c.scale = max(1.0, scale);
    c.clear_color = clear;
    c.ops.clear();
    c.quads.clear();
    c.shadows.clear();
    c.glows.clear();
    c.tri_ranges.clear();
    c.tri_verts.clear();
    c.texts.clear();
    c.text_bytes.clear();
    c.rasters.clear();
    c.raster_bytes.clear();
    c.active_tri_op = -1;
}

fn canvas_flush_tri_batch(c: KtCanvas&) {
    c.active_tri_op = -1;
}

fn canvas_push_clip(c: KtCanvas&, x: f32, y: f32, w: f32, h: f32) {
    canvas_flush_tri_batch(c);
    c.ops.push(DrawOp {
        kind: DrawOpKind.ClipPush,
        index: 0,
        clip: ClipRect { x: x, y: y, w: max(0.0, w), h: max(0.0, h) },
    });
}

fn canvas_pop_clip(c: KtCanvas&) {
    canvas_flush_tri_batch(c);
    c.ops.push(DrawOp { kind: DrawOpKind.ClipPop, index: 0, clip: ClipRect { .. } });
}

fn canvas_quad(c: KtCanvas&, q: QuadCmd) {
    if q.w <= 0.0 || q.h <= 0.0 { return; }
    canvas_flush_tri_batch(c);
    let idx = c.quads.len as i32;
    c.quads.push(q);
    c.ops.push(DrawOp { kind: DrawOpKind.Quad, index: idx, clip: ClipRect { .. } });
}

fn canvas_shadow(c: KtCanvas&, s: ShadowCmd) {
    canvas_flush_tri_batch(c);
    let idx = c.shadows.len as i32;
    c.shadows.push(s);
    c.ops.push(DrawOp { kind: DrawOpKind.Shadow, index: idx, clip: ClipRect { .. } });
}

fn canvas_glow(c: KtCanvas&, cx: f32, cy: f32, rx: f32, ry: f32, color: kt_theme::Rgba) {
    canvas_flush_tri_batch(c);
    let idx = c.glows.len as i32;
    c.glows.push(GlowCmd { cx: cx, cy: cy, rx: rx, ry: ry, color: color });
    c.ops.push(DrawOp { kind: DrawOpKind.Glow, index: idx, clip: ClipRect { .. } });
}

fn canvas_rounded_rect(c: KtCanvas&, x: f32, y: f32, w: f32, h: f32, radius: f32, fill: kt_theme::Rgba, border: kt_theme::Rgba = kt_theme::col_transparent(), bw: f32 = 0.0) {
    canvas_quad(c, QuadCmd {
        x: x, y: y, w: w, h: h,
        r_tl: radius, r_tr: radius, r_br: radius, r_bl: radius,
        fill: fill,
        border_color: border,
        bw_top: bw, bw_right: bw, bw_bottom: bw, bw_left: bw,
        ..
    });
}

// Fast batched triangle emission (coalesces adjacent fills/lines/candles into 1 draw call!)
fn ensure_tri_batch(c: KtCanvas&) -> i32 {
    if c.active_tri_op >= 0 { return c.active_tri_op; }
    let idx = c.tri_ranges.len as i32;
    c.tri_ranges.push(TriRangeCmd { first: c.tri_verts.len as i32, count: 0 });
    c.ops.push(DrawOp { kind: DrawOpKind.TriRange, index: idx, clip: ClipRect { .. } });
    c.active_tri_op = idx;
    idx
}

fn canvas_tri(c: KtCanvas&, x0: f32, y0: f32, x1: f32, y1: f32, x2: f32, y2: f32, col: kt_theme::Rgba) {
    if col.a <= 0.001 { return; }
    let bi = ensure_tri_batch(c);
    let cf = kt_theme::to_f4(col);
    let solid = float2 { 0.0, -1.0 };
    c.tri_verts.push(TriVert { pos: float2 { x0, y0 }, aa: solid, color: cf });
    c.tri_verts.push(TriVert { pos: float2 { x1, y1 }, aa: solid, color: cf });
    c.tri_verts.push(TriVert { pos: float2 { x2, y2 }, aa: solid, color: cf });
    c.tri_ranges[bi].count += 3;
}

fn canvas_tri_grad(c: KtCanvas&, x0: f32, y0: f32, c0: kt_theme::Rgba, x1: f32, y1: f32, c1: kt_theme::Rgba, x2: f32, y2: f32, c2: kt_theme::Rgba) {
    let bi = ensure_tri_batch(c);
    let solid = float2 { 0.0, -1.0 };
    c.tri_verts.push(TriVert { pos: float2 { x0, y0 }, aa: solid, color: kt_theme::to_f4(c0) });
    c.tri_verts.push(TriVert { pos: float2 { x1, y1 }, aa: solid, color: kt_theme::to_f4(c1) });
    c.tri_verts.push(TriVert { pos: float2 { x2, y2 }, aa: solid, color: kt_theme::to_f4(c2) });
    c.tri_ranges[bi].count += 3;
}

// Fast batched solid axis-aligned rectangle (perfect for candles, wicks, gridlines, bars, VPVR!)
fn canvas_fill_rect(c: KtCanvas&, x: f32, y: f32, w: f32, h: f32, col: kt_theme::Rgba) {
    if w <= 0.0 || h <= 0.0 || col.a <= 0.001 { return; }
    let bi = ensure_tri_batch(c);
    let cf = kt_theme::to_f4(col);
    let solid = float2 { 0.0, -1.0 };
    let x1 = x + w;
    let y1 = y + h;
    c.tri_verts.push(TriVert { pos: float2 { x,  y  }, aa: solid, color: cf });
    c.tri_verts.push(TriVert { pos: float2 { x1, y  }, aa: solid, color: cf });
    c.tri_verts.push(TriVert { pos: float2 { x1, y1 }, aa: solid, color: cf });
    c.tri_verts.push(TriVert { pos: float2 { x,  y  }, aa: solid, color: cf });
    c.tri_verts.push(TriVert { pos: float2 { x1, y1 }, aa: solid, color: cf });
    c.tri_verts.push(TriVert { pos: float2 { x,  y1 }, aa: solid, color: cf });
    c.tri_ranges[bi].count += 6;
}

fn canvas_stroke_rect(c: KtCanvas&, x: f32, y: f32, w: f32, h: f32, bw: f32, col: kt_theme::Rgba) {
    if w <= 0.0 || h <= 0.0 || bw <= 0.0 { return; }
    canvas_fill_rect(c, x, y, w, bw, col);
    canvas_fill_rect(c, x, y + h - bw, w, bw, col);
    canvas_fill_rect(c, x, y + bw, bw, max(0.0, h - bw * 2.0), col);
    canvas_fill_rect(c, x + w - bw, y + bw, bw, max(0.0, h - bw * 2.0), col);
}

// Fast batched vertical gradient quad (used for Area/Baseline chart fills)
fn canvas_grad_quad_v(c: KtCanvas&, x0: f32, y0_top: f32, y0_bot: f32, x1: f32, y1_top: f32, y1_bot: f32, col_top: kt_theme::Rgba, col_bot: kt_theme::Rgba) {
    let bi = ensure_tri_batch(c);
    let ct = kt_theme::to_f4(col_top);
    let cb = kt_theme::to_f4(col_bot);
    let solid = float2 { 0.0, -1.0 };
    c.tri_verts.push(TriVert { pos: float2 { x0, y0_top }, aa: solid, color: ct });
    c.tri_verts.push(TriVert { pos: float2 { x1, y1_top }, aa: solid, color: ct });
    c.tri_verts.push(TriVert { pos: float2 { x1, y1_bot }, aa: solid, color: cb });
    c.tri_verts.push(TriVert { pos: float2 { x0, y0_top }, aa: solid, color: ct });
    c.tri_verts.push(TriVert { pos: float2 { x1, y1_bot }, aa: solid, color: cb });
    c.tri_verts.push(TriVert { pos: float2 { x0, y0_bot }, aa: solid, color: cb });
    c.tri_ranges[bi].count += 6;
}

// Batched analytic anti-aliased line segment (matching LuxAlgo/Vela WebGL2 Batch.seg)
fn canvas_line(c: KtCanvas&, x0: f32, y0: f32, x1: f32, y1: f32, width: f32, col: kt_theme::Rgba) {
    if col.a <= 0.001 || width <= 0.0 { return; }
    let dx = x1 - x0;
    let dy = y1 - y0;
    let len = sqrt((dx * dx + dy * dy) as f64) as f32;
    if len < 0.001 { return; }
    if abs(dy) < 0.001 {
        let sx = min(x0, x1);
        canvas_fill_rect(c, sx, floor(y0 - width * 0.5 + 0.5), abs(dx), max(1.0, width), col);
        return;
    }
    if abs(dx) < 0.001 {
        let sy = min(y0, y1);
        canvas_fill_rect(c, floor(x0 - width * 0.5 + 0.5), sy, max(1.0, width), abs(dy), col);
        return;
    }
    let hw = width * 0.5;
    let ext = hw + 1.0; // 1px analytic AA feather margin on each side
    let nx = -dy / len * ext;
    let ny =  dx / len * ext;
    let bi = ensure_tri_batch(c);
    let cf = kt_theme::to_f4(col);
    let aa_pos = float2 { ext, hw };
    let aa_neg = float2 { -ext, hw };
    c.tri_verts.push(TriVert { pos: float2 { x0 + nx, y0 + ny }, aa: aa_pos, color: cf });
    c.tri_verts.push(TriVert { pos: float2 { x1 + nx, y1 + ny }, aa: aa_pos, color: cf });
    c.tri_verts.push(TriVert { pos: float2 { x1 - nx, y1 - ny }, aa: aa_neg, color: cf });
    c.tri_verts.push(TriVert { pos: float2 { x0 + nx, y0 + ny }, aa: aa_pos, color: cf });
    c.tri_verts.push(TriVert { pos: float2 { x1 - nx, y1 - ny }, aa: aa_neg, color: cf });
    c.tri_verts.push(TriVert { pos: float2 { x0 - nx, y0 - ny }, aa: aa_neg, color: cf });
    c.tri_ranges[bi].count += 6;
}

// Analytic AA round joint for thick polyline bends (5-seg minimal fan for crisp elbows & low vert count)
fn canvas_line_join(c: KtCanvas&, cx: f32, cy: f32, width: f32, col: kt_theme::Rgba) {
    if width < 1.75 || col.a <= 0.001 { return; }
    canvas_circle(c, cx, cy, width * 0.5, col, 6);
}

fn canvas_dashed_line(c: KtCanvas&, x0: f32, y0: f32, x1: f32, y1: f32, width: f32, col: kt_theme::Rgba, dash: f32 = 4.0, gap: f32 = 3.0) {
    let dx = x1 - x0;
    let dy = y1 - y0;
    let total = sqrt((dx * dx + dy * dy) as f64) as f32;
    if total < 0.5 { return; }
    let step = max(1.0, dash + gap);
    let ux = dx / total;
    let uy = dy / total;
    var d: f32 = 0.0;
    var guard_n: i64 = 0;
    while d < total && guard_n < 2000 {
        let d_end = min(total, d + dash);
        canvas_line(c, x0 + ux * d, y0 + uy * d, x0 + ux * d_end, y0 + uy * d_end, width, col);
        d += step;
        guard_n += 1;
    }
}

fn canvas_circle(c: KtCanvas&, cx: f32, cy: f32, r: f32, col: kt_theme::Rgba, segs: i64 = 16) {
    if r <= 0.0 || col.a <= 0.001 { return; }
    let n = clamp(segs, 10, 48);
    let ext = r + 1.0;
    let bi = ensure_tri_batch(c);
    let cf = kt_theme::to_f4(col);
    let aa_ctr = float2 { 0.0, r };
    let aa_rim = float2 { ext, r };
    let step = 6.28318530718 / n;
    for i in 0..n {
        let a0 = i * step;
        let a1 = (i + 1) * step;
        c.tri_verts.push(TriVert { pos: float2 { cx, cy }, aa: aa_ctr, color: cf });
        c.tri_verts.push(TriVert { pos: float2 { cx + (cos(a0) as f32) * ext, cy + (sin(a0) as f32) * ext }, aa: aa_rim, color: cf });
        c.tri_verts.push(TriVert { pos: float2 { cx + (cos(a1) as f32) * ext, cy + (sin(a1) as f32) * ext }, aa: aa_rim, color: cf });
        c.tri_ranges[bi].count += 3;
    }
}

fn canvas_stroke_circle(c: KtCanvas&, cx: f32, cy: f32, r: f32, width: f32, col: kt_theme::Rgba, segs: i64 = 20) {
    if r <= 0.0 || col.a <= 0.001 { return; }
    let n = clamp(segs, 8, 64);
    let step = 6.28318530718 / (n as f64);
    for i in 0..n {
        let a0 = (i) * step;
        let a1 = ((i + 1)) * step;
        canvas_line(
            c,
            cx + (cos(a0) as f32) * r, cy + (sin(a0) as f32) * r,
            cx + (cos(a1) as f32) * r, cy + (sin(a1) as f32) * r,
            width, col
        );
    }
}

fn canvas_stroke_ellipse(c: KtCanvas&, cx: f32, cy: f32, rx: f32, ry: f32, width: f32, col: kt_theme::Rgba, segs: i64 = 32) {
    if rx <= 0.0 || ry <= 0.0 || col.a <= 0.001 { return; }
    let n = clamp(segs, 12, 64);
    let step = 6.28318530718 / (n as f64);
    for i in 0..n {
        let a0 = (i) * step;
        let a1 = ((i + 1)) * step;
        canvas_line(
            c,
            cx + (cos(a0) as f32) * rx, cy + (sin(a0) as f32) * ry,
            cx + (cos(a1) as f32) * rx, cy + (sin(a1) as f32) * ry,
            width, col
        );
    }
}

fn canvas_fill_ellipse(c: KtCanvas&, cx: f32, cy: f32, rx: f32, ry: f32, col: kt_theme::Rgba, segs: i64 = 32) {
    if rx <= 0.0 || ry <= 0.0 || col.a <= 0.001 { return; }
    let n = clamp(segs, 12, 64);
    let step = 6.28318530718 / (n as f64);
    for i in 0..n {
        let a0 = (i) * step;
        let a1 = ((i + 1)) * step;
        canvas_tri(
            c, cx, cy,
            cx + (cos(a0) as f32) * rx, cy + (sin(a0) as f32) * ry,
            cx + (cos(a1) as f32) * rx, cy + (sin(a1) as f32) * ry,
            col
        );
    }
}

fn canvas_text(c: KtCanvas&, x: f32, y: f32, text: const u8[:], size: f32, weight: FontWeight, mono: bool, col: kt_theme::Rgba, align: TextAlign = TextAlign.Left, max_w: f32 = 0.0) {
    if text.len == 0 || col.a <= 0.001 { return; }
    canvas_flush_tri_batch(c);
    let start = c.text_bytes.len;
    c.text_bytes.append(text);
    let idx = c.texts.len as i32;
    c.texts.push(TextCmd {
        x: x, y: y, max_w: max_w, size: size, weight: weight, mono: mono,
        align: align, color: col, start: start, len: text.len,
    });
    c.ops.push(DrawOp { kind: DrawOpKind.Text, index: idx, clip: ClipRect { .. } });
}

// Vertically center text cleanly inside a box [box_y .. box_y + box_h] (top-origin glyph metrics)
fn canvas_text_vcenter(c: KtCanvas&, x: f32, box_y: f32, box_h: f32, text: const u8[:], size: f32, weight: FontWeight, mono: bool, col: kt_theme::Rgba, align: TextAlign = TextAlign.Left, max_w: f32 = 0.0) {
    let mono_adj: f32 = if mono { -size * 0.08 } else { 0.0 };
    let ty = floor(box_y + (box_h - size * 1.15) * 0.5 + mono_adj);
    canvas_text(c, x, ty, text, size, weight, mono, col, align, max_w);
}

fn canvas_raster(c: KtCanvas&, x: f32, y: f32, w: f32, h: f32, tex_w: i32, tex_h: i32, pixels: const u8[:], opacity: f32 = 1.0, version: u64 = 0) {
    if tex_w <= 0 || tex_h <= 0 || pixels.len < (tex_w as i64) * (tex_h) * 4 { return; }
    canvas_flush_tri_batch(c);
    let off = c.raster_bytes.len;
    let sz = (tex_w as i64) * (tex_h) * 4;
    c.raster_bytes.append(pixels[0..sz]);
    let idx = c.rasters.len as i32;
    c.rasters.push(RasterCmd {
        x: x, y: y, w: w, h: h, tex_w: tex_w, tex_h: tex_h, offset: off, opacity: opacity, version: version,
    });
    c.ops.push(DrawOp { kind: DrawOpKind.Raster, index: idx, clip: ClipRect { .. } });
}

// Exact Vela™ Morning Star V Attribution Logo (from `src/renderers/native/chrome/vela-logos.ts`)
// ViewBox: 0 -142 161.66 148
fn draw_vela_logo(c: KtCanvas&, x: f32, y: f32, height: f32, col: kt_theme::Rgba) {
    let sc = height / 148.0;
    let oy = y + 142.0 * sc;
    // Left arm quad: (0,-140), (32.91,-140), (77.52,-62.73), (61.06,-34.24)
    let lx0 = x + 0.0 * sc;     let ly0 = oy - 140.0 * sc;
    let lx1 = x + 32.91 * sc;   let ly1 = oy - 140.0 * sc;
    let lx2 = x + 77.52 * sc;   let ly2 = oy - 62.73 * sc;
    let lx3 = x + 61.06 * sc;   let ly3 = oy - 34.24 * sc;
    canvas_tri(c, lx0, ly0, lx1, ly1, lx2, ly2, col);
    canvas_tri(c, lx0, ly0, lx2, ly2, lx3, ly3, col);

    // Right arm quad: (161.66,-140), (128.75,-140), (84.14,-62.73), (100.59,-34.24)
    let rx0 = x + 161.66 * sc;  let ry0 = oy - 140.0 * sc;
    let rx1 = x + 128.75 * sc;  let ry1 = oy - 140.0 * sc;
    let rx2 = x + 84.14 * sc;   let ry2 = oy - 62.73 * sc;
    let rx3 = x + 100.59 * sc;  let ry3 = oy - 34.24 * sc;
    canvas_tri(c, rx0, ry0, rx1, ry1, rx2, ry2, col);
    canvas_tri(c, rx0, ry0, rx2, ry2, rx3, ry3, col);

    // Bottom center diamond: (80.83,-52.04), (95.85,-26.02), (80.83,0), (65.81,-26.02)
    let dx0 = x + 80.83 * sc;   let dy0 = oy - 52.04 * sc;
    let dx1 = x + 95.85 * sc;   let dy1 = oy - 26.02 * sc;
    let dx2 = x + 80.83 * sc;   let dy2 = oy;
    let dx3 = x + 65.81 * sc;   let dy3 = oy - 26.02 * sc;
    canvas_tri(c, dx0, dy0, dx1, dy1, dx2, dy2, col);
    canvas_tri(c, dx0, dy0, dx2, dy2, dx3, dy3, col);
}

// Official Kense OS Brand Mark (exact vector paths from `kos/assets/kense-mark-{dark,light}.svg`)
// ViewBox 0..100 (glyph bounds x: 14.2..85.8, y: 12.8..86.8); dark=#FCFCFC, light=#0B0B0F, accent=#4D60FD
fn draw_kense_logo(c: KtCanvas&, x: f32, y: f32, size: f32, dark: bool) {
    let sc = size / 74.0;
    let ox = x - 14.2 * sc;
    let oy = y - 12.8 * sc;
    let body = if dark { kt_theme::with_alpha(kt_theme::hex(0xFCFCFC), 0.92) } else { kt_theme::with_alpha(kt_theme::hex(0x0B0B0F), 0.92) };
    let blue = kt_theme::hex(0x4D60FD);

    // 1. Main K stem (convex pentagon: (14.2,34.0), (33.8,14.6), (33.8,72.5), (17.6,86.8), (14.2,86.8))
    let s0x = ox + 14.2 * sc; let s0y = oy + 34.0 * sc;
    let s1x = ox + 33.8 * sc; let s1y = oy + 14.6 * sc;
    let s2x = ox + 33.8 * sc; let s2y = oy + 72.5 * sc;
    let s3x = ox + 17.6 * sc; let s3y = oy + 86.8 * sc;
    let s4x = ox + 14.2 * sc; let s4y = oy + 86.8 * sc;
    canvas_tri(c, s0x, s0y, s1x, s1y, s2x, s2y, body);
    canvas_tri(c, s0x, s0y, s2x, s2y, s3x, s3y, body);
    canvas_tri(c, s0x, s0y, s3x, s3y, s4x, s4y, body);

    // 2. Upper K arm + inner junction ((33.8,46.7), (47.0,35.8), (52.2,41.3), (38.0,54.0), (33.8,61.2))
    let a0x = ox + 33.8 * sc; let a0y = oy + 46.7 * sc;
    let a1x = ox + 47.0 * sc; let a1y = oy + 35.8 * sc;
    let a2x = ox + 52.2 * sc; let a2y = oy + 41.3 * sc;
    let a3x = ox + 38.0 * sc; let a3y = oy + 54.0 * sc;
    let a4x = ox + 33.8 * sc; let a4y = oy + 61.2 * sc;
    canvas_tri(c, a0x, a0y, a1x, a1y, a2x, a2y, body);
    canvas_tri(c, a0x, a0y, a2x, a2y, a3x, a3y, body);
    canvas_tri(c, a0x, a0y, a3x, a3y, a4x, a4y, body);

    // 3. Lower K leg (convex pentagon: (33.8,54.0), (57.4,54.0), (85.8,86.4), (57.3,86.4), (34.0,61.2))
    let l0x = ox + 33.8 * sc; let l0y = oy + 54.0 * sc;
    let l1x = ox + 57.4 * sc; let l1y = oy + 54.0 * sc;
    let l2x = ox + 85.8 * sc; let l2y = oy + 86.4 * sc;
    let l3x = ox + 57.3 * sc; let l3y = oy + 86.4 * sc;
    let l4x = ox + 34.0 * sc; let l4y = oy + 61.2 * sc;
    canvas_tri(c, l0x, l0y, l1x, l1y, l2x, l2y, body);
    canvas_tri(c, l0x, l0y, l2x, l2y, l3x, l3y, body);
    canvas_tri(c, l0x, l0y, l3x, l3y, l4x, l4y, body);

    // 4. Top-right Bar 1 (convex hexagon: (42.2,12.8), (48.4,12.8), (62.2,31.1), (56.7,36.3), (38.1,16.9), (41.4,13.4))
    let b1_0x = ox + 42.2 * sc; let b1_0y = oy + 12.8 * sc;
    let b1_1x = ox + 48.4 * sc; let b1_1y = oy + 12.8 * sc;
    let b1_2x = ox + 62.2 * sc; let b1_2y = oy + 31.1 * sc;
    let b1_3x = ox + 56.7 * sc; let b1_3y = oy + 36.3 * sc;
    let b1_4x = ox + 38.1 * sc; let b1_4y = oy + 16.9 * sc;
    let b1_5x = ox + 41.4 * sc; let b1_5y = oy + 13.4 * sc;
    canvas_tri(c, b1_0x, b1_0y, b1_1x, b1_1y, b1_2x, b1_2y, body);
    canvas_tri(c, b1_0x, b1_0y, b1_2x, b1_2y, b1_3x, b1_3y, body);
    canvas_tri(c, b1_0x, b1_0y, b1_3x, b1_3y, b1_4x, b1_4y, body);
    canvas_tri(c, b1_0x, b1_0y, b1_4x, b1_4y, b1_5x, b1_5y, body);

    // 5. Top-right Bar 2 (convex pentagon: (55.3,12.8), (65.1,12.8), (72.9,22.8), (66.5,27.9), (55.3,13.5))
    let b2_0x = ox + 55.3 * sc; let b2_0y = oy + 12.8 * sc;
    let b2_1x = ox + 65.1 * sc; let b2_1y = oy + 12.8 * sc;
    let b2_2x = ox + 72.9 * sc; let b2_2y = oy + 22.8 * sc;
    let b2_3x = ox + 66.5 * sc; let b2_3y = oy + 27.9 * sc;
    let b2_4x = ox + 55.3 * sc; let b2_4y = oy + 13.5 * sc;
    canvas_tri(c, b2_0x, b2_0y, b2_1x, b2_1y, b2_2x, b2_2y, body);
    canvas_tri(c, b2_0x, b2_0y, b2_2x, b2_2y, b2_3x, b2_3y, body);
    canvas_tri(c, b2_0x, b2_0y, b2_3x, b2_3y, b2_4x, b2_4y, body);

    // 6. Top-right Bar 3 (triangle: (71.8,12.8), (84.1,12.8), (76.5,18.9))
    let b3_0x = ox + 71.8 * sc; let b3_0y = oy + 12.8 * sc;
    let b3_1x = ox + 84.1 * sc; let b3_1y = oy + 12.8 * sc;
    let b3_2x = ox + 76.5 * sc; let b3_2y = oy + 18.9 * sc;
    canvas_tri(c, b3_0x, b3_0y, b3_1x, b3_1y, b3_2x, b3_2y, body);

    // 7. Signature Kense #4D60FD blue wave caps clipped accurately to Bars 1, 2, and 3
    let w1_rx = ox + 51.66 * sc; let w1_ry = oy + 17.12 * sc;
    let w1_mx = ox + 46.50 * sc; let w1_my = oy + 19.30 * sc;
    let w1_lx = ox + 42.12 * sc; let w1_ly = oy + 21.09 * sc;
    canvas_tri(c, b1_0x, b1_0y, b1_1x, b1_1y, w1_rx, w1_ry, blue);
    canvas_tri(c, b1_0x, b1_0y, w1_rx, w1_ry, w1_mx, w1_my, blue);
    canvas_tri(c, b1_0x, b1_0y, w1_mx, w1_my, w1_lx, w1_ly, blue);
    canvas_tri(c, b1_0x, b1_0y, w1_lx, w1_ly, b1_4x, b1_4y, blue);
    canvas_tri(c, b1_0x, b1_0y, b1_4x, b1_4y, b1_5x, b1_5y, blue);

    let w2_tx = ox + 60.20 * sc; let w2_ty = oy + 12.80 * sc;
    let w2_rx = ox + 67.73 * sc; let w2_ry = oy + 16.17 * sc;
    let w2_mx = ox + 63.00 * sc; let w2_my = oy + 16.20 * sc;
    let w2_lx = ox + 60.20 * sc; let w2_ly = oy + 19.80 * sc;
    canvas_tri(c, b2_0x, b2_0y, w2_tx, w2_ty, w2_lx, w2_ly, blue);
    canvas_tri(c, b2_0x, b2_0y, w2_lx, w2_ly, b2_4x, b2_4y, blue);
    canvas_tri(c, w2_tx, w2_ty, b2_1x, b2_1y, w2_rx, w2_ry, blue);
    canvas_tri(c, w2_tx, w2_ty, w2_rx, w2_ry, w2_mx, w2_my, blue);
    canvas_tri(c, w2_tx, w2_ty, w2_mx, w2_my, w2_lx, w2_ly, blue);

    let w3_tx = ox + 77.00 * sc; let w3_ty = oy + 12.80 * sc;
    let w3_rx = ox + 81.92 * sc; let w3_ry = oy + 14.55 * sc;
    let w3_mx = ox + 77.00 * sc; let w3_my = oy + 13.88 * sc;
    let w3_lx = ox + 73.78 * sc; let w3_ly = oy + 15.37 * sc;
    canvas_tri(c, b3_0x, b3_0y, w3_tx, w3_ty, w3_mx, w3_my, blue);
    canvas_tri(c, b3_0x, b3_0y, w3_mx, w3_my, w3_lx, w3_ly, blue);
    canvas_tri(c, w3_tx, w3_ty, b3_1x, b3_1y, w3_rx, w3_ry, blue);
    canvas_tri(c, w3_tx, w3_ty, w3_rx, w3_ry, w3_mx, w3_my, blue);
}

// ── Native GPU Renderer Implementation (Metal / Vulkan / D3D12) ──────────────

struct ViewportU { viewport: float4 }
struct QuadU {
    rect:         float4,
    radii:        float4,
    fill:         float4,
    fill_end:     float4,
    border_color: float4,
    border_w:     float4,
    extra:        float4,
}
struct ShadowU {
    rect:   float4,
    radii:  float4,
    color:  float4,
    params: float4,
}
struct GlowU {
    bounds: float4,
    color:  float4,
}
struct UnitVert { pos: float2 }
struct GlyphVert {
    pos:   float2,
    uv:    float2,
    color: float4,
}

struct FontSlot {
    font:    ui::Font = ui::Font { id: 0 },
    size_px: f32 = 12.0,
    ascent:  f32 = 10.0,
    weight:  FontWeight = FontWeight.Regular,
    mono:    bool = false,
}

root struct KtGpuRenderer {
    initialized:    bool = false,
    quad_pipe:      gfx::Pipeline = gfx::Pipeline { id: 0 },
    shadow_pipe:    gfx::Pipeline = gfx::Pipeline { id: 0 },
    glow_pipe:      gfx::Pipeline = gfx::Pipeline { id: 0 },
    tri_pipe:       gfx::Pipeline = gfx::Pipeline { id: 0 },
    glyph_pipe:     gfx::Pipeline = gfx::Pipeline { id: 0 },
    unit_vb:        gfx::Buffer = gfx::Buffer { id: 0 },
    linear_sampler: gfx::Sampler = gfx::Sampler { id: 0 },
    atlas:          ui::FontAtlas = ui::FontAtlas { id: 0 },
    atlas_tex:      gfx::Texture = gfx::Texture { id: 0 },
    atlas_scale:    f32 = 1.0,
    fonts:          FontSlot[>..] = [],
    cjk_fonts:      FontSlot[>..] = [],
    tri_vb:         gfx::Buffer = gfx::Buffer { id: 0 },
    tri_vb_cap:     i64 = 0,
    glyph_vb:       gfx::Buffer = gfx::Buffer { id: 0 },
    glyph_vb_cap:   i64 = 0,
    rasters:         gfx::Texture[>..] = [],
    raster_sizes:    int2[>..] = [],
    raster_versions: u64[>..] = [],
    // Persistent per-frame scratch buffers (zero heap allocations after warm-up)
    scratch_gverts:  GlyphVert[>..] = [],
    scratch_tranges: int2[>..] = [],
    scratch_clips:   ClipRect[>..] = [],
}

fn gpu_init(r: KtGpuRenderer&, scale: f32 = 1.0) -> bool {
    let quad_vs = embed_shader("vert", """
        layout(location = 0) in vec2 a_uv;
        layout(set = 1, binding = 0) uniform Viewport { vec4 u_vp; };
        layout(set = 1, binding = 1) uniform QuadParams {
            vec4 u_rect;
            vec4 u_radii;
            vec4 u_fill;
            vec4 u_fill_end;
            vec4 u_border_color;
            vec4 u_border_w;
            vec4 u_extra;
        };
        layout(location = 0) out vec2 v_local;
        void main() {
            vec2 pad_pos = u_rect.xy - vec2(1.0) + a_uv * (u_rect.zw + vec2(2.0));
            v_local = pad_pos - u_rect.xy;
            vec2 ndc = vec2((pad_pos.x / u_vp.x) * 2.0 - 1.0, 1.0 - (pad_pos.y / u_vp.y) * 2.0);
            gl_Position = vec4(ndc, 0.0, 1.0);
        }
    """);

    let quad_fs = embed_shader("frag", """
        layout(location = 0) in vec2 v_local;
        layout(set = 3, binding = 0) uniform QuadParams {
            vec4 u_rect;
            vec4 u_radii;
            vec4 u_fill;
            vec4 u_fill_end;
            vec4 u_border_color;
            vec4 u_border_w;
            vec4 u_extra;
        };
        layout(location = 0) out vec4 o_color;
        float rbox_sdf(vec2 p, vec2 b, vec4 r) {
            vec2 rr = (p.x > 0.0) ? vec2(r.y, r.z) : vec2(r.x, r.w);
            float rad = (p.y > 0.0) ? rr.y : rr.x;
            vec2 q = abs(p) - b + vec2(rad);
            return min(max(q.x, q.y), 0.0) + length(max(q, vec2(0.0))) - rad;
        }
        void main() {
            vec2 half_sz = u_rect.zw * 0.5;
            float dist = rbox_sdf(v_local - half_sz, half_sz, u_radii);
            float aa = max(fwidth(dist) * 0.65, 0.35);
            float outer_alpha = 1.0 - smoothstep(-aa, aa, dist);
            if (outer_alpha <= 0.001) { discard; }
            vec4 fill_c = u_fill;
            if (u_extra.y > 0.5) {
                float ang = u_extra.z;
                vec2 dir = vec2(cos(ang), sin(ang));
                vec2 uv = clamp(v_local / max(u_rect.zw, vec2(1.0)), 0.0, 1.0) - vec2(0.5);
                float t = clamp(dot(uv, dir) + 0.5, 0.0, 1.0);
                fill_c = mix(u_fill, u_fill_end, t);
            }
            vec4 col = fill_c;
            float max_bw = max(max(u_border_w.x, u_border_w.y), max(u_border_w.z, u_border_w.w));
            if (max_bw > 0.001 && u_border_color.a > 0.001) {
                vec2 imin = vec2(u_border_w.w, u_border_w.x);
                vec2 imax = u_rect.zw - vec2(u_border_w.y, u_border_w.z);
                vec2 isz = max(imax - imin, vec2(0.0));
                vec2 icen = (imin + imax) * 0.5;
                vec4 ir = max(u_radii - vec4(max_bw), vec4(0.0));
                float idist = rbox_sdf(v_local - icen, isz * 0.5, ir);
                float bmix = smoothstep(-aa, aa, idist);
                float ba = u_border_color.a * bmix;
                float fa = fill_c.a * (1.0 - ba);
                float oa = ba + fa;
                col = oa > 0.0001 ? vec4((u_border_color.rgb * ba + fill_c.rgb * fa) / oa, oa) : vec4(0.0);
            }
            o_color = vec4(col.rgb, col.a * outer_alpha * u_extra.x);
        }
    """);

    let shadow_vs = embed_shader("vert", """
        layout(location = 0) in vec2 a_uv;
        layout(set = 1, binding = 0) uniform Viewport { vec4 u_vp; };
        layout(set = 1, binding = 1) uniform ShadowParams {
            vec4 u_rect; vec4 u_radii; vec4 u_color; vec4 u_params;
        };
        layout(location = 0) out vec2 v_world;
        void main() {
            float margin = u_params.z * 2.5 + abs(u_params.w) + 2.0;
            vec2 origin = u_rect.xy + u_params.xy - vec2(margin);
            vec2 extent = u_rect.zw + vec2(margin * 2.0);
            vec2 pos = origin + a_uv * extent;
            v_world = pos;
            vec2 ndc = vec2((pos.x / u_vp.x) * 2.0 - 1.0, 1.0 - (pos.y / u_vp.y) * 2.0);
            gl_Position = vec4(ndc, 0.0, 1.0);
        }
    """);

    let shadow_fs = embed_shader("frag", """
        layout(location = 0) in vec2 v_world;
        layout(set = 3, binding = 0) uniform ShadowParams {
            vec4 u_rect; vec4 u_radii; vec4 u_color; vec4 u_params;
        };
        layout(location = 0) out vec4 o_color;
        float rbox_sdf(vec2 p, vec2 b, vec4 r) {
            vec2 rr = (p.x > 0.0) ? vec2(r.y, r.z) : vec2(r.x, r.w);
            float rad = (p.y > 0.0) ? rr.y : rr.x;
            vec2 q = abs(p) - b + vec2(rad);
            return min(max(q.x, q.y), 0.0) + length(max(q, vec2(0.0))) - rad;
        }
        void main() {
            vec2 center = u_rect.xy + u_params.xy + u_rect.zw * 0.5;
            vec2 half_sz = max(u_rect.zw * 0.5 + vec2(u_params.w), vec2(0.5));
            float dist = rbox_sdf(v_world - center, half_sz, u_radii);
            float sigma = max(u_params.z * 0.5, 0.5);
            float a = 1.0 - smoothstep(-sigma, sigma * 2.2, dist);
            a = a * a;
            if (a <= 0.001) { discard; }
            o_color = vec4(u_color.rgb, u_color.a * a);
        }
    """);

    let glow_vs = embed_shader("vert", """
        layout(location = 0) in vec2 a_uv;
        layout(set = 1, binding = 0) uniform Viewport { vec4 u_vp; };
        layout(set = 1, binding = 1) uniform GlowParams { vec4 u_bounds; vec4 u_color; };
        layout(location = 0) out vec2 v_norm;
        void main() {
            v_norm = a_uv * 2.0 - vec2(1.0);
            vec2 pos = u_bounds.xy + v_norm * u_bounds.zw;
            vec2 ndc = vec2((pos.x / u_vp.x) * 2.0 - 1.0, 1.0 - (pos.y / u_vp.y) * 2.0);
            gl_Position = vec4(ndc, 0.0, 1.0);
        }
    """);

    let glow_fs = embed_shader("frag", """
        layout(location = 0) in vec2 v_norm;
        layout(set = 3, binding = 0) uniform GlowParams { vec4 u_bounds; vec4 u_color; };
        layout(location = 0) out vec4 o_color;
        void main() {
            float d2 = dot(v_norm, v_norm);
            if (d2 >= 1.0) { discard; }
            float a = u_color.a * exp(-3.6 * d2) * (1.0 - smoothstep(0.7, 1.0, sqrt(d2)));
            if (a <= 0.001) { discard; }
            o_color = vec4(u_color.rgb, a);
        }
    """);

    let tri_vs = embed_shader("vert", """
        layout(location = 0) in vec2 a_pos;
        layout(location = 1) in vec2 a_aa;
        layout(location = 2) in vec4 a_color;
        layout(set = 1, binding = 0) uniform Viewport { vec4 u_vp; };
        layout(location = 0) out vec2 v_aa;
        layout(location = 1) out vec4 v_color;
        void main() {
            v_aa = a_aa;
            v_color = a_color;
            vec2 ndc = vec2((a_pos.x / u_vp.x) * 2.0 - 1.0, 1.0 - (a_pos.y / u_vp.y) * 2.0);
            gl_Position = vec4(ndc, 0.0, 1.0);
        }
    """);

    let tri_fs = embed_shader("frag", """
        layout(location = 0) in vec2 v_aa;
        layout(location = 1) in vec4 v_color;
        layout(location = 0) out vec4 o_color;
        void main() {
            if (v_aa.y < 0.0) { o_color = v_color; return; }
            float aa = max(fwidth(v_aa.x), 1e-4);
            float cov = clamp((v_aa.y - abs(v_aa.x)) / aa + 0.5, 0.0, 1.0);
            if (cov <= 0.002) { discard; }
            o_color = vec4(v_color.rgb, v_color.a * cov);
        }
    """);

    let glyph_vs = embed_shader("vert", """
        layout(location = 0) in vec2 a_pos;
        layout(location = 1) in vec2 a_uv;
        layout(location = 2) in vec4 a_color;
        layout(set = 1, binding = 0) uniform Viewport { vec4 u_vp; };
        layout(location = 0) out vec2 v_uv;
        layout(location = 1) out vec4 v_color;
        void main() {
            v_uv = a_uv;
            v_color = a_color;
            vec2 ndc = vec2((a_pos.x / u_vp.x) * 2.0 - 1.0, 1.0 - (a_pos.y / u_vp.y) * 2.0);
            gl_Position = vec4(ndc, 0.0, 1.0);
        }
    """);

    let glyph_fs = embed_shader("frag", """
        layout(location = 0) in vec2 v_uv;
        layout(location = 1) in vec4 v_color;
        layout(set = 2, binding = 0) uniform sampler2D u_atlas;
        layout(location = 0) out vec4 o_color;
        void main() {
            vec4 tex = texture(u_atlas, v_uv);
            float alpha = tex.a * v_color.a;
            if (alpha <= 0.002) { discard; }
            o_color = vec4(v_color.r < 0.0 ? tex.rgb : v_color.rgb, alpha);
        }
    """);

    let desc = gfx::PipelineDesc {
        primitive: gfx::TRIANGLES,
        cull:      gfx::CULL_NONE,
        blend:     gfx::BLEND_ALPHA,
        ..
    };

    r.quad_pipe   = gfx::pipeline(quad_vs, quad_fs, desc);
    r.shadow_pipe = gfx::pipeline(shadow_vs, shadow_fs, desc);
    r.glow_pipe   = gfx::pipeline(glow_vs, glow_fs, desc);
    r.tri_pipe    = gfx::pipeline(tri_vs, tri_fs, desc);
    r.glyph_pipe  = gfx::pipeline(glyph_vs, glyph_fs, desc);

    let uvs: UnitVert[6] = [
        UnitVert { pos: float2 { 0.0, 0.0 } }, UnitVert { pos: float2 { 1.0, 0.0 } }, UnitVert { pos: float2 { 1.0, 1.0 } },
        UnitVert { pos: float2 { 0.0, 0.0 } }, UnitVert { pos: float2 { 1.0, 1.0 } }, UnitVert { pos: float2 { 0.0, 1.0 } },
    ];
    r.unit_vb = gfx::vertex_buffer(bytes_of(uvs));
    r.linear_sampler = gfx::sampler(gfx::LINEAR, gfx::CLAMP);

    // Bake Inter (Latin + Latin-1 Supplement + punctuation) + FiraCode Mono + CJK fallback into 1 shared atlas
    r.atlas = ui::create_font_atlas();
    r.atlas_scale = max(1.0, scale);
    r.fonts.clear();
    r.cjk_fonts.clear();

    let latin_ranges: u32[4] = [0x0020, 0x00FF, 0x2013, 0x2026];
    let fcfg = ui::FontConfig {};
    let sizes: f32[7] = [10.0, 11.0, 12.0, 13.0, 14.0, 18.0, 32.0];
    for sz in sizes {
        let fr = ui::add_font_from_memory(r.atlas, FONT_INTER_REGULAR, sz, fcfg, latin_ranges[..]);
        r.fonts.push(FontSlot { font: fr, size_px: sz, weight: FontWeight.Regular, mono: false, .. });
        let fm = ui::add_font_from_memory(r.atlas, FONT_INTER_MEDIUM, sz, fcfg, latin_ranges[..]);
        r.fonts.push(FontSlot { font: fm, size_px: sz, weight: FontWeight.Medium, mono: false, .. });
        let fs = ui::add_font_from_memory(r.atlas, FONT_INTER_SEMIBOLD, sz, fcfg, latin_ranges[..]);
        r.fonts.push(FontSlot { font: fs, size_px: sz, weight: FontWeight.SemiBold, mono: false, .. });
        let fb = ui::add_font_from_memory(r.atlas, FONT_INTER_BOLD, sz, fcfg, latin_ranges[..]);
        r.fonts.push(FontSlot { font: fb, size_px: sz, weight: FontWeight.Bold, mono: false, .. });
    }
    let msizes: f32[4] = [10.0, 11.0, 12.0, 13.0];
    for msz in msizes {
        let fm = ui::add_font_from_memory(r.atlas, FONT_FIRA_MONO, msz);
        r.fonts.push(FontSlot { font: fm, size_px: msz, weight: FontWeight.Regular, mono: true, .. });
    }

    // Probe cross-platform system Unicode/CJK TrueType font for zh-Hans, zh-Hant, ja, ko glyphs
    let cjk_candidates: (const u8[:])[6] = [
        "/System/Library/Fonts/Supplemental/Arial Unicode.ttf",
        "/System/Library/Fonts/STHeiti Medium.ttc",
        "/System/Library/Fonts/Hiragino Sans GB.ttc",
        "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
        "/usr/share/fonts/truetype/noto/NotoSansCJK-Regular.ttc",
        "C:/Windows/Fonts/msyh.ttc",
    ];
    var cjk_path_idx: i64 = -1;
    for ci in 0..6 {
        if file_exists(cjk_candidates[ci]) {
            cjk_path_idx = ci;
            break;
        }
    }
    if cjk_path_idx >= 0 {
        var cjk_ranges: u32[>..] = [];
        kt_i18n::collect_cjk_ranges(cjk_ranges);
        if cjk_ranges.len >= 2 {
            let csizes: f32[3] = [11.0, 12.5, 15.0];
            for csz in csizes {
                let cf = ui::add_font_from_file(r.atlas, cjk_candidates[cjk_path_idx], csz, fcfg, cjk_ranges[..]);
                if cf.id != 0 {
                    r.cjk_fonts.push(FontSlot { font: cf, size_px: csz, weight: FontWeight.Regular, mono: false, .. });
                }
            }
        }
    }

    if !ui::bake(r.atlas, r.atlas_scale) { return false; }
    for fi in 0..r.fonts.len {
        r.fonts[fi].ascent = ui::info(r.fonts[fi].font).ascent;
    }
    for ci in 0..r.cjk_fonts.len {
        r.cjk_fonts[ci].ascent = ui::info(r.cjk_fonts[ci].font).ascent;
    }
    let asz = ui::atlas_size(r.atlas);
    let apx = ui::atlas_pixels(r.atlas);
    r.atlas_tex = gfx::texture2d(asz.x, asz.y, gfx::RGBA8, gfx::SAMPLED);
    gfx::update_texture(r.atlas_tex, apx);
    r.initialized = true;
    true
}

fn gpu_destroy(r: KtGpuRenderer&) {
    if !r.initialized { return; }
    if r.tri_vb.id != 0 { gfx::release(r.tri_vb); r.tri_vb = gfx::Buffer { id: 0 }; }
    if r.glyph_vb.id != 0 { gfx::release(r.glyph_vb); r.glyph_vb = gfx::Buffer { id: 0 }; }
    for tx in r.rasters { if tx.id != 0 { gfx::release(tx); } }
    r.rasters.clear();
    r.raster_sizes.clear();
    if r.atlas_tex.id != 0 { gfx::release(r.atlas_tex); r.atlas_tex = gfx::Texture { id: 0 }; }
    if r.atlas.id != 0 { ui::destroy(r.atlas); r.atlas = ui::FontAtlas { id: 0 }; }
    if r.unit_vb.id != 0 { gfx::release(r.unit_vb); }
    if r.linear_sampler.id != 0 { gfx::release(r.linear_sampler); }
    if r.quad_pipe.id != 0 { gfx::release(r.quad_pipe); }
    if r.shadow_pipe.id != 0 { gfx::release(r.shadow_pipe); }
    if r.glow_pipe.id != 0 { gfx::release(r.glow_pipe); }
    if r.tri_pipe.id != 0 { gfx::release(r.tri_pipe); }
    if r.glyph_pipe.id != 0 { gfx::release(r.glyph_pipe); }
    r.initialized = false;
}

fn pick_font(r: const KtGpuRenderer&, size: f32, weight: FontWeight, mono: bool) -> ui::Font, f32, f32 {
    // O(1) direct index into baked font slots: 7 Inter sizes × 4 weights (0..27) + 4 Mono sizes (28..31)
    var idx: i64 = 0;
    if mono {
        let m_i: i64 = if size < 10.5 { 0 } else if size < 11.5 { 1 } else if size < 12.5 { 2 } else { 3 };
        idx = 28 + m_i;
    } else {
        let s_i: i64 = if size < 10.5 { 0 }
                       else if size < 11.5 { 1 }
                       else if size < 12.5 { 2 }
                       else if size < 13.5 { 3 }
                       else if size < 16.0 { 4 }
                       else if size < 25.0 { 5 }
                       else { 6 };
        let w_i: i64 = match weight { Regular => 0, Medium => 1, SemiBold => 2, Bold => 3 };
        idx = s_i * 4 + w_i;
    }
    if idx >= r.fonts.len { idx = 0; }
    let ch = r.fonts[idx];
    var sc = size / max(1.0, ch.size_px);
    if mono { sc *= 1.08; }
    return ch.font, sc, ch.ascent;
}

fn pick_cjk_font(r: const KtGpuRenderer&, size: f32) -> ui::Font, f32, f32 {
    if r.cjk_fonts.len == 0 { return ui::Font { id: 0 }, 1.0, 10.0; }
    var idx: i64 = if size < 11.75 { 0 } else if size < 13.75 { 1 } else { 2 };
    if idx >= r.cjk_fonts.len { idx = r.cjk_fonts.len - 1; }
    let ch = r.cjk_fonts[idx];
    return ch.font, size / max(1.0, ch.size_px), ch.ascent;
}

fn measure_text_px(r: const KtGpuRenderer&, text: const u8[:], size: f32, weight: FontWeight, mono: bool) -> f32 {
    if !r.initialized || text.len == 0 {
        return kt_i18n::visual_text_width(text, size);
    }
    let font, fscale, _ = pick_font(r, size, weight, mono);
    let has_cjk = r.cjk_fonts.len > 0;
    let cfont, cscale, _ = pick_cjk_font(r, size);
    var w: f32 = 0.0;
    var i: i64 = 0;
    while i < text.len {
        let cp, step = kt_i18n::decode_utf8(text, i);
        let g, ok = ui::find_glyph(font, cp);
        if ok {
            w += g.xadvance * fscale;
        } else if has_cjk {
            let cg, cok = ui::find_glyph(cfont, cp);
            if cok { w += cg.xadvance * cscale; }
            else { w += size * 0.55; }
        } else {
            w += size * 0.55;
        }
        i += step;
    }
    w
}

fn ensure_tri_vb(r: KtGpuRenderer&, verts: const TriVert[:]) {
    if verts.len == 0 { return; }
    let raw = bytes_of(verts);
    if raw.len > r.tri_vb_cap {
        if r.tri_vb.id != 0 { gfx::release(r.tri_vb); }
        let cap = max(raw.len, max(16384, r.tri_vb_cap * 2));
        r.tri_vb = gfx::buffer(gfx::BUFFER_VERTEX, cap, raw);
        r.tri_vb_cap = cap;
    } else {
        gfx::update_buffer(r.tri_vb, 0, raw);
    }
}

fn ensure_glyph_vb(r: KtGpuRenderer&, verts: const GlyphVert[:]) {
    if verts.len == 0 { return; }
    let raw = bytes_of(verts);
    if raw.len > r.glyph_vb_cap {
        if r.glyph_vb.id != 0 { gfx::release(r.glyph_vb); }
        let cap = max(raw.len, max(16384, r.glyph_vb_cap * 2));
        r.glyph_vb = gfx::buffer(gfx::BUFFER_VERTEX, cap, raw);
        r.glyph_vb_cap = cap;
    } else {
        gfx::update_buffer(r.glyph_vb, 0, raw);
    }
}

fn intersect_clip(a: ClipRect, b: ClipRect) -> ClipRect {
    let x0 = max(a.x, b.x);
    let y0 = max(a.y, b.y);
    let x1 = min(a.x + a.w, b.x + b.w);
    let y1 = min(a.y + a.h, b.y + b.h);
    ClipRect { x: x0, y: y0, w: max(0.0, x1 - x0), h: max(0.0, y1 - y0) }
}

// Quantize both nested clips and restored parent clips the same way.
fn set_scissor(rect: ClipRect, sx: f32, sy: f32) {
    gfx::scissor(
        floor(max(0.0, rect.x * sx)) as i64,
        floor(max(0.0, rect.y * sy)) as i64,
        floor(max(1.0, rect.w * sx)) as i64,
        floor(max(1.0, rect.h * sy)) as i64,
    );
}

fn gpu_render(r: KtGpuRenderer&, c: const KtCanvas&) {
    let sc = gfx::screen_size();
    gpu_render_to(r, c, gfx::screen(), sc.x, sc.y);
}

fn gpu_render_to(r: KtGpuRenderer&, c: const KtCanvas&, target: gfx::Texture, target_px_w: i32, target_px_h: i32) {
    if !r.initialized || target.id == 0 || target_px_w <= 0 || target_px_h <= 0 { return; }
    let sx = target_px_w / max(1.0, c.viewport_w);
    let sy = target_px_h / max(1.0, c.viewport_h);

    // Reuse persistent scratch buffers (zero heap allocations per frame)
    r.scratch_gverts.clear();
    r.scratch_tranges.clear();
    for ti in 0..c.texts.len {
        let cmd = c.texts[ti];
        let start_v = r.scratch_gverts.len as i32;
        let raw = c.text_bytes[cmd.start..(cmd.start + cmd.len)];
        let font, fscale, fascent = pick_font(r, cmd.size, cmd.weight, cmd.mono);
        let has_cjk = r.cjk_fonts.len > 0;
        let cfont, cscale, cascent = pick_cjk_font(r, cmd.size);
        let cjk_dy = fascent * fscale - cascent * cscale;
        let c4 = kt_theme::to_f4(cmd.color);
        let pen_y = cmd.y;

        // Single-pass UTF-8 glyph quad emission (Inter + CJK fallback share 1 atlas texture -> 1 draw call!)
        var rel_x: f32 = 0.0;
        var bi: i64 = 0;
        while bi < raw.len {
            let cp, step = kt_i18n::decode_utf8(raw, bi);
            let g, ok = ui::find_glyph(font, cp);
            if ok {
                if g.w > 0.0 && g.h > 0.0 {
                    let x0 = rel_x + g.x0 * fscale;
                    let y0 = pen_y + g.y0 * fscale;
                    let x1 = rel_x + g.x1 * fscale;
                    let y1 = pen_y + g.y1 * fscale;
                    r.scratch_gverts.push(GlyphVert { pos: float2 { x0, y0 }, uv: float2 { g.u0, g.v0 }, color: c4 });
                    r.scratch_gverts.push(GlyphVert { pos: float2 { x1, y0 }, uv: float2 { g.u1, g.v0 }, color: c4 });
                    r.scratch_gverts.push(GlyphVert { pos: float2 { x1, y1 }, uv: float2 { g.u1, g.v1 }, color: c4 });
                    r.scratch_gverts.push(GlyphVert { pos: float2 { x0, y0 }, uv: float2 { g.u0, g.v0 }, color: c4 });
                    r.scratch_gverts.push(GlyphVert { pos: float2 { x1, y1 }, uv: float2 { g.u1, g.v1 }, color: c4 });
                    r.scratch_gverts.push(GlyphVert { pos: float2 { x0, y1 }, uv: float2 { g.u0, g.v1 }, color: c4 });
                }
                rel_x += g.xadvance * fscale;
            } else if has_cjk {
                let cg, cok = ui::find_glyph(cfont, cp);
                if cok {
                    if cg.w > 0.0 && cg.h > 0.0 {
                        let x0 = rel_x + cg.x0 * cscale;
                        let y0 = pen_y + cjk_dy + cg.y0 * cscale;
                        let x1 = rel_x + cg.x1 * cscale;
                        let y1 = pen_y + cjk_dy + cg.y1 * cscale;
                        r.scratch_gverts.push(GlyphVert { pos: float2 { x0, y0 }, uv: float2 { cg.u0, cg.v0 }, color: c4 });
                        r.scratch_gverts.push(GlyphVert { pos: float2 { x1, y0 }, uv: float2 { cg.u1, cg.v0 }, color: c4 });
                        r.scratch_gverts.push(GlyphVert { pos: float2 { x1, y1 }, uv: float2 { cg.u1, cg.v1 }, color: c4 });
                        r.scratch_gverts.push(GlyphVert { pos: float2 { x0, y0 }, uv: float2 { cg.u0, cg.v0 }, color: c4 });
                        r.scratch_gverts.push(GlyphVert { pos: float2 { x1, y1 }, uv: float2 { cg.u1, cg.v1 }, color: c4 });
                        r.scratch_gverts.push(GlyphVert { pos: float2 { x0, y1 }, uv: float2 { cg.u0, cg.v1 }, color: c4 });
                    }
                    rel_x += cg.xadvance * cscale;
                } else {
                    rel_x += cmd.size * 0.55;
                }
            } else {
                rel_x += cmd.size * 0.55;
            }
            bi += step;
        }
        let tw = rel_x;
        var base_x = cmd.x;
        if cmd.max_w > 0.0 {
            match cmd.align {
                Center => { base_x = cmd.x + max(0.0, (cmd.max_w - tw) * 0.5); },
                Right  => { base_x = cmd.x + max(0.0, cmd.max_w - tw); },
                Left   => {},
            }
        } else {
            match cmd.align {
                Center => { base_x = cmd.x - tw * 0.5; },
                Right  => { base_x = cmd.x - tw; },
                Left   => {},
            }
        }
        let end_v = r.scratch_gverts.len as i32;
        if base_x != 0.0 {
            for vi in (start_v as i64)..(end_v as i64) {
                r.scratch_gverts[vi].pos.x += base_x;
            }
        }
        r.scratch_tranges.push(int2 { start_v, end_v - start_v });
    }

    let raster_start = r.scratch_gverts.len as i32;
    for ri in 0..c.rasters.len {
        let rc = c.rasters[ri];
        if ri >= r.rasters.len {
            r.rasters.push(gfx::Texture { id: 0 });
            r.raster_sizes.push(int2 { 0, 0 });
            r.raster_versions.push(0);
        }
        let recreated = r.raster_sizes[ri].x != rc.tex_w || r.raster_sizes[ri].y != rc.tex_h || r.rasters[ri].id == 0;
        if recreated {
            if r.rasters[ri].id != 0 { gfx::release(r.rasters[ri]); }
            r.rasters[ri] = gfx::texture2d(rc.tex_w, rc.tex_h, gfx::RGBA8, gfx::SAMPLED);
            r.raster_sizes[ri] = int2 { rc.tex_w, rc.tex_h };
            r.raster_versions[ri] = 0;
        }
        if recreated || rc.version == 0 || rc.version != r.raster_versions[ri] {
            let sz = (rc.tex_w as i64) * (rc.tex_h) * 4;
            gfx::update_texture(r.rasters[ri], c.raster_bytes[rc.offset..(rc.offset + sz)]);
            r.raster_versions[ri] = rc.version;
        }
        let xs: f32[6] = [0.0, 1.0, 1.0, 0.0, 1.0, 0.0];
        let ys: f32[6] = [0.0, 0.0, 1.0, 0.0, 1.0, 1.0];
        for j in 0..6 {
            r.scratch_gverts.push(GlyphVert {
                pos:   float2 { rc.x + rc.w * xs[j], rc.y + rc.h * ys[j] },
                uv:    float2 { xs[j], ys[j] },
                color: float4 { -1.0, 0.0, 0.0, rc.opacity },
            });
        }
    }

    ensure_tri_vb(r, c.tri_verts[..]);
    ensure_glyph_vb(r, r.scratch_gverts[..]);

    let clr = kt_theme::to_f4(c.clear_color);
    guard gfx::begin_pass(target, gfx::Texture { id: 0 }, float4 { clr.x, clr.y, clr.z, 1.0 }) else {
        return;
    }

    let vp = ViewportU { viewport: float4 { c.viewport_w, c.viewport_h, sx, 0.0 } };
    r.scratch_clips.clear();
    r.scratch_clips.push(ClipRect { x: 0.0, y: 0.0, w: c.viewport_w, h: c.viewport_h });

    // Track bound pipeline to skip redundant GPU state changes & coalesce consecutive Text draws!
    var bound_pipe: i32 = 0; // 1:shadow, 2:glow, 3:quad, 4:tri, 5:glyph_atlas, 6:glyph_raster
    var oi: i64 = 0;
    while oi < c.ops.len {
        let op = c.ops[oi];
        match op.kind {
            ClipPush => {
                let cur = r.scratch_clips[r.scratch_clips.len - 1];
                let nxt = intersect_clip(cur, op.clip);
                r.scratch_clips.push(nxt);
                set_scissor(nxt, sx, sy);
            },
            ClipPop => {
                if r.scratch_clips.len > 1 { r.scratch_clips.resize(r.scratch_clips.len - 1); }
                let cur = r.scratch_clips[r.scratch_clips.len - 1];
                set_scissor(cur, sx, sy);
            },
            Shadow => {
                let sh = c.shadows[op.index];
                let su = ShadowU {
                    rect:   float4 { sh.x, sh.y, sh.w, sh.h },
                    radii:  float4 { sh.radius, sh.radius, sh.radius, sh.radius },
                    color:  kt_theme::to_f4(sh.color),
                    params: float4 { sh.ox, sh.oy, sh.blur, sh.spread },
                };
                if bound_pipe != 1 {
                    gfx::bind(r.shadow_pipe);
                    gfx::bind_vertex_buffer(r.unit_vb);
                    gfx::uniforms(gfx::VERTEX, 0, vp);
                    bound_pipe = 1;
                }
                gfx::uniforms(gfx::VERTEX, 1, su);
                gfx::uniforms(gfx::FRAGMENT, 0, su);
                gfx::draw(6);
            },
            Glow => {
                let gl = c.glows[op.index];
                let gu = GlowU {
                    bounds: float4 { gl.cx, gl.cy, gl.rx, gl.ry },
                    color:  kt_theme::to_f4(gl.color),
                };
                if bound_pipe != 2 {
                    gfx::bind(r.glow_pipe);
                    gfx::bind_vertex_buffer(r.unit_vb);
                    gfx::uniforms(gfx::VERTEX, 0, vp);
                    bound_pipe = 2;
                }
                gfx::uniforms(gfx::VERTEX, 1, gu);
                gfx::uniforms(gfx::FRAGMENT, 0, gu);
                gfx::draw(6);
            },
            Quad => {
                let q = c.quads[op.index];
                let qu = QuadU {
                    rect:         float4 { q.x, q.y, q.w, q.h },
                    radii:        float4 { q.r_tl, q.r_tr, q.r_br, q.r_bl },
                    fill:         kt_theme::to_f4(q.fill),
                    fill_end:     kt_theme::to_f4(q.fill_end),
                    border_color: kt_theme::to_f4(q.border_color),
                    border_w:     float4 { q.bw_top, q.bw_right, q.bw_bottom, q.bw_left },
                    extra:        float4 { q.opacity, if q.has_grad { 1.0 } else { 0.0 }, q.grad_angle, 0.0 },
                };
                if bound_pipe != 3 {
                    gfx::bind(r.quad_pipe);
                    gfx::bind_vertex_buffer(r.unit_vb);
                    gfx::uniforms(gfx::VERTEX, 0, vp);
                    bound_pipe = 3;
                }
                gfx::uniforms(gfx::VERTEX, 1, qu);
                gfx::uniforms(gfx::FRAGMENT, 0, qu);
                gfx::draw(6);
            },
            TriRange => {
                let tr = c.tri_ranges[op.index];
                if tr.count > 0 && r.tri_vb.id != 0 {
                    if bound_pipe != 4 {
                        gfx::bind(r.tri_pipe);
                        gfx::bind_vertex_buffer(r.tri_vb);
                        gfx::uniforms(gfx::VERTEX, 0, vp);
                        bound_pipe = 4;
                    }
                    gfx::draw(tr.count, 1, tr.first, 0);
                }
            },
            Text => {
                // Coalesce consecutive contiguous Text ops into 1 single GPU draw call!
                let first_tr = r.scratch_tranges[op.index];
                let batch_start = first_tr.x;
                var batch_count = first_tr.y;
                while oi + 1 < c.ops.len {
                    let is_next_text = match c.ops[oi + 1].kind { Text => true, _ => false };
                    if !is_next_text { break; }
                    let ntr = r.scratch_tranges[c.ops[oi + 1].index];
                    if ntr.x != batch_start + batch_count { break; }
                    batch_count += ntr.y;
                    oi += 1;
                }
                if batch_count > 0 && r.glyph_vb.id != 0 {
                    if bound_pipe != 5 {
                        gfx::bind(r.glyph_pipe);
                        gfx::bind_vertex_buffer(r.glyph_vb);
                        gfx::bind_texture(gfx::FRAGMENT, 0, r.atlas_tex, r.linear_sampler);
                        gfx::uniforms(gfx::VERTEX, 0, vp);
                        bound_pipe = 5;
                    }
                    gfx::draw(batch_count, 1, batch_start, 0);
                }
            },
            Raster => {
                if op.index < (r.rasters.len as i32) && r.rasters[op.index].id != 0 && r.glyph_vb.id != 0 {
                    gfx::bind(r.glyph_pipe);
                    gfx::bind_vertex_buffer(r.glyph_vb);
                    gfx::bind_texture(gfx::FRAGMENT, 0, r.rasters[op.index], r.linear_sampler);
                    gfx::uniforms(gfx::VERTEX, 0, vp);
                    bound_pipe = 6;
                    gfx::draw(6, 1, raster_start + 6 * op.index, 0);
                }
            },
        }
        oi += 1;
    }

    gfx::end_pass();
}
