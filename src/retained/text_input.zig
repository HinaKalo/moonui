//! Retained-mode text input rendering and editing (`text_field`, `text_area`).
const std = @import("std");
const math = @import("../math.zig");
const Color = @import("../color.zig").Color;
const ui = @import("../ui.zig");
const icons = @import("../icons.zig");
const widgets = @import("../widgets.zig");
const textedit = @import("../textedit.zig");
const clipboard = @import("../clipboard.zig");
const Renderer = @import("../renderer.zig").Renderer;
const tree_mod = @import("tree.zig");

const Vec2 = math.Vec2;
const Rect = math.Rect;
const v2 = math.v2;
const TextStyle = ui.TextStyle;
const PersistentState = tree_mod.PersistentState;

pub const FieldSpec = struct {
    buf: []u8,
    hint: []const u8 = "",
    icon: ?icons.Icon = null,
    width: ?f32 = null,
    password: bool = false,
    read_only: bool = false,
    submit_on_enter: bool = false,
    size: widgets.ControlSize = .md,
    disabled: bool = false,
    ctx: ?*anyopaque = null,
    on_change: ?tree_mod.ClickHandler = null,
    on_submit: ?tree_mod.ClickHandler = null,
};

pub const AreaSpec = struct {
    buf: []u8,
    hint: []const u8 = "",
    width: ?f32 = null,
    min_lines: u32 = 1,
    max_lines: u32 = 6,
    submit_on_enter: bool = true,
    disabled: bool = false,
    read_only: bool = false,
    chrome: bool = true,
    size: widgets.TextSize = .body,
    ctx: ?*anyopaque = null,
    on_change: ?tree_mod.ClickHandler = null,
    on_submit: ?tree_mod.ClickHandler = null,
    on_paste_non_text: ?tree_mod.ClickHandler = null,
};

pub fn textSizePx(t: *const ui.Theme, size: widgets.TextSize) f32 {
    return switch (size) {
        .caption => t.type.caption,
        .label => t.type.label,
        .body => t.type.body,
        .title => t.type.title,
        .heading => t.type.heading,
        .display => t.type.display,
    };
}

pub fn controlHeight(t: *const ui.Theme, size: widgets.ControlSize) f32 {
    return switch (size) {
        .sm => t.control_height - 6,
        .md => t.control_height,
        .lg => t.control_height + 8,
    };
}

fn controlIconSize(size: widgets.ControlSize) f32 {
    return switch (size) {
        .sm => 14,
        .md => 16,
        .lg => 18,
    };
}

fn controlTextSize(size: widgets.ControlSize) widgets.TextSize {
    return switch (size) {
        .sm => .label,
        .md => .body,
        .lg => .title,
    };
}

pub fn measureField(u: *ui.UiContext, max_w: f32, f: FieldSpec) Vec2 {
    const h = controlHeight(&u.theme, f.size);
    const w = f.width orelse (if (std.math.isFinite(max_w)) max_w else 220);
    return v2(w, h);
}

pub fn measureArea(u: *ui.UiContext, max_w: f32, a: AreaSpec) Vec2 {
    const style: TextStyle = .{ .size = textSizePx(&u.theme, a.size), .weight = .regular, .wrap = true };
    const pad_x: f32 = 12;
    const pad_y: f32 = 8;
    const w = a.width orelse (if (std.math.isFinite(max_w)) max_w else 240);
    const inner_w = @max(w - pad_x * 2, 20);
    const line_h = u.renderer.measureText("A", style, 0).y;
    const len = std.mem.sliceTo(a.buf, 0).len;
    const txt = a.buf[0..len];
    const content_h = if (len > 0) u.renderer.measureText(txt, style, inner_w).y else line_h;
    const min_h = line_h * @as(f32, @floatFromInt(@max(a.min_lines, 1)));
    const max_h = line_h * @as(f32, @floatFromInt(@max(a.max_lines, a.min_lines)));
    const view_h = std.math.clamp(content_h, min_h, max_h);
    return v2(w, view_h + pad_y * 2);
}

pub fn paintField(
    tree: *tree_mod.RetainedTree,
    key: u64,
    r: Rect,
    f: FieldSpec,
    in_overlay: bool,
    u: *ui.UiContext,
) void {
    const t = &u.theme;
    const p = &t.palette;
    const st = tree.stateOf(key);
    const isz = controlIconSize(f.size);
    const pad_x: f32 = 12 + (if (f.icon != null) isz + 8 else 0);
    const style: TextStyle = .{ .size = textSizePx(t, controlTextSize(f.size)), .weight = .regular };
    const text_clip = Rect{ .min = v2(r.min.x + pad_x, r.min.y + 2), .max = v2(r.max.x - 10, r.max.y - 2) };
    var len = std.mem.sliceTo(f.buf, 0).len;

    var mask_buf: [768]u8 = undefined;
    const hit = tree.nodeHitCustom(key, r, f.disabled, in_overlay, .ibeam, u);
    var focused = !f.disabled and tree.focus.focused_key == key;
    syncCaret(st, focused, f.buf[0..len]);

    const scroll_x = if (focused) st.edit_scroll else 0;
    const origin_x = text_clip.min.x - scroll_x;
    if (hit.hovered and u.input.mouse_pressed) {
        const was_focused = focused;
        tree.focus.focused_key = key;
        tree.active_key = key;
        focused = true;
        if (!was_focused) st.edit_scroll = 0;
        syncCaret(st, true, f.buf[0..len]);
        const pos = caretFromMouse(u, f.buf[0..len], style, f.password, &mask_buf, u.input.mouse_pos.x - origin_x);
        if (u.input.mouse_double_clicked and !f.password) {
            st.anchor = textedit.prevWord(f.buf[0..len], pos);
            st.caret = textedit.nextWord(f.buf[0..len], pos);
        } else {
            st.caret = pos;
            if (!u.input.shift_down or !was_focused) st.anchor = pos;
        }
    } else if (focused and tree.active_key == key and u.input.mouse_down and !u.input.mouse_pressed) {
        st.caret = caretFromMouse(u, f.buf[0..len], style, f.password, &mask_buf, u.input.mouse_pos.x - origin_x);
    }

    var edited = false;
    var submitted = false;
    if (focused) {
        const keys = handleEditKeys(u, st, f.buf, &len, false, f.read_only, f.password, null);
        edited = keys.edited;
        submitted = keys.submitted;
    }

    const hover_t = u.anim.toggle(key, 1, hit.hovered, t.motion.fast);
    const focus_t = u.anim.toggle(key, 3, focused, t.motion.normal);
    const rounding = t.radius.md;

    const prev_a = u.dl().alpha;
    if (f.disabled) u.dl().alpha *= 0.55;
    defer u.dl().alpha = prev_a;

    if (focus_t > 0.01) {
        u.dl().rectStroke(r.expand(2.5), p.accent.withAlpha(0.22 * focus_t), rounding + 2.5, 3.0);
    }
    u.dl().rectFilled(r, p.surface, rounding);
    const border = Color.mix(Color.mix(p.border, p.border_strong, hover_t), p.accent, focus_t);
    u.dl().rectStroke(r, border, rounding, 1);

    if (f.icon) |ic| {
        icons.draw(u.dl(), ic, v2(r.min.x + 12 + isz * 0.5, r.center().y), isz, Color.mix(p.text_faint, p.accent, focus_t));
    }

    const shown: []const u8 = if (len == 0) f.hint else if (f.password) maskText(&mask_buf, f.buf[0..len]) else f.buf[0..len];
    const line_h = u.renderer.measureText("A", style, 0).y;
    const ty = r.center().y - line_h * 0.5;

    const vis_w = text_clip.w();
    if (focused) {
        const caret_x = displayX(u, f.buf[0..len], style, f.password, &mask_buf, st.caret);
        if (caret_x - st.edit_scroll > vis_w - 2) st.edit_scroll = caret_x - vis_w + 2;
        if (caret_x - st.edit_scroll < 0) st.edit_scroll = caret_x;
        const full_w = if (len > 0) u.renderer.measureText(shown, style, 0).x else 0;
        if (full_w - st.edit_scroll < vis_w - 2) st.edit_scroll = @max(full_w - vis_w + 2, 0);
    }
    const x0 = text_clip.min.x - (if (focused) st.edit_scroll else 0);

    u.dl().pushClip(text_clip);
    if (focused and st.caret != st.anchor and len > 0) {
        const sel = textedit.selection(st.caret, st.anchor);
        const sx = displayX(u, f.buf[0..len], style, f.password, &mask_buf, sel.lo);
        const ex = displayX(u, f.buf[0..len], style, f.password, &mask_buf, sel.hi);
        u.dl().rectFilled(Rect.xywh(x0 + sx, ty, ex - sx, line_h), p.accent.withAlpha(0.30), 2);
    }
    if (shown.len > 0) {
        u.dl().text(v2(x0, ty), if (len == 0) p.text_faint else p.text, shown, style, 0);
    }
    if (focused) {
        const cx = x0 + displayX(u, f.buf[0..len], style, f.password, &mask_buf, st.caret);
        u.ime_caret = Rect.xywh(cx, ty, 1, line_h);
        if (@mod(u.anim.time, 1.0) < 0.55) u.dl().line(v2(cx, r.min.y + 7), v2(cx, r.max.y - 7), p.accent, 1.5);
        u.anim.keepAlive(0.6);
    }
    u.dl().popClip();

    if (focused) st.text_hash = textHash(f.buf[0..len]);
    if (edited) {
        if (f.on_change) |cb| cb(f.ctx);
    }
    if (submitted and f.submit_on_enter) {
        if (f.on_submit) |cb| cb(f.ctx);
    }
}

pub fn paintArea(
    tree: *tree_mod.RetainedTree,
    key: u64,
    r: Rect,
    a: AreaSpec,
    in_overlay: bool,
    u: *ui.UiContext,
) void {
    const t = &u.theme;
    const p = &t.palette;
    const st = tree.stateOf(key);
    const style: TextStyle = .{ .size = textSizePx(t, a.size), .weight = .regular, .wrap = true };
    const pad_x: f32 = 12;
    const pad_y: f32 = 8;
    const inner_w = @max(r.w() - pad_x * 2, 20);
    const line_h = u.renderer.measureText("A", style, 0).y;

    var len = std.mem.sliceTo(a.buf, 0).len;
    var focused = !a.disabled and tree.focus.focused_key == key;
    syncCaret(st, focused, a.buf[0..len]);

    var edited = false;
    var submitted = false;
    var non_text_pasted = false;
    if (focused) {
        var pasted_empty = false;
        const keys = handleEditKeys(u, st, a.buf, &len, true, a.read_only, false, &pasted_empty);
        edited = keys.edited;
        non_text_pasted = pasted_empty;
        submitted = keys.submitted and a.submit_on_enter;
        if (keys.submitted and !a.submit_on_enter and !a.read_only) {
            replaceSelection(st, a.buf, &len, "\n");
            edited = true;
        }
        if (keys.moved_up or keys.moved_down or keys.page_up or keys.page_down) {
            const c = caretPos(u, a.buf[0..len], style, inner_w, st.caret, line_h);
            const dy: f32 = if (keys.moved_up) -line_h else if (keys.moved_down) line_h else if (keys.page_up) -line_h * 5 else line_h * 5;
            const ty = c.pos.y + line_h * 0.5 + dy;
            if (ty < 0) {
                st.caret = 0;
            } else {
                st.caret = u.renderer.caretFromPoint(a.buf[0..len], style, inner_w, v2(c.pos.x, ty));
            }
            if (!u.input.shift_down) st.anchor = st.caret;
        }
    }

    const txt = a.buf[0..len];
    const content_h = if (len > 0) u.renderer.measureText(txt, style, inner_w).y else line_h;
    const view = Rect{ .min = v2(r.min.x + pad_x, r.min.y + pad_y), .max = v2(r.max.x - pad_x, r.max.y - pad_y) };
    const view_h = @max(view.h(), line_h);

    const hit = tree.nodeHitCustom(key, r, a.disabled, in_overlay, .ibeam, u);
    const scroll_now = if (focused) st.edit_scroll else 0;
    if (hit.hovered and u.input.mouse_pressed) {
        const was_focused = focused;
        tree.focus.focused_key = key;
        tree.active_key = key;
        focused = true;
        if (!was_focused) st.edit_scroll = 0;
        syncCaret(st, true, txt);
        const pt = v2(u.input.mouse_pos.x - view.min.x, u.input.mouse_pos.y - view.min.y + scroll_now);
        const pos = u.renderer.caretFromPoint(txt, style, inner_w, pt);
        if (u.input.mouse_double_clicked) {
            st.anchor = textedit.prevWord(txt, pos);
            st.caret = textedit.nextWord(txt, pos);
        } else {
            st.caret = pos;
            if (!u.input.shift_down or !was_focused) st.anchor = pos;
        }
    } else if (focused and tree.active_key == key and u.input.mouse_down and !u.input.mouse_pressed) {
        const pt = v2(u.input.mouse_pos.x - view.min.x, u.input.mouse_pos.y - view.min.y + scroll_now);
        st.caret = u.renderer.caretFromPoint(txt, style, inner_w, pt);
    }
    if (hit.hovered and u.input.mouse_wheel != 0 and content_h > view_h) {
        if (focused) st.edit_scroll = std.math.clamp(st.edit_scroll - u.input.mouse_wheel * line_h * 2, 0, content_h - view_h);
        u.input.mouse_wheel = 0;
    }

    const caret = caretPos(u, txt, style, inner_w, st.caret, line_h);
    if (focused) {
        if (caret.pos.y + caret.height - st.edit_scroll > view_h) st.edit_scroll = caret.pos.y + caret.height - view_h;
        if (caret.pos.y - st.edit_scroll < 0) st.edit_scroll = caret.pos.y;
        st.edit_scroll = std.math.clamp(st.edit_scroll, 0, @max(content_h - view_h, 0));
    }
    const scroll = if (focused) st.edit_scroll else 0;

    const hover_t = u.anim.toggle(key, 1, hit.hovered, t.motion.fast);
    const focus_t = u.anim.toggle(key, 3, focused, t.motion.normal);
    const rounding = t.radius.md;

    const prev_a = u.dl().alpha;
    if (a.disabled) u.dl().alpha *= 0.55;
    defer u.dl().alpha = prev_a;

    if (a.chrome) {
        if (focus_t > 0.01) u.dl().rectStroke(r.expand(2.5), p.accent.withAlpha(0.22 * focus_t), rounding + 2.5, 3.0);
        u.dl().rectFilled(r, p.surface, rounding);
        u.dl().rectStroke(r, Color.mix(Color.mix(p.border, p.border_strong, hover_t), p.accent, focus_t), rounding, 1);
    }

    u.dl().pushClip(view.expand(1));
    const origin = v2(view.min.x, view.min.y - scroll);
    if (focused and st.caret != st.anchor and len > 0) {
        const sel = textedit.selection(st.caret, st.anchor);
        const ca = caretPos(u, txt, style, inner_w, sel.lo, line_h);
        const cb = caretPos(u, txt, style, inner_w, sel.hi, line_h);
        const col = p.accent.withAlpha(0.30);
        if (@abs(ca.pos.y - cb.pos.y) < 1) {
            u.dl().rectFilled(Rect.xywh(origin.x + ca.pos.x, origin.y + ca.pos.y, cb.pos.x - ca.pos.x, ca.height), col, 2);
        } else {
            u.dl().rectFilled(Rect.xywh(origin.x + ca.pos.x, origin.y + ca.pos.y, inner_w - ca.pos.x, ca.height), col, 2);
            const mid_top = ca.pos.y + ca.height;
            if (cb.pos.y - mid_top > 1) u.dl().rectFilled(Rect.xywh(origin.x, origin.y + mid_top, inner_w, cb.pos.y - mid_top), col, 2);
            u.dl().rectFilled(Rect.xywh(origin.x, origin.y + cb.pos.y, cb.pos.x, cb.height), col, 2);
        }
    }
    if (len > 0) {
        u.dl().text(origin, p.text, txt, style, inner_w + 1);
    } else if (a.hint.len > 0) {
        u.dl().text(origin, p.text_faint, a.hint, .{ .size = style.size, .weight = .regular }, 0);
    }
    if (focused) {
        const cx = origin.x + caret.pos.x;
        const cy = origin.y + caret.pos.y;
        u.ime_caret = Rect.xywh(cx, cy, 1, caret.height);
        if (@mod(u.anim.time, 1.0) < 0.55) u.dl().line(v2(cx, cy + 2), v2(cx, cy + caret.height - 2), p.accent, 1.5);
        u.anim.keepAlive(0.6);
    }
    u.dl().popClip();

    if (focused) st.text_hash = textHash(a.buf[0..len]);
    if (edited) {
        if (a.on_change) |cb| cb(a.ctx);
    }
    if (non_text_pasted) {
        if (a.on_paste_non_text) |cb| cb(a.ctx);
    }
    if (submitted) {
        if (a.on_submit) |cb| cb(a.ctx);
    }
}

const EditKeys = struct {
    edited: bool = false,
    submitted: bool = false,
    moved_up: bool = false,
    moved_down: bool = false,
    page_up: bool = false,
    page_down: bool = false,
};

fn handleEditKeys(
    u: *ui.UiContext,
    st: *PersistentState,
    buf: []u8,
    len: *usize,
    multiline: bool,
    read_only: bool,
    secret: bool,
    non_text_paste: ?*bool,
) EditKeys {
    var r: EditKeys = .{};
    const in = &u.input;
    var sel = textedit.selection(st.caret, st.anchor);

    if (in.shortcut_select_all) {
        st.anchor = 0;
        st.caret = len.*;
        return r;
    }
    if ((in.shortcut_copy or in.shortcut_cut) and !sel.empty() and !secret) {
        _ = clipboard.setText(buf[sel.lo..sel.hi]);
    }
    if (read_only) {
        moveCaret(u, st, buf[0..len.*], multiline, &r);
        return r;
    }
    if (in.shortcut_cut and !sel.empty() and !secret) {
        len.* = textedit.deleteRange(buf, len.*, sel.lo, sel.hi);
        st.caret = sel.lo;
        st.anchor = sel.lo;
        r.edited = true;
        sel = textedit.selection(st.caret, st.anchor);
    }
    if (in.shortcut_paste) {
        if (clipboard.getText(u.allocator)) |pasted| {
            defer u.allocator.free(pasted);
            const txt = if (multiline) clipboard.normalizeNewlines(pasted) else clipboard.singleLine(pasted);
            replaceSelection(st, buf, len, txt);
            r.edited = true;
        } else if (non_text_paste) |flag| {
            flag.* = true;
        }
        sel = textedit.selection(st.caret, st.anchor);
    }
    const typed = in.typed();
    if (typed.len > 0) {
        replaceSelection(st, buf, len, typed);
        r.edited = true;
        sel = textedit.selection(st.caret, st.anchor);
    }
    if (in.key_backspace) {
        if (!sel.empty()) {
            len.* = textedit.deleteRange(buf, len.*, sel.lo, sel.hi);
            st.caret = sel.lo;
        } else if (st.caret > 0) {
            const from = if (in.ctrl_down) textedit.prevWord(buf[0..len.*], st.caret) else textedit.prevBoundary(buf[0..len.*], st.caret);
            len.* = textedit.deleteRange(buf, len.*, from, st.caret);
            st.caret = from;
        }
        st.anchor = st.caret;
        r.edited = true;
    }
    if (in.key_delete) {
        if (!sel.empty()) {
            len.* = textedit.deleteRange(buf, len.*, sel.lo, sel.hi);
            st.caret = sel.lo;
        } else if (st.caret < len.*) {
            const to = if (in.ctrl_down) textedit.nextWord(buf[0..len.*], st.caret) else textedit.nextBoundary(buf[0..len.*], st.caret);
            len.* = textedit.deleteRange(buf, len.*, st.caret, to);
        }
        st.anchor = st.caret;
        r.edited = true;
    }
    if (in.key_enter) {
        if (multiline and (in.shift_down or in.ctrl_down)) {
            replaceSelection(st, buf, len, "\n");
            r.edited = true;
        } else {
            r.submitted = true;
        }
    }
    moveCaret(u, st, buf[0..len.*], multiline, &r);
    return r;
}

fn replaceSelection(st: *PersistentState, buf: []u8, len: *usize, txt: []const u8) void {
    const sel = textedit.selection(st.caret, st.anchor);
    if (!sel.empty()) {
        len.* = textedit.deleteRange(buf, len.*, sel.lo, sel.hi);
        st.caret = sel.lo;
    }
    const n = textedit.insert(buf, len.*, st.caret, txt);
    len.* += n;
    st.caret += n;
    st.anchor = st.caret;
}

fn moveCaret(u: *ui.UiContext, st: *PersistentState, txt: []const u8, multiline: bool, r: *EditKeys) void {
    const in = &u.input;
    const sel = textedit.selection(st.caret, st.anchor);
    var moved = false;
    if (in.key_left) {
        if (!in.shift_down and !sel.empty()) {
            st.caret = sel.lo;
        } else if (in.ctrl_down) {
            st.caret = textedit.prevWord(txt, st.caret);
        } else {
            st.caret = textedit.prevBoundary(txt, st.caret);
        }
        moved = true;
    }
    if (in.key_right) {
        if (!in.shift_down and !sel.empty()) {
            st.caret = sel.hi;
        } else if (in.ctrl_down) {
            st.caret = textedit.nextWord(txt, st.caret);
        } else {
            st.caret = textedit.nextBoundary(txt, st.caret);
        }
        moved = true;
    }
    if (in.key_home) {
        st.caret = if (multiline and !in.ctrl_down) textedit.lineStart(txt, st.caret) else 0;
        moved = true;
    }
    if (in.key_end) {
        st.caret = if (multiline and !in.ctrl_down) textedit.lineEnd(txt, st.caret) else txt.len;
        moved = true;
    }
    if (multiline) {
        r.moved_up = in.key_up;
        r.moved_down = in.key_down;
        r.page_up = in.key_page_up;
        r.page_down = in.key_page_down;
    }
    if (moved and !in.shift_down) st.anchor = st.caret;
}

pub fn textHash(txt: []const u8) u64 {
    return std.hash.Wyhash.hash(0x63617265, txt);
}

fn syncCaret(st: *PersistentState, focused: bool, txt: []const u8) void {
    if (!focused) return;
    if (st.text_hash != textHash(txt)) {
        st.caret = txt.len;
        st.anchor = txt.len;
        st.edit_scroll = 0;
        st.text_hash = textHash(txt);
    }
    if (st.caret > txt.len) st.caret = txt.len;
    if (st.anchor > txt.len) st.anchor = txt.len;
}

fn byteOfCodepoint(s: []const u8, n: usize) usize {
    var i: usize = 0;
    var k: usize = 0;
    while (i < s.len and k < n) : (k += 1) i = textedit.nextBoundary(s, i);
    return i;
}

fn codepointCount(s: []const u8) usize {
    return std.unicode.utf8CountCodepoints(s) catch s.len;
}

fn maskText(out: []u8, s: []const u8) []const u8 {
    var mlen: usize = 0;
    var idx: usize = 0;
    while (idx < s.len and mlen + 3 <= out.len) {
        idx = textedit.nextBoundary(s, idx);
        out[mlen] = 0xE2;
        out[mlen + 1] = 0x80;
        out[mlen + 2] = 0xA2;
        mlen += 3;
    }
    return out[0..mlen];
}

fn displayX(u: *ui.UiContext, txt: []const u8, style: TextStyle, password: bool, mask_buf: []u8, byte: usize) f32 {
    if (byte == 0 or txt.len == 0) return 0;
    if (password) {
        const shown = maskText(mask_buf, txt);
        const n = codepointCount(txt[0..@min(byte, txt.len)]);
        return u.renderer.caretAt(shown, style, 0, @min(n * 3, shown.len)).pos.x;
    }
    return u.renderer.caretAt(txt, style, 0, byte).pos.x;
}

fn caretFromMouse(u: *ui.UiContext, txt: []const u8, style: TextStyle, password: bool, mask_buf: []u8, x: f32) usize {
    if (txt.len == 0) return 0;
    if (password) {
        const shown = maskText(mask_buf, txt);
        const mpos = u.renderer.caretFromPoint(shown, style, 0, v2(x, 2));
        return byteOfCodepoint(txt, mpos / 3);
    }
    return u.renderer.caretFromPoint(txt, style, 0, v2(x, 2));
}

fn caretPos(u: *ui.UiContext, txt: []const u8, style: TextStyle, wrap_w: f32, byte: usize, line_h: f32) Renderer.Caret {
    if (txt.len > 0 and byte == txt.len and txt[txt.len - 1] == '\n') {
        const prev = u.renderer.caretAt(txt, style, wrap_w, txt.len - 1);
        return .{ .pos = v2(0, prev.pos.y + prev.height), .height = prev.height };
    }
    const c = u.renderer.caretAt(txt, style, wrap_w, byte);
    return .{ .pos = c.pos, .height = if (c.height > 0) c.height else line_h };
}
