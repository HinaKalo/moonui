//! Built-in F12 UI Inspector / DevTools (docked panel or independent secondary OS window).
//! Includes live RetainedTree node explorer, FPS & DrawCmd profiler, and Theme Lab.
const std = @import("std");
const math = @import("math.zig");
const Color = @import("color.zig").Color;
const ui = @import("ui.zig");
const app = @import("app.zig");
const clipboard = @import("clipboard.zig");
const theme_mod = @import("theme.zig");
const widgets = @import("widgets.zig");
const layout = @import("layout.zig");
const retained = @import("retained/root.zig");
const charts = @import("components/charts.zig");

const Rect = math.Rect;
const v2 = math.v2;

pub const InspectorTab = enum { elements, performance, theme_lab };

pub const InspectorState = struct {
    open: bool = false,
    popout_win: ?app.WindowId = null,
    tab: InspectorTab = .elements,
    fps_history: [64]f32 = @splat(60.0),
    cmd_history: [64]f32 = @splat(0.0),
    history_count: usize = 0,
    target_tree: ?*retained.RetainedTree = null,
    theme_idx: usize = 0,
    backdrop_idx: usize = 0,
    density_idx: usize = 1, // comfortable
    radius_scale: f32 = 1.0,
    target_window_id: app.WindowId = 0,

    pub fn recordFrame(self: *InspectorState, fps: f32, draw_cmds: usize) void {
        if (self.history_count < self.fps_history.len) {
            self.fps_history[self.history_count] = fps;
            self.cmd_history[self.history_count] = @floatFromInt(draw_cmds);
            self.history_count += 1;
        } else {
            std.mem.copyForwards(f32, self.fps_history[0 .. self.fps_history.len - 1], self.fps_history[1..]);
            std.mem.copyForwards(f32, self.cmd_history[0 .. self.cmd_history.len - 1], self.cmd_history[1..]);
            self.fps_history[self.fps_history.len - 1] = fps;
            self.cmd_history[self.cmd_history.len - 1] = @floatFromInt(draw_cmds);
        }
    }
};

pub fn toggle(st: *InspectorState) void {
    st.open = !st.open;
    if (!st.open) {
        if (st.popout_win) |wid| {
            app.closeWindow(wid);
            st.popout_win = null;
        }
    }
}

pub fn openWindow(st: *InspectorState) void {
    if (st.popout_win) |wid| {
        if (app.isWindowOpen(wid)) {
            app.activateWindow(wid);
            return;
        }
    }
    st.target_window_id = app.currentWindowId();
    st.open = true;
    const wid = app.openWindow(.{
        .title = "MoonUI Inspector (F12)",
        .width = 420,
        .height = 680,
        .min_width = 320,
        .min_height = 420,
        .kind = .tool,
        .owner = st.target_window_id,
        .theme = ui.get().theme,
    }, st, inspectorWindowFrame) catch return;
    st.popout_win = wid;
}

fn inspectorWindowFrame(st: *InspectorState) void {
    const u = ui.get();
    drawPanel(Rect.xywh(0, 0, u.viewport.x, u.viewport.y), st, st.target_tree, false);
}

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn drawDocked(rect: Rect, st: *InspectorState, tree: ?*retained.RetainedTree) void {
    st.target_tree = tree;
    drawPanel(rect, st, tree, true);
}

fn drawPanel(rect: Rect, st: *InspectorState, tree: ?*retained.RetainedTree, show_popout_btn: bool) void {
    const u = ui.get();
    const p = &u.theme.palette;

    u.dl().rectFilled(rect, p.bg_subtle, 0);
    u.dl().pushClip(rect);
    defer u.dl().popClip();

    u.pushBox(.{
        .origin_x = rect.min.x + 12,
        .origin_y = rect.min.y + 10,
        .avail_w = @max(rect.w() - 24, 40),
        .cursor_x = rect.min.x + 12,
        .cursor_y = rect.min.y + 10,
        .max_x = rect.min.x + 12,
        .max_y = rect.min.y + 10,
    });
    defer _ = u.popBox();

    widgets.text("UI Inspector", .{ .size = .title, .weight = .bold });
    if (show_popout_btn) {
        u.placeSameLine(8);
        u.alignRight(90);
        if (widgets.button("Pop Out", .{ .size = .sm, .icon = .external, .variant = .ghost })) {
            openWindow(st);
        }
    }

    var tab_idx: usize = @intFromEnum(st.tab);
    const tab_labels = [_][:0]const u8{ "Elements", "Performance", "Theme Lab" };
    if (widgets.segmented("##insp_tabs", &tab_labels, &tab_idx, .{})) {
        st.tab = @enumFromInt(tab_idx);
    }
    widgets.divider();

    switch (st.tab) {
        .elements => drawElementsTab(u, tree),
        .performance => drawPerfTab(u, st),
        .theme_lab => drawThemeLab(u, st),
    }
}

fn drawElementsTab(u: *ui.UiContext, maybe_tree: ?*retained.RetainedTree) void {
    widgets.label("Live Context");
    widgets.text(u.fmt("Viewport: {d:.0}x{d:.0}  DPI: {d:.0}%", .{ u.viewport.x, u.viewport.y, u.renderer.pixelScale() * 100.0 }), .{ .size = .caption, .mono = true });
    widgets.text(u.fmt("Mouse: ({d:.0}, {d:.0})  Windows: {d}", .{ u.input.mouse_pos.x, u.input.mouse_pos.y, app.windowCount() }), .{ .size = .caption, .mono = true });
    widgets.text(u.fmt("Hot: {x}  Focus: {x}", .{ u.hot_id, u.focused_id }), .{ .size = .caption, .mono = true, .ink = .muted });
    widgets.divider();

    if (maybe_tree) |tree| {
        tree.inspector_hovered_key = 0;
        widgets.label(u.fmt("Retained Tree ({d} nodes)", .{tree.nodeCount()}));
        if (tree.root_id.isValid()) {
            drawTreeNodeInfo(u, tree, tree.root_id, 0);
        }
    } else {
        widgets.muted("Open the 'Declarative Tree' tab to inspect RetainedTree nodes live.");
    }
}

fn drawTreeNodeInfo(u: *ui.UiContext, tree: *retained.RetainedTree, nid: retained.NodeId, depth: usize) void {
    if (depth > 8 or u.box().cursor_y > u.viewport.y - 40) return;
    const nd = tree.get(nid) orelse return;
    const indent = @as(f32, @floatFromInt(depth)) * 12.0;
    const r = u.allocRect(v2(u.availW(), 20));
    const hov = r.contains(u.input.mouse_pos);
    if (hov) {
        tree.inspector_hovered_key = nd.key;
        u.dl().rectFilled(r, u.theme.palette.accent.withAlpha(0.14), 4);
    }
    const line = u.fmt("<{s}> {d:.0}x{d:.0}", .{ @tagName(nd.payload), nd.rect.w(), nd.rect.h() });
    u.dl().text(v2(r.min.x + indent, r.min.y + 2), if (hov) u.theme.palette.accent else u.theme.palette.text_muted, line, .{ .size = 11.5, .mono = true }, 0);

    var c = nd.first_child;
    while (c.isValid()) {
        drawTreeNodeInfo(u, tree, c, depth + 1);
        const cn = tree.get(c) orelse break;
        c = cn.next_sibling;
    }
}

fn drawPerfTab(u: *ui.UiContext, st: *InspectorState) void {
    const n = st.history_count;
    widgets.stat("FPS", u.fmt("{d:.1}", .{u.stats.fps}), null);
    widgets.text(u.fmt("Frames presented: {d}", .{u.stats.frames_presented}), .{ .size = .caption, .mono = true, .ink = .muted });
    widgets.text(u.fmt("DrawCmds: {d} main + {d} overlay", .{ u.main_dl.cmds.items.len, u.overlay_dl.cmds.items.len }), .{ .size = .caption, .mono = true, .ink = .muted });
    widgets.text(u.fmt("DWrite layout cache: {d}  Images: {d}", .{ u.renderer.layoutCacheSize(), u.renderer.imageCount() }), .{ .size = .caption, .mono = true, .ink = .muted });

    if (n >= 2) {
        layout.space(.sm);
        widgets.label("FPS History");
        const cr = u.allocRect(v2(u.availW(), 130));
        const ser = [_]charts.Series{.{
            .name = "FPS",
            .values = st.fps_history[0..n],
            .color = u.theme.palette.accent,
            .fill_area = true,
        }};
        charts.lineChart("##insp_fps", cr, &ser, .{ .show_legend = false });

        layout.space(.sm);
        widgets.label("Draw Commands / Frame");
        const cr2 = u.allocRect(v2(u.availW(), 110));
        const ser2 = [_]charts.Series{.{
            .name = "Cmds",
            .values = st.cmd_history[0..n],
            .color = u.theme.palette.info,
            .fill_area = true,
        }};
        charts.lineChart("##insp_cmds", cr2, &ser2, .{ .show_legend = false });
    }
}

fn drawThemeLab(u: *ui.UiContext, st: *InspectorState) void {
    const presets = [_][:0]const u8{ "Midnight", "Daylight", "Ember", "Aurora", "Fluent Dark", "Fluent Light" };
    if (widgets.select("Theme Preset", &presets, &st.theme_idx, .{})) {
        applyLabTheme(st);
    }

    const backdrops = [_][:0]const u8{ "None", "Mica (Win11)", "Mica Alt", "Acrylic" };
    if (widgets.select("Window Backdrop", &backdrops, &st.backdrop_idx, .{})) {
        const bd: app.Backdrop = switch (st.backdrop_idx) {
            1 => .mica,
            2 => .mica_alt,
            3 => .acrylic,
            else => .none,
        };
        app.setBackdrop(if (st.target_window_id != 0) st.target_window_id else app.currentWindowId(), bd);
    }

    const densities = [_][:0]const u8{ "Compact", "Comfortable", "Spacious" };
    if (widgets.segmented("Density##insp_den", &densities, &st.density_idx, .{})) {
        st.density_idx = @min(st.density_idx, 2);
        applyLabTheme(st);
    }

    if (widgets.slider("Corner Radius", &st.radius_scale, 0.2, 2.0, .{ .decimals = 1, .suffix = "x" })) {
        applyLabTheme(st);
    }

    layout.space(.sm);
    if (widgets.button("Copy Theme JSON", .{ .icon = .copy, .variant = .primary, .width = .fill })) {
        if (retained.style.themeToJson(u.allocator, &u.theme)) |json| {
            defer u.allocator.free(json);
            _ = clipboard.setText(json);
            u.addToast(.success, "Theme JSON copied to clipboard", null);
        } else |_| {}
    }
}

fn applyLabTheme(st: *InspectorState) void {
    var t: theme_mod.Theme = switch (st.theme_idx) {
        0 => theme_mod.presets.midnight,
        1 => theme_mod.presets.daylight,
        2 => theme_mod.presets.ember,
        3 => theme_mod.presets.aurora,
        4 => retained.style.fluent_dark,
        else => retained.style.fluent_light,
    };
    const den: retained.Density = switch (st.density_idx) {
        0 => .compact,
        2 => .spacious,
        else => .comfortable,
    };
    t = retained.style.withDensity(t, den);
    t = t.withRadius(st.radius_scale);
    const u = ui.get();
    u.theme = t;
    u.theme_changed = true;
}

test "InspectorState history ring records frames" {
    var st: InspectorState = .{};
    for (0..80) |i| {
        st.recordFrame(@floatFromInt(60 + (i % 10)), 100 + i);
    }
    try std.testing.expectEqual(@as(usize, 64), st.history_count);
    try std.testing.expectApproxEqAbs(@as(f32, 69.0), st.fps_history[63], 1e-4);
}
