//! Retained-mode chat, avatar, QR code and status components.
const std = @import("std");
const math = @import("../math.zig");
const Color = @import("../color.zig").Color;
const ui = @import("../ui.zig");
const icons = @import("../icons.zig");
const qr_mod = @import("../qr.zig");
const tree_mod = @import("tree.zig");

const Vec2 = math.Vec2;
const Rect = math.Rect;
const v2 = math.v2;
const TextStyle = ui.TextStyle;

pub const GroupPos = enum { single, first, middle, last };
pub const MsgStatus = enum { none, sending, sent, read, failed };

pub const AvatarSpec = struct {
    name: []const u8,
    size: f32 = 36,
    color: ?Color = null,
    status: ?ui.Tone = null,
    image: u32 = 0,
};

pub const QrSpec = struct {
    content: []const u8,
    size: f32 = 200,
    ecc: qr_mod.Ecc = .medium,
    quiet: u8 = 3,
};

pub const ConvRowSpec = struct {
    name: []const u8,
    preview: []const u8 = "",
    time: []const u8 = "",
    unread: u32 = 0,
    muted: bool = false,
    pinned: bool = false,
    online: bool = false,
    selected: bool = false,
    avatar_image: u32 = 0,
    ctx: ?*anyopaque = null,
    on_click: ?tree_mod.ClickHandler = null,
};

pub const MsgBubbleSpec = struct {
    own: bool = false,
    author: []const u8 = "",
    text: []const u8 = "",
    time: []const u8 = "",
    quote_author: ?[]const u8 = null,
    quote_text: ?[]const u8 = null,
    status: MsgStatus = .none,
    edited: bool = false,
    edited_label: []const u8 = "edited",
    placeholder: bool = false,
    highlight: bool = false,
    pinned: bool = false,
    essence: bool = false,
    pos: GroupPos = .single,
    show_author: bool = true,
    avatar_image: u32 = 0,
    max_width_ratio: f32 = 0.68,
    ctx: ?*anyopaque = null,
    on_click: ?tree_mod.ClickHandler = null,
    on_quote_click: ?tree_mod.ClickHandler = null,
    on_right_click: ?tree_mod.RightClickHandler = null,
    on_double_click: ?tree_mod.ClickHandler = null,
};

pub fn drawAvatarRect(u: *ui.UiContext, r: Rect, name: []const u8, image: u32, color: ?Color, status: ?ui.Tone) void {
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
    const base = color orelse palette[h % palette.len];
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

var qr_cache: [2]struct { hash: u64 = 0, len: usize = 0, qr: ?qr_mod.Qr = null } = .{ .{}, .{} };
var qr_cache_next: usize = 0;

fn cachedQr(content: []const u8, ecc: qr_mod.Ecc) ?*const qr_mod.Qr {
    const h = std.hash.Wyhash.hash(@intFromEnum(ecc), content);
    for (&qr_cache) |*e| if (e.qr != null and e.hash == h and e.len == content.len) return &e.qr.?;
    const e = &qr_cache[qr_cache_next];
    qr_cache_next = (qr_cache_next + 1) % qr_cache.len;
    e.* = .{ .hash = h, .len = content.len, .qr = qr_mod.encodeText(content, ecc) catch null };
    return if (e.qr) |*q| q else null;
}

pub fn measureQr(u: *ui.UiContext, q: QrSpec) Vec2 {
    const code = cachedQr(q.content, q.ecc) orelse return v2(0, 0);
    const n: f32 = @floatFromInt(@as(u32, code.size) + 2 * @as(u32, q.quiet));
    const scale = u.renderer.pixelScale();
    const cell = @max(@floor(q.size * scale / n), 1) / scale;
    const side = cell * n;
    return v2(side, side);
}

pub fn paintQr(u: *ui.UiContext, r: Rect, q: QrSpec) void {
    const code = cachedQr(q.content, q.ecc) orelse return;
    const n: f32 = @floatFromInt(@as(u32, code.size) + 2 * @as(u32, q.quiet));
    const scale = u.renderer.pixelScale();
    const cell = @max(@floor(q.size * scale / n), 1) / scale;
    u.dl().rectFilled(r, Color.hex(0xFFFFFF), 6);
    const ox = r.min.x + cell * @as(f32, @floatFromInt(q.quiet));
    const oy = r.min.y + cell * @as(f32, @floatFromInt(q.quiet));
    const dark = Color.hex(0x000000);
    var y: usize = 0;
    while (y < code.size) : (y += 1) {
        var x: usize = 0;
        while (x < code.size) {
            if (!code.get(x, y)) {
                x += 1;
                continue;
            }
            const start = x;
            while (x < code.size and code.get(x, y)) x += 1;
            const fx: f32 = @floatFromInt(start);
            const fy: f32 = @floatFromInt(y);
            const w: f32 = @floatFromInt(x - start);
            u.dl().rectFilled(Rect.xywh(ox + fx * cell, oy + fy * cell, w * cell, cell), dark, 0);
        }
    }
}

pub fn paintConvRow(
    tree: *tree_mod.RetainedTree,
    key: u64,
    r: Rect,
    o: ConvRowSpec,
    in_overlay: bool,
    u: *ui.UiContext,
) void {
    const t = &u.theme;
    const p = &t.palette;
    const hit = tree.nodeHitCustom(key, r, false, in_overlay, .hand, u);
    const hover_t = u.anim.toggle(key, 1, hit.hovered, t.motion.fast);
    const sel_t = u.anim.toggle(key, 12, o.selected, t.motion.normal);

    const rounding = t.radius.md;
    u.dl().rectFilled(r, p.text.withAlpha(0.05 * hover_t * (1.0 - sel_t)), rounding);
    if (sel_t > 0.001) {
        u.dl().rectFilled(r, p.accent.withAlpha(0.15 * sel_t), rounding);
        const bar_h = (r.h() - 24) * sel_t;
        u.dl().rectFilled(Rect.fromSize(v2(r.min.x, r.center().y - bar_h * 0.5), v2(3, bar_h)), p.accent, 2);
    }

    const av_s: f32 = 38;
    const av_r = Rect.fromSize(v2(r.min.x + 10, r.center().y - av_s * 0.5), v2(av_s, av_s));
    drawAvatarRect(u, av_r, o.name, o.avatar_image, null, if (o.online) .success else null);

    const tx = av_r.max.x + 10;
    const right_edge = r.max.x - 10;

    const name_style: TextStyle = .{ .size = t.type.body, .weight = if (o.selected or o.unread > 0) .semibold else .medium };
    const time_style: TextStyle = .{ .size = t.type.caption, .weight = .regular };
    const time_w = if (o.time.len > 0) u.renderer.measureText(o.time, time_style, 0).x else 0;
    if (o.time.len > 0) {
        u.dl().text(v2(right_edge - time_w, r.min.y + 11), p.text_faint, o.time, time_style, 0);
    }
    const name_w = @max(right_edge - tx - time_w - 8, 20);
    u.dl().text(v2(tx, r.min.y + 10), p.text, u.ellipsize(o.name, name_style, name_w), name_style, 0);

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

    if (hit.clicked) {
        if (o.on_click) |cb| cb(o.ctx);
    }
}

const BubbleLayout = struct {
    avail: f32,
    bubble_w: f32,
    bubble_h: f32,
    inner_w: f32,
    quote_h: f32,
    name_h: f32,
    row_h: f32,
    edited_w: f32,
    show_av: bool,
    show_name: bool,
};

fn computeBubbleLayout(u: *ui.UiContext, avail: f32, msg: MsgBubbleSpec) BubbleLayout {
    const t = &u.theme;
    const show_av = !msg.own and (msg.pos == .single or msg.pos == .first);
    const show_name = !msg.own and msg.show_author and msg.author.len > 0 and (msg.pos == .single or msg.pos == .first);
    const max_bubble_w = @max(avail * msg.max_width_ratio, 180);
    const pad_x: f32 = 13;
    const pad_y: f32 = 9;
    const body_style: TextStyle = .{ .size = t.type.body, .weight = .regular, .wrap = true };
    const meta_style: TextStyle = .{ .size = t.type.caption - 1, .weight = .regular };
    const q_style: TextStyle = .{ .size = t.type.caption, .weight = .regular };

    const text_sz = u.renderer.measureText(msg.text, body_style, max_bubble_w - pad_x * 2);
    const edited_w: f32 = if (msg.edited) u.renderer.measureText(msg.edited_label, meta_style, 0).x + 6 else 0;
    const pin_w: f32 = if (msg.pinned) u.renderer.measureText("置顶", meta_style, 0).x + 12 else 0;
    const ess_w: f32 = if (msg.essence) u.renderer.measureText("精华", meta_style, 0).x + 12 else 0;
    const tag_w = pin_w + ess_w;
    const meta_w = if (msg.time.len > 0)
        u.renderer.measureText(msg.time, meta_style, 0).x + edited_w + tag_w + (if (msg.own and msg.status != .none) @as(f32, 16) else 0)
    else
        tag_w;

    var quote_h: f32 = 0;
    var quote_w: f32 = 0;
    if (msg.quote_text) |qt| {
        const qa = msg.quote_author orelse "";
        const qaw = if (qa.len > 0) u.renderer.measureText(qa, .{ .size = t.type.caption, .weight = .semibold }, 0).x else 0;
        const qtw = u.renderer.measureText(qt, q_style, 0).x;
        quote_w = @min(@max(qaw, qtw) + 18, max_bubble_w - pad_x * 2);
        quote_h = 36;
    }

    const inner_w = @min(@max(@max(text_sz.x, quote_w), meta_w), max_bubble_w - pad_x * 2);
    const bubble_w = inner_w + pad_x * 2;
    const has_meta = msg.time.len > 0 or msg.pinned or msg.essence;
    const bubble_h = pad_y * 2 + quote_h + text_sz.y + (if (has_meta) @as(f32, 16) else 0);
    const name_h: f32 = if (show_name) 18 else 0;
    const row_h = name_h + bubble_h + (if (msg.pos == .single or msg.pos == .last) @as(f32, 6) else 0);
    return .{
        .avail = avail,
        .bubble_w = bubble_w,
        .bubble_h = bubble_h,
        .inner_w = inner_w,
        .quote_h = quote_h,
        .name_h = name_h,
        .row_h = row_h,
        .edited_w = edited_w,
        .show_av = show_av,
        .show_name = show_name,
    };
}

pub fn measureBubble(u: *ui.UiContext, avail_w: f32, msg: MsgBubbleSpec) Vec2 {
    const avail = if (std.math.isFinite(avail_w)) avail_w else 480;
    const l = computeBubbleLayout(u, avail, msg);
    return v2(avail, l.row_h);
}

pub fn paintBubble(
    tree: *tree_mod.RetainedTree,
    key: u64,
    row: Rect,
    msg: MsgBubbleSpec,
    in_overlay: bool,
    u: *ui.UiContext,
) void {
    const t = &u.theme;
    const p = &t.palette;
    const l = computeBubbleLayout(u, row.w(), msg);
    const av_s: f32 = 32;
    const av_gap: f32 = 10;
    const pad_x: f32 = 13;
    const pad_y: f32 = 9;
    const body_style: TextStyle = .{ .size = t.type.body, .weight = .regular, .wrap = true };
    const meta_style: TextStyle = .{ .size = t.type.caption - 1, .weight = .regular };
    const q_style: TextStyle = .{ .size = t.type.caption, .weight = .regular };

    const bx = if (msg.own) row.max.x - l.bubble_w else row.min.x + av_s + av_gap;
    const by = row.min.y + l.name_h;
    const br = Rect.xywh(bx, by, l.bubble_w, l.bubble_h);

    const hit = tree.nodeHitCustom(key, br, false, in_overlay, .arrow, u);
    const right_clicked = !tree.isInputBlocked(in_overlay, u) and u.input.mouse_right_pressed and br.contains(u.input.mouse_pos);
    const double_clicked = hit.hovered and u.input.mouse_double_clicked;

    if (l.show_av) {
        drawAvatarRect(u, Rect.xywh(row.min.x, by, av_s, av_s), msg.author, msg.avatar_image, null, null);
    }
    if (l.show_name) {
        u.dl().text(v2(bx + 2, row.min.y), p.text_muted, msg.author, .{ .size = t.type.caption, .weight = .semibold }, 0);
    }

    const rounding = t.radius.lg;
    const hover_t = u.anim.toggle(key, 1, hit.hovered, t.motion.fast);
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

    var quote_rect: ?Rect = null;
    if (msg.quote_text) |qt| {
        const qr = Rect.xywh(br.min.x + pad_x, cy, l.inner_w, 30);
        quote_rect = qr;
        u.dl().rectFilled(qr, if (msg.own) Color.black.withAlpha(0.16) else p.surface_raised, 6);
        u.dl().rectFilled(Rect.xywh(qr.min.x, qr.min.y + 4, 3, qr.h() - 8), if (msg.own) p.on_accent.withAlpha(0.8) else p.accent, 1.5);
        if (msg.quote_author) |qa| {
            u.dl().text(v2(qr.min.x + 10, qr.min.y + 2), if (msg.own) p.on_accent else p.accent, qa, .{ .size = t.type.caption - 1, .weight = .semibold }, l.inner_w - 14);
        }
        u.dl().pushClip(Rect.xywh(qr.min.x + 10, qr.min.y + 14, l.inner_w - 14, 16));
        u.dl().text(v2(qr.min.x + 10, qr.min.y + 14), fg_muted, qt, q_style, 0);
        u.dl().popClip();
        cy += l.quote_h;
    }

    u.dl().text(v2(br.min.x + pad_x, cy), if (msg.placeholder) fg_muted else fg, msg.text, body_style, l.inner_w + 1);

    const has_meta = msg.time.len > 0 or msg.pinned or msg.essence;
    if (has_meta) {
        const my = br.max.y - 18;
        var tag_x = br.min.x + pad_x;
        if (msg.pinned) {
            const tw = u.renderer.measureText("置顶", meta_style, 0).x;
            const tr = Rect.xywh(tag_x, my - 1, tw + 8, 15);
            u.dl().rectFilled(tr, if (msg.own) p.on_accent.withAlpha(0.18) else p.accent.withAlpha(0.14), 4);
            u.dl().text(v2(tag_x + 4, my), if (msg.own) p.on_accent else p.accent, "置顶", meta_style, 0);
            tag_x += tr.w() + 4;
        }
        if (msg.essence) {
            const tw = u.renderer.measureText("精华", meta_style, 0).x;
            const tr = Rect.xywh(tag_x, my - 1, tw + 8, 15);
            u.dl().rectFilled(tr, if (msg.own) p.on_accent.withAlpha(0.18) else t.tone(.warning).withAlpha(0.16), 4);
            u.dl().text(v2(tag_x + 4, my), if (msg.own) p.on_accent else t.tone(.warning), "精华", meta_style, 0);
        }
        if (msg.time.len > 0) {
            const tw = u.renderer.measureText(msg.time, meta_style, 0).x;
            const mx = br.max.x - pad_x - tw - (if (msg.own and msg.status != .none) @as(f32, 16) else 0);
            u.dl().text(v2(mx, my), fg_muted, msg.time, meta_style, 0);
            if (msg.edited) u.dl().text(v2(mx - l.edited_w, my), fg_muted, msg.edited_label, meta_style, 0);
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
    }

    if (hit.clicked) {
        if (quote_rect) |qr| {
            if (qr.contains(u.input.mouse_pos)) {
                if (msg.on_quote_click) |cb| cb(msg.ctx);
            } else if (msg.on_click) |cb| cb(msg.ctx);
        } else if (msg.on_click) |cb| cb(msg.ctx);
    }
    if (double_clicked) {
        if (msg.on_double_click) |cb| cb(msg.ctx);
    }
    if (right_clicked) {
        if (msg.on_right_click) |cb| cb(msg.ctx, br, u.input.mouse_pos);
    }
}
