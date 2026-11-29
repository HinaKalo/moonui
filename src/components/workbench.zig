//! Full IDE / Desktop Workbench container: Activity Bar, collapsible resizable
//! Left/Right sidebars, Bottom panel, and draggable/closeable TabWorkspace.
const std = @import("std");
const math = @import("../math.zig");
const Color = @import("../color.zig").Color;
const ui = @import("../ui.zig");
const icons = @import("../icons.zig");
const retained_layout = @import("../retained/layout.zig");

const Vec2 = math.Vec2;
const Rect = math.Rect;
const v2 = math.v2;
const Allocator = std.mem.Allocator;

pub const TabItem = struct {
    id: u64,
    title: [64]u8 = @splat(0),
    title_len: usize = 0,
    icon: ?icons.Icon = null,
    dirty: bool = false,
    pinned: bool = false,
    closable: bool = true,
    kind_tag: u32 = 0,

    pub fn setTitle(self: *TabItem, s: []const u8) void {
        self.title_len = @min(s.len, self.title.len);
        @memcpy(self.title[0..self.title_len], s[0..self.title_len]);
    }

    pub fn titleSlice(self: *const TabItem) []const u8 {
        return self.title[0..self.title_len];
    }
};

pub const TabAction = union(enum) {
    none,
    selected: usize,
    closed: usize,
    new_tab,
};

pub const TabWorkspace = struct {
    allocator: Allocator,
    tabs: std.ArrayList(TabItem) = .empty,
    active: usize = 0,
    dragging_idx: ?usize = null,

    pub fn init(gpa: Allocator) TabWorkspace {
        return .{ .allocator = gpa };
    }

    pub fn deinit(self: *TabWorkspace) void {
        self.tabs.deinit(self.allocator);
    }

    pub fn addTab(self: *TabWorkspace, id: u64, title: []const u8, icon: ?icons.Icon, kind_tag: u32, closable: bool) !usize {
        for (self.tabs.items, 0..) |t, i| {
            if (t.id == id) {
                self.active = i;
                return i;
            }
        }
        var item: TabItem = .{ .id = id, .icon = icon, .kind_tag = kind_tag, .closable = closable };
        item.setTitle(title);
        try self.tabs.append(self.allocator, item);
        self.active = self.tabs.items.len - 1;
        return self.active;
    }

    pub fn closeTab(self: *TabWorkspace, idx: usize) void {
        if (idx >= self.tabs.items.len) return;
        _ = self.tabs.orderedRemove(idx);
        if (self.tabs.items.len == 0) {
            self.active = 0;
        } else if (self.active >= self.tabs.items.len) {
            self.active = self.tabs.items.len - 1;
        }
    }

    pub fn activeTab(self: *const TabWorkspace) ?*const TabItem {
        if (self.active < self.tabs.items.len) return &self.tabs.items[self.active];
        return null;
    }

    /// Draws the tab strip inside `strip_rect` and returns the workspace content rect below it.
    ///
    /// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
    /// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
    pub fn drawStrip(self: *TabWorkspace, area_rect: Rect, strip_h: f32, show_new_btn: bool, out_action: ?*TabAction) Rect {
        const u = ui.get();
        const p = &u.theme.palette;
        const strip = Rect.xywh(area_rect.min.x, area_rect.min.y, area_rect.w(), strip_h);
        if (out_action) |a| a.* = .none;

        u.dl().rectFilled(strip, p.bg_subtle, 0);
        u.dl().line(v2(strip.min.x, strip.max.y - 0.5), v2(strip.max.x, strip.max.y - 0.5), p.border, 1);

        var x = strip.min.x + 4;
        var close_idx: ?usize = null;

        u.dl().pushClip(strip);
        for (self.tabs.items, 0..) |tab, i| {
            const is_act = (i == self.active);
            const title = tab.titleSlice();
            const st: ui.TextStyle = .{ .size = 12.5, .weight = if (is_act) .semibold else .regular };
            const ts = u.renderer.measureText(title, st, 0);
            const icon_w: f32 = if (tab.icon != null) 20 else 0;
            const close_w: f32 = if (tab.closable) 22 else 8;
            const tw = @max(88, icon_w + ts.x + close_w + 18);

            const tr = Rect.xywh(x, strip.min.y + 3, tw, strip_h - 3);
            x += tw + 2;

            const close_r = Rect.xywh(tr.max.x - 22, tr.center().y - 9, 18, 18);
            const close_hov = tab.closable and close_r.contains(u.input.mouse_pos);
            const hit = u.buttonBehavior(u.hashInt(0x7AB0 + tab.id), tr, false);

            if (is_act) {
                u.dl().rectFilled(tr, p.bg, 6);
                u.dl().rectFilled(Rect.xywh(tr.min.x + 8, tr.min.y, tr.w() - 16, 2), p.accent, 1);
            } else if (hit.hovered) {
                u.dl().rectFilled(tr, p.text.withAlpha(0.05), 6);
            }

            var cx = tr.min.x + 10;
            if (tab.icon) |ic| {
                icons.draw(u.dl(), ic, v2(cx + 6, tr.center().y), 14, if (is_act) p.accent else p.text_muted);
                cx += 20;
            }
            u.dl().text(v2(cx, tr.center().y - ts.y * 0.5), if (is_act) p.text else p.text_muted, title, st, 0);

            if (tab.dirty and !close_hov) {
                u.dl().circleFilled(close_r.center(), 3.5, p.accent);
            } else if (tab.closable and (is_act or hit.hovered or close_hov)) {
                if (close_hov) u.dl().rectFilled(close_r, p.text.withAlpha(0.12), 4);
                icons.draw(u.dl(), .x, close_r.center(), 11, if (close_hov) p.text else p.text_muted);
            }

            if (close_hov and u.input.mouse_released) {
                close_idx = i;
            } else if (hit.clicked) {
                self.active = i;
                if (out_action) |a| a.* = .{ .selected = i };
            } else if (hit.hovered and u.input.mouse_middle_released and tab.closable) {
                close_idx = i;
            }

            // Tab drag reorder
            if (hit.held and !close_hov) {
                self.dragging_idx = i;
            }
            if (self.dragging_idx) |di| {
                if (di != i and tr.contains(u.input.mouse_pos) and u.input.mouse_down) {
                    const tmp = self.tabs.items[di];
                    self.tabs.items[di] = self.tabs.items[i];
                    self.tabs.items[i] = tmp;
                    self.active = i;
                    self.dragging_idx = i;
                }
            }
        }
        if (!u.input.mouse_down) self.dragging_idx = null;

        if (show_new_btn) {
            const nr = Rect.xywh(x + 4, strip.center().y - 11, 22, 22);
            const nhit = u.buttonBehavior(u.hashId("##new_tab"), nr, false);
            if (nhit.hovered) u.dl().rectFilled(nr, p.text.withAlpha(0.08), 5);
            icons.draw(u.dl(), .plus, nr.center(), 13, p.text_muted);
            if (nhit.clicked) {
                if (out_action) |a| a.* = .new_tab;
            }
        }
        u.dl().popClip();

        if (close_idx) |ci| {
            self.closeTab(ci);
            if (out_action) |a| a.* = .{ .closed = ci };
        }

        return Rect.xywh(area_rect.min.x, strip.max.y, area_rect.w(), @max(area_rect.h() - strip_h, 0));
    }
};

// ---- Workbench 5-Zone Layout ----

pub const ActivityItem = struct {
    id: u32,
    icon: icons.Icon,
    tooltip: [:0]const u8,
    badge: u32 = 0,
};

pub const WorkbenchState = struct {
    show_left: bool = true,
    show_right: bool = false,
    show_bottom: bool = true,
    left_width: f32 = 248,
    right_width: f32 = 280,
    bottom_height: f32 = 180,
    active_activity: u32 = 0,
    dragging: enum { none, left, right, bottom } = .none,
};

pub const WorkbenchRegions = struct {
    activity: Rect,
    left: ?Rect,
    right: ?Rect,
    bottom: ?Rect,
    center: Rect,
    activity_clicked: ?u32 = null,
};

/// The zone rectangles `layoutWorkbench` will use, without drawing or changing
/// `st` (the retained workbench node positions its children with this).
pub fn workbenchRegions(bounds: Rect, st: *const WorkbenchState, has_activity_bar: bool) WorkbenchRegions {
    const act_w: f32 = if (has_activity_bar) 48 else 0;
    var rem_x = bounds.min.x + act_w;
    var rem_w = @max(bounds.w() - act_w, 100);

    var left_r: ?Rect = null;
    if (st.show_left) {
        const w = std.math.clamp(st.left_width, 160, @max(rem_w * 0.45, 180));
        left_r = Rect.xywh(rem_x, bounds.min.y, w, bounds.h());
        rem_x += w;
        rem_w -= w;
    }
    var right_r: ?Rect = null;
    if (st.show_right) {
        const w = std.math.clamp(st.right_width, 180, @max(rem_w * 0.45, 200));
        right_r = Rect.xywh(bounds.max.x - w, bounds.min.y, w, bounds.h());
        rem_w -= w;
    }
    var center_h = bounds.h();
    var bottom_r: ?Rect = null;
    if (st.show_bottom) {
        const h = std.math.clamp(st.bottom_height, 90, @max(bounds.h() * 0.55, 120));
        center_h -= h;
        bottom_r = Rect.xywh(rem_x, bounds.max.y - h, rem_w, h);
    }
    return .{
        .activity = Rect.xywh(bounds.min.x, bounds.min.y, act_w, bounds.h()),
        .left = left_r,
        .right = right_r,
        .bottom = bottom_r,
        .center = Rect.xywh(rem_x, bounds.min.y, rem_w, @max(center_h, 60)),
    };
}

/// Computes and renders the chrome of a 5-zone IDE workbench inside `bounds`,
/// returning exact rectangles for each visible zone.
///
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn layoutWorkbench(bounds: Rect, st: *WorkbenchState, activities: []const ActivityItem) WorkbenchRegions {
    const u = ui.get();
    const p = &u.theme.palette;

    const act_w: f32 = if (activities.len > 0) 48 else 0;
    const act_r = Rect.xywh(bounds.min.x, bounds.min.y, act_w, bounds.h());
    var act_clicked: ?u32 = null;

    if (act_w > 0) {
        u.dl().rectFilled(act_r, p.bg_subtle, 0);
        u.dl().line(v2(act_r.max.x - 0.5, act_r.min.y), v2(act_r.max.x - 0.5, act_r.max.y), p.border, 1);

        for (activities, 0..) |act, i| {
            const ir = Rect.xywh(act_r.min.x + 6, act_r.min.y + 8 + @as(f32, @floatFromInt(i)) * 44, 36, 36);
            const active = (st.active_activity == act.id and st.show_left);
            const hit = u.buttonBehavior(u.hashInt(0xAC70 + act.id), ir, false);
            if (active) {
                u.dl().rectFilled(ir, p.accent.withAlpha(0.16), u.theme.radius.md);
                u.dl().rectFilled(Rect.xywh(act_r.min.x, ir.min.y + 6, 3, 24), p.accent, 1.5);
            } else if (hit.hovered) {
                u.dl().rectFilled(ir, p.text.withAlpha(0.06), u.theme.radius.md);
            }
            icons.draw(u.dl(), act.icon, ir.center(), 19, if (active) p.accent else if (hit.hovered) p.text else p.text_muted);
            if (act.badge > 0) {
                u.dl().circleFilled(v2(ir.max.x - 6, ir.min.y + 7), 4, p.accent);
            }
            u.box().last_rect = ir;
            u.setTooltip(act.tooltip);
            if (hit.clicked) {
                if (st.active_activity == act.id) {
                    st.show_left = !st.show_left;
                } else {
                    st.active_activity = act.id;
                    st.show_left = true;
                }
                act_clicked = act.id;
            }
        }
    }

    var rem_x = act_r.max.x;
    var rem_w = @max(bounds.w() - act_w, 100);

    // Left sidebar + splitter
    var left_r: ?Rect = null;
    if (st.show_left) {
        st.left_width = std.math.clamp(st.left_width, 160, @max(rem_w * 0.45, 180));
        const lr = Rect.xywh(rem_x, bounds.min.y, st.left_width, bounds.h());
        u.dl().rectFilled(lr, p.bg_subtle.withAlpha(0.65), 0);
        left_r = lr;
        rem_x += st.left_width;
        rem_w -= st.left_width;

        const handle = Rect.xywh(lr.max.x - 3, bounds.min.y, 6, bounds.h());
        const hov = handle.contains(u.input.mouse_pos);
        if (hov or st.dragging == .left) u.cursor_kind = .resize_ew;
        if (hov and u.input.mouse_pressed) st.dragging = .left;
        if (st.dragging == .left) {
            if (u.input.mouse_down) {
                st.left_width = std.math.clamp(u.input.mouse_pos.x - act_r.max.x, 160, 500);
                u.anim.markActive();
            } else st.dragging = .none;
        }
        u.dl().line(v2(lr.max.x - 0.5, lr.min.y), v2(lr.max.x - 0.5, lr.max.y), if (hov or st.dragging == .left) p.accent else p.border, 1);
    }

    // Right sidebar + splitter
    var right_r: ?Rect = null;
    if (st.show_right) {
        st.right_width = std.math.clamp(st.right_width, 180, @max(rem_w * 0.45, 200));
        const rr = Rect.xywh(bounds.max.x - st.right_width, bounds.min.y, st.right_width, bounds.h());
        u.dl().rectFilled(rr, p.bg_subtle.withAlpha(0.65), 0);
        right_r = rr;
        rem_w -= st.right_width;

        const handle = Rect.xywh(rr.min.x - 3, bounds.min.y, 6, bounds.h());
        const hov = handle.contains(u.input.mouse_pos);
        if (hov or st.dragging == .right) u.cursor_kind = .resize_ew;
        if (hov and u.input.mouse_pressed) st.dragging = .right;
        if (st.dragging == .right) {
            if (u.input.mouse_down) {
                st.right_width = std.math.clamp(bounds.max.x - u.input.mouse_pos.x, 180, 520);
                u.anim.markActive();
            } else st.dragging = .none;
        }
        u.dl().line(v2(rr.min.x + 0.5, rr.min.y), v2(rr.min.x + 0.5, rr.max.y), if (hov or st.dragging == .right) p.accent else p.border, 1);
    }

    // Bottom panel + splitter inside center column
    var center_h = bounds.h();
    var bottom_r: ?Rect = null;
    if (st.show_bottom) {
        st.bottom_height = std.math.clamp(st.bottom_height, 90, @max(bounds.h() * 0.55, 120));
        center_h -= st.bottom_height;
        const br = Rect.xywh(rem_x, bounds.max.y - st.bottom_height, rem_w, st.bottom_height);
        u.dl().rectFilled(br, p.bg_subtle.withAlpha(0.5), 0);
        bottom_r = br;

        const handle = Rect.xywh(rem_x, br.min.y - 3, rem_w, 6);
        const hov = handle.contains(u.input.mouse_pos);
        if (hov or st.dragging == .bottom) u.cursor_kind = .resize_ns;
        if (hov and u.input.mouse_pressed) st.dragging = .bottom;
        if (st.dragging == .bottom) {
            if (u.input.mouse_down) {
                st.bottom_height = std.math.clamp(bounds.max.y - u.input.mouse_pos.y, 90, bounds.h() * 0.65);
                u.anim.markActive();
            } else st.dragging = .none;
        }
        u.dl().line(v2(br.min.x, br.min.y + 0.5), v2(br.max.x, br.min.y + 0.5), if (hov or st.dragging == .bottom) p.accent else p.border, 1);
    }

    return .{
        .activity = act_r,
        .left = left_r,
        .right = right_r,
        .bottom = bottom_r,
        .center = Rect.xywh(rem_x, bounds.min.y, rem_w, @max(center_h, 60)),
        .activity_clicked = act_clicked,
    };
}

test "workbenchRegions matches the zones layoutWorkbench draws" {
    const gpa = std.testing.allocator;
    var u = ui.UiContext.init(gpa, undefined, @import("../theme.zig").presets.midnight);
    defer u.deinit();
    const prev_ctx = ui.ctx;
    ui.ctx = &u;
    defer ui.ctx = prev_ctx;
    u.pushBox(.{ .origin_x = 0, .origin_y = 0, .avail_w = 1200, .cursor_x = 0, .cursor_y = 0, .max_x = 0, .max_y = 0 });

    const bounds = Rect.xywh(0, 40, 1200, 700);
    var st: WorkbenchState = .{ .show_right = true, .left_width = 900 };
    const predicted = workbenchRegions(bounds, &st, false);
    const drawn = layoutWorkbench(bounds, &st, &.{});

    try std.testing.expectEqual(drawn.left.?, predicted.left.?);
    try std.testing.expectEqual(drawn.right.?, predicted.right.?);
    try std.testing.expectEqual(drawn.bottom.?, predicted.bottom.?);
    try std.testing.expectEqual(drawn.center, predicted.center);
}

test "TabWorkspace add, switch, and close" {
    var ws = TabWorkspace.init(std.testing.allocator);
    defer ws.deinit();
    _ = try ws.addTab(1, "main.zig", .file_code, 0, true);
    _ = try ws.addTab(2, "README.md", .file_text, 1, true);
    try std.testing.expectEqual(@as(usize, 1), ws.active);
    ws.closeTab(1);
    try std.testing.expectEqual(@as(usize, 0), ws.active);
    try std.testing.expectEqualStrings("main.zig", ws.activeTab().?.titleSlice());
}
