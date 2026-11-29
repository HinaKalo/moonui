//! Native Direct2D + DirectWrite IM / Chat components matching MoonWin's chat skin:
//! conversation list rows, grouped message bubbles, reply quotes, time dividers,
//! system notices, search box, and message composer.
//!
//! Deprecated: immediate-mode API. See docs/immediate-mode-deprecation.md.
const std = @import("std");
const ui = @import("ui.zig");
const math = @import("math.zig");
const Color = @import("color.zig").Color;
const icons = @import("icons.zig");
const widgets = @import("widgets.zig");

const Vec2 = math.Vec2;
const Rect = math.Rect;
const v2 = math.v2;
const TextStyle = ui.TextStyle;

pub const GroupPos = enum { single, first, middle, last };
pub const MsgStatus = enum { none, sending, sent, read, failed };

pub const ConversationOptions = struct {
    name: []const u8,
    preview: []const u8 = "",
    time: []const u8 = "",
    unread: u32 = 0,
    muted: bool = false,
    pinned: bool = false,
    online: bool = false,
    selected: bool = false,
    /// Avatar picture (`ui.createImage` id); 0 = the name's initial.
    avatar_image: u32 = 0,
};

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn conversation(id_str: [:0]const u8, o: ConversationOptions) bool {
    const u = ui.get();
    const t = &u.theme;
    const p = &t.palette;
    const h: f32 = 62;
    const r = u.allocRect(v2(u.availW(), h));
    const id = u.hashId(id_str);
    const hit = u.buttonBehavior(id, r, false);
    // Off-screen rows in a scroll area only reserve their space.
    if (u.isCulled(r)) return hit.clicked;
    const hover_t = u.anim.toggle(id, 1, hit.hovered, t.motion.fast);
    const sel_t = u.anim.toggle(id, 12, o.selected, t.motion.normal);

    const rounding = t.radius.md;
    u.dl().rectFilled(r, p.text.withAlpha(0.05 * hover_t * (1.0 - sel_t)), rounding);
    if (sel_t > 0.001) {
        u.dl().rectFilled(r, p.accent.withAlpha(0.15 * sel_t), rounding);
        const bar_h = (h - 24) * sel_t;
        u.dl().rectFilled(Rect.fromSize(v2(r.min.x, r.center().y - bar_h * 0.5), v2(3, bar_h)), p.accent, 2);
    }

    // Avatar
    const av_s: f32 = 38;
    const av_r = Rect.fromSize(v2(r.min.x + 10, r.center().y - av_s * 0.5), v2(av_s, av_s));
    drawAvatarAt(u, av_r, o.name, o.avatar_image, if (o.online) .success else null);

    const tx = av_r.max.x + 10;
    const right_edge = r.max.x - 10;

    // Top row: name + time
    const name_style: TextStyle = .{ .size = t.type.body, .weight = if (o.selected or o.unread > 0) .semibold else .medium };
    const time_style: TextStyle = .{ .size = t.type.caption, .weight = .regular };
    const time_w = if (o.time.len > 0) u.renderer.measureText(o.time, time_style, 0).x else 0;
    if (o.time.len > 0) {
        u.dl().text(v2(right_edge - time_w, r.min.y + 11), p.text_faint, o.time, time_style, 0);
    }
    const name_w = @max(right_edge - tx - time_w - 8, 20);
    u.dl().text(v2(tx, r.min.y + 10), p.text, u.ellipsize(o.name, name_style, name_w), name_style, 0);

    // Bottom row: preview + unread badge
    var badge_w: f32 = 0;
    if (o.unread > 0) {
        var bbuf: [12]u8 = undefined;
        const bs = if (o.unread > 99) "99+" else std.fmt.bufPrint(&bbuf, "{d}", .{o.unread}) catch "";
        const bstyle: TextStyle = .{ .size = t.type.caption - 1, .weight = .bold };
        const bts = u.renderer.measureText(bs, bstyle, 0);
        badge_w = @max(bts.x + 11, 18);
        const br = Rect.xywh(right_edge - badge_w, r.min.y + 34, badge_w, 18);
        const bcol = if (o.muted) p.border_strong else p.accent;
        u.dl().rectFilled(br, bcol, 9);
        u.dl().text(v2(br.min.x + (badge_w - bts.x) * 0.5, br.min.y + (18 - bts.y) * 0.5), if (o.muted) p.text_muted else p.on_accent, bs, bstyle, 0);
    }
    const prev_style: TextStyle = .{ .size = t.type.label, .weight = .regular };
    const prev_w = @max(right_edge - tx - badge_w - 8, 20);
    u.dl().text(v2(tx, r.min.y + 33), p.text_muted, u.ellipsize(o.preview, prev_style, prev_w), prev_style, 0);

    return hit.clicked;
}

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn timeDivider(str: []const u8) void {
    const u = ui.get();
    const p = &u.theme.palette;
    const style: TextStyle = .{ .size = u.theme.type.caption, .weight = .medium };
    const ts = u.renderer.measureText(str, style, 0);
    const r = u.allocRect(v2(u.availW(), ts.y + 14));
    const pill = Rect.xywh(r.center().x - ts.x * 0.5 - 10, r.min.y + 4, ts.x + 20, ts.y + 6);
    u.dl().rectFilled(pill, p.surface_raised.withAlpha(0.75), pill.h() * 0.5);
    u.dl().text(v2(pill.min.x + 10, pill.min.y + 3), p.text_faint, str, style, 0);
}

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn systemNotice(str: []const u8) void {
    const u = ui.get();
    const style: TextStyle = .{ .size = u.theme.type.caption, .weight = .regular };
    const ts = u.renderer.measureText(str, style, 0);
    const r = u.allocRect(v2(u.availW(), ts.y + 8));
    u.dl().text(v2(r.center().x - ts.x * 0.5, r.min.y + 4), u.theme.palette.text_faint, str, style, 0);
}

pub const Message = struct {
    own: bool = false,
    author: []const u8 = "",
    text: []const u8 = "",
    time: []const u8 = "",
    quote_author: ?[]const u8 = null,
    quote_text: ?[]const u8 = null,
    status: MsgStatus = .none,
    /// Shows `edited_label` next to the time.
    edited: bool = false,
    edited_label: []const u8 = "edited",
    /// Muted italic-style body (placeholders such as "[Encrypted message]").
    placeholder: bool = false,
    /// Accent outline (search hit / jump target).
    highlight: bool = false,
};

pub const MessageOptions = struct {
    pos: GroupPos = .single,
    show_author: bool = true,
    /// Author avatar picture (`ui.createImage` id); 0 = the initial.
    avatar_image: u32 = 0,
    max_width_ratio: f32 = 0.68,
};

pub const MessageEvent = struct {
    clicked: bool = false,
    right_clicked: bool = false,
    double_clicked: bool = false,
    hovered: bool = false,
    /// Screen rect of the bubble (anchor for context menus).
    bubble: Rect = .{ .min = v2(0, 0), .max = v2(0, 0) },
};

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn message(id_str: [:0]const u8, msg: Message, o: MessageOptions) MessageEvent {
    const u = ui.get();
    const t = &u.theme;
    const p = &t.palette;

    const avail = u.availW();
    const av_s: f32 = 32;
    const av_gap: f32 = 10;
    const show_av = !msg.own and (o.pos == .single or o.pos == .first);
    const show_name = !msg.own and o.show_author and msg.author.len > 0 and (o.pos == .single or o.pos == .first);

    const max_bubble_w = @max(avail * o.max_width_ratio, 180);
    const pad_x: f32 = 13;
    const pad_y: f32 = 9;
    const body_style: TextStyle = .{ .size = t.type.body, .weight = .regular, .wrap = true };
    const meta_style: TextStyle = .{ .size = t.type.caption - 1, .weight = .regular };

    const text_sz = u.renderer.measureText(msg.text, body_style, max_bubble_w - pad_x * 2);
    const edited_label = msg.edited_label;
    const edited_w: f32 = if (msg.edited) u.renderer.measureText(edited_label, meta_style, 0).x + 6 else 0;
    const meta_w = if (msg.time.len > 0) u.renderer.measureText(msg.time, meta_style, 0).x + edited_w + (if (msg.own and msg.status != .none) @as(f32, 16) else 0) else 0;

    var quote_h: f32 = 0;
    var quote_w: f32 = 0;
    const q_style: TextStyle = .{ .size = t.type.caption, .weight = .regular };
    if (msg.quote_text) |qt| {
        const qa = msg.quote_author orelse "";
        const qaw = if (qa.len > 0) u.renderer.measureText(qa, .{ .size = t.type.caption, .weight = .semibold }, 0).x else 0;
        const qtw = u.renderer.measureText(qt, q_style, 0).x;
        quote_w = @min(@max(qaw, qtw) + 18, max_bubble_w - pad_x * 2);
        quote_h = 36;
    }

    const inner_w = @min(@max(@max(text_sz.x, quote_w), meta_w), max_bubble_w - pad_x * 2);
    const bubble_w = inner_w + pad_x * 2;
    const bubble_h = pad_y * 2 + quote_h + text_sz.y + (if (msg.time.len > 0) @as(f32, 16) else 0);
    const name_h: f32 = if (show_name) 18 else 0;
    const row_h = name_h + bubble_h + (if (o.pos == .single or o.pos == .last) @as(f32, 6) else 0);

    const row = u.allocRect(v2(avail, row_h));

    const bx = if (msg.own)
        row.max.x - bubble_w
    else
        row.min.x + av_s + av_gap;
    const by = row.min.y + name_h;
    const br = Rect.xywh(bx, by, bubble_w, bubble_h);

    var ev: MessageEvent = .{ .bubble = br };
    // Off-screen rows in a scroll area only reserve their space.
    if (u.isCulled(row)) return ev;

    const id = u.hashId(id_str);
    const hit = u.buttonBehavior(id, br, false);
    if (hit.hovered) u.cursor_kind = .arrow;
    ev.hovered = hit.hovered;
    ev.clicked = hit.clicked;
    ev.double_clicked = hit.hovered and u.input.mouse_double_clicked;
    ev.right_clicked = u.input.mouse_right_pressed and u.canInteract(br);

    if (show_av) {
        drawAvatarAt(u, Rect.xywh(row.min.x, by, av_s, av_s), msg.author, o.avatar_image, null);
    }
    if (show_name) {
        u.dl().text(v2(bx + 2, row.min.y), p.text_muted, msg.author, .{ .size = t.type.caption, .weight = .semibold }, 0);
    }

    const rounding = t.radius.lg;
    const hover_t = u.anim.toggle(id, 1, hit.hovered, t.motion.fast);
    if (msg.own) {
        u.dl().gradient(br, p.accent.lighten(0.05 + 0.04 * hover_t), p.accent.darken(0.06), rounding, false);
    } else {
        u.dl().rectFilled(br, Color.mix(p.surface, p.surface_raised, hover_t * 0.6), rounding);
        u.dl().rectStroke(br, p.border, rounding, 1);
    }
    if (msg.highlight) u.dl().rectStroke(br.expand(2), p.warning, rounding + 2, 2);

    var cy = br.min.y + pad_y;
    const fg = if (msg.own) p.on_accent else p.text;
    const fg_muted = if (msg.own) p.on_accent.withAlpha(0.75) else p.text_faint;

    if (msg.quote_text) |qt| {
        const qr = Rect.xywh(br.min.x + pad_x, cy, inner_w, 30);
        u.dl().rectFilled(qr, if (msg.own) Color.black.withAlpha(0.16) else p.surface_raised, 6);
        u.dl().rectFilled(Rect.xywh(qr.min.x, qr.min.y + 4, 3, qr.h() - 8), if (msg.own) p.on_accent.withAlpha(0.8) else p.accent, 1.5);
        if (msg.quote_author) |qa| {
            u.dl().text(v2(qr.min.x + 10, qr.min.y + 2), if (msg.own) p.on_accent else p.accent, qa, .{ .size = t.type.caption - 1, .weight = .semibold }, inner_w - 14);
        }
        u.dl().pushClip(Rect.xywh(qr.min.x + 10, qr.min.y + 14, inner_w - 14, 16));
        u.dl().text(v2(qr.min.x + 10, qr.min.y + 14), fg_muted, qt, q_style, 0);
        u.dl().popClip();
        cy += quote_h;
    }

    u.dl().text(v2(br.min.x + pad_x, cy), if (msg.placeholder) fg_muted else fg, msg.text, body_style, inner_w + 1);

    if (msg.time.len > 0) {
        const my = br.max.y - 18;
        const tw = u.renderer.measureText(msg.time, meta_style, 0).x;
        const mx = br.max.x - pad_x - tw - (if (msg.own and msg.status != .none) @as(f32, 16) else 0);
        u.dl().text(v2(mx, my), fg_muted, msg.time, meta_style, 0);
        if (msg.edited) u.dl().text(v2(mx - edited_w, my), fg_muted, edited_label, meta_style, 0);
        if (msg.own and msg.status != .none) {
            const ic: icons.Icon = switch (msg.status) {
                .sending => .refresh,
                .sent, .read => .check,
                .failed => .alert,
                .none => .check,
            };
            const sc = if (msg.status == .failed) p.danger else fg_muted;
            icons.draw(u.dl(), ic, v2(br.max.x - pad_x - 6, my + 7), 12, sc);
        }
    }
    return ev;
}

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn searchBox(id_str: [:0]const u8, buf: []u8, hint: [:0]const u8) bool {
    return widgets.textField(id_str, buf, .{
        .hint = hint,
        .icon = .search,
        .size = .sm,
    });
}

pub const ComposerEvent = struct {
    send: bool = false,
    attach: bool = false,
    /// The text changed this frame (typing indicators, drafts).
    edited: bool = false,
    /// Height the composer row used (it grows with multi-line drafts).
    height: f32 = 0,
};

pub const ComposerOptions = struct {
    hint: [:0]const u8 = "Message",
    send_label: [:0]const u8 = "Send",
    attach_tooltip: ?[:0]const u8 = "Attach file",
    show_attach: bool = true,
    max_lines: u32 = 6,
    disabled: bool = false,
};

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn Composer(comptime capacity: usize) type {
    return struct {
        const Self = @This();
        buf: widgets.TextBuffer(capacity) = .{},

        pub fn text(self: *const Self) []const u8 {
            return self.buf.slice();
        }
        /// The draft without leading/trailing whitespace (what gets sent).
        pub fn trimmed(self: *const Self) []const u8 {
            return std.mem.trim(u8, self.buf.slice(), " \t\r\n");
        }
        pub fn clear(self: *Self) void {
            self.buf.clear();
        }
        pub fn set(self: *Self, s: []const u8) void {
            self.buf.set(s);
        }

        /// Multi-line composer: Enter sends, Shift+Enter inserts a line break.
        pub fn draw(self: *Self, id_str: [:0]const u8, o: ComposerOptions) ComposerEvent {
            const u = ui.get();
            const avail = u.availW();
            const send_w: f32 = 84;
            const attach_w: f32 = if (o.show_attach) 34 else 0;
            const gap: f32 = 8;
            const input_w = @max(avail - send_w - attach_w - gap * (if (o.show_attach) @as(f32, 2) else 1), 120);
            const ctrl_h = widgets.ControlSize.md.height();

            var ev: ComposerEvent = .{};
            const start_y = u.box().cursor_y;
            ui.get().pushBox(.{
                .origin_x = u.box().origin_x,
                .origin_y = start_y,
                .avail_w = avail,
                .cursor_x = u.box().origin_x,
                .cursor_y = start_y,
                .max_x = u.box().origin_x,
                .max_y = start_y,
            });
            const row_top = start_y;

            // Measure the editor first so the buttons can align to its bottom.
            const x0 = u.box().origin_x;
            u.box().cursor_x = x0 + attach_w + (if (o.show_attach) gap else 0);
            u.box().same_line = true;
            u.box().row_y = row_top;
            const res = widgets.textArea(id_str, &self.buf.buf, .{
                .hint = o.hint,
                .width = .{ .px = input_w },
                .max_lines = o.max_lines,
                .disabled = o.disabled,
            });
            ev.edited = res.edited;
            if (res.submitted and self.trimmed().len > 0) ev.send = true;
            const editor_h = res.height;
            const btn_y = row_top + editor_h - ctrl_h;

            if (o.show_attach) {
                u.box().cursor_x = x0;
                u.box().same_line = true;
                u.box().row_y = btn_y;
                if (widgets.iconButton("##attach", .plus, .{ .variant = .outline, .tooltip = o.attach_tooltip, .disabled = o.disabled })) {
                    ev.attach = true;
                }
            }
            u.box().cursor_x = x0 + avail - send_w;
            u.box().same_line = true;
            u.box().row_y = btn_y;
            if (widgets.button(o.send_label, .{
                .variant = .primary,
                .width = .{ .px = send_w },
                .disabled = o.disabled or self.trimmed().len == 0,
            })) {
                ev.send = true;
            }
            _ = u.popBox();
            ev.height = editor_h;
            _ = u.allocRect(v2(avail, editor_h));
            return ev;
        }
    };
}

/// Paints a name-initials avatar into `r` (no layout allocation).
///
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn avatarAt(r: Rect, name: []const u8, status: ?ui.Tone) void {
    drawAvatarAt(ui.get(), r, name, 0, status);
}

/// Paints an avatar picture (`ui.createImage` id) as a circle into `r`;
/// `image == 0` falls back to the name's initial (still loading / none).
///
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn avatarImageAt(r: Rect, name: []const u8, image: u32, status: ?ui.Tone) void {
    drawAvatarAt(ui.get(), r, name, image, status);
}

fn drawAvatarAt(u: *ui.UiContext, r: Rect, name: []const u8, image: u32, status: ?ui.Tone) void {
    if (image != 0) {
        u.dl().image(r, image, r.w() * 0.5, 1.0);
        drawStatusDot(u, r, status);
        return;
    }
    const palette = [_]Color{
        Color.hex(0x7C6CFF), Color.hex(0x2DD4BF), Color.hex(0xF59E0B), Color.hex(0xEC4899),
        Color.hex(0x60A5FA), Color.hex(0x34D399), Color.hex(0xF87171), Color.hex(0xA78BFA),
    };
    var h: u32 = 2166136261;
    for (name) |ch| h = (h ^ ch) *% 16777619;
    const base = palette[h % palette.len];
    const s = r.w();
    u.dl().gradient(r, base.lighten(0.18), base.darken(0.12), s * 0.5, false);

    var initials: [8]u8 = undefined;
    var n: usize = 0;
    const trimmed = std.mem.trimStart(u8, name, " ");
    if (trimmed.len > 0 and trimmed[0] >= 0x80) {
        const len = std.unicode.utf8ByteSequenceLength(trimmed[0]) catch 1;
        n = @min(len, trimmed.len);
        @memcpy(initials[0..n], trimmed[0..n]);
    } else {
        var take_next = true;
        for (trimmed) |ch| {
            if (ch == ' ') {
                take_next = true;
                continue;
            }
            if (take_next and n < 2 and ch < 0x80) {
                initials[n] = std.ascii.toUpper(ch);
                n += 1;
            }
            take_next = false;
        }
    }
    const style: TextStyle = .{ .size = s * 0.4, .weight = .semibold };
    const ts = u.renderer.measureText(initials[0..n], style, 0);
    u.dl().text(v2(r.min.x + (s - ts.x) * 0.5, r.min.y + (s - ts.y) * 0.5), base.contrastText(), initials[0..n], style, 0);
    drawStatusDot(u, r, status);
}

fn drawStatusDot(u: *ui.UiContext, r: Rect, status: ?ui.Tone) void {
    const st = status orelse return;
    const dr = r.w() * 0.14;
    const dc = v2(r.max.x - dr * 1.1, r.max.y - dr * 1.1);
    u.dl().circleFilled(dc, dr + 2, u.theme.palette.bg);
    u.dl().circleFilled(dc, dr, u.theme.tone(st));
}
