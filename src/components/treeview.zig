//! Virtualized hierarchical TreeView with indent guides, icons, checkboxes,
//! expand/collapse state, and keyboard arrow navigation.
const std = @import("std");
const math = @import("../math.zig");
const Color = @import("../color.zig").Color;
const ui = @import("../ui.zig");
const icons = @import("../icons.zig");

const Rect = math.Rect;
const v2 = math.v2;
const Allocator = std.mem.Allocator;

pub const TreeNode = struct {
    id: u64,
    label: []const u8,
    icon: icons.Icon = .file,
    has_children: bool = false,
    children: []const TreeNode = &.{},
    checked: ?*bool = null,
    badge: ?[]const u8 = null,
};

pub const TreeEvent = struct {
    selected_id: ?u64 = null,
    activated_id: ?u64 = null,
    toggled_expand_id: ?u64 = null,
};

pub const TreeViewState = struct {
    expanded: std.AutoHashMap(u64, void),
    selected_id: ?u64 = null,
    scroll_y: f32 = 0,
    row_height: f32 = 26,

    pub fn init(gpa: Allocator) TreeViewState {
        return .{ .expanded = std.AutoHashMap(u64, void).init(gpa) };
    }

    pub fn deinit(self: *TreeViewState) void {
        self.expanded.deinit();
    }

    pub fn isExpanded(self: *const TreeViewState, id: u64) bool {
        return self.expanded.contains(id);
    }

    pub fn setExpanded(self: *TreeViewState, id: u64, on: bool) void {
        if (on) {
            self.expanded.put(id, {}) catch {};
        } else {
            _ = self.expanded.remove(id);
        }
    }

    pub fn toggle(self: *TreeViewState, id: u64) bool {
        if (self.isExpanded(id)) {
            _ = self.expanded.remove(id);
            return false;
        }
        self.expanded.put(id, {}) catch {};
        return true;
    }
};

const FlatRow = struct {
    node: *const TreeNode,
    depth: u16,
};

fn flattenVisible(nodes: []const TreeNode, depth: u16, st: *const TreeViewState, out: *std.ArrayList(FlatRow), gpa: Allocator) void {
    for (nodes) |*nd| {
        out.append(gpa, .{ .node = nd, .depth = depth }) catch return;
        if ((nd.has_children or nd.children.len > 0) and st.isExpanded(nd.id)) {
            flattenVisible(nd.children, depth + 1, st, out, gpa);
        }
    }
}

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn treeView(id_str: []const u8, rect: Rect, roots: []const TreeNode, st: *TreeViewState) TreeEvent {
    const u = ui.get();
    const p = &u.theme.palette;
    const tid = u.hashId(id_str);
    var ev: TreeEvent = .{};

    var flat: std.ArrayList(FlatRow) = .empty;
    defer flat.deinit(u.allocator);
    flattenVisible(roots, 0, st, &flat, u.allocator);

    const total_h = @as(f32, @floatFromInt(flat.items.len)) * st.row_height;
    const max_sy = @max(total_h - rect.h(), 0);
    st.scroll_y = std.math.clamp(st.scroll_y, 0, max_sy);

    if (rect.contains(u.input.mouse_pos) and !u.modal_active) {
        u.hot_id = tid;
        if (u.input.mouse_wheel != 0) {
            st.scroll_y = std.math.clamp(st.scroll_y - u.input.mouse_wheel * st.row_height * 3.0, 0, max_sy);
            u.input.mouse_wheel = 0;
            u.anim.markActive();
        }
        if (u.input.mouse_pressed) u.focused_id = tid;
    }

    // Keyboard navigation
    if (u.focused_id == tid and flat.items.len > 0) {
        var cur_idx: usize = 0;
        for (flat.items, 0..) |row, i| {
            if (st.selected_id == row.node.id) {
                cur_idx = i;
                break;
            }
        }
        if (u.input.key_down and cur_idx + 1 < flat.items.len) {
            st.selected_id = flat.items[cur_idx + 1].node.id;
            ev.selected_id = st.selected_id;
        } else if (u.input.key_up and cur_idx > 0) {
            st.selected_id = flat.items[cur_idx - 1].node.id;
            ev.selected_id = st.selected_id;
        } else if (u.input.key_right) {
            const cur = flat.items[cur_idx].node;
            if ((cur.has_children or cur.children.len > 0) and !st.isExpanded(cur.id)) {
                st.setExpanded(cur.id, true);
                ev.toggled_expand_id = cur.id;
            }
        } else if (u.input.key_left) {
            const cur = flat.items[cur_idx].node;
            if (st.isExpanded(cur.id)) {
                st.setExpanded(cur.id, false);
                ev.toggled_expand_id = cur.id;
            }
        } else if (u.input.key_enter) {
            ev.activated_id = flat.items[cur_idx].node.id;
        }
    }

    u.dl().pushClip(rect);
    const style: ui.TextStyle = .{ .size = 13 };
    for (flat.items, 0..) |item, i| {
        const ry = rect.min.y + @as(f32, @floatFromInt(i)) * st.row_height - st.scroll_y;
        if (ry + st.row_height < rect.min.y or ry > rect.max.y) continue;

        const rr = Rect.xywh(rect.min.x + 4, ry, rect.w() - 8, st.row_height);
        const nd = item.node;
        const is_sel = (st.selected_id == nd.id);
        const hovered = rr.contains(u.input.mouse_pos) and !u.modal_active;

        if (is_sel) {
            u.dl().rectFilled(rr, p.accent.withAlpha(0.18), u.theme.radius.sm);
        } else if (hovered) {
            u.dl().rectFilled(rr, p.text.withAlpha(0.06), u.theme.radius.sm);
        }

        // Indent guide lines
        var d: u16 = 0;
        while (d < item.depth) : (d += 1) {
            const gx = rr.min.x + 12 + @as(f32, @floatFromInt(d)) * 16;
            u.dl().line(v2(gx, rr.min.y), v2(gx, rr.max.y), p.border.withAlpha(0.6), 1);
        }

        var x = rr.min.x + 8 + @as(f32, @floatFromInt(item.depth)) * 16;
        const expandable = nd.has_children or nd.children.len > 0;
        const chev_r = Rect.xywh(x, rr.min.y, 18, rr.h());
        if (expandable) {
            const exp = st.isExpanded(nd.id);
            icons.draw(u.dl(), if (exp) .chevron_down else .chevron_right, chev_r.center(), 12, p.text_muted);
        }
        x += 18;

        if (nd.checked) |chk| {
            const cb = Rect.xywh(x, rr.center().y - 7, 14, 14);
            u.dl().rectFilled(cb, if (chk.*) p.accent else p.surface_raised, 3);
            u.dl().rectStroke(cb, if (chk.*) p.accent else p.border_strong, 3, 1);
            if (chk.*) icons.draw(u.dl(), .check, cb.center(), 10, p.on_accent);
            if (hovered and cb.contains(u.input.mouse_pos) and u.input.mouse_released) {
                chk.* = !chk.*;
            }
            x += 20;
        }

        const ic_col = if (expandable and nd.icon == .folder) p.warning else if (is_sel) p.accent else p.text_muted;
        icons.draw(u.dl(), nd.icon, v2(x + 7, rr.center().y), 14, ic_col);
        x += 20;

        const fitted = u.ellipsize(nd.label, style, @max(rr.max.x - x - 12, 10));
        const ts = u.renderer.measureText(fitted, style, 0);
        u.dl().text(v2(x, rr.center().y - ts.y * 0.5), if (is_sel) p.text else p.text_muted, fitted, style, 0);

        if (nd.badge) |b| {
            const bs: ui.TextStyle = .{ .size = 11 };
            const bsz = u.renderer.measureText(b, bs, 0);
            u.dl().text(v2(rr.max.x - bsz.x - 8, rr.center().y - bsz.y * 0.5), p.text_faint, b, bs, 0);
        }

        if (hovered) {
            u.cursor_kind = .hand;
            if (u.input.mouse_double_clicked) {
                st.selected_id = nd.id;
                if (expandable) {
                    _ = st.toggle(nd.id);
                    ev.toggled_expand_id = nd.id;
                }
                ev.activated_id = nd.id;
            } else if (u.input.mouse_released) {
                st.selected_id = nd.id;
                ev.selected_id = nd.id;
                if (expandable and (chev_r.contains(u.input.mouse_pos) or true)) {
                    _ = st.toggle(nd.id);
                    ev.toggled_expand_id = nd.id;
                }
            }
        }
    }
    u.dl().popClip();
    return ev;
}

test "TreeViewState expand and flatten" {
    var st = TreeViewState.init(std.testing.allocator);
    defer st.deinit();
    const child = [_]TreeNode{.{ .id = 2, .label = "child.zig" }};
    const roots = [_]TreeNode{.{ .id = 1, .label = "src", .icon = .folder, .children = &child }};

    var out: std.ArrayList(FlatRow) = .empty;
    defer out.deinit(std.testing.allocator);
    flattenVisible(&roots, 0, &st, &out, std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 1), out.items.len);

    out.clearRetainingCapacity();
    st.setExpanded(1, true);
    flattenVisible(&roots, 0, &st, &out, std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 2), out.items.len);
}
