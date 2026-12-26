// KTrade UI — Crisp Vector Icon Library (GPU Primitives)
// Matches LuxAlgo/Vela icon set (`src/core/icons.ts` & `packages/vela-ui/src/lib/icons.ts`).

namespace kt_ui;

import std;
import math;
import ktrade_core;
import .gpu_backend;

enum IconId {
    Candles,
    Bars,
    LineChart,
    AreaChart,
    ComparePlus,
    IndicatorsFx,
    Replay,
    Undo,
    Redo,
    LayoutGrid,
    Camera,
    Gear,
    Sun,
    Moon,
    Bell,
    Heatmap,
    Fullscreen,
    Search,
    CloseX,
    ChevronDown,
    ChevronUp,
    ChevronRight,
    ChevronLeft,
    Crosshair,
    TrendLine,
    FibRetrace,
    Patterns,
    Brush,
    TextTool,
    PositionTool,
    MeasureRuler,
    Magnet,
    StayDraw,
    Lock,
    Unlock,
    Eye,
    EyeOff,
    Trash,
    Layers,
    DataWindow,
    Watchlist,
    Play,
    Pause,
    StepFwd,
    StepBack,
    Star,
    StarOutline,
    Check,
    Keyboard,
    MarketLive,
    // Extended Price Style icons
    HollowCandles,
    LineMarkers,
    StepLine,
    BaselineChart,
    ColumnsChart,
    HeikinAshi,
    // Extended Drawing & Annotation icons
    AnchoredText,
    CalloutBubble,
    NoteBubble,
    PriceNote,
    CommentBubble,
    PriceLabelTag,
    Signpost,
    ArrowDiag,
    ArrowUp,
    ArrowDown,
    FlagMark,
    RayLine,
    HLine,
    VLine,
    ParallelChannel,
    Pitchfork,
    OrderBlock,
    GannBox,
    RectShape,
    CircleShape,
    TriangleShape,
    ArcCurve,
    Highlighter,
    ShortPosition,
    DateRange,
    // Extended Menu, Category & Settings icons
    Clock,
    Globe,
    ResetView,
    LogScale,
    VpvrBars,
    CodeScript,
    VolatilityBolt,
    OscWave,
    BandsChannel,
    Palette,
    CompareChart,
}

fn draw_icon(c: kt_gpu::KtCanvas&, id: IconId, cx: f32, cy: f32, sz: f32, col: kt_theme::Rgba) {
    let r = sz * 0.5;
    let s = sz / 16.0; // normalized 16x16 coordinate grid centered at (cx, cy)
    let lw = max(1.25, 1.35 * s);

    match id {
        Candles => {
            // Left hollow/up candle + right filled/down candle
            kt_gpu::canvas_line(c, cx - 3.5 * s, cy - 6.0 * s, cx - 3.5 * s, cy + 6.0 * s, 1.1 * s, col);
            kt_gpu::canvas_fill_rect(c, cx - 5.2 * s, cy - 3.0 * s, 3.4 * s, 6.2 * s, col);
            kt_gpu::canvas_line(c, cx + 3.5 * s, cy - 5.5 * s, cx + 3.5 * s, cy + 6.0 * s, 1.1 * s, col);
            kt_gpu::canvas_stroke_rect(c, cx + 1.8 * s, cy - 2.0 * s, 3.4 * s, 5.2 * s, 1.1 * s, col);
        },
        Bars => {
            kt_gpu::canvas_line(c, cx - 3.5 * s, cy - 5.5 * s, cx - 3.5 * s, cy + 5.5 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 6.0 * s, cy + 1.0 * s, cx - 3.5 * s, cy + 1.0 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 3.5 * s, cy - 2.5 * s, cx - 1.0 * s, cy - 2.5 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 3.5 * s, cy - 5.5 * s, cx + 3.5 * s, cy + 5.5 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 1.0 * s, cy - 2.0 * s, cx + 3.5 * s, cy - 2.0 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 3.5 * s, cy + 2.5 * s, cx + 6.0 * s, cy + 2.5 * s, lw, col);
        },
        LineChart => {
            kt_gpu::canvas_line(c, cx - 6.5 * s, cy + 3.5 * s, cx - 2.0 * s, cy - 1.5 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 2.0 * s, cy - 1.5 * s, cx + 2.0 * s, cy + 1.5 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 2.0 * s, cy + 1.5 * s, cx + 6.5 * s, cy - 4.0 * s, lw, col);
        },
        AreaChart => {
            let fc = kt_theme::with_alpha(col, 0.28);
            kt_gpu::canvas_tri(c, cx - 6.0 * s, cy + 5.0 * s, cx - 1.0 * s, cy - 2.0 * s, cx + 6.0 * s, cy + 5.0 * s, fc);
            kt_gpu::canvas_tri(c, cx - 1.0 * s, cy - 2.0 * s, cx + 6.0 * s, cy - 4.0 * s, cx + 6.0 * s, cy + 5.0 * s, fc);
            kt_gpu::canvas_line(c, cx - 6.0 * s, cy + 4.0 * s, cx - 1.0 * s, cy - 2.0 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 1.0 * s, cy - 2.0 * s, cx + 6.0 * s, cy - 4.0 * s, lw, col);
        },
        ComparePlus => {
            kt_gpu::canvas_stroke_circle(c, cx, cy, 6.2 * s, 1.2 * s, col, 18);
            kt_gpu::canvas_line(c, cx - 3.2 * s, cy, cx + 3.2 * s, cy, 1.3 * s, col);
            kt_gpu::canvas_line(c, cx, cy - 3.2 * s, cx, cy + 3.2 * s, 1.3 * s, col);
        },
        IndicatorsFx => {
            // Smooth sine-like study curve + axis
            kt_gpu::canvas_line(c, cx - 6.0 * s, cy + 4.5 * s, cx + 6.0 * s, cy + 4.5 * s, 1.0 * s, kt_theme::with_alpha(col, 0.5));
            kt_gpu::canvas_line(c, cx - 6.0 * s, cy + 2.0 * s, cx - 2.0 * s, cy - 4.0 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 2.0 * s, cy - 4.0 * s, cx + 2.0 * s, cy + 1.0 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 2.0 * s, cy + 1.0 * s, cx + 6.0 * s, cy - 4.5 * s, lw, col);
            kt_gpu::canvas_circle(c, cx + 6.0 * s, cy - 4.5 * s, 1.6 * s, col, 8);
        },
        Replay => {
            // Double rewind triangles
            kt_gpu::canvas_tri(c, cx - 6.0 * s, cy, cx - 0.5 * s, cy - 4.5 * s, cx - 0.5 * s, cy + 4.5 * s, col);
            kt_gpu::canvas_tri(c, cx + 0.2 * s, cy, cx + 5.7 * s, cy - 4.5 * s, cx + 5.7 * s, cy + 4.5 * s, col);
        },
        Undo => {
            kt_gpu::canvas_line(c, cx - 5.0 * s, cy - 1.0 * s, cx + 3.0 * s, cy - 1.0 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 3.0 * s, cy - 1.0 * s, cx + 5.0 * s, cy + 1.5 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 5.0 * s, cy + 1.5 * s, cx + 3.0 * s, cy + 4.0 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 5.0 * s, cy - 1.0 * s, cx - 1.8 * s, cy - 4.2 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 5.0 * s, cy - 1.0 * s, cx - 1.8 * s, cy + 2.2 * s, lw, col);
        },
        Redo => {
            kt_gpu::canvas_line(c, cx + 5.0 * s, cy - 1.0 * s, cx - 3.0 * s, cy - 1.0 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 3.0 * s, cy - 1.0 * s, cx - 5.0 * s, cy + 1.5 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 5.0 * s, cy + 1.5 * s, cx - 3.0 * s, cy + 4.0 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 5.0 * s, cy - 1.0 * s, cx + 1.8 * s, cy - 4.2 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 5.0 * s, cy - 1.0 * s, cx + 1.8 * s, cy + 2.2 * s, lw, col);
        },
        LayoutGrid => {
            kt_gpu::canvas_stroke_rect(c, cx - 5.5 * s, cy - 5.5 * s, 4.8 * s, 4.8 * s, 1.1 * s, col);
            kt_gpu::canvas_stroke_rect(c, cx + 0.7 * s, cy - 5.5 * s, 4.8 * s, 4.8 * s, 1.1 * s, col);
            kt_gpu::canvas_stroke_rect(c, cx - 5.5 * s, cy + 0.7 * s, 4.8 * s, 4.8 * s, 1.1 * s, col);
            kt_gpu::canvas_stroke_rect(c, cx + 0.7 * s, cy + 0.7 * s, 4.8 * s, 4.8 * s, 1.1 * s, col);
        },
        Camera => {
            kt_gpu::canvas_stroke_rect(c, cx - 6.0 * s, cy - 3.5 * s, 12.0 * s, 8.5 * s, 1.2 * s, col);
            kt_gpu::canvas_fill_rect(c, cx - 2.5 * s, cy - 5.5 * s, 5.0 * s, 2.0 * s, col);
            kt_gpu::canvas_stroke_circle(c, cx, cy + 0.8 * s, 2.4 * s, 1.2 * s, col, 14);
        },
        Gear => {
            kt_gpu::canvas_stroke_circle(c, cx, cy, 4.5 * s, 1.5 * s, col, 16);
            kt_gpu::canvas_stroke_circle(c, cx, cy, 1.8 * s, 1.2 * s, col, 12);
            for k in 0..8 {
                let a = (k as f64) * 0.78539816;
                let x0 = cx + (cos(a) as f32) * 4.5 * s;
                let y0 = cy + (sin(a) as f32) * 4.5 * s;
                let x1 = cx + (cos(a) as f32) * 6.5 * s;
                let y1 = cy + (sin(a) as f32) * 6.5 * s;
                kt_gpu::canvas_line(c, x0, y0, x1, y1, 1.6 * s, col);
            }
        },
        Sun => {
            kt_gpu::canvas_circle(c, cx, cy, 2.8 * s, col, 14);
            for k in 0..8 {
                let a = (k as f64) * 0.78539816;
                kt_gpu::canvas_line(
                    c,
                    cx + (cos(a) as f32) * 4.5 * s, cy + (sin(a) as f32) * 4.5 * s,
                    cx + (cos(a) as f32) * 6.5 * s, cy + (sin(a) as f32) * 6.5 * s,
                    1.3 * s, col
                );
            }
        },
        MarketLive => {
            kt_gpu::canvas_stroke_circle(c, cx, cy, 3.2 * s, 1.25 * s, col, 14);
            for k in 0..8 {
                let a = (k as f64) * 0.78539816;
                kt_gpu::canvas_line(
                    c,
                    cx + (cos(a) as f32) * 4.6 * s, cy + (sin(a) as f32) * 4.6 * s,
                    cx + (cos(a) as f32) * 6.4 * s, cy + (sin(a) as f32) * 6.4 * s,
                    1.2 * s, col
                );
            }
        },
        Moon => {
            kt_gpu::canvas_stroke_circle(c, cx, cy, 5.2 * s, 1.4 * s, col, 18);
            kt_gpu::canvas_circle(c, cx + 2.4 * s, cy - 2.0 * s, 3.6 * s, kt_theme::hex(0x151619), 14);
        },
        Bell => {
            kt_gpu::canvas_stroke_circle(c, cx, cy - 0.5 * s, 4.2 * s, 1.25 * s, col, 16);
            kt_gpu::canvas_line(c, cx - 5.5 * s, cy + 3.5 * s, cx + 5.5 * s, cy + 3.5 * s, 1.3 * s, col);
            kt_gpu::canvas_circle(c, cx, cy + 5.5 * s, 1.3 * s, col, 8);
        },
        Heatmap => {
            // 3x3 heat grid icon
            let c1 = kt_theme::with_alpha(col, 0.35);
            let c2 = kt_theme::with_alpha(col, 0.68);
            kt_gpu::canvas_fill_rect(c, cx - 5.5 * s, cy - 5.5 * s, 3.2 * s, 3.2 * s, c1);
            kt_gpu::canvas_fill_rect(c, cx - 1.6 * s, cy - 5.5 * s, 3.2 * s, 3.2 * s, c2);
            kt_gpu::canvas_fill_rect(c, cx + 2.3 * s, cy - 5.5 * s, 3.2 * s, 3.2 * s, col);
            kt_gpu::canvas_fill_rect(c, cx - 5.5 * s, cy - 1.6 * s, 3.2 * s, 3.2 * s, c2);
            kt_gpu::canvas_fill_rect(c, cx - 1.6 * s, cy - 1.6 * s, 3.2 * s, 3.2 * s, col);
            kt_gpu::canvas_fill_rect(c, cx + 2.3 * s, cy - 1.6 * s, 3.2 * s, 3.2 * s, c2);
            kt_gpu::canvas_fill_rect(c, cx - 5.5 * s, cy + 2.3 * s, 3.2 * s, 3.2 * s, c1);
            kt_gpu::canvas_fill_rect(c, cx - 1.6 * s, cy + 2.3 * s, 3.2 * s, 3.2 * s, c1);
            kt_gpu::canvas_fill_rect(c, cx + 2.3 * s, cy + 2.3 * s, 3.2 * s, 3.2 * s, c2);
        },
        Fullscreen => {
            let d = 5.2 * s; let a = 2.6 * s;
            kt_gpu::canvas_line(c, cx - d, cy - d, cx - d + a, cy - d, lw, col);
            kt_gpu::canvas_line(c, cx - d, cy - d, cx - d, cy - d + a, lw, col);
            kt_gpu::canvas_line(c, cx + d, cy - d, cx + d - a, cy - d, lw, col);
            kt_gpu::canvas_line(c, cx + d, cy - d, cx + d, cy - d + a, lw, col);
            kt_gpu::canvas_line(c, cx - d, cy + d, cx - d + a, cy + d, lw, col);
            kt_gpu::canvas_line(c, cx - d, cy + d, cx - d, cy + d - a, lw, col);
            kt_gpu::canvas_line(c, cx + d, cy + d, cx + d - a, cy + d, lw, col);
            kt_gpu::canvas_line(c, cx + d, cy + d, cx + d, cy + d - a, lw, col);
        },
        Search => {
            kt_gpu::canvas_stroke_circle(c, cx - 1.2 * s, cy - 1.2 * s, 4.2 * s, 1.3 * s, col, 16);
            kt_gpu::canvas_line(c, cx + 1.8 * s, cy + 1.8 * s, cx + 5.8 * s, cy + 5.8 * s, 1.6 * s, col);
        },
        CloseX => {
            kt_gpu::canvas_line(c, cx - 4.2 * s, cy - 4.2 * s, cx + 4.2 * s, cy + 4.2 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 4.2 * s, cy - 4.2 * s, cx - 4.2 * s, cy + 4.2 * s, lw, col);
        },
        ChevronDown => {
            kt_gpu::canvas_line(c, cx - 3.5 * s, cy - 1.5 * s, cx, cy + 2.2 * s, lw, col);
            kt_gpu::canvas_line(c, cx, cy + 2.2 * s, cx + 3.5 * s, cy - 1.5 * s, lw, col);
        },
        ChevronUp => {
            kt_gpu::canvas_line(c, cx - 3.5 * s, cy + 1.8 * s, cx, cy - 2.0 * s, lw, col);
            kt_gpu::canvas_line(c, cx, cy - 2.0 * s, cx + 3.5 * s, cy + 1.8 * s, lw, col);
        },
        ChevronRight => {
            kt_gpu::canvas_line(c, cx - 1.5 * s, cy - 3.2 * s, cx + 2.0 * s, cy, lw, col);
            kt_gpu::canvas_line(c, cx + 2.0 * s, cy, cx - 1.5 * s, cy + 3.2 * s, lw, col);
        },
        ChevronLeft => {
            kt_gpu::canvas_line(c, cx + 1.8 * s, cy - 3.2 * s, cx - 1.8 * s, cy, lw, col);
            kt_gpu::canvas_line(c, cx - 1.8 * s, cy, cx + 1.8 * s, cy + 3.2 * s, lw, col);
        },
        Crosshair => {
            kt_gpu::canvas_line(c, cx - 6.0 * s, cy, cx - 2.0 * s, cy, lw, col);
            kt_gpu::canvas_line(c, cx + 2.0 * s, cy, cx + 6.0 * s, cy, lw, col);
            kt_gpu::canvas_line(c, cx, cy - 6.0 * s, cx, cy - 2.0 * s, lw, col);
            kt_gpu::canvas_line(c, cx, cy + 2.0 * s, cx, cy + 6.0 * s, lw, col);
            kt_gpu::canvas_circle(c, cx, cy, 1.2 * s, col, 8);
        },
        TrendLine => {
            kt_gpu::canvas_line(c, cx - 5.2 * s, cy + 4.8 * s, cx + 5.2 * s, cy - 4.8 * s, lw, col);
            kt_gpu::canvas_circle(c, cx - 5.2 * s, cy + 4.8 * s, 1.8 * s, col, 8);
            kt_gpu::canvas_circle(c, cx + 5.2 * s, cy - 4.8 * s, 1.8 * s, col, 8);
        },
        FibRetrace => {
            kt_gpu::canvas_line(c, cx - 6.0 * s, cy - 4.5 * s, cx + 6.0 * s, cy - 4.5 * s, 1.2 * s, col);
            kt_gpu::canvas_line(c, cx - 6.0 * s, cy - 1.5 * s, cx + 6.0 * s, cy - 1.5 * s, 1.2 * s, col);
            kt_gpu::canvas_line(c, cx - 6.0 * s, cy + 1.5 * s, cx + 6.0 * s, cy + 1.5 * s, 1.2 * s, col);
            kt_gpu::canvas_line(c, cx - 6.0 * s, cy + 4.5 * s, cx + 6.0 * s, cy + 4.5 * s, 1.2 * s, col);
            kt_gpu::canvas_circle(c, cx - 3.5 * s, cy + 4.5 * s, 1.5 * s, col, 8);
            kt_gpu::canvas_circle(c, cx + 3.5 * s, cy - 4.5 * s, 1.5 * s, col, 8);
        },
        Patterns => {
            kt_gpu::canvas_line(c, cx - 6.0 * s, cy + 4.0 * s, cx - 2.5 * s, cy - 4.0 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 2.5 * s, cy - 4.0 * s, cx + 1.0 * s, cy + 2.0 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 1.0 * s, cy + 2.0 * s, cx + 5.5 * s, cy - 3.5 * s, lw, col);
            kt_gpu::canvas_circle(c, cx - 2.5 * s, cy - 4.0 * s, 1.5 * s, col, 8);
            kt_gpu::canvas_circle(c, cx + 1.0 * s, cy + 2.0 * s, 1.5 * s, col, 8);
        },
        Brush => {
            kt_gpu::canvas_line(c, cx - 4.5 * s, cy + 4.5 * s, cx + 4.5 * s, cy - 4.5 * s, 2.2 * s, col);
            kt_gpu::canvas_tri(c, cx - 6.0 * s, cy + 6.0 * s, cx - 5.0 * s, cy + 2.2 * s, cx - 2.2 * s, cy + 5.0 * s, col);
        },
        TextTool => {
            kt_gpu::canvas_line(c, cx - 5.0 * s, cy - 5.0 * s, cx + 5.0 * s, cy - 5.0 * s, 1.6 * s, col);
            kt_gpu::canvas_line(c, cx, cy - 5.0 * s, cx, cy + 5.5 * s, 1.6 * s, col);
            kt_gpu::canvas_line(c, cx - 2.2 * s, cy + 5.5 * s, cx + 2.2 * s, cy + 5.5 * s, 1.3 * s, col);
        },
        PositionTool => {
            // Crisp monochrome long-position ratio outline (uniform across drawing rail & Settings)
            kt_gpu::canvas_fill_rect(c, cx - 5.0 * s, cy - 4.8 * s, 10.0 * s, 4.3 * s, kt_theme::with_alpha(col, 0.26));
            kt_gpu::canvas_stroke_rect(c, cx - 5.2 * s, cy - 5.0 * s, 10.4 * s, 4.5 * s, 1.15 * s, col);
            kt_gpu::canvas_fill_rect(c, cx - 5.0 * s, cy + 0.7 * s, 10.0 * s, 4.1 * s, kt_theme::with_alpha(col, 0.08));
            kt_gpu::canvas_stroke_rect(c, cx - 5.2 * s, cy + 0.5 * s, 10.4 * s, 4.5 * s, 1.15 * s, kt_theme::with_alpha(col, 0.72));
            kt_gpu::canvas_line(c, cx - 6.0 * s, cy, cx + 6.0 * s, cy, 1.3 * s, col);
        },
        MeasureRuler => {
            kt_gpu::canvas_line(c, cx - 5.5 * s, cy + 4.0 * s, cx + 4.0 * s, cy - 5.5 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 2.5 * s, cy + 6.5 * s, cx + 6.5 * s, cy - 2.5 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 5.5 * s, cy + 4.0 * s, cx - 2.5 * s, cy + 6.5 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 4.0 * s, cy - 5.5 * s, cx + 6.5 * s, cy - 2.5 * s, lw, col);
        },
        Magnet => {
            kt_gpu::canvas_line(c, cx - 4.0 * s, cy - 5.0 * s, cx - 4.0 * s, cy + 2.0 * s, 1.8 * s, col);
            kt_gpu::canvas_line(c, cx + 4.0 * s, cy - 5.0 * s, cx + 4.0 * s, cy + 2.0 * s, 1.8 * s, col);
            kt_gpu::canvas_line(c, cx - 4.0 * s, cy + 2.0 * s, cx - 2.0 * s, cy + 5.0 * s, 1.8 * s, col);
            kt_gpu::canvas_line(c, cx - 2.0 * s, cy + 5.0 * s, cx + 2.0 * s, cy + 5.0 * s, 1.8 * s, col);
            kt_gpu::canvas_line(c, cx + 2.0 * s, cy + 5.0 * s, cx + 4.0 * s, cy + 2.0 * s, 1.8 * s, col);
        },
        StayDraw => {
            kt_gpu::canvas_stroke_circle(c, cx, cy, 4.8 * s, 1.3 * s, col, 16);
            kt_gpu::canvas_circle(c, cx, cy, 1.8 * s, col, 8);
        },
        Lock => {
            kt_gpu::canvas_stroke_rect(c, cx - 4.5 * s, cy - 0.5 * s, 9.0 * s, 6.2 * s, 1.25 * s, col);
            kt_gpu::canvas_line(c, cx - 2.8 * s, cy - 0.5 * s, cx - 2.8 * s, cy - 4.2 * s, 1.3 * s, col);
            kt_gpu::canvas_line(c, cx + 2.8 * s, cy - 0.5 * s, cx + 2.8 * s, cy - 4.2 * s, 1.3 * s, col);
            kt_gpu::canvas_line(c, cx - 2.8 * s, cy - 4.2 * s, cx + 2.8 * s, cy - 4.2 * s, 1.3 * s, col);
        },
        Unlock => {
            kt_gpu::canvas_stroke_rect(c, cx - 4.5 * s, cy - 0.5 * s, 9.0 * s, 6.2 * s, 1.25 * s, col);
            kt_gpu::canvas_line(c, cx - 2.8 * s, cy - 0.5 * s, cx - 2.8 * s, cy - 4.2 * s, 1.3 * s, col);
            kt_gpu::canvas_line(c, cx - 2.8 * s, cy - 4.2 * s, cx + 2.8 * s, cy - 4.2 * s, 1.3 * s, col);
        },
        Eye => {
            kt_gpu::canvas_stroke_ellipse(c, cx, cy, 6.0 * s, 3.6 * s, 1.2 * s, col, 18);
            kt_gpu::canvas_circle(c, cx, cy, 1.9 * s, col, 10);
        },
        EyeOff => {
            kt_gpu::canvas_stroke_ellipse(c, cx, cy, 6.0 * s, 3.6 * s, 1.1 * s, kt_theme::with_alpha(col, 0.55), 18);
            kt_gpu::canvas_line(c, cx - 5.5 * s, cy + 4.5 * s, cx + 5.5 * s, cy - 4.5 * s, 1.4 * s, col);
        },
        Trash => {
            kt_gpu::canvas_line(c, cx - 5.5 * s, cy - 3.8 * s, cx + 5.5 * s, cy - 3.8 * s, lw, col);
            kt_gpu::canvas_stroke_rect(c, cx - 4.0 * s, cy - 3.8 * s, 8.0 * s, 9.5 * s, 1.2 * s, col);
            kt_gpu::canvas_fill_rect(c, cx - 2.0 * s, cy - 5.6 * s, 4.0 * s, 1.8 * s, col);
        },
        Layers => {
            kt_gpu::canvas_line(c, cx, cy - 5.5 * s, cx + 6.0 * s, cy - 2.0 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 6.0 * s, cy - 2.0 * s, cx, cy + 1.5 * s, lw, col);
            kt_gpu::canvas_line(c, cx, cy + 1.5 * s, cx - 6.0 * s, cy - 2.0 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 6.0 * s, cy - 2.0 * s, cx, cy - 5.5 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 5.5 * s, cy + 1.8 * s, cx, cy + 5.0 * s, lw, col);
            kt_gpu::canvas_line(c, cx, cy + 5.0 * s, cx + 5.5 * s, cy + 1.8 * s, lw, col);
        },
        DataWindow => {
            kt_gpu::canvas_stroke_rect(c, cx - 5.5 * s, cy - 5.5 * s, 11.0 * s, 11.0 * s, 1.2 * s, col);
            kt_gpu::canvas_line(c, cx - 3.2 * s, cy - 2.2 * s, cx + 3.2 * s, cy - 2.2 * s, 1.1 * s, col);
            kt_gpu::canvas_line(c, cx - 3.2 * s, cy + 0.5 * s, cx + 3.2 * s, cy + 0.5 * s, 1.1 * s, col);
            kt_gpu::canvas_line(c, cx - 3.2 * s, cy + 3.2 * s, cx + 1.2 * s, cy + 3.2 * s, 1.1 * s, col);
        },
        Watchlist => {
            kt_gpu::canvas_line(c, cx - 5.5 * s, cy - 3.8 * s, cx + 5.5 * s, cy - 3.8 * s, 1.4 * s, col);
            kt_gpu::canvas_line(c, cx - 5.5 * s, cy, cx + 5.5 * s, cy, 1.4 * s, col);
            kt_gpu::canvas_line(c, cx - 5.5 * s, cy + 3.8 * s, cx + 5.5 * s, cy + 3.8 * s, 1.4 * s, col);
        },
        Play => {
            kt_gpu::canvas_tri(c, cx - 3.5 * s, cy - 5.0 * s, cx + 5.0 * s, cy, cx - 3.5 * s, cy + 5.0 * s, col);
        },
        Pause => {
            kt_gpu::canvas_fill_rect(c, cx - 4.0 * s, cy - 4.8 * s, 2.6 * s, 9.6 * s, col);
            kt_gpu::canvas_fill_rect(c, cx + 1.4 * s, cy - 4.8 * s, 2.6 * s, 9.6 * s, col);
        },
        StepFwd => {
            kt_gpu::canvas_tri(c, cx - 4.5 * s, cy - 4.5 * s, cx + 2.0 * s, cy, cx - 4.5 * s, cy + 4.5 * s, col);
            kt_gpu::canvas_fill_rect(c, cx + 2.8 * s, cy - 4.5 * s, 1.8 * s, 9.0 * s, col);
        },
        StepBack => {
            kt_gpu::canvas_fill_rect(c, cx - 4.6 * s, cy - 4.5 * s, 1.8 * s, 9.0 * s, col);
            kt_gpu::canvas_tri(c, cx + 4.5 * s, cy - 4.5 * s, cx - 2.0 * s, cy, cx + 4.5 * s, cy + 4.5 * s, col);
        },
        Star => {
            // Crisp 5-point filled star
            let out_r = 6.0 * s;
            let in_r = 2.55 * s;
            for k in 0..5 {
                let a0 = -1.5707963 + (k as f64) * 1.25663706;
                let a1 = a0 + 0.62831853;
                let a2 = a0 - 0.62831853;
                kt_gpu::canvas_tri(
                    c, cx, cy,
                    cx + (cos(a0) as f32) * out_r, cy + (sin(a0) as f32) * out_r,
                    cx + (cos(a1) as f32) * in_r,  cy + (sin(a1) as f32) * in_r,
                    col
                );
                kt_gpu::canvas_tri(
                    c, cx, cy,
                    cx + (cos(a2) as f32) * in_r,  cy + (sin(a2) as f32) * in_r,
                    cx + (cos(a0) as f32) * out_r, cy + (sin(a0) as f32) * out_r,
                    col
                );
            }
        },
        StarOutline => {
            // Crisp 5-point outlined star (matching TradingView/reference favorite star)
            let out_r = 5.9 * s;
            let in_r = 2.6 * s;
            for k in 0..5 {
                let a0 = -1.5707963 + (k as f64) * 1.25663706;
                let a1 = a0 + 0.62831853;
                let a2 = a0 + 1.25663706;
                let x0 = cx + (cos(a0) as f32) * out_r;
                let y0 = cy + (sin(a0) as f32) * out_r;
                let xm = cx + (cos(a1) as f32) * in_r;
                let ym = cy + (sin(a1) as f32) * in_r;
                let x2 = cx + (cos(a2) as f32) * out_r;
                let y2 = cy + (sin(a2) as f32) * out_r;
                kt_gpu::canvas_line(c, x0, y0, xm, ym, 1.15 * s, col);
                kt_gpu::canvas_line(c, xm, ym, x2, y2, 1.15 * s, col);
            }
        },
        Check => {
            kt_gpu::canvas_line(c, cx - 4.8 * s, cy + 0.5 * s, cx - 1.2 * s, cy + 4.0 * s, 1.6 * s, col);
            kt_gpu::canvas_line(c, cx - 1.2 * s, cy + 4.0 * s, cx + 5.2 * s, cy - 3.8 * s, 1.6 * s, col);
        },
        Keyboard => {
            kt_gpu::canvas_stroke_rect(c, cx - 6.2 * s, cy - 4.0 * s, 12.4 * s, 8.0 * s, 1.2 * s, col);
            kt_gpu::canvas_fill_rect(c, cx - 3.8 * s, cy - 1.8 * s, 1.6 * s, 1.4 * s, col);
            kt_gpu::canvas_fill_rect(c, cx - 0.8 * s, cy - 1.8 * s, 1.6 * s, 1.4 * s, col);
            kt_gpu::canvas_fill_rect(c, cx + 2.2 * s, cy - 1.8 * s, 1.6 * s, 1.4 * s, col);
            kt_gpu::canvas_fill_rect(c, cx - 3.2 * s, cy + 1.2 * s, 6.4 * s, 1.4 * s, col);
        },
        HollowCandles => {
            kt_gpu::canvas_line(c, cx - 3.6 * s, cy - 6.0 * s, cx - 3.6 * s, cy - 2.6 * s, 1.1 * s, col);
            kt_gpu::canvas_line(c, cx - 3.6 * s, cy + 3.4 * s, cx - 3.6 * s, cy + 6.0 * s, 1.1 * s, col);
            kt_gpu::canvas_stroke_rect(c, cx - 5.4 * s, cy - 2.6 * s, 3.6 * s, 6.0 * s, 1.15 * s, col);
            kt_gpu::canvas_line(c, cx + 3.6 * s, cy - 6.0 * s, cx + 3.6 * s, cy - 3.8 * s, 1.1 * s, col);
            kt_gpu::canvas_line(c, cx + 3.6 * s, cy + 2.2 * s, cx + 3.6 * s, cy + 5.5 * s, 1.1 * s, col);
            kt_gpu::canvas_stroke_rect(c, cx + 1.8 * s, cy - 3.8 * s, 3.6 * s, 6.0 * s, 1.15 * s, col);
        },
        LineMarkers => {
            kt_gpu::canvas_line(c, cx - 5.5 * s, cy + 3.5 * s, cx - 1.0 * s, cy - 2.0 * s, 1.2 * s, col);
            kt_gpu::canvas_line(c, cx - 1.0 * s, cy - 2.0 * s, cx + 5.5 * s, cy - 3.5 * s, 1.2 * s, col);
            kt_gpu::canvas_circle(c, cx - 5.5 * s, cy + 3.5 * s, 1.8 * s, col, 10);
            kt_gpu::canvas_circle(c, cx - 1.0 * s, cy - 2.0 * s, 1.8 * s, col, 10);
            kt_gpu::canvas_circle(c, cx + 5.5 * s, cy - 3.5 * s, 1.8 * s, col, 10);
        },
        StepLine => {
            kt_gpu::canvas_line(c, cx - 6.0 * s, cy + 3.5 * s, cx - 2.0 * s, cy + 3.5 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 2.0 * s, cy + 3.5 * s, cx - 2.0 * s, cy - 0.5 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 2.0 * s, cy - 0.5 * s, cx + 2.2 * s, cy - 0.5 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 2.2 * s, cy - 0.5 * s, cx + 2.2 * s, cy - 4.0 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 2.2 * s, cy - 4.0 * s, cx + 6.0 * s, cy - 4.0 * s, lw, col);
        },
        BaselineChart => {
            let dim = kt_theme::with_alpha(col, 0.45);
            kt_gpu::canvas_dashed_line(c, cx - 6.0 * s, cy + 0.5 * s, cx + 6.0 * s, cy + 0.5 * s, 1.0 * s, dim, 2.2 * s, 1.8 * s);
            kt_gpu::canvas_tri(c, cx - 5.5 * s, cy + 0.5 * s, cx - 1.5 * s, cy - 4.8 * s, cx + 1.2 * s, cy + 0.5 * s, kt_theme::with_alpha(kt_theme::col_bullish(), 0.35));
            kt_gpu::canvas_line(c, cx - 5.5 * s, cy + 0.5 * s, cx - 1.5 * s, cy - 4.8 * s, 1.25 * s, col);
            kt_gpu::canvas_line(c, cx - 1.5 * s, cy - 4.8 * s, cx + 1.2 * s, cy + 0.5 * s, 1.25 * s, col);
            kt_gpu::canvas_tri(c, cx + 1.2 * s, cy + 0.5 * s, cx + 3.8 * s, cy + 4.8 * s, cx + 6.0 * s, cy + 0.5 * s, kt_theme::with_alpha(kt_theme::col_bearish(), 0.35));
            kt_gpu::canvas_line(c, cx + 1.2 * s, cy + 0.5 * s, cx + 3.8 * s, cy + 4.8 * s, 1.25 * s, col);
            kt_gpu::canvas_line(c, cx + 3.8 * s, cy + 4.8 * s, cx + 6.0 * s, cy + 0.5 * s, 1.25 * s, col);
        },
        ColumnsChart => {
            kt_gpu::canvas_fill_rect(c, cx - 5.6 * s, cy + 0.5 * s, 2.2 * s, 5.0 * s, col);
            kt_gpu::canvas_fill_rect(c, cx - 2.3 * s, cy - 2.5 * s, 2.2 * s, 8.0 * s, col);
            kt_gpu::canvas_fill_rect(c, cx + 1.0 * s, cy - 5.0 * s, 2.2 * s, 10.5 * s, col);
            kt_gpu::canvas_fill_rect(c, cx + 4.3 * s, cy - 1.0 * s, 2.0 * s, 6.5 * s, col);
        },
        HeikinAshi => {
            kt_gpu::canvas_line(c, cx - 4.4 * s, cy + 0.5 * s, cx - 4.4 * s, cy + 5.8 * s, 1.0 * s, col);
            kt_gpu::canvas_fill_rect(c, cx - 5.7 * s, cy + 1.2 * s, 2.6 * s, 3.6 * s, col);
            kt_gpu::canvas_line(c, cx, cy - 2.2 * s, cx, cy + 3.4 * s, 1.0 * s, col);
            kt_gpu::canvas_fill_rect(c, cx - 1.3 * s, cy - 1.4 * s, 2.6 * s, 4.0 * s, col);
            kt_gpu::canvas_line(c, cx + 4.4 * s, cy - 5.8 * s, cx + 4.4 * s, cy + 0.4 * s, 1.0 * s, col);
            kt_gpu::canvas_fill_rect(c, cx + 3.1 * s, cy - 4.6 * s, 2.6 * s, 4.2 * s, col);
        },
        AnchoredText => {
            // Distinct 'T' with pinned anchor dot at bottom-right
            kt_gpu::canvas_line(c, cx - 5.2 * s, cy - 4.8 * s, cx + 3.2 * s, cy - 4.8 * s, 1.5 * s, col);
            kt_gpu::canvas_line(c, cx - 1.0 * s, cy - 4.8 * s, cx - 1.0 * s, cy + 4.8 * s, 1.5 * s, col);
            kt_gpu::canvas_line(c, cx - 3.0 * s, cy + 4.8 * s, cx + 1.0 * s, cy + 4.8 * s, 1.2 * s, col);
            kt_gpu::canvas_stroke_circle(c, cx + 4.0 * s, cy + 3.8 * s, 2.0 * s, 1.15 * s, col, 12);
            kt_gpu::canvas_circle(c, cx + 4.0 * s, cy + 3.8 * s, 0.8 * s, col, 8);
        },
        CalloutBubble => {
            // Bold speech callout with diagonal anchor pointer to bottom-left dot
            kt_gpu::canvas_line(c, cx - 5.4 * s, cy - 5.0 * s, cx + 5.6 * s, cy - 5.0 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 5.6 * s, cy - 5.0 * s, cx + 5.6 * s, cy + 1.6 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 5.6 * s, cy + 1.6 * s, cx - 0.6 * s, cy + 1.6 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 0.6 * s, cy + 1.6 * s, cx - 4.8 * s, cy + 5.2 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 4.8 * s, cy + 5.2 * s, cx - 3.4 * s, cy + 1.6 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 3.4 * s, cy + 1.6 * s, cx - 5.4 * s, cy + 1.6 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 5.4 * s, cy + 1.6 * s, cx - 5.4 * s, cy - 5.0 * s, lw, col);
            kt_gpu::canvas_circle(c, cx - 4.9 * s, cy + 5.2 * s, 1.2 * s, col, 8);
        },
        NoteBubble => {
            // Speech bubble with 2 text lines inside
            kt_gpu::canvas_line(c, cx - 5.5 * s, cy - 4.8 * s, cx + 5.5 * s, cy - 4.8 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 5.5 * s, cy - 4.8 * s, cx + 5.5 * s, cy + 2.2 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 5.5 * s, cy + 2.2 * s, cx - 0.8 * s, cy + 2.2 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 0.8 * s, cy + 2.2 * s, cx - 3.6 * s, cy + 5.2 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 3.6 * s, cy + 5.2 * s, cx - 3.4 * s, cy + 2.2 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 3.4 * s, cy + 2.2 * s, cx - 5.5 * s, cy + 2.2 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 5.5 * s, cy + 2.2 * s, cx - 5.5 * s, cy - 4.8 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 3.2 * s, cy - 2.2 * s, cx + 3.2 * s, cy - 2.2 * s, 1.1 * s, col);
            kt_gpu::canvas_line(c, cx - 3.2 * s, cy + 0.0 * s, cx + 1.6 * s, cy + 0.0 * s, 1.1 * s, col);
        },
        PriceNote => {
            // Angled anchor stalk + small price tag box at top-right
            kt_gpu::canvas_circle(c, cx - 5.0 * s, cy + 4.8 * s, 1.4 * s, col, 8);
            kt_gpu::canvas_line(c, cx - 4.2 * s, cy + 3.8 * s, cx - 1.2 * s, cy + 0.4 * s, lw, col);
            kt_gpu::canvas_stroke_rect(c, cx - 1.5 * s, cy - 4.8 * s, 7.2 * s, 5.4 * s, 1.2 * s, col);
        },
        CommentBubble => {
            // Clean centered-notch comment bubble with 3 ellipsis dots inside
            kt_gpu::canvas_line(c, cx - 5.5 * s, cy - 4.6 * s, cx + 5.5 * s, cy - 4.6 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 5.5 * s, cy - 4.6 * s, cx + 5.5 * s, cy + 2.2 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 5.5 * s, cy + 2.2 * s, cx + 1.5 * s, cy + 2.2 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 1.5 * s, cy + 2.2 * s, cx, cy + 4.8 * s, lw, col);
            kt_gpu::canvas_line(c, cx, cy + 4.8 * s, cx - 1.5 * s, cy + 2.2 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 1.5 * s, cy + 2.2 * s, cx - 5.5 * s, cy + 2.2 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 5.5 * s, cy + 2.2 * s, cx - 5.5 * s, cy - 4.6 * s, lw, col);
            kt_gpu::canvas_circle(c, cx - 2.6 * s, cy - 1.2 * s, 0.9 * s, col, 8);
            kt_gpu::canvas_circle(c, cx, cy - 1.2 * s, 0.9 * s, col, 8);
            kt_gpu::canvas_circle(c, cx + 2.6 * s, cy - 1.2 * s, 0.9 * s, col, 8);
        },
        PriceLabelTag => {
            // Left-pointing chamfered price tag with pin hole
            kt_gpu::canvas_line(c, cx - 5.8 * s, cy, cx - 2.4 * s, cy - 3.6 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 2.4 * s, cy - 3.6 * s, cx + 5.6 * s, cy - 3.6 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 5.6 * s, cy - 3.6 * s, cx + 5.6 * s, cy + 3.6 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 5.6 * s, cy + 3.6 * s, cx - 2.4 * s, cy + 3.6 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 2.4 * s, cy + 3.6 * s, cx - 5.8 * s, cy, lw, col);
            kt_gpu::canvas_circle(c, cx - 1.8 * s, cy, 1.2 * s, col, 8);
        },
        Signpost => {
            // Road signboard on vertical pole
            kt_gpu::canvas_stroke_rect(c, cx - 5.2 * s, cy - 5.2 * s, 10.4 * s, 5.4 * s, 1.2 * s, col);
            kt_gpu::canvas_line(c, cx - 2.6 * s, cy - 2.5 * s, cx + 2.6 * s, cy - 2.5 * s, 1.0 * s, col);
            kt_gpu::canvas_line(c, cx, cy + 0.2 * s, cx, cy + 5.6 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 2.8 * s, cy + 5.6 * s, cx + 2.8 * s, cy + 5.6 * s, 1.2 * s, col);
        },
        ArrowDiag => {
            kt_gpu::canvas_line(c, cx - 5.0 * s, cy + 5.0 * s, cx + 4.8 * s, cy - 4.8 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 4.8 * s, cy - 4.8 * s, cx + 0.5 * s, cy - 4.8 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 4.8 * s, cy - 4.8 * s, cx + 4.8 * s, cy - 0.5 * s, lw, col);
        },
        ArrowUp => {
            kt_gpu::canvas_line(c, cx, cy + 5.4 * s, cx, cy - 4.8 * s, lw, col);
            kt_gpu::canvas_line(c, cx, cy - 4.8 * s, cx - 3.6 * s, cy - 1.0 * s, lw, col);
            kt_gpu::canvas_line(c, cx, cy - 4.8 * s, cx + 3.6 * s, cy - 1.0 * s, lw, col);
        },
        ArrowDown => {
            kt_gpu::canvas_line(c, cx, cy - 5.4 * s, cx, cy + 4.8 * s, lw, col);
            kt_gpu::canvas_line(c, cx, cy + 4.8 * s, cx - 3.6 * s, cy + 1.0 * s, lw, col);
            kt_gpu::canvas_line(c, cx, cy + 4.8 * s, cx + 3.6 * s, cy + 1.0 * s, lw, col);
        },
        FlagMark => {
            kt_gpu::canvas_line(c, cx - 3.6 * s, cy - 5.4 * s, cx - 3.6 * s, cy + 5.6 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 3.6 * s, cy - 5.0 * s, cx + 4.8 * s, cy - 2.4 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 4.8 * s, cy - 2.4 * s, cx - 3.6 * s, cy + 0.4 * s, lw, col);
        },
        RayLine => {
            kt_gpu::canvas_line(c, cx - 5.0 * s, cy + 4.5 * s, cx + 5.2 * s, cy - 4.6 * s, lw, col);
            kt_gpu::canvas_circle(c, cx - 4.6 * s, cy + 4.2 * s, 1.8 * s, col, 8);
            kt_gpu::canvas_line(c, cx + 5.2 * s, cy - 4.6 * s, cx + 1.8 * s, cy - 4.6 * s, 1.15 * s, col);
            kt_gpu::canvas_line(c, cx + 5.2 * s, cy - 4.6 * s, cx + 5.2 * s, cy - 1.2 * s, 1.15 * s, col);
        },
        HLine => {
            kt_gpu::canvas_line(c, cx - 6.0 * s, cy, cx + 6.0 * s, cy, lw, col);
            kt_gpu::canvas_circle(c, cx, cy, 1.9 * s, col, 10);
        },
        VLine => {
            kt_gpu::canvas_line(c, cx, cy - 6.0 * s, cx, cy + 6.0 * s, lw, col);
            kt_gpu::canvas_circle(c, cx, cy, 1.9 * s, col, 10);
        },
        ParallelChannel => {
            kt_gpu::canvas_line(c, cx - 5.5 * s, cy + 1.5 * s, cx + 3.5 * s, cy - 5.0 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 3.5 * s, cy + 5.0 * s, cx + 5.5 * s, cy - 1.5 * s, lw, col);
            kt_gpu::canvas_circle(c, cx - 5.2 * s, cy + 1.3 * s, 1.4 * s, col, 8);
            kt_gpu::canvas_circle(c, cx + 3.2 * s, cy - 4.8 * s, 1.4 * s, col, 8);
            kt_gpu::canvas_circle(c, cx + 1.0 * s, cy + 1.8 * s, 1.4 * s, col, 8);
        },
        Pitchfork => {
            kt_gpu::canvas_line(c, cx - 5.5 * s, cy + 5.0 * s, cx + 4.8 * s, cy - 4.8 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 4.2 * s, cy - 0.5 * s, cx + 1.2 * s, cy + 4.4 * s, 1.1 * s, col);
            kt_gpu::canvas_line(c, cx - 4.2 * s, cy - 0.5 * s, cx + 1.5 * s, cy - 5.6 * s, 1.15 * s, col);
            kt_gpu::canvas_line(c, cx + 1.2 * s, cy + 4.4 * s, cx + 6.0 * s, cy - 0.4 * s, 1.15 * s, col);
        },
        OrderBlock => {
            kt_gpu::canvas_fill_rect(c, cx - 5.5 * s, cy - 3.5 * s, 11.0 * s, 7.0 * s, kt_theme::with_alpha(col, 0.24));
            kt_gpu::canvas_line(c, cx - 5.5 * s, cy - 3.5 * s, cx + 5.5 * s, cy - 3.5 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 5.5 * s, cy + 3.5 * s, cx + 5.5 * s, cy + 3.5 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 5.5 * s, cy - 3.5 * s, cx - 5.5 * s, cy + 3.5 * s, lw, col);
        },
        GannBox => {
            kt_gpu::canvas_stroke_rect(c, cx - 5.4 * s, cy - 5.4 * s, 10.8 * s, 10.8 * s, 1.15 * s, col);
            kt_gpu::canvas_line(c, cx - 5.2 * s, cy + 5.2 * s, cx + 5.2 * s, cy - 5.2 * s, 1.0 * s, col);
            kt_gpu::canvas_line(c, cx - 5.2 * s, cy + 5.2 * s, cx + 5.2 * s, cy - 0.5 * s, 1.0 * s, kt_theme::with_alpha(col, 0.65));
            kt_gpu::canvas_line(c, cx - 5.2 * s, cy + 5.2 * s, cx - 0.5 * s, cy - 5.2 * s, 1.0 * s, kt_theme::with_alpha(col, 0.65));
        },
        RectShape => {
            kt_gpu::canvas_stroke_rect(c, cx - 5.4 * s, cy - 3.8 * s, 10.8 * s, 7.6 * s, 1.25 * s, col);
        },
        CircleShape => {
            kt_gpu::canvas_stroke_circle(c, cx, cy, 5.2 * s, 1.25 * s, col, 20);
        },
        TriangleShape => {
            kt_gpu::canvas_line(c, cx, cy - 5.2 * s, cx + 5.6 * s, cy + 4.4 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 5.6 * s, cy + 4.4 * s, cx - 5.6 * s, cy + 4.4 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 5.6 * s, cy + 4.4 * s, cx, cy - 5.2 * s, lw, col);
        },
        ArcCurve => {
            kt_gpu::canvas_line(c, cx - 5.5 * s, cy + 3.5 * s, cx - 2.0 * s, cy - 2.5 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 2.0 * s, cy - 2.5 * s, cx + 2.0 * s, cy - 2.5 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 2.0 * s, cy - 2.5 * s, cx + 5.5 * s, cy + 3.5 * s, lw, col);
            kt_gpu::canvas_circle(c, cx - 5.5 * s, cy + 3.5 * s, 1.4 * s, col, 8);
            kt_gpu::canvas_circle(c, cx + 5.5 * s, cy + 3.5 * s, 1.4 * s, col, 8);
        },
        Highlighter => {
            kt_gpu::canvas_fill_rect(c, cx - 5.5 * s, cy + 3.4 * s, 11.0 * s, 2.2 * s, kt_theme::with_alpha(col, 0.45));
            kt_gpu::canvas_line(c, cx - 3.0 * s, cy + 2.6 * s, cx + 3.8 * s, cy - 4.2 * s, 2.6 * s, col);
        },
        ShortPosition => {
            kt_gpu::canvas_fill_rect(c, cx - 5.0 * s, cy - 4.8 * s, 10.0 * s, 4.3 * s, kt_theme::with_alpha(col, 0.08));
            kt_gpu::canvas_stroke_rect(c, cx - 5.2 * s, cy - 5.0 * s, 10.4 * s, 4.5 * s, 1.15 * s, kt_theme::with_alpha(col, 0.72));
            kt_gpu::canvas_fill_rect(c, cx - 5.0 * s, cy + 0.7 * s, 10.0 * s, 4.1 * s, kt_theme::with_alpha(col, 0.26));
            kt_gpu::canvas_stroke_rect(c, cx - 5.2 * s, cy + 0.5 * s, 10.4 * s, 4.5 * s, 1.15 * s, col);
            kt_gpu::canvas_line(c, cx - 6.0 * s, cy, cx + 6.0 * s, cy, 1.3 * s, col);
        },
        DateRange => {
            kt_gpu::canvas_stroke_rect(c, cx - 5.2 * s, cy - 4.4 * s, 10.4 * s, 8.8 * s, 1.15 * s, col);
            kt_gpu::canvas_line(c, cx - 3.4 * s, cy, cx + 3.4 * s, cy, 1.1 * s, col);
            kt_gpu::canvas_line(c, cx, cy - 2.6 * s, cx, cy + 2.6 * s, 1.1 * s, col);
        },
        Clock => {
            kt_gpu::canvas_stroke_circle(c, cx, cy, 5.6 * s, 1.25 * s, col, 20);
            kt_gpu::canvas_line(c, cx, cy, cx, cy - 3.2 * s, 1.25 * s, col);
            kt_gpu::canvas_line(c, cx, cy, cx + 2.8 * s, cy + 1.2 * s, 1.25 * s, col);
        },
        Globe => {
            kt_gpu::canvas_stroke_circle(c, cx, cy, 5.6 * s, 1.2 * s, col, 20);
            kt_gpu::canvas_stroke_ellipse(c, cx, cy, 2.7 * s, 5.5 * s, 1.05 * s, col, 18);
            kt_gpu::canvas_line(c, cx - 5.4 * s, cy, cx + 5.4 * s, cy, 1.05 * s, col);
        },
        ResetView => {
            kt_gpu::canvas_stroke_circle(c, cx, cy, 4.8 * s, 1.25 * s, col, 18);
            kt_gpu::canvas_line(c, cx + 4.8 * s, cy - 1.0 * s, cx + 2.0 * s, cy - 3.8 * s, 1.3 * s, col);
            kt_gpu::canvas_line(c, cx + 4.8 * s, cy - 1.0 * s, cx + 6.2 * s, cy - 3.8 * s, 1.3 * s, col);
        },
        LogScale => {
            kt_gpu::canvas_line(c, cx - 5.4 * s, cy - 5.2 * s, cx - 5.4 * s, cy + 5.2 * s, 1.1 * s, kt_theme::with_alpha(col, 0.55));
            kt_gpu::canvas_line(c, cx - 5.4 * s, cy + 5.2 * s, cx + 5.4 * s, cy + 5.2 * s, 1.1 * s, kt_theme::with_alpha(col, 0.55));
            kt_gpu::canvas_line(c, cx - 4.4 * s, cy + 4.0 * s, cx - 0.5 * s, cy + 2.6 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 0.5 * s, cy + 2.6 * s, cx + 2.4 * s, cy - 0.8 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 2.4 * s, cy - 0.8 * s, cx + 4.8 * s, cy - 5.0 * s, lw, col);
        },
        VpvrBars => {
            let soft = kt_theme::with_alpha(col, 0.52);
            kt_gpu::canvas_fill_rect(c, cx + 0.5 * s, cy - 5.2 * s, 5.2 * s, 1.8 * s, soft);
            kt_gpu::canvas_fill_rect(c, cx - 3.6 * s, cy - 2.4 * s, 9.3 * s, 1.8 * s, soft);
            kt_gpu::canvas_fill_rect(c, cx - 5.6 * s, cy + 0.4 * s, 11.3 * s, 1.9 * s, col);
            kt_gpu::canvas_fill_rect(c, cx - 1.6 * s, cy + 3.2 * s, 7.3 * s, 1.8 * s, soft);
        },
        CodeScript => {
            kt_gpu::canvas_line(c, cx - 2.4 * s, cy - 3.6 * s, cx - 5.6 * s, cy, lw, col);
            kt_gpu::canvas_line(c, cx - 5.6 * s, cy, cx - 2.4 * s, cy + 3.6 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 2.4 * s, cy - 3.6 * s, cx + 5.6 * s, cy, lw, col);
            kt_gpu::canvas_line(c, cx + 5.6 * s, cy, cx + 2.4 * s, cy + 3.6 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 1.0 * s, cy - 4.6 * s, cx - 1.0 * s, cy + 4.6 * s, 1.15 * s, col);
        },
        VolatilityBolt => {
            kt_gpu::canvas_line(c, cx + 1.4 * s, cy - 5.6 * s, cx - 3.4 * s, cy + 0.4 * s, 1.45 * s, col);
            kt_gpu::canvas_line(c, cx - 3.4 * s, cy + 0.4 * s, cx + 2.8 * s, cy + 0.4 * s, 1.45 * s, col);
            kt_gpu::canvas_line(c, cx + 2.8 * s, cy + 0.4 * s, cx - 1.6 * s, cy + 5.6 * s, 1.45 * s, col);
        },
        OscWave => {
            let dim = kt_theme::with_alpha(col, 0.35);
            kt_gpu::canvas_line(c, cx - 5.6 * s, cy - 4.2 * s, cx + 5.6 * s, cy - 4.2 * s, 0.9 * s, dim);
            kt_gpu::canvas_line(c, cx - 5.6 * s, cy + 4.2 * s, cx + 5.6 * s, cy + 4.2 * s, 0.9 * s, dim);
            kt_gpu::canvas_line(c, cx - 5.6 * s, cy + 1.5 * s, cx - 2.2 * s, cy - 3.0 * s, lw, col);
            kt_gpu::canvas_line(c, cx - 2.2 * s, cy - 3.0 * s, cx + 1.8 * s, cy + 3.0 * s, lw, col);
            kt_gpu::canvas_line(c, cx + 1.8 * s, cy + 3.0 * s, cx + 5.6 * s, cy - 1.8 * s, lw, col);
        },
        BandsChannel => {
            let soft = kt_theme::with_alpha(col, 0.55);
            kt_gpu::canvas_line(c, cx - 5.6 * s, cy - 1.2 * s, cx + 5.6 * s, cy - 5.0 * s, 1.15 * s, soft);
            kt_gpu::canvas_line(c, cx - 5.6 * s, cy + 1.8 * s, cx + 5.6 * s, cy - 2.0 * s, 1.35 * s, col);
            kt_gpu::canvas_line(c, cx - 5.6 * s, cy + 4.8 * s, cx + 5.6 * s, cy + 1.0 * s, 1.15 * s, soft);
        },
        Palette => {
            kt_gpu::canvas_stroke_circle(c, cx, cy, 5.5 * s, 1.25 * s, col, 20);
            kt_gpu::canvas_circle(c, cx - 2.2 * s, cy - 1.2 * s, 1.1 * s, col, 8);
            kt_gpu::canvas_circle(c, cx + 0.4 * s, cy - 2.6 * s, 1.1 * s, col, 8);
            kt_gpu::canvas_circle(c, cx + 2.6 * s, cy - 0.6 * s, 1.1 * s, col, 8);
            kt_gpu::canvas_circle(c, cx + 1.2 * s, cy + 2.2 * s, 1.2 * s, col, 8);
        },
        CompareChart => {
            // Dual-series comparison curves (solid primary + translucent secondary)
            let soft = kt_theme::with_alpha(col, 0.50);
            kt_gpu::canvas_line(c, cx - 5.6 * s, cy + 3.8 * s, cx - 1.4 * s, cy - 0.4 * s, 1.3 * s, col);
            kt_gpu::canvas_line(c, cx - 1.4 * s, cy - 0.4 * s, cx + 1.8 * s, cy + 1.2 * s, 1.3 * s, col);
            kt_gpu::canvas_line(c, cx + 1.8 * s, cy + 1.2 * s, cx + 5.6 * s, cy - 4.4 * s, 1.3 * s, col);
            kt_gpu::canvas_line(c, cx - 5.6 * s, cy - 1.6 * s, cx - 1.0 * s, cy - 3.6 * s, 1.2 * s, soft);
            kt_gpu::canvas_line(c, cx - 1.0 * s, cy - 3.6 * s, cx + 2.4 * s, cy - 1.2 * s, 1.2 * s, soft);
            kt_gpu::canvas_line(c, cx + 2.4 * s, cy - 1.2 * s, cx + 5.6 * s, cy + 3.0 * s, 1.2 * s, soft);
        },
    }
    let _ = r;
}

// Framed rounded-square icon badge used across polished popup menus (matching reference screenshot!)
fn draw_menu_icon_badge(
    c: kt_gpu::KtCanvas&,
    x: f32,
    y: f32,
    box_sz: f32,
    id: IconId,
    icon_sz: f32,
    icon_col: kt_theme::Rgba,
    fill_col: kt_theme::Rgba,
    border_col: kt_theme::Rgba,
) {
    kt_gpu::canvas_rounded_rect(c, x, y, box_sz, box_sz, 6.0, fill_col, border_col, 1.0);
    draw_icon(c, id, x + box_sz * 0.5, y + box_sz * 0.5, icon_sz, icon_col);
}

// Map every one of the 79 drawing tool IDs to its bespoke vector icon
fn drawing_tool_icon(id: const u8[:]) -> IconId {
    if id == "trendline" || id == "infoline" || id == "extendedline" || id == "trendangle" { return IconId.TrendLine; }
    if id == "ray" { return IconId.RayLine; }
    if id == "hline" || id == "hray" { return IconId.HLine; }
    if id == "vline" { return IconId.VLine; }
    if id == "crossline" { return IconId.Crosshair; }
    if id == "parallelchannel" || id == "regressionchannel" || id == "flattopbottom" || id == "disjointchannel" { return IconId.ParallelChannel; }
    if id == "pitchfork" || id == "schiffpitchfork" || id == "modifiedschiffpitchfork" || id == "insidepitchfork" { return IconId.Pitchfork; }
    if id == "orderblock" || id == "fairvaluegap" || id == "liquidity" { return IconId.OrderBlock; }
    if id == "gannbox" || id == "gannsquare" || id == "gannfan" || id == "dedekind" || id == "sonic" || id == "goldensonic" { return IconId.GannBox; }
    if id == "fibretracement" || id == "fibextension" || id == "fibextensiontrend" || id == "fibchannel" || id == "fibtimezones" || id == "trendfibtime" || id == "fibfan" || id == "fibspeedfan" || id == "fibcircles" || id == "fibarcs" || id == "fibwedge" || id == "fibspiral" || id == "radialfib" { return IconId.FibRetrace; }
    if id == "xabcd" || id == "abcd" || id == "headshoulders" || id == "elliottimpulse" || id == "elliottcorrection" || id == "gartley" || id == "bat" || id == "butterfly" || id == "crab" || id == "cypher" || id == "shark" { return IconId.Patterns; }
    if id == "box" || id == "rotatedrect" { return IconId.RectShape; }
    if id == "ellipse" || id == "circle" { return IconId.CircleShape; }
    if id == "triangle" { return IconId.TriangleShape; }
    if id == "arc" || id == "curve" || id == "polyline" || id == "path" { return IconId.ArcCurve; }
    if id == "freehand" { return IconId.Brush; }
    if id == "highlighter" { return IconId.Highlighter; }
    if id == "text" { return IconId.TextTool; }
    if id == "pinnedlabel" { return IconId.AnchoredText; }
    if id == "callout" { return IconId.CalloutBubble; }
    if id == "note" { return IconId.NoteBubble; }
    if id == "pricenote" { return IconId.PriceNote; }
    if id == "comment" { return IconId.CommentBubble; }
    if id == "pricelabel" { return IconId.PriceLabelTag; }
    if id == "signpost" { return IconId.Signpost; }
    if id == "arrow" { return IconId.ArrowDiag; }
    if id == "arrowmarkup" { return IconId.ArrowUp; }
    if id == "arrowmarkdown" { return IconId.ArrowDown; }
    if id == "flagmark" { return IconId.FlagMark; }
    if id == "position" { return IconId.PositionTool; }
    if id == "position_short" { return IconId.ShortPosition; }
    if id == "datepricerange" { return IconId.DateRange; }
    if id == "measurebox" { return IconId.MeasureRuler; }
    if id == "anchoredvwap" { return IconId.LineChart; }
    if id == "fixedrangevp" { return IconId.VpvrBars; }
    IconId.TrendLine
}

fn price_style_icon(ord: i64) -> IconId {
    if ord == 0 { return IconId.Candles; }
    if ord == 1 { return IconId.HollowCandles; }
    if ord == 2 { return IconId.Bars; }
    if ord == 3 { return IconId.LineChart; }
    if ord == 4 { return IconId.LineMarkers; }
    if ord == 5 { return IconId.StepLine; }
    if ord == 6 { return IconId.AreaChart; }
    if ord == 7 { return IconId.BaselineChart; }
    if ord == 8 { return IconId.ColumnsChart; }
    IconId.HeikinAshi
}

fn indicator_cat_icon(cat: const u8[:]) -> IconId {
    if cat == "All" { return IconId.Layers; }
    if cat == "Built-ins" { return IconId.LayoutGrid; }
    if cat == "Averages" { return IconId.LineChart; }
    if cat == "Bands" { return IconId.BandsChannel; }
    if cat == "Oscillators" { return IconId.OscWave; }
    if cat == "Trend" { return IconId.TrendLine; }
    if cat == "Volatility" { return IconId.VolatilityBolt; }
    if cat == "Volume" { return IconId.ColumnsChart; }
    if cat == "Overlays" { return IconId.Candles; }
    if cat == "Pine Script" { return IconId.CodeScript; }
    IconId.IndicatorsFx
}

fn indicator_row_icon(id: const u8[:], cat: const u8[:]) -> IconId {
    if id == "vol" || id == "volume" { return IconId.ColumnsChart; }
    if id == "vpvr" || id == "vrvp" || id == "frvp" { return IconId.VpvrBars; }
    if id == "compare" { return IconId.CompareChart; }
    indicator_cat_icon(cat)
}
