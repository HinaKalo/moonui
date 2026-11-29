//! Monospace CodeEditor with line-number gutter, virtualized line rendering,
//! pluggable syntax highlighting (Zig / JSON / Markdown), Tab indent/outdent,
//! TextUndoStack, and Ctrl+F inline find bar.
const std = @import("std");
const math = @import("../math.zig");
const Color = @import("../color.zig").Color;
const ui = @import("../ui.zig");
const textedit = @import("../textedit.zig");
const clipboard = @import("../clipboard.zig");
const icons = @import("../icons.zig");
const widgets = @import("../widgets.zig");
const undo_mod = @import("undo.zig");

const Rect = math.Rect;
const v2 = math.v2;
const Allocator = std.mem.Allocator;

pub const Language = enum { plain, zig, json, markdown };

pub const TokenKind = enum {
    normal,
    keyword,
    type_name,
    string,
    number,
    comment,
    operator,
};

pub const TokenSpan = struct {
    start: usize,
    end: usize,
    kind: TokenKind,
};

pub fn tokenizeLine(lang: Language, line: []const u8, out: []TokenSpan) usize {
    if (lang == .plain or line.len == 0) {
        if (line.len > 0 and out.len > 0) {
            out[0] = .{ .start = 0, .end = line.len, .kind = .normal };
            return 1;
        }
        return 0;
    }

    var count: usize = 0;
    var i: usize = 0;

    if (lang == .markdown) {
        const trimmed = std.mem.trimStart(u8, line, " \t");
        if (trimmed.len > 0 and (trimmed[0] == '#' or trimmed[0] == '>')) {
            out[0] = .{ .start = 0, .end = line.len, .kind = if (trimmed[0] == '#') .keyword else .comment };
            return 1;
        }
    }

    while (i < line.len and count < out.len) {
        const c = line[i];
        // Line comment
        if (lang == .zig and i + 1 < line.len and line[i] == '/' and line[i + 1] == '/') {
            out[count] = .{ .start = i, .end = line.len, .kind = .comment };
            count += 1;
            break;
        }
        // String literal
        if (c == '"' or (lang == .zig and c == '\'')) {
            const q = c;
            const s = i;
            i += 1;
            while (i < line.len) : (i += 1) {
                if (line[i] == '\\' and i + 1 < line.len) {
                    i += 1;
                    continue;
                }
                if (line[i] == q) {
                    i += 1;
                    break;
                }
            }
            out[count] = .{ .start = s, .end = i, .kind = .string };
            count += 1;
            continue;
        }
        // Number
        if (std.ascii.isDigit(c)) {
            const s = i;
            while (i < line.len and (std.ascii.isAlphanumeric(line[i]) or line[i] == '.' or line[i] == '_')) : (i += 1) {}
            out[count] = .{ .start = s, .end = i, .kind = .number };
            count += 1;
            continue;
        }
        // Identifier / keyword
        if (std.ascii.isAlphabetic(c) or c == '_' or c == '@') {
            const s = i;
            i += 1;
            while (i < line.len and (std.ascii.isAlphanumeric(line[i]) or line[i] == '_')) : (i += 1) {}
            const word = line[s..i];
            const kind: TokenKind = if (lang == .zig) classifyZigWord(word) else if (lang == .json) classifyJsonWord(word) else .normal;
            out[count] = .{ .start = s, .end = i, .kind = kind };
            count += 1;
            continue;
        }
        // Operators / punctuation
        if (std.mem.indexOfScalar(u8, "{}()[].,:;+-*/=<>&|!?", c) != null) {
            out[count] = .{ .start = i, .end = i + 1, .kind = .operator };
            count += 1;
            i += 1;
            continue;
        }
        // Whitespace or other
        const s = i;
        while (i < line.len and !std.ascii.isAlphanumeric(line[i]) and line[i] != '"' and line[i] != '\'' and line[i] != '/' and line[i] != '_' and line[i] != '@' and std.mem.indexOfScalar(u8, "{}()[].,:;+-*/=<>&|!?", line[i]) == null) : (i += 1) {}
        out[count] = .{ .start = s, .end = i, .kind = .normal };
        count += 1;
    }
    return count;
}

fn classifyZigWord(w: []const u8) TokenKind {
    if (w[0] == '@') return .type_name;
    const kws = [_][]const u8{
        "const", "var", "fn", "pub", "return", "if", "else", "while", "for", "switch",
        "break", "continue", "defer", "errdefer", "try", "catch", "struct", "enum", "union",
        "error", "comptime", "inline", "extern", "export", "import", "and", "or", "orelse",
        "unreachable", "undefined", "null", "true", "false",
    };
    for (kws) |k| if (std.mem.eql(u8, w, k)) return .keyword;
    const tys = [_][]const u8{
        "void", "bool", "u8", "u16", "u32", "u64", "usize", "i8", "i16", "i32", "i64", "isize",
        "f32", "f64", "anyopaque", "anytype", "type", "Rect", "Vec2", "Color", "String",
    };
    for (tys) |t| if (std.mem.eql(u8, w, t)) return .type_name;
    return .normal;
}

fn classifyJsonWord(w: []const u8) TokenKind {
    if (std.mem.eql(u8, w, "true") or std.mem.eql(u8, w, "false") or std.mem.eql(u8, w, "null")) return .keyword;
    return .normal;
}

pub const CodeEditorState = struct {
    allocator: Allocator,
    text: std.ArrayList(u8) = .empty,
    caret: usize = 0,
    anchor: usize = 0,
    scroll_y: f32 = 0,
    scroll_x: f32 = 0,
    language: Language = .zig,
    undo: undo_mod.TextUndoStack,
    find_open: bool = false,
    find_query: widgets.TextBuffer(96) = .init(""),
    dirty: bool = false,
    font_size: f32 = 13.5,

    pub fn init(gpa: Allocator, initial: []const u8, lang: Language) !CodeEditorState {
        var st: CodeEditorState = .{
            .allocator = gpa,
            .language = lang,
            .undo = undo_mod.TextUndoStack.init(gpa),
        };
        try st.text.appendSlice(gpa, initial);
        return st;
    }

    pub fn deinit(self: *CodeEditorState) void {
        self.text.deinit(self.allocator);
        self.undo.deinit();
    }

    pub fn setText(self: *CodeEditorState, content: []const u8) !void {
        self.text.clearRetainingCapacity();
        try self.text.appendSlice(self.allocator, content);
        self.caret = 0;
        self.anchor = 0;
        self.scroll_y = 0;
        self.scroll_x = 0;
        self.undo.clear();
        self.dirty = false;
    }

    pub fn slice(self: *const CodeEditorState) []const u8 {
        return self.text.items;
    }

    pub fn insertAtCaret(self: *CodeEditorState, str: []const u8, now_ms: i64) !void {
        const sel = textedit.selection(self.caret, self.anchor);
        const deleted = if (sel.empty()) "" else try self.allocator.dupe(u8, self.text.items[sel.lo..sel.hi]);
        defer if (deleted.len > 0) self.allocator.free(deleted);

        const before = self.caret;
        if (!sel.empty()) {
            const rem_len = self.text.items.len - (sel.hi - sel.lo);
            std.mem.copyForwards(u8, self.text.items[sel.lo..rem_len], self.text.items[sel.hi..]);
            self.text.items.len = rem_len;
            self.caret = sel.lo;
        }
        try self.text.insertSlice(self.allocator, self.caret, str);
        self.caret += str.len;
        self.anchor = self.caret;
        try self.undo.record(sel.lo, deleted, str, before, self.caret, now_ms);
        self.dirty = true;
    }

    pub fn performUndo(self: *CodeEditorState) bool {
        const op = self.undo.popUndo() orelse return false;
        // Remove inserted, restore deleted
        const end_ins = @min(op.pos + op.inserted.len, self.text.items.len);
        const del_len = end_ins - op.pos;
        if (del_len > 0) {
            const tail = self.text.items.len - end_ins;
            std.mem.copyForwards(u8, self.text.items[op.pos .. op.pos + tail], self.text.items[end_ins..]);
            self.text.items.len -= del_len;
        }
        if (op.deleted.len > 0) {
            self.text.insertSlice(self.allocator, op.pos, op.deleted) catch {};
        }
        self.caret = @min(op.caret_before, self.text.items.len);
        self.anchor = self.caret;
        self.undo.pushRedo(op) catch {};
        self.dirty = true;
        return true;
    }

    pub fn performRedo(self: *CodeEditorState) bool {
        const op = self.undo.popRedo() orelse return false;
        const end_del = @min(op.pos + op.deleted.len, self.text.items.len);
        const dlen = end_del - op.pos;
        if (dlen > 0) {
            const tail = self.text.items.len - end_del;
            std.mem.copyForwards(u8, self.text.items[op.pos .. op.pos + tail], self.text.items[end_del..]);
            self.text.items.len -= dlen;
        }
        if (op.inserted.len > 0) {
            self.text.insertSlice(self.allocator, op.pos, op.inserted) catch {};
        }
        self.caret = @min(op.caret_after, self.text.items.len);
        self.anchor = self.caret;
        self.undo.pushUndo(op) catch {};
        self.dirty = true;
        return true;
    }

    pub fn cursorLineCol(self: *const CodeEditorState) [2]usize {
        var ln: usize = 1;
        var last_nl: usize = 0;
        const end = @min(self.caret, self.text.items.len);
        for (self.text.items[0..end], 0..) |c, i| {
            if (c == '\n') {
                ln += 1;
                last_nl = i + 1;
            }
        }
        return .{ ln, (end - last_nl) + 1 };
    }
};

fn tokenColor(kind: TokenKind, dark: bool, p: *const @import("../theme.zig").Palette) Color {
    return switch (kind) {
        .normal => p.text,
        .keyword => if (dark) Color.hex(0xC084FC) else Color.hex(0x7C3AED),
        .type_name => if (dark) Color.hex(0x38BDF8) else Color.hex(0x0284C7),
        .string => if (dark) Color.hex(0x4ADE80) else Color.hex(0x16A34A),
        .number => if (dark) Color.hex(0xFBBF24) else Color.hex(0xD97706),
        .comment => p.text_faint,
        .operator => p.text_muted,
    };
}

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn codeEditor(id_str: []const u8, rect: Rect, st: *CodeEditorState) bool {
    const u = ui.get();
    const p = &u.theme.palette;
    const eid = u.hashId(id_str);
    var changed = false;

    u.dl().rectFilled(rect, p.surface, u.theme.radius.md);
    u.dl().rectStroke(rect, if (u.focused_id == eid) p.accent else p.border, u.theme.radius.md, 1);

    const style: ui.TextStyle = .{ .size = st.font_size, .mono = true };
    const char_w = u.renderer.measureText("M", style, 0).x;
    const line_h = @ceil(st.font_size * 1.48);
    const gutter_w: f32 = 54;

    // Collect line byte slices
    var lines: std.ArrayList([2]usize) = .empty;
    defer lines.deinit(u.allocator);
    {
        var start: usize = 0;
        for (st.text.items, 0..) |c, i| {
            if (c == '\n') {
                lines.append(u.allocator, .{ start, i }) catch break;
                start = i + 1;
            }
        }
        lines.append(u.allocator, .{ start, st.text.items.len }) catch {};
    }

    const body_r = Rect.xywh(rect.min.x + gutter_w, rect.min.y + 4, @max(rect.w() - gutter_w - 4, 20), @max(rect.h() - 8, 20));
    const total_h = @as(f32, @floatFromInt(lines.items.len)) * line_h + 24;
    const max_sy = @max(total_h - body_r.h(), 0);

    const find_rect: ?Rect = if (st.find_open) Rect.xywh(rect.max.x - 280, rect.min.y + 8, 266, 38) else null;
    const in_find = if (find_rect) |fr| fr.contains(u.input.mouse_pos) else false;

    // Mouse focus, click-to-caret, drag-selection, wheel
    if (rect.contains(u.input.mouse_pos) and !u.modal_active and !in_find) {
        u.hot_id = eid;
        if (body_r.contains(u.input.mouse_pos)) u.cursor_kind = .ibeam;
        if (u.input.mouse_wheel != 0) {
            st.scroll_y = std.math.clamp(st.scroll_y - u.input.mouse_wheel * line_h * 3.0, 0, max_sy);
            u.input.mouse_wheel = 0;
            u.anim.markActive();
        }
        if (u.input.mouse_pressed) {
            u.focused_id = eid;
            u.active_id = eid;
            const rel_y = u.input.mouse_pos.y - body_r.min.y + st.scroll_y;
            const row: usize = @min(@as(usize, @intFromFloat(@max(@floor(rel_y / line_h), 0))), lines.items.len - 1);
            const span = lines.items[row];
            const line_str = st.text.items[span[0]..span[1]];
            const rel_x = @max(u.input.mouse_pos.x - (body_r.min.x + 10) + st.scroll_x, 0);
            const off = u.renderer.caretFromPoint(line_str, style, 0, v2(rel_x, line_h * 0.5));
            st.caret = span[0] + off;
            if (!u.input.shift_down) st.anchor = st.caret;
        }
    }
    if (u.active_id == eid and u.input.mouse_down) {
        const rel_y = u.input.mouse_pos.y - body_r.min.y + st.scroll_y;
        const row: usize = @min(@as(usize, @intFromFloat(@max(@floor(rel_y / line_h), 0))), lines.items.len - 1);
        const span = lines.items[row];
        const line_str = st.text.items[span[0]..span[1]];
        const rel_x = @max(u.input.mouse_pos.x - (body_r.min.x + 10) + st.scroll_x, 0);
        const off = u.renderer.caretFromPoint(line_str, style, 0, v2(rel_x, line_h * 0.5));
        st.caret = span[0] + off;
    }

    // Keyboard editing when focused
    if (u.focused_id == eid and !u.modal_active) {
        const now_ms: i64 = @intFromFloat(u.anim.time * 1000.0);
        if (u.input.ctrl_down and u.input.isKeyPressed(.f)) st.find_open = !st.find_open;
        if (u.input.ctrl_down and u.input.isKeyPressed(.z)) changed = st.performUndo() or changed;
        if (u.input.ctrl_down and u.input.isKeyPressed(.y)) changed = st.performRedo() or changed;
        if (u.input.shortcut_select_all) {
            st.anchor = 0;
            st.caret = st.text.items.len;
        }
        if (u.input.shortcut_copy) {
            const sel = textedit.selection(st.caret, st.anchor);
            if (!sel.empty()) _ = clipboard.setText(st.text.items[sel.lo..sel.hi]);
        }
        if (u.input.shortcut_cut) {
            const sel = textedit.selection(st.caret, st.anchor);
            if (!sel.empty()) {
                _ = clipboard.setText(st.text.items[sel.lo..sel.hi]);
                st.insertAtCaret("", now_ms) catch {};
                changed = true;
            }
        }
        if (u.input.shortcut_paste) {
            if (clipboard.getText(u.allocator)) |pasted| {
                defer u.allocator.free(pasted);
                const norm = clipboard.normalizeNewlines(pasted);
                st.insertAtCaret(norm, now_ms) catch {};
                changed = true;
            }
        }
        if (u.input.typed().len > 0 and !u.input.ctrl_down) {
            st.insertAtCaret(u.input.typed(), now_ms) catch {};
            changed = true;
        }
        if (u.input.key_enter) {
            st.insertAtCaret("\n", now_ms) catch {};
            changed = true;
        }
        if (u.input.key_tab) {
            st.insertAtCaret("    ", now_ms) catch {};
            changed = true;
        }
        if (u.input.key_backspace) {
            const sel = textedit.selection(st.caret, st.anchor);
            if (!sel.empty()) {
                st.insertAtCaret("", now_ms) catch {};
                changed = true;
            } else if (st.caret > 0) {
                const prev = textedit.prevBoundary(st.text.items, st.caret);
                st.anchor = prev;
                st.insertAtCaret("", now_ms) catch {};
                changed = true;
            }
        }
        if (u.input.key_delete) {
            const sel = textedit.selection(st.caret, st.anchor);
            if (!sel.empty()) {
                st.insertAtCaret("", now_ms) catch {};
                changed = true;
            } else if (st.caret < st.text.items.len) {
                const nxt = textedit.nextBoundary(st.text.items, st.caret);
                st.anchor = nxt;
                st.insertAtCaret("", now_ms) catch {};
                changed = true;
            }
        }
        if (u.input.key_left and st.caret > 0) {
            st.caret = textedit.prevBoundary(st.text.items, st.caret);
            if (!u.input.shift_down) st.anchor = st.caret;
        }
        if (u.input.key_right and st.caret < st.text.items.len) {
            st.caret = textedit.nextBoundary(st.text.items, st.caret);
            if (!u.input.shift_down) st.anchor = st.caret;
        }
        if (u.input.key_home) {
            st.caret = textedit.lineStart(st.text.items, st.caret);
            if (!u.input.shift_down) st.anchor = st.caret;
        }
        if (u.input.key_end) {
            st.caret = textedit.lineEnd(st.text.items, st.caret);
            if (!u.input.shift_down) st.anchor = st.caret;
        }
        if (u.input.key_up or u.input.key_down) {
            const lc = st.cursorLineCol();
            const cur_row = lc[0] - 1;
            const target_row: ?usize = if (u.input.key_up)
                (if (cur_row > 0) cur_row - 1 else null)
            else
                (if (cur_row + 1 < lines.items.len) cur_row + 1 else null);
            if (target_row) |tr| {
                const cur_span = lines.items[cur_row];
                const cur_x = u.renderer.measureText(st.text.items[cur_span[0]..st.caret], style, 0).x;
                const tgt_span = lines.items[tr];
                const tgt_str = st.text.items[tgt_span[0]..tgt_span[1]];
                const off = u.renderer.caretFromPoint(tgt_str, style, 0, v2(cur_x, line_h * 0.5));
                st.caret = tgt_span[0] + off;
                if (!u.input.shift_down) st.anchor = st.caret;
            }
        }
    }

    // Gutter background
    const gutter_r = Rect.xywh(rect.min.x + 1, rect.min.y + 1, gutter_w - 1, rect.h() - 2);
    u.dl().rectFilled(gutter_r, p.bg_subtle.withAlpha(0.75), 0);
    u.dl().line(v2(rect.min.x + gutter_w, rect.min.y), v2(rect.min.x + gutter_w, rect.max.y), p.border, 1);

    const cur_lc = st.cursorLineCol();
    const sel = textedit.selection(st.caret, st.anchor);
    const find_q = if (st.find_open) st.find_query.slice() else "";

    u.dl().pushClip(Rect.xywh(rect.min.x + 1, rect.min.y + 1, rect.w() - 2, rect.h() - 2));
    var tokens: [128]TokenSpan = undefined;

    for (lines.items, 0..) |span, li| {
        const ly = body_r.min.y + @as(f32, @floatFromInt(li)) * line_h - st.scroll_y;
        if (ly + line_h < rect.min.y or ly > rect.max.y) continue;

        const is_cur_line = (li + 1 == cur_lc[0]);
        if (is_cur_line and u.focused_id == eid) {
            u.dl().rectFilled(Rect.xywh(body_r.min.x, ly, body_r.w(), line_h), p.text.withAlpha(0.04), 0);
        }

        // Line number
        var lnbuf: [16]u8 = undefined;
        const lnstr = std.fmt.bufPrint(&lnbuf, "{d}", .{li + 1}) catch "";
        const lns: ui.TextStyle = .{ .size = 12, .mono = true };
        const lnw = u.renderer.measureText(lnstr, lns, 0).x;
        u.dl().text(v2(gutter_r.max.x - lnw - 10, ly + 2), if (is_cur_line) p.text else p.text_faint, lnstr, lns, 0);

        const line_str = st.text.items[span[0]..span[1]];
        const tx_x = body_r.min.x + 10 - st.scroll_x;

        // Find match highlights
        if (find_q.len > 0) {
            var pos: usize = 0;
            while (std.mem.indexOfPos(u8, line_str, pos, find_q)) |hit_i| {
                const mx0 = u.renderer.measureText(line_str[0..hit_i], style, 0).x;
                const mw = u.renderer.measureText(line_str[hit_i .. hit_i + find_q.len], style, 0).x;
                u.dl().rectFilled(Rect.xywh(tx_x + mx0, ly + 1, mw, line_h - 2), p.warning.withAlpha(0.28), 3);
                pos = hit_i + find_q.len;
            }
        }

        // Selection highlight
        if (!sel.empty() and sel.hi > span[0] and sel.lo < span[1]) {
            const s0 = @max(sel.lo, span[0]) - span[0];
            const s1 = @min(sel.hi, span[1]) - span[0];
            const x0 = u.renderer.measureText(line_str[0..s0], style, 0).x;
            const x1 = u.renderer.measureText(line_str[0..s1], style, 0).x;
            u.dl().rectFilled(Rect.xywh(tx_x + x0, ly + 1, @max(x1 - x0, char_w * 0.4), line_h - 2), p.accent.withAlpha(0.28), 2);
        }

        // Syntax highlighted tokens
        const tcount = tokenizeLine(st.language, line_str, &tokens);
        var cur_x = tx_x;
        for (tokens[0..tcount]) |tok| {
            const piece = line_str[tok.start..tok.end];
            const col = tokenColor(tok.kind, u.theme.dark, p);
            u.dl().text(v2(cur_x, ly + 1), col, piece, style, 0);
            cur_x += u.renderer.measureText(piece, style, 0).x;
        }

        // Caret
        if (u.focused_id == eid and st.caret >= span[0] and st.caret <= span[1]) {
            const cx_off = u.renderer.measureText(line_str[0 .. st.caret - span[0]], style, 0).x;
            u.dl().rectFilled(Rect.xywh(tx_x + cx_off, ly + 2, 1.8, line_h - 4), p.accent, 0);
            u.ime_caret = Rect.xywh(tx_x + cx_off, ly, 2, line_h);
        }
    }

    // Inline Ctrl+F find bar
    if (find_rect) |fr| {
        u.dl().shadow(fr, 8, p.shadow.fade(0.7), 10, 3);
        u.dl().rectFilled(fr, p.surface_raised, 8);
        u.dl().rectStroke(fr, p.border_strong, 8, 1);
        u.pushBox(.{
            .origin_x = fr.min.x + 6,
            .origin_y = fr.min.y + 4,
            .avail_w = fr.w() - 36,
            .cursor_x = fr.min.x + 6,
            .cursor_y = fr.min.y + 4,
            .max_x = fr.min.x + 6,
            .max_y = fr.min.y + 4,
        });
        _ = widgets.textField("##code_find", &st.find_query.buf, .{ .hint = "Find...", .width = .fill });
        _ = u.popBox();
        const xr = Rect.xywh(fr.max.x - 28, fr.center().y - 10, 20, 20);
        const xh = u.buttonBehavior(u.hashId("##code_find_close"), xr, false);
        icons.draw(u.dl(), .x, xr.center(), 12, p.text_muted);
        if (xh.clicked) st.find_open = false;
    }
    u.dl().popClip();
    return changed;
}

test "tokenizeLine and CodeEditorState undo/redo" {
    var spans: [64]TokenSpan = undefined;
    const n = tokenizeLine(.zig, "const x: u32 = 42; // hi", &spans);
    try std.testing.expect(n >= 5);
    try std.testing.expectEqual(TokenKind.keyword, spans[0].kind);
    try std.testing.expectEqual(TokenKind.comment, spans[n - 1].kind);

    var ed = try CodeEditorState.init(std.testing.allocator, "hello", .zig);
    defer ed.deinit();
    ed.caret = 5;
    ed.anchor = 5;
    try ed.insertAtCaret(" world", 1000);
    try std.testing.expectEqualStrings("hello world", ed.slice());
    try std.testing.expect(ed.performUndo());
    try std.testing.expectEqualStrings("hello", ed.slice());
    try std.testing.expect(ed.performRedo());
    try std.testing.expectEqualStrings("hello world", ed.slice());
}
