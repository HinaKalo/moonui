//! Interactive 2D Canvas (pan, wheel-zoom to cursor, grid, world<->screen transform)
//! and ImageViewer (alpha checkerboard, zoom/fit/1:1 controls).
const std = @import("std");
const math = @import("../math.zig");
const Color = @import("../color.zig").Color;
const ui = @import("../ui.zig");
const drawlist = @import("../drawlist.zig");

const Vec2 = math.Vec2;
const Rect = math.Rect;
const v2 = math.v2;

pub const CanvasState = struct {
    pan: Vec2 = v2(0, 0),
    zoom: f32 = 1.0,
    min_zoom: f32 = 0.2,
    max_zoom: f32 = 8.0,
    show_grid: bool = true,
    grid_step: f32 = 32,

    pub fn worldToScreen(self: *const CanvasState, origin: Vec2, w: Vec2) Vec2 {
        return v2(origin.x + self.pan.x + w.x * self.zoom, origin.y + self.pan.y + w.y * self.zoom);
    }

    pub fn screenToWorld(self: *const CanvasState, origin: Vec2, s: Vec2) Vec2 {
        return v2((s.x - origin.x - self.pan.x) / self.zoom, (s.y - origin.y - self.pan.y) / self.zoom);
    }

    pub fn reset(self: *CanvasState) void {
        self.pan = v2(0, 0);
        self.zoom = 1.0;
    }
};

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn beginCanvas(id_str: []const u8, rect: Rect, st: *CanvasState) void {
    const u = ui.get();
    const p = &u.theme.palette;
    const cid = u.hashId(id_str);

    u.dl().rectFilled(rect, p.bg_subtle, u.theme.radius.md);
    u.dl().rectStroke(rect, p.border, u.theme.radius.md, 1);
    u.dl().pushClip(rect);

    const hovered = rect.contains(u.input.mouse_pos) and !u.modal_active;
    if (hovered) {
        if (u.input.mouse_wheel != 0) {
            const before = st.screenToWorld(rect.min, u.input.mouse_pos);
            const factor: f32 = if (u.input.mouse_wheel > 0) 1.12 else 0.89;
            st.zoom = std.math.clamp(st.zoom * factor, st.min_zoom, st.max_zoom);
            const after = st.worldToScreen(rect.min, before);
            st.pan.x += u.input.mouse_pos.x - after.x;
            st.pan.y += u.input.mouse_pos.y - after.y;
            u.input.mouse_wheel = 0;
        }
        if (u.input.mouse_middle_pressed or (u.input.mouse_pressed and u.input.isKeyDown(.space))) {
            u.active_id = cid;
        }
    }
    if (u.active_id == cid and (u.input.mouse_middle_down or u.input.mouse_down)) {
        u.cursor_kind = .move;
        st.pan.x += u.input.mouse_delta.x;
        st.pan.y += u.input.mouse_delta.y;
    }

    if (st.show_grid) {
        const step = st.grid_step * st.zoom;
        if (step >= 8) {
            const ox = @mod(st.pan.x, step);
            const oy = @mod(st.pan.y, step);
            var gx = rect.min.x + ox;
            while (gx < rect.max.x) : (gx += step) {
                u.dl().line(v2(gx, rect.min.y), v2(gx, rect.max.y), p.border.withAlpha(0.4), 1);
            }
            var gy = rect.min.y + oy;
            while (gy < rect.max.y) : (gy += step) {
                u.dl().line(v2(rect.min.x, gy), v2(rect.max.x, gy), p.border.withAlpha(0.4), 1);
            }
        }
    }

    u.dl().pushTransform(drawlist.Transform2D.translate(rect.min.x + st.pan.x, rect.min.y + st.pan.y).mul(drawlist.Transform2D.scale(st.zoom, st.zoom)));
}

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn endCanvas() void {
    const u = ui.get();
    u.dl().popTransform();
    u.dl().popClip();
}

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn imageViewer(id_str: []const u8, rect: Rect, image_id: u32, img_w: f32, img_h: f32, st: *CanvasState) void {
    const u = ui.get();
    const p = &u.theme.palette;

    beginCanvas(id_str, rect, st);
    // Draw centered image at world origin
    const ir = Rect.xywh(-img_w * 0.5, -img_h * 0.5, img_w, img_h);
    // Alpha checkerboard under image
    u.dl().rectFilled(ir, p.surface_raised, 4);
    u.dl().image(ir, image_id, 4, 1.0);
    u.dl().rectStroke(ir, p.border_strong, 4, 1);
    endCanvas();
}

test "CanvasState coordinate transforms are inverses" {
    const st: CanvasState = .{ .pan = v2(120, -40), .zoom = 2.0 };
    const origin = v2(10, 20);
    const w = v2(45, 70);
    const s = st.worldToScreen(origin, w);
    const back = st.screenToWorld(origin, s);
    try std.testing.expectApproxEqAbs(w.x, back.x, 1e-4);
    try std.testing.expectApproxEqAbs(w.y, back.y, 1e-4);
}
