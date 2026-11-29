//! Centralized CommandRegistry, keyboard Shortcut matcher, fuzzy search scorer,
//! and the Ctrl+K / Ctrl+Shift+P Command Palette modal widget.
const std = @import("std");
const math = @import("../math.zig");
const Color = @import("../color.zig").Color;
const ui = @import("../ui.zig");
const icons = @import("../icons.zig");
const widgets = @import("../widgets.zig");

const Vec2 = math.Vec2;
const Rect = math.Rect;
const v2 = math.v2;
const Allocator = std.mem.Allocator;

pub const Shortcut = struct {
    mods: ui.Modifiers = .{},
    key: ui.Key = .none,

    pub fn isSet(self: Shortcut) bool {
        return self.key != .none;
    }

    pub fn matches(self: Shortcut, in: *const ui.InputState) bool {
        if (self.key == .none) return false;
        return in.shortcut(self.mods, self.key);
    }

    pub fn format(self: Shortcut, buf: []u8) []const u8 {
        if (self.key == .none) return "";
        var pos: usize = 0;
        const parts = .{
            .{ self.mods.ctrl, "Ctrl+" },
            .{ self.mods.shift, "Shift+" },
            .{ self.mods.alt, "Alt+" },
            .{ self.mods.super, "Win+" },
        };
        inline for (parts) |p| {
            if (p[0] and pos + p[1].len <= buf.len) {
                @memcpy(buf[pos .. pos + p[1].len], p[1]);
                pos += p[1].len;
            }
        }
        const kl = self.key.label();
        if (pos + kl.len <= buf.len) {
            @memcpy(buf[pos .. pos + kl.len], kl);
            pos += kl.len;
        }
        return buf[0..pos];
    }
};

pub const Command = struct {
    id: []const u8,
    title: []const u8,
    category: []const u8 = "General",
    icon: ?icons.Icon = null,
    shortcut: Shortcut = .{},
    ctx: ?*anyopaque = null,
    enabled_fn: ?*const fn (?*anyopaque) bool = null,
    exec_fn: *const fn (?*anyopaque) void,

    pub fn isEnabled(self: *const Command) bool {
        if (self.enabled_fn) |f| return f(self.ctx);
        return true;
    }
};

pub const CommandRegistry = struct {
    allocator: Allocator,
    commands: std.ArrayList(Command) = .empty,

    pub fn init(gpa: Allocator) CommandRegistry {
        return .{ .allocator = gpa };
    }

    pub fn deinit(self: *CommandRegistry) void {
        self.commands.deinit(self.allocator);
    }

    pub fn register(self: *CommandRegistry, cmd: Command) !void {
        for (self.commands.items) |*existing| {
            if (std.mem.eql(u8, existing.id, cmd.id)) {
                existing.* = cmd;
                return;
            }
        }
        try self.commands.append(self.allocator, cmd);
    }

    pub fn execute(self: *const CommandRegistry, id: []const u8) bool {
        for (self.commands.items) |*c| {
            if (std.mem.eql(u8, c.id, id)) {
                if (!c.isEnabled()) return false;
                c.exec_fn(c.ctx);
                return true;
            }
        }
        return false;
    }

    pub fn find(self: *const CommandRegistry, id: []const u8) ?*const Command {
        for (self.commands.items) |*c| {
            if (std.mem.eql(u8, c.id, id)) return c;
        }
        return null;
    }

    /// Processes global command shortcuts for the current frame; returns executed command id if any.
    pub fn processShortcuts(self: *const CommandRegistry, in: *const ui.InputState) ?[]const u8 {
        for (self.commands.items) |*c| {
            if (c.shortcut.matches(in) and c.isEnabled()) {
                c.exec_fn(c.ctx);
                return c.id;
            }
        }
        return null;
    }
};

/// Case-insensitive fuzzy match score. Returns null when `query` is not a subsequence of `text`.
pub fn fuzzyScore(query: []const u8, text: []const u8) ?i32 {
    if (query.len == 0) return 0;
    var qi: usize = 0;
    var score: i32 = 0;
    var streak: i32 = 0;
    var prev_sep = true;

    for (text) |ch| {
        const lc_t = std.ascii.toLower(ch);
        const lc_q = std.ascii.toLower(query[qi]);
        if (lc_t == lc_q) {
            score += 10 + streak * 5 + (if (prev_sep) @as(i32, 12) else 0);
            streak += 1;
            qi += 1;
            if (qi == query.len) return score;
        } else {
            streak = 0;
            score -= 1;
        }
        prev_sep = (ch == ' ' or ch == ':' or ch == '/' or ch == '_' or ch == '-');
    }
    return null;
}

pub const PaletteState = struct {
    open: bool = false,
    query: widgets.TextBuffer(128) = .init(""),
    selected: usize = 0,
    scroll: f32 = 0,
};

/// Renders the centered Command Palette overlay when `st.open == true`.
/// Returns true if a command was executed this frame.
///
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn commandPalette(registry: *const CommandRegistry, st: *PaletteState) bool {
    if (!st.open) return false;
    const u = ui.get();
    const p = &u.theme.palette;

    u.modal_active = true;
    u.using_overlay = true;
    defer u.using_overlay = false;

    const full = Rect.xywh(0, 0, u.viewport.x, u.viewport.y);
    u.overlay_dl.rectFilled(full, p.scrim, 0);

    const w = @min(560.0, u.viewport.x - 40);
    const max_rows: usize = 9;
    const row_h: f32 = 38;
    const x = (u.viewport.x - w) * 0.5;
    const y = @max(68.0, u.viewport.y * 0.14);

    // Filter & sort matches
    const Match = struct { idx: usize, score: i32 };
    var matches: [256]Match = undefined;
    var mcount: usize = 0;
    const q = st.query.slice();
    for (registry.commands.items, 0..) |cmd, i| {
        if (!cmd.isEnabled()) continue;
        if (fuzzyScore(q, cmd.title)) |sc| {
            if (mcount < matches.len) {
                matches[mcount] = .{ .idx = i, .score = sc };
                mcount += 1;
            }
        } else if (fuzzyScore(q, cmd.category)) |sc| {
            if (mcount < matches.len) {
                matches[mcount] = .{ .idx = i, .score = sc - 15 };
                mcount += 1;
            }
        }
    }
    std.mem.sort(Match, matches[0..mcount], {}, struct {
        fn lt(_: void, a: Match, b: Match) bool {
            return a.score > b.score;
        }
    }.lt);

    if (mcount == 0) st.selected = 0 else if (st.selected >= mcount) st.selected = mcount - 1;

    // Keyboard navigation
    var executed = false;
    if (u.input.key_escape) {
        st.open = false;
        return false;
    }
    if (u.input.key_down and mcount > 0) {
        st.selected = (st.selected + 1) % mcount;
    } else if (u.input.key_up and mcount > 0) {
        st.selected = if (st.selected == 0) mcount - 1 else st.selected - 1;
    }

    const visible_rows = @min(@max(mcount, 1), max_rows);
    const list_h = @as(f32, @floatFromInt(visible_rows)) * row_h + 12;
    const box_h = 54 + list_h;
    const panel = Rect.xywh(x, y, w, box_h);

    if (u.input.mouse_pressed and !panel.contains(u.input.mouse_pos)) {
        st.open = false;
        return false;
    }

    u.overlay_dl.shadow(panel, u.theme.radius.lg, p.shadow.fade(0.85), 24, 8);
    u.overlay_dl.rectFilled(panel, p.surface_raised, u.theme.radius.lg);
    u.overlay_dl.rectStroke(panel, p.border_strong, u.theme.radius.lg, 1);

    // Search input row (direct keyboard capture while palette is open)
    u.pushBox(.{
        .origin_x = panel.min.x + 12,
        .origin_y = panel.min.y + 10,
        .avail_w = w - 24,
        .cursor_x = panel.min.x + 12,
        .cursor_y = panel.min.y + 10,
        .max_x = panel.min.x + 12,
        .max_y = panel.min.y + 10,
    });
    const search_id = u.hashId("##cmd_palette_search");
    u.focused_id = search_id;
    _ = widgets.textField("##cmd_palette_search", &st.query.buf, .{ .hint = "Type a command or search...", .icon = .search, .width = .fill });
    _ = u.popBox();

    u.overlay_dl.line(v2(panel.min.x, panel.min.y + 52), v2(panel.max.x, panel.min.y + 52), p.border, 1);

    const list_rect = Rect.xywh(panel.min.x + 6, panel.min.y + 58, w - 12, list_h - 10);
    if (mcount == 0) {
        u.overlay_dl.text(v2(list_rect.min.x + 14, list_rect.min.y + 10), p.text_faint, "No matching commands", .{ .size = 13 }, 0);
        return false;
    }

    // Keep selected row visible
    const sel_top = @as(f32, @floatFromInt(st.selected)) * row_h;
    if (sel_top < st.scroll) st.scroll = sel_top;
    if (sel_top + row_h > st.scroll + list_rect.h()) st.scroll = sel_top + row_h - list_rect.h();
    if (u.input.mouse_wheel != 0 and list_rect.contains(u.input.mouse_pos)) {
        const max_s = @max(@as(f32, @floatFromInt(mcount)) * row_h - list_rect.h(), 0);
        st.scroll = std.math.clamp(st.scroll - u.input.mouse_wheel * 38.0, 0, max_s);
    }

    u.overlay_dl.pushClip(list_rect);
    for (matches[0..mcount], 0..) |m, rank| {
        const ry = list_rect.min.y + @as(f32, @floatFromInt(rank)) * row_h - st.scroll;
        if (ry + row_h < list_rect.min.y or ry > list_rect.max.y) continue;

        const cmd = registry.commands.items[m.idx];
        const rr = Rect.xywh(list_rect.min.x, ry, list_rect.w(), row_h - 2);
        const hovered = rr.contains(u.input.mouse_pos);
        if (hovered) {
            u.cursor_kind = .hand;
            if (u.input.mouse_delta.x != 0 or u.input.mouse_delta.y != 0) st.selected = rank;
        }
        const is_sel = (rank == st.selected);
        if (is_sel) {
            u.overlay_dl.rectFilled(rr, p.accent.withAlpha(0.18), u.theme.radius.sm);
        } else if (hovered) {
            u.overlay_dl.rectFilled(rr, p.text.withAlpha(0.05), u.theme.radius.sm);
        }

        var tx = rr.min.x + 12;
        if (cmd.icon) |ic| {
            icons.draw(&u.overlay_dl, ic, v2(tx + 8, rr.center().y), 15, if (is_sel) p.accent else p.text_muted);
            tx += 26;
        }
        const cat_style: ui.TextStyle = .{ .size = 11, .weight = .semibold };
        const cs = u.renderer.measureText(cmd.category, cat_style, 0);
        u.overlay_dl.text(v2(tx, rr.center().y - cs.y * 0.5), p.text_faint, cmd.category, cat_style, 0);
        tx += cs.x + 10;

        const title_style: ui.TextStyle = .{ .size = 13, .weight = if (is_sel) .semibold else .regular };
        const ts = u.renderer.measureText(cmd.title, title_style, 0);
        u.overlay_dl.text(v2(tx, rr.center().y - ts.y * 0.5), p.text, cmd.title, title_style, 0);

        if (cmd.shortcut.isSet()) {
            var sbuf: [48]u8 = undefined;
            const sstr = cmd.shortcut.format(&sbuf);
            const ks: ui.TextStyle = .{ .size = 11, .mono = true };
            const ksz = u.renderer.measureText(sstr, ks, 0);
            const kr = Rect.xywh(rr.max.x - ksz.x - 20, rr.center().y - 10, ksz.x + 12, 20);
            u.overlay_dl.rectFilled(kr, p.surface, 4);
            u.overlay_dl.rectStroke(kr, p.border_strong, 4, 1);
            u.overlay_dl.text(v2(kr.min.x + 6, kr.center().y - ksz.y * 0.5), p.text_muted, sstr, ks, 0);
        }

        const clicked = hovered and u.input.mouse_released;
        if (clicked or (is_sel and u.input.key_enter)) {
            st.open = false;
            st.query.clear();
            cmd.exec_fn(cmd.ctx);
            executed = true;
            break;
        }
    }
    u.overlay_dl.popClip();
    return executed;
}

test "fuzzyScore and Shortcut formatting" {
    const sc1 = fuzzyScore("opfl", "Open File").?;
    const sc2 = fuzzyScore("open", "Open File").?;
    try std.testing.expect(sc2 > sc1);
    try std.testing.expect(fuzzyScore("xyz", "Open File") == null);

    var buf: [32]u8 = undefined;
    const s: Shortcut = .{ .mods = .{ .ctrl = true, .shift = true }, .key = .p };
    try std.testing.expectEqualStrings("Ctrl+Shift+P", s.format(&buf));
}
