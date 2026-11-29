//! Virtualized enterprise DataGrid supporting 100,000+ rows at 60fps,
//! resizable columns, sticky sortable headers, multi-selection, and keyboard navigation.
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

pub const ColumnAlign = enum { left, center, right };

pub const Column = struct {
    title: []const u8,
    width: f32 = 140,
    min_width: f32 = 60,
    align_h: ColumnAlign = .left,
    sortable: bool = true,
    resizable: bool = true,
};

pub const SortDir = enum { asc, desc };

pub const DataGridEvent = struct {
    sorted_col: ?usize = null,
    sort_dir: SortDir = .asc,
    activated_row: ?usize = null,
    context_row: ?usize = null,
    selection_changed: bool = false,
};

pub const DataGridState = struct {
    scroll_y: f32 = 0,
    scroll_x: f32 = 0,
    focused_row: ?usize = null,
    anchor_row: ?usize = null,
    selected: std.AutoHashMap(usize, void),
    sort_col: ?usize = null,
    sort_dir: SortDir = .asc,
    resizing_col: ?usize = null,
    resize_start_x: f32 = 0,
    resize_start_w: f32 = 0,
    row_height: f32 = 30,
    header_height: f32 = 34,
    zebra: bool = true,

    pub fn init(gpa: Allocator) DataGridState {
        return .{ .selected = std.AutoHashMap(usize, void).init(gpa) };
    }

    pub fn deinit(self: *DataGridState) void {
        self.selected.deinit();
    }

    pub fn isSelected(self: *const DataGridState, row: usize) bool {
        return self.selected.contains(row);
    }

    pub fn selectSingle(self: *DataGridState, row: usize) void {
        self.selected.clearRetainingCapacity();
        self.selected.put(row, {}) catch {};
        self.focused_row = row;
        self.anchor_row = row;
    }

    pub fn toggleRow(self: *DataGridState, row: usize) void {
        if (self.selected.contains(row)) {
            _ = self.selected.remove(row);
        } else {
            self.selected.put(row, {}) catch {};
        }
        self.focused_row = row;
        self.anchor_row = row;
    }

    pub fn selectRange(self: *DataGridState, to_row: usize) void {
        const from = self.anchor_row orelse to_row;
        const lo = @min(from, to_row);
        const hi = @max(from, to_row);
        self.selected.clearRetainingCapacity();
        var r = lo;
        while (r <= hi) : (r += 1) {
            self.selected.put(r, {}) catch break;
        }
        self.focused_row = to_row;
    }
};

pub const CellTextFn = *const fn (?*anyopaque, usize, usize, []u8) []const u8;

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn dataGrid(
    id_str: []const u8,
    rect: Rect,
    st: *DataGridState,
    columns: []Column,
    row_count: usize,
    ctx: ?*anyopaque,
    cell_fn: CellTextFn,
) DataGridEvent {
    const u = ui.get();
    const p = &u.theme.palette;
    const grid_id = u.hashId(id_str);
    var ev: DataGridEvent = .{ .sort_dir = st.sort_dir };

    u.dl().rectFilled(rect, p.surface, u.theme.radius.md);
    u.dl().rectStroke(rect, p.border, u.theme.radius.md, 1);

    const header_r = Rect.xywh(rect.min.x, rect.min.y, rect.w(), st.header_height);
    const body_r = Rect.xywh(rect.min.x, header_r.max.y, rect.w(), @max(rect.h() - st.header_height, 1));

    var total_col_w: f32 = 0;
    for (columns) |c| total_col_w += c.width;
    const max_sx = @max(total_col_w - rect.w() + 12, 0);
    st.scroll_x = std.math.clamp(st.scroll_x, 0, max_sx);

    // 1. Sticky Header
    u.dl().pushClip(header_r);
    u.dl().rectFilled(header_r, p.bg_subtle, 0);
    var cx = header_r.min.x - st.scroll_x;
    for (columns, 0..) |*col, ci| {
        const cr = Rect.xywh(cx, header_r.min.y, col.width, header_r.h());
        const resizer = Rect.xywh(cr.max.x - 4, cr.min.y, 8, cr.h());
        const hov_res = col.resizable and resizer.contains(u.input.mouse_pos);
        if (hov_res or st.resizing_col == ci) {
            u.cursor_kind = .resize_ew;
            if (hov_res and u.input.mouse_pressed) {
                st.resizing_col = ci;
                st.resize_start_x = u.input.mouse_pos.x;
                st.resize_start_w = col.width;
            }
        }
        if (st.resizing_col == ci) {
            if (u.input.mouse_down) {
                col.width = @max(col.min_width, st.resize_start_w + (u.input.mouse_pos.x - st.resize_start_x));
            } else {
                st.resizing_col = null;
            }
        }

        const hdr_hit = cr.contains(u.input.mouse_pos) and !hov_res and st.resizing_col == null;
        if (hdr_hit and col.sortable) {
            u.cursor_kind = .hand;
            u.dl().rectFilled(cr, p.text.withAlpha(0.05), 0);
            if (u.input.mouse_released) {
                if (st.sort_col == ci) {
                    st.sort_dir = if (st.sort_dir == .asc) .desc else .asc;
                } else {
                    st.sort_col = ci;
                    st.sort_dir = .asc;
                }
                ev.sorted_col = ci;
                ev.sort_dir = st.sort_dir;
            }
        }

        const hstyle: ui.TextStyle = .{ .size = 12, .weight = .semibold };
        const ts = u.renderer.measureText(col.title, hstyle, 0);
        const tx = switch (col.align_h) {
            .left => cr.min.x + 12,
            .center => cr.center().x - ts.x * 0.5,
            .right => cr.max.x - ts.x - 20,
        };
        u.dl().text(v2(tx, cr.center().y - ts.y * 0.5), p.text_muted, col.title, hstyle, 0);
        if (st.sort_col == ci) {
            icons.draw(u.dl(), if (st.sort_dir == .asc) .chevron_up else .chevron_down, v2(cr.max.x - 14, cr.center().y), 12, p.accent);
        }
        u.dl().line(v2(cr.max.x - 0.5, cr.min.y + 6), v2(cr.max.x - 0.5, cr.max.y - 6), p.border, 1);
        cx += col.width;
    }
    u.dl().line(v2(header_r.min.x, header_r.max.y - 0.5), v2(header_r.max.x, header_r.max.y - 0.5), p.border_strong, 1);
    u.dl().popClip();

    // 2. Scroll & Keyboard Navigation
    const vr = retained_layout.computeVisibleRange(st.scroll_y, body_r.h(), st.row_height, row_count, 2);
    const max_sy = @max(vr.total_h - body_r.h(), 0);
    st.scroll_y = std.math.clamp(st.scroll_y, 0, max_sy);

    if (body_r.contains(u.input.mouse_pos) and !u.modal_active) {
        u.hot_id = grid_id;
        if (u.input.mouse_wheel != 0) {
            if (u.input.shift_down) {
                st.scroll_x = std.math.clamp(st.scroll_x - u.input.mouse_wheel * 48.0, 0, max_sx);
            } else {
                st.scroll_y = std.math.clamp(st.scroll_y - u.input.mouse_wheel * st.row_height * 3.0, 0, max_sy);
            }
            u.input.mouse_wheel = 0;
            u.anim.markActive();
        }
        if (u.input.mouse_wheel_x != 0) {
            st.scroll_x = std.math.clamp(st.scroll_x + u.input.mouse_wheel_x * 48.0, 0, max_sx);
            u.input.mouse_wheel_x = 0;
        }
        if (u.input.mouse_pressed) u.focused_id = grid_id;
    }

    if (u.focused_id == grid_id and row_count > 0) {
        const cur = st.focused_row orelse 0;
        var next_r: ?usize = null;
        if (u.input.key_down) next_r = @min(cur + 1, row_count - 1);
        if (u.input.key_up) next_r = if (cur > 0) cur - 1 else 0;
        if (u.input.key_page_down) next_r = @min(cur + 12, row_count - 1);
        if (u.input.key_page_up) next_r = if (cur > 12) cur - 12 else 0;
        if (u.input.key_home and u.input.ctrl_down) next_r = 0;
        if (u.input.key_end and u.input.ctrl_down) next_r = row_count - 1;
        if (next_r) |nr| {
            st.selectSingle(nr);
            ev.selection_changed = true;
            const rtop = @as(f32, @floatFromInt(nr)) * st.row_height;
            if (rtop < st.scroll_y) st.scroll_y = rtop;
            if (rtop + st.row_height > st.scroll_y + body_r.h()) st.scroll_y = rtop + st.row_height - body_r.h();
        }
        if (u.input.key_enter) {
            if (st.focused_row) |fr| ev.activated_row = fr;
        }
    }

    // 3. Virtualized Visible Rows
    const vr2 = retained_layout.computeVisibleRange(st.scroll_y, body_r.h(), st.row_height, row_count, 2);
    u.dl().pushClip(body_r);
    var cell_buf: [256]u8 = undefined;
    const cstyle: ui.TextStyle = .{ .size = 13 };

    var row = vr2.start;
    while (row < vr2.end) : (row += 1) {
        const ry = body_r.min.y + @as(f32, @floatFromInt(row)) * st.row_height - st.scroll_y;
        const rr = Rect.xywh(body_r.min.x, ry, body_r.w(), st.row_height);
        const is_sel = st.isSelected(row);
        const hovered = rr.contains(u.input.mouse_pos) and !u.modal_active;

        if (is_sel) {
            u.dl().rectFilled(rr, p.accent.withAlpha(0.18), 0);
        } else if (hovered) {
            u.dl().rectFilled(rr, p.text.withAlpha(0.05), 0);
        } else if (st.zebra and (row & 1) == 1) {
            u.dl().rectFilled(rr, p.bg_subtle.withAlpha(0.42), 0);
        }

        if (hovered) {
            if (u.input.mouse_double_clicked) {
                st.selectSingle(row);
                ev.activated_row = row;
            } else if (u.input.mouse_pressed) {
                if (u.input.shift_down) {
                    st.selectRange(row);
                } else if (u.input.ctrl_down) {
                    st.toggleRow(row);
                } else {
                    st.selectSingle(row);
                }
                ev.selection_changed = true;
            } else if (u.input.mouse_right_pressed) {
                if (!is_sel) st.selectSingle(row);
                ev.context_row = row;
            }
        }

        var col_x = body_r.min.x - st.scroll_x;
        for (columns, 0..) |col, ci| {
            const cr = Rect.xywh(col_x, ry, col.width, st.row_height);
            col_x += col.width;
            if (cr.max.x < body_r.min.x or cr.min.x > body_r.max.x) continue;

            const raw_txt = cell_fn(ctx, row, ci, &cell_buf);
            const fitted = u.ellipsize(raw_txt, cstyle, @max(col.width - 20, 10));
            const ts = u.renderer.measureText(fitted, cstyle, 0);
            const tx = switch (col.align_h) {
                .left => cr.min.x + 12,
                .center => cr.center().x - ts.x * 0.5,
                .right => cr.max.x - ts.x - 12,
            };
            u.dl().text(v2(tx, cr.center().y - ts.y * 0.5), if (is_sel) p.text else p.text_muted, fitted, cstyle, 0);
        }
        u.dl().line(v2(rr.min.x, rr.max.y - 0.5), v2(rr.max.x, rr.max.y - 0.5), p.border.withAlpha(0.45), 1);
    }

    // Vertical scrollbar
    if (max_sy > 1) {
        const track = Rect.xywh(body_r.max.x - 8, body_r.min.y + 4, 5, body_r.h() - 8);
        const th = @max(track.h() * (body_r.h() / vr2.total_h), 26);
        const ty = track.min.y + (track.h() - th) * (st.scroll_y / max_sy);
        u.dl().rectFilled(Rect.xywh(track.min.x, ty, 5, th), p.border_strong.withAlpha(0.75), 2.5);
    }
    u.dl().popClip();
    return ev;
}

test "DataGridState selection modes" {
    var st = DataGridState.init(std.testing.allocator);
    defer st.deinit();
    st.selectSingle(2);
    try std.testing.expect(st.isSelected(2));
    st.selectRange(5);
    try std.testing.expect(st.isSelected(2) and st.isSelected(3) and st.isSelected(4) and st.isSelected(5));
    try std.testing.expect(!st.isSelected(1));
    st.toggleRow(3);
    try std.testing.expect(!st.isSelected(3));
}
