//! Flutter-style BoxConstraints and single-pass layout solvers:
//! Flex (Row/Column), Wrap, Stack, SplitPane, and VirtualList range math.
const std = @import("std");
const math = @import("../math.zig");

const Vec2 = math.Vec2;
const Rect = math.Rect;
const v2 = math.v2;

pub const Axis = enum { horizontal, vertical };

pub const MainAxisAlignment = enum {
    start,
    center,
    end,
    space_between,
    space_around,
    space_evenly,
};

pub const CrossAxisAlignment = enum {
    start,
    center,
    end,
    stretch,
};

pub const Alignment = enum {
    top_left,
    top_center,
    top_right,
    center_left,
    center,
    center_right,
    bottom_left,
    bottom_center,
    bottom_right,

    pub fn resolve(self: Alignment, parent_sz: Vec2, child_sz: Vec2) Vec2 {
        const dx = @max(parent_sz.x - child_sz.x, 0);
        const dy = @max(parent_sz.y - child_sz.y, 0);
        const fx: f32 = switch (self) {
            .top_left, .center_left, .bottom_left => 0,
            .top_center, .center, .bottom_center => 0.5,
            .top_right, .center_right, .bottom_right => 1,
        };
        const fy: f32 = switch (self) {
            .top_left, .top_center, .top_right => 0,
            .center_left, .center, .center_right => 0.5,
            .bottom_left, .bottom_center, .bottom_right => 1,
        };
        return v2(dx * fx, dy * fy);
    }
};

pub const EdgeInsets = struct {
    left: f32 = 0,
    top: f32 = 0,
    right: f32 = 0,
    bottom: f32 = 0,

    pub const zero: EdgeInsets = .{};

    pub fn all(v: f32) EdgeInsets {
        return .{ .left = v, .top = v, .right = v, .bottom = v };
    }

    pub fn symmetric(h: f32, v: f32) EdgeInsets {
        return .{ .left = h, .top = v, .right = h, .bottom = v };
    }

    pub fn only(l: f32, t: f32, r: f32, b: f32) EdgeInsets {
        return .{ .left = l, .top = t, .right = r, .bottom = b };
    }

    pub fn horizontal(self: EdgeInsets) f32 {
        return self.left + self.right;
    }

    pub fn vertical(self: EdgeInsets) f32 {
        return self.top + self.bottom;
    }
};

pub const BoxConstraints = struct {
    min_w: f32 = 0,
    max_w: f32 = std.math.inf(f32),
    min_h: f32 = 0,
    max_h: f32 = std.math.inf(f32),

    pub fn tight(w: f32, h: f32) BoxConstraints {
        return .{ .min_w = w, .max_w = w, .min_h = h, .max_h = h };
    }

    pub fn loose(w: f32, h: f32) BoxConstraints {
        return .{ .min_w = 0, .max_w = w, .min_h = 0, .max_h = h };
    }

    pub fn expand() BoxConstraints {
        return .{ .min_w = 0, .max_w = std.math.inf(f32), .min_h = 0, .max_h = std.math.inf(f32) };
    }

    pub fn hasBoundedW(self: BoxConstraints) bool {
        return std.math.isFinite(self.max_w);
    }

    pub fn hasBoundedH(self: BoxConstraints) bool {
        return std.math.isFinite(self.max_h);
    }

    pub fn deflate(self: BoxConstraints, pad: EdgeInsets) BoxConstraints {
        const hw = pad.horizontal();
        const vh = pad.vertical();
        return .{
            .min_w = @max(self.min_w - hw, 0),
            .max_w = if (self.hasBoundedW()) @max(self.max_w - hw, 0) else self.max_w,
            .min_h = @max(self.min_h - vh, 0),
            .max_h = if (self.hasBoundedH()) @max(self.max_h - vh, 0) else self.max_h,
        };
    }

    pub fn constrain(self: BoxConstraints, sz: Vec2) Vec2 {
        const w = std.math.clamp(sz.x, self.min_w, self.max_w);
        const h = std.math.clamp(sz.y, self.min_h, self.max_h);
        return v2(w, h);
    }

    pub fn biggest(self: BoxConstraints) Vec2 {
        return v2(
            if (self.hasBoundedW()) self.max_w else self.min_w,
            if (self.hasBoundedH()) self.max_h else self.min_h,
        );
    }
};

// ---- Pure Layout Solvers ----

pub const FlexChildInput = struct {
    flex: f32 = 0,
    intrinsic: Vec2 = v2(0, 0),
};

pub const FlexChildOutput = struct {
    pos: Vec2,
    size: Vec2,
};

pub const FlexResult = struct {
    total_size: Vec2,
};

pub fn solveFlex(
    axis: Axis,
    constraints: BoxConstraints,
    gap: f32,
    main_align: MainAxisAlignment,
    cross_align: CrossAxisAlignment,
    inputs: []const FlexChildInput,
    outputs: []FlexChildOutput,
) FlexResult {
    const n = @min(inputs.len, outputs.len);
    if (n == 0) {
        return .{ .total_size = constraints.constrain(v2(0, 0)) };
    }

    const total_gap = gap * @as(f32, @floatFromInt(n - 1));
    const max_main = if (axis == .horizontal)
        (if (constraints.hasBoundedW()) constraints.max_w else 1e6)
    else
        (if (constraints.hasBoundedH()) constraints.max_h else 1e6);
    const max_cross = if (axis == .horizontal)
        (if (constraints.hasBoundedH()) constraints.max_h else 0)
    else
        (if (constraints.hasBoundedW()) constraints.max_w else 0);

    var fixed_main: f32 = 0;
    var total_flex: f32 = 0;
    var max_child_cross: f32 = 0;

    for (inputs[0..n], 0..) |inp, i| {
        const cm = if (axis == .horizontal) inp.intrinsic.x else inp.intrinsic.y;
        const cc = if (axis == .horizontal) inp.intrinsic.y else inp.intrinsic.x;
        if (inp.flex > 0) {
            total_flex += inp.flex;
        } else {
            fixed_main += cm;
        }
        max_child_cross = @max(max_child_cross, cc);
        outputs[i] = .{ .pos = v2(0, 0), .size = inp.intrinsic };
    }

    const cross_size = if (cross_align == .stretch and max_cross > 0)
        max_cross
    else
        @max(max_child_cross, if (axis == .horizontal) constraints.min_h else constraints.min_w);

    const remaining_main = @max(max_main - fixed_main - total_gap, 0);
    var used_main: f32 = fixed_main + total_gap;

    if (total_flex > 0) {
        for (inputs[0..n], 0..) |inp, i| {
            if (inp.flex > 0) {
                const share = remaining_main * (inp.flex / total_flex);
                if (axis == .horizontal) {
                    outputs[i].size.x = share;
                } else {
                    outputs[i].size.y = share;
                }
                used_main += share;
            }
        }
    }

    const container_main = if (axis == .horizontal)
        std.math.clamp(used_main, constraints.min_w, max_main)
    else
        std.math.clamp(used_main, constraints.min_h, max_main);

    const extra = @max(container_main - used_main, 0);
    var cursor: f32 = 0;
    var spacing: f32 = gap;
    switch (main_align) {
        .start => {},
        .center => cursor = extra * 0.5,
        .end => cursor = extra,
        .space_between => if (n > 1) {
            spacing = gap + extra / @as(f32, @floatFromInt(n - 1));
        },
        .space_around => {
            const pad = extra / @as(f32, @floatFromInt(n));
            cursor = pad * 0.5;
            spacing = gap + pad;
        },
        .space_evenly => {
            const pad = extra / @as(f32, @floatFromInt(n + 1));
            cursor = pad;
            spacing = gap + pad;
        },
    }

    for (outputs[0..n]) |*out| {
        if (cross_align == .stretch) {
            if (axis == .horizontal) out.size.y = cross_size else out.size.x = cross_size;
        }
        const cc = if (axis == .horizontal) out.size.y else out.size.x;
        const c_off: f32 = switch (cross_align) {
            .start, .stretch => 0,
            .center => @max((cross_size - cc) * 0.5, 0),
            .end => @max(cross_size - cc, 0),
        };
        if (axis == .horizontal) {
            out.pos = v2(cursor, c_off);
            cursor += out.size.x + spacing;
        } else {
            out.pos = v2(c_off, cursor);
            cursor += out.size.y + spacing;
        }
    }

    const raw_sz = if (axis == .horizontal) v2(container_main, cross_size) else v2(cross_size, container_main);
    return .{ .total_size = constraints.constrain(raw_sz) };
}

pub fn solveWrap(
    max_w: f32,
    spacing: f32,
    run_spacing: f32,
    sizes: []const Vec2,
    positions: []Vec2,
) Vec2 {
    const n = @min(sizes.len, positions.len);
    var x: f32 = 0;
    var y: f32 = 0;
    var row_h: f32 = 0;
    var used_w: f32 = 0;

    for (sizes[0..n], 0..) |sz, i| {
        if (x > 0 and x + sz.x > max_w) {
            x = 0;
            y += row_h + run_spacing;
            row_h = 0;
        }
        positions[i] = v2(x, y);
        x += sz.x + spacing;
        row_h = @max(row_h, sz.y);
        used_w = @max(used_w, positions[i].x + sz.x);
    }
    return v2(used_w, if (n > 0) y + row_h else 0);
}

pub const SplitResult = struct {
    first: Rect,
    handle: Rect,
    second: Rect,
    ratio: f32,
};

pub fn solveSplitPane(
    bounds: Rect,
    axis: Axis,
    ratio: f32,
    min_first: f32,
    min_second: f32,
    handle_thickness: f32,
) SplitResult {
    const total = if (axis == .horizontal) bounds.w() else bounds.h();
    const avail = @max(total - handle_thickness, 1);
    const clamped_min1 = @min(min_first, avail * 0.8);
    const clamped_max1 = @max(avail - min_second, clamped_min1);
    const first_len = std.math.clamp(avail * ratio, clamped_min1, clamped_max1);
    const new_ratio = first_len / avail;

    if (axis == .horizontal) {
        const x0 = bounds.min.x;
        const y0 = bounds.min.y;
        const h = bounds.h();
        return .{
            .first = Rect.xywh(x0, y0, first_len, h),
            .handle = Rect.xywh(x0 + first_len, y0, handle_thickness, h),
            .second = Rect.xywh(x0 + first_len + handle_thickness, y0, @max(avail - first_len, 0), h),
            .ratio = new_ratio,
        };
    } else {
        const x0 = bounds.min.x;
        const y0 = bounds.min.y;
        const w = bounds.w();
        return .{
            .first = Rect.xywh(x0, y0, w, first_len),
            .handle = Rect.xywh(x0, y0 + first_len, w, handle_thickness),
            .second = Rect.xywh(x0, y0 + first_len + handle_thickness, w, @max(avail - first_len, 0)),
            .ratio = new_ratio,
        };
    }
}

pub const VirtualRange = struct {
    start: usize,
    end: usize,
    total_h: f32,
    offset_y: f32,
};

pub fn computeVisibleRange(scroll_y: f32, view_h: f32, item_h: f32, count: usize, overscan: usize) VirtualRange {
    if (count == 0 or item_h <= 0) return .{ .start = 0, .end = 0, .total_h = 0, .offset_y = 0 };
    const total_h = item_h * @as(f32, @floatFromInt(count));
    const sy = std.math.clamp(scroll_y, 0, @max(total_h - view_h, 0));
    const raw_start: usize = @intFromFloat(@floor(sy / item_h));
    const start = if (raw_start > overscan) raw_start - overscan else 0;
    const raw_end: usize = @intFromFloat(@ceil((sy + view_h) / item_h));
    const end = @min(raw_end + overscan, count);
    return .{
        .start = start,
        .end = end,
        .total_h = total_h,
        .offset_y = @as(f32, @floatFromInt(start)) * item_h,
    };
}

test "solveFlex with Expanded & gap" {
    const inputs = [_]FlexChildInput{
        .{ .flex = 0, .intrinsic = v2(100, 30) },
        .{ .flex = 1, .intrinsic = v2(20, 40) },
        .{ .flex = 2, .intrinsic = v2(20, 20) },
    };
    var outputs: [3]FlexChildOutput = undefined;
    const res = solveFlex(.horizontal, BoxConstraints.tight(420, 50), 10, .start, .stretch, &inputs, &outputs);
    try std.testing.expectApproxEqAbs(@as(f32, 420), res.total_size.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 100), outputs[0].size.x, 1e-4);
    // Remaining: 420 - 100 - 20 = 300 -> flex 1 = 100, flex 2 = 200
    try std.testing.expectApproxEqAbs(@as(f32, 100), outputs[1].size.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 200), outputs[2].size.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 50), outputs[2].size.y, 1e-4);
}

test "VirtualRange handles 100k rows cleanly" {
    const vr = computeVisibleRange(5000.0, 400.0, 25.0, 100_000, 2);
    try std.testing.expectEqual(@as(usize, 198), vr.start);
    try std.testing.expectEqual(@as(usize, 218), vr.end);
    try std.testing.expectApproxEqAbs(@as(f32, 2_500_000.0), vr.total_h, 1e-1);
}
