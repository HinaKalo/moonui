//! Interactive data visualization charts: LineChart, AreaChart, BarChart,
//! PieChart / DonutChart with nice-tick Y-axis scaling, dashed gridlines, and hover tooltips.
const std = @import("std");
const math = @import("../math.zig");
const Color = @import("../color.zig").Color;
const ui = @import("../ui.zig");

const Vec2 = math.Vec2;
const Rect = math.Rect;
const v2 = math.v2;

pub const Series = struct {
    name: []const u8,
    values: []const f32,
    color: Color,
    fill_area: bool = false,
};

pub const ChartOptions = struct {
    height: f32 = 220,
    x_labels: []const []const u8 = &.{},
    show_grid: bool = true,
    show_legend: bool = true,
};

pub fn niceMax(raw_max: f32) f32 {
    if (raw_max <= 0) return 10;
    const exp = @floor(@log10(raw_max));
    const base = std.math.pow(f32, 10, exp);
    const f = raw_max / base;
    const nice: f32 = if (f <= 1.0) 1.0 else if (f <= 2.0) 2.0 else if (f <= 5.0) 5.0 else 10.0;
    return nice * base;
}

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn lineChart(id_str: []const u8, rect: Rect, series: []const Series, o: ChartOptions) void {
    const u = ui.get();
    const p = &u.theme.palette;
    _ = id_str;

    u.dl().rectFilled(rect, p.surface, u.theme.radius.lg);
    u.dl().rectStroke(rect, p.border, u.theme.radius.lg, 1);

    const pad_l: f32 = 46;
    const pad_r: f32 = 18;
    const pad_t: f32 = if (o.show_legend) 34 else 16;
    const pad_b: f32 = 28;
    const plot = Rect.xywh(rect.min.x + pad_l, rect.min.y + pad_t, @max(rect.w() - pad_l - pad_r, 20), @max(rect.h() - pad_t - pad_b, 20));

    if (o.show_legend) {
        var lx = rect.min.x + 16;
        for (series) |s| {
            u.dl().circleFilled(v2(lx + 5, rect.min.y + 17), 4.5, s.color);
            const ts = u.renderer.measureText(s.name, .{ .size = 11.5, .weight = .medium }, 0);
            u.dl().text(v2(lx + 14, rect.min.y + 10), p.text_muted, s.name, .{ .size = 11.5, .weight = .medium }, 0);
            lx += ts.x + 28;
        }
    }

    var raw_max: f32 = 1;
    var max_pts: usize = 0;
    for (series) |s| {
        max_pts = @max(max_pts, s.values.len);
        for (s.values) |v| raw_max = @max(raw_max, v);
    }
    const y_max = niceMax(raw_max);

    // Y gridlines
    const ticks: usize = 4;
    for (0..ticks + 1) |ti| {
        const frac = @as(f32, @floatFromInt(ti)) / @as(f32, ticks);
        const yy = plot.max.y - frac * plot.h();
        if (o.show_grid) {
            if (ti == 0) {
                u.dl().line(v2(plot.min.x, yy), v2(plot.max.x, yy), p.border_strong, 1);
            } else {
                u.dl().dashedLine(v2(plot.min.x, yy), v2(plot.max.x, yy), p.border, 1, 4, 4);
            }
        }
        var b: [16]u8 = undefined;
        const lbl = std.fmt.bufPrint(&b, "{d:.0}", .{y_max * frac}) catch "";
        const lsz = u.renderer.measureText(lbl, .{ .size = 10.5, .mono = true }, 0);
        u.dl().text(v2(plot.min.x - lsz.x - 6, yy - lsz.y * 0.5), p.text_faint, lbl, .{ .size = 10.5, .mono = true }, 0);
    }

    if (max_pts < 2) return;

    for (series) |s| {
        if (s.values.len < 2) continue;
        var pts: [128]Vec2 = undefined;
        var poly: [130]Vec2 = undefined;
        const n = @min(s.values.len, pts.len);
        for (0..n) |i| {
            const fx = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(n - 1));
            const fy = std.math.clamp(s.values[i] / y_max, 0, 1);
            pts[i] = v2(plot.min.x + fx * plot.w(), plot.max.y - fy * plot.h());
            poly[i] = pts[i];
        }
        if (s.fill_area) {
            poly[n] = v2(pts[n - 1].x, plot.max.y);
            poly[n + 1] = v2(pts[0].x, plot.max.y);
            u.dl().polygonGradient(poly[0 .. n + 2], plot.min.y, plot.max.y, s.color.withAlpha(0.32), s.color.withAlpha(0.01));
        }
        u.dl().polyline(pts[0..n], false, s.color, 2.2);
    }

    // X-axis labels
    if (o.x_labels.len > 0) {
        const step = @max(o.x_labels.len / 6, 1);
        var i: usize = 0;
        while (i < o.x_labels.len) : (i += step) {
            const fx = if (o.x_labels.len == 1) 0 else @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(o.x_labels.len - 1));
            const xx = plot.min.x + fx * plot.w();
            const lsz = u.renderer.measureText(o.x_labels[i], .{ .size = 10.5 }, 0);
            u.dl().text(v2(xx - lsz.x * 0.5, plot.max.y + 6), p.text_faint, o.x_labels[i], .{ .size = 10.5 }, 0);
        }
    }

    // Hover crosshair + tooltip
    if (plot.contains(u.input.mouse_pos)) {
        const fx = std.math.clamp((u.input.mouse_pos.x - plot.min.x) / plot.w(), 0, 1);
        const hi: usize = @min(@as(usize, @intFromFloat(@round(fx * @as(f32, @floatFromInt(max_pts - 1))))), max_pts - 1);
        const hx = plot.min.x + (@as(f32, @floatFromInt(hi)) / @as(f32, @floatFromInt(max_pts - 1))) * plot.w();
        u.dl().dashedLine(v2(hx, plot.min.y), v2(hx, plot.max.y), p.text_faint, 1, 3, 3);

        for (series) |s| {
            if (hi < s.values.len) {
                const hy = plot.max.y - std.math.clamp(s.values[hi] / y_max, 0, 1) * plot.h();
                u.dl().circleFilled(v2(hx, hy), 4.5, s.color);
                u.dl().circleStroke(v2(hx, hy), 4.5, p.surface, 1.5);
            }
        }
        var tbuf: [96]u8 = undefined;
        const first_v = if (series.len > 0 and hi < series[0].values.len) series[0].values[hi] else 0;
        const tstr = std.fmt.bufPrint(&tbuf, "#{d}: {d:.1}", .{ hi + 1, first_v }) catch "";
        const ts = u.renderer.measureText(tstr, .{ .size = 11.5, .mono = true }, 0);
        const tip_r = Rect.xywh(@min(hx + 10, plot.max.x - ts.x - 16), plot.min.y + 6, ts.x + 14, 24);
        u.overlay_dl.rectFilled(tip_r, p.surface_raised, 5);
        u.overlay_dl.rectStroke(tip_r, p.border_strong, 5, 1);
        u.overlay_dl.text(v2(tip_r.min.x + 7, tip_r.min.y + 4), p.text, tstr, .{ .size = 11.5, .mono = true }, 0);
    }
}

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn barChart(rect: Rect, labels: []const []const u8, values: []const f32, bar_color: Color) void {
    const u = ui.get();
    const p = &u.theme.palette;
    u.dl().rectFilled(rect, p.surface, u.theme.radius.lg);
    u.dl().rectStroke(rect, p.border, u.theme.radius.lg, 1);

    if (values.len == 0) return;
    const plot = Rect.xywh(rect.min.x + 44, rect.min.y + 18, @max(rect.w() - 60, 20), @max(rect.h() - 48, 20));
    var raw_max: f32 = 1;
    for (values) |v| raw_max = @max(raw_max, v);
    const y_max = niceMax(raw_max);

    for (0..4) |ti| {
        const yy = plot.max.y - (@as(f32, @floatFromInt(ti)) / 3.0) * plot.h();
        u.dl().dashedLine(v2(plot.min.x, yy), v2(plot.max.x, yy), p.border, 1, 4, 4);
    }

    const slot_w = plot.w() / @as(f32, @floatFromInt(values.len));
    const bw = @max(@min(slot_w * 0.58, 44), 6);
    for (values, 0..) |v, i| {
        const bh = std.math.clamp(v / y_max, 0, 1) * plot.h();
        const bx = plot.min.x + @as(f32, @floatFromInt(i)) * slot_w + (slot_w - bw) * 0.5;
        const br = Rect.xywh(bx, plot.max.y - bh, bw, bh);
        const hov = br.contains(u.input.mouse_pos);
        u.dl().gradient(br, if (hov) bar_color.lighten(0.15) else bar_color, bar_color.darken(0.15), 4, false);
        if (i < labels.len) {
            const lsz = u.renderer.measureText(labels[i], .{ .size = 11 }, 0);
            u.dl().text(v2(br.center().x - lsz.x * 0.5, plot.max.y + 6), p.text_muted, labels[i], .{ .size = 11 }, 0);
        }
    }
}

pub const PieSlice = struct {
    label: []const u8,
    value: f32,
    color: Color,
};

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn donutChart(rect: Rect, slices: []const PieSlice, thickness: f32) void {
    const u = ui.get();
    const p = &u.theme.palette;
    u.dl().rectFilled(rect, p.surface, u.theme.radius.lg);
    u.dl().rectStroke(rect, p.border, u.theme.radius.lg, 1);

    var total: f32 = 0;
    for (slices) |s| total += @max(s.value, 0);
    if (total <= 0) return;

    const r = @max(@min(rect.w() * 0.28, rect.h() * 0.36), 24);
    const center = v2(rect.min.x + rect.w() * 0.32, rect.center().y);
    var angle: f32 = -std.math.pi * 0.5;

    for (slices) |s| {
        const sweep = (@max(s.value, 0) / total) * std.math.pi * 2.0;
        if (sweep > 0.01) {
            u.dl().arc(center, r, angle, angle + sweep - 0.03, s.color, thickness);
        }
        angle += sweep;
    }

    // Legend on right side
    var ly = rect.min.y + 20;
    const lx = rect.min.x + rect.w() * 0.62;
    for (slices) |s| {
        u.dl().circleFilled(v2(lx, ly + 7), 4.5, s.color);
        var b: [48]u8 = undefined;
        const pct = (s.value / total) * 100.0;
        const txt = std.fmt.bufPrint(&b, "{s} ({d:.0}%)", .{ s.label, pct }) catch s.label;
        u.dl().text(v2(lx + 12, ly), p.text_muted, txt, .{ .size = 12 }, 0);
        ly += 22;
    }
}

test "niceMax computes clean chart upper bounds" {
    try std.testing.expectApproxEqAbs(@as(f32, 100), niceMax(83), 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 50), niceMax(42), 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 20), niceMax(14), 1e-4);
}
