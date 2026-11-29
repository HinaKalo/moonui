//! Multi-level MenuBar, TitleBar (with Win11 Snap Layouts & frameless drag),
//! ToolBar, BreadcrumbBar, and StatusBar components.
const std = @import("std");
const math = @import("../math.zig");
const Color = @import("../color.zig").Color;
const ui = @import("../ui.zig");
const app = @import("../app.zig");
const icons = @import("../icons.zig");
const widgets = @import("../widgets.zig");

const Vec2 = math.Vec2;
const Rect = math.Rect;
const v2 = math.v2;

pub const MenuEntryKind = enum { action, separator, submenu, check };

pub const MenuEntry = struct {
    id: u32 = 0,
    kind: MenuEntryKind = .action,
    label: []const u8 = "",
    shortcut: []const u8 = "",
    icon: ?icons.Icon = null,
    checked: bool = false,
    disabled: bool = false,
    children: []const MenuEntry = &.{},
};

pub const TopMenu = struct {
    label: []const u8,
    items: []const MenuEntry,
};

pub const MenuBarState = struct {
    open_top: ?usize = null,
    hover_sub_idx: ?usize = null,
};

/// Draws a horizontal MenuBar inside `bar_rect` with multi-level cascading submenus.
/// Returns the chosen `MenuEntry.id` (> 0) or null.
///
/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn menuBar(bar_rect: Rect, menus: []const TopMenu, state: *MenuBarState) ?u32 {
    const u = ui.get();
    const p = &u.theme.palette;
    var chosen: ?u32 = null;
    var x = bar_rect.min.x;

    var anchor_rects: [16]Rect = undefined;
    const count = @min(menus.len, anchor_rects.len);

    for (menus[0..count], 0..) |m, i| {
        const style: ui.TextStyle = .{ .size = u.theme.type.label, .weight = .medium };
        const ts = u.renderer.measureText(m.label, style, 0);
        const bw = ts.x + 18;
        const r = Rect.xywh(x, bar_rect.min.y + 3, bw, bar_rect.h() - 6);
        anchor_rects[i] = r;
        app.addTitlebarExclude(r);
        x += bw + 2;

        const hovered = r.contains(u.input.mouse_pos);
        const is_open = (state.open_top == i);
        if (hovered) {
            u.cursor_kind = .hand;
            if (state.open_top != null and state.open_top.? != i) {
                state.open_top = i;
                state.hover_sub_idx = null;
            }
            if (u.input.mouse_pressed) {
                state.open_top = if (is_open) null else i;
                state.hover_sub_idx = null;
            }
        }
        if (is_open) {
            u.dl().rectFilled(r, p.accent.withAlpha(0.16), u.theme.radius.sm);
        } else if (hovered) {
            u.dl().rectFilled(r, p.text.withAlpha(0.07), u.theme.radius.sm);
        }
        u.dl().text(v2(r.min.x + 9, r.center().y - ts.y * 0.5), if (is_open) p.text else p.text_muted, m.label, style, 0);
    }

    if (state.open_top) |ti| {
        if (ti < count) {
            const anchor = anchor_rects[ti];
            u.using_overlay = true;
            defer u.using_overlay = false;
            u.modal_active = true;

            if (u.input.key_escape) {
                state.open_top = null;
                return null;
            }

            var any_hit_popup = anchor.contains(u.input.mouse_pos);
            const drop_pos = v2(anchor.min.x, anchor.max.y + 4);
            const res = drawMenuPopup(drop_pos, menus[ti].items, &state.hover_sub_idx, &any_hit_popup, true);
            if (res) |cid| {
                chosen = cid;
                state.open_top = null;
                state.hover_sub_idx = null;
            } else if (u.input.mouse_pressed and !any_hit_popup) {
                state.open_top = null;
                state.hover_sub_idx = null;
            }
        }
    }
    return chosen;
}

fn drawMenuPopup(
    origin: Vec2,
    items: []const MenuEntry,
    hover_sub: *?usize,
    any_hit: *bool,
    allow_sub: bool,
) ?u32 {
    const u = ui.get();
    const p = &u.theme.palette;

    var max_w: f32 = 210;
    var total_h: f32 = 8;
    const item_h: f32 = 28;
    const sep_h: f32 = 9;

    for (items) |it| {
        if (it.kind == .separator) {
            total_h += sep_h;
        } else {
            total_h += item_h;
            const lw = u.renderer.measureText(it.label, .{ .size = 13 }, 0).x;
            const sw = if (it.shortcut.len > 0) u.renderer.measureText(it.shortcut, .{ .size = 11, .mono = true }, 0).x + 24 else 0;
            max_w = @max(max_w, lw + sw + 62);
        }
    }

    var px = origin.x;
    var py = origin.y;
    if (px + max_w > u.viewport.x - 8) px = @max(8, u.viewport.x - max_w - 8);
    if (py + total_h > u.viewport.y - 8) py = @max(8, u.viewport.y - total_h - 8);

    const popup_r = Rect.xywh(px, py, max_w, total_h);
    if (popup_r.contains(u.input.mouse_pos)) any_hit.* = true;

    u.overlay_dl.shadow(popup_r, u.theme.radius.md, p.shadow.fade(0.8), 16, 5);
    u.overlay_dl.rectFilled(popup_r, p.surface_raised, u.theme.radius.md);
    u.overlay_dl.rectStroke(popup_r, p.border_strong, u.theme.radius.md, 1);

    var cy = py + 4;
    var chosen: ?u32 = null;
    for (items, 0..) |it, idx| {
        if (it.kind == .separator) {
            u.overlay_dl.line(v2(px + 8, cy + sep_h * 0.5), v2(px + max_w - 8, cy + sep_h * 0.5), p.border, 1);
            cy += sep_h;
            continue;
        }
        const rr = Rect.xywh(px + 4, cy, max_w - 8, item_h);
        cy += item_h;
        const hovered = !it.disabled and rr.contains(u.input.mouse_pos);
        if (hovered) {
            u.cursor_kind = .hand;
            if (allow_sub) {
                hover_sub.* = if (it.kind == .submenu) idx else null;
            }
            u.overlay_dl.rectFilled(rr, p.accent.withAlpha(0.16), u.theme.radius.sm);
        } else if (allow_sub and hover_sub.* == idx) {
            u.overlay_dl.rectFilled(rr, p.text.withAlpha(0.06), u.theme.radius.sm);
        }

        const fg = if (it.disabled) p.text_faint else p.text;
        if (it.kind == .check and it.checked) {
            icons.draw(&u.overlay_dl, .check, v2(rr.min.x + 14, rr.center().y), 13, p.accent);
        } else if (it.icon) |ic| {
            icons.draw(&u.overlay_dl, ic, v2(rr.min.x + 14, rr.center().y), 14, if (it.disabled) p.text_faint else p.text_muted);
        }

        const ts = u.renderer.measureText(it.label, .{ .size = 13 }, 0);
        u.overlay_dl.text(v2(rr.min.x + 30, rr.center().y - ts.y * 0.5), fg, it.label, .{ .size = 13 }, 0);

        if (it.kind == .submenu) {
            icons.draw(&u.overlay_dl, .chevron_right, v2(rr.max.x - 14, rr.center().y), 13, p.text_muted);
        } else if (it.shortcut.len > 0) {
            const ss: ui.TextStyle = .{ .size = 11, .mono = true };
            const ssz = u.renderer.measureText(it.shortcut, ss, 0);
            u.overlay_dl.text(v2(rr.max.x - ssz.x - 10, rr.center().y - ssz.y * 0.5), p.text_faint, it.shortcut, ss, 0);
        }

        if (hovered and u.input.mouse_released and it.kind != .submenu and it.id != 0) {
            chosen = it.id;
        }

        if (allow_sub and it.kind == .submenu and hover_sub.* == idx and it.children.len > 0) {
            var dummy: ?usize = null;
            if (drawMenuPopup(v2(popup_r.max.x + 2, rr.min.y - 4), it.children, &dummy, any_hit, false)) |sub_id| {
                chosen = sub_id;
            }
        }
    }
    return chosen;
}

// ---- Win11 Frameless TitleBar (with Snap Layouts) ----

pub const TitleBarOptions = struct {
    title: []const u8,
    subtitle: ?[]const u8 = null,
    height: f32 = 38,
    icon: icons.Icon = .layers,
    menus: []const TopMenu = &.{},
    menu_state: ?*MenuBarState = null,
    search_hint: ?[]const u8 = "Search commands (Ctrl+K)",
};

pub const TitleBarResult = struct {
    rect: Rect,
    menu_id: ?u32 = null,
    search_clicked: bool = false,
};

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn titleBar(opts: TitleBarOptions) TitleBarResult {
    const u = ui.get();
    const p = &u.theme.palette;
    const r = Rect.xywh(0, 0, u.viewport.x, opts.height);
    var res: TitleBarResult = .{ .rect = r };

    u.dl().rectFilled(r, p.bg_subtle, 0);
    u.dl().line(v2(0, r.max.y - 0.5), v2(r.max.x, r.max.y - 0.5), p.border, 1);
    app.setTitlebarRegion(r);

    // App brand icon + title
    const badge_r = Rect.xywh(10, (opts.height - 22) * 0.5, 22, 22);
    u.dl().rectFilled(badge_r, p.accent.withAlpha(0.18), 6);
    icons.draw(u.dl(), opts.icon, badge_r.center(), 14, p.accent);

    var cursor_x: f32 = badge_r.max.x + 8;
    const tstyle: ui.TextStyle = .{ .size = 13, .weight = .semibold };
    const tsz = u.renderer.measureText(opts.title, tstyle, 0);
    u.dl().text(v2(cursor_x, r.center().y - tsz.y * 0.5), p.text, opts.title, tstyle, 0);
    cursor_x += tsz.x + 14;

    if (opts.menus.len > 0 and opts.menu_state != null) {
        const mr = Rect.xywh(cursor_x, 0, @min(460, u.viewport.x * 0.4), opts.height);
        res.menu_id = menuBar(mr, opts.menus, opts.menu_state.?);
        cursor_x += @as(f32, @floatFromInt(opts.menus.len)) * 56 + 12;
    }

    // Window caption buttons (Win11 style: 46xH each)
    const btn_w: f32 = 46;
    const close_r = Rect.xywh(r.max.x - btn_w, 0, btn_w, opts.height);
    const max_r = Rect.xywh(close_r.min.x - btn_w, 0, btn_w, opts.height);
    const min_r = Rect.xywh(max_r.min.x - btn_w, 0, btn_w, opts.height);

    app.addTitlebarExclude(close_r);
    app.addTitlebarExclude(min_r);
    // Register maximize button rect for Windows 11 Snap Layouts!
    app.setSnapMaximizeRect(max_r);

    // Centered search pill (command palette trigger)
    if (opts.search_hint) |hint| {
        const sw = @min(300.0, min_r.min.x - cursor_x - 24);
        if (sw > 140) {
            const sx = @max(cursor_x + 8, (u.viewport.x - sw) * 0.5);
            const sr = Rect.xywh(sx, (opts.height - 26) * 0.5, sw, 26);
            app.addTitlebarExclude(sr);
            const hit = u.buttonBehavior(u.hashId("##tb_search"), sr, false);
            u.dl().rectFilled(sr, if (hit.hovered) p.surface_raised else p.surface.withAlpha(0.8), 6);
            u.dl().rectStroke(sr, if (hit.hovered) p.border_strong else p.border, 6, 1);
            icons.draw(u.dl(), .search, v2(sr.min.x + 14, sr.center().y), 13, p.text_faint);
            const hs: ui.TextStyle = .{ .size = 12 };
            const hsz = u.renderer.measureText(hint, hs, 0);
            u.dl().text(v2(sr.min.x + 28, sr.center().y - hsz.y * 0.5), p.text_faint, hint, hs, 0);
            if (hit.clicked) res.search_clicked = true;
        }
    }

    // Minimize
    const hit_min = u.buttonBehavior(u.hashId("##tb_min"), min_r, false);
    if (hit_min.hovered) u.dl().rectFilled(min_r, p.text.withAlpha(0.08), 0);
    u.dl().line(v2(min_r.center().x - 5, min_r.center().y), v2(min_r.center().x + 5, min_r.center().y), p.text_muted, 1.2);
    if (hit_min.clicked) app.minimize(app.currentWindowId());

    // Maximize / Restore (also handled natively on HTMAXBUTTON hover/click for Snap Layouts)
    const max_hovered = max_r.contains(u.input.mouse_pos);
    if (max_hovered) u.dl().rectFilled(max_r, p.text.withAlpha(0.08), 0);
    const mr_icon = Rect.xywh(max_r.center().x - 4.5, max_r.center().y - 4.5, 9, 9);
    u.dl().rectStroke(mr_icon, p.text_muted, 1.5, 1.2);

    // Close
    const hit_close = u.buttonBehavior(u.hashId("##tb_close"), close_r, false);
    if (hit_close.hovered) u.dl().rectFilled(close_r, Color.hex(0xE81123), 0);
    const close_fg = if (hit_close.hovered) Color.white else p.text_muted;
    u.dl().line(v2(close_r.center().x - 4.5, close_r.center().y - 4.5), v2(close_r.center().x + 4.5, close_r.center().y + 4.5), close_fg, 1.3);
    u.dl().line(v2(close_r.center().x + 4.5, close_r.center().y - 4.5), v2(close_r.center().x - 4.5, close_r.center().y + 4.5), close_fg, 1.3);
    if (hit_close.clicked) app.closeWindow(app.currentWindowId());

    return res;
}

// ---- ToolBar, BreadcrumbBar & StatusBar ----

pub const ToolBarItem = struct {
    id: u32 = 0,
    icon: icons.Icon = .file,
    label: ?[]const u8 = null,
    tooltip: ?[:0]const u8 = null,
    active: bool = false,
    separator: bool = false,
};

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn toolBar(bar_rect: Rect, items: []const ToolBarItem) ?u32 {
    const u = ui.get();
    const p = &u.theme.palette;
    u.dl().rectFilled(bar_rect, p.bg_subtle, 0);
    u.dl().line(v2(bar_rect.min.x, bar_rect.max.y - 0.5), v2(bar_rect.max.x, bar_rect.max.y - 0.5), p.border, 1);

    var x = bar_rect.min.x + 8;
    var clicked: ?u32 = null;
    for (items, 0..) |it, i| {
        if (it.separator) {
            u.dl().line(v2(x + 4, bar_rect.min.y + 6), v2(x + 4, bar_rect.max.y - 6), p.border, 1);
            x += 10;
            continue;
        }
        const lw = if (it.label) |l| u.renderer.measureText(l, .{ .size = 12, .weight = .medium }, 0).x + 8 else 0;
        const bw = 28 + lw;
        const br = Rect.xywh(x, bar_rect.min.y + 4, bw, bar_rect.h() - 8);
        x += bw + 4;
        const hit = u.buttonBehavior(u.hashInt(0x7001 + i), br, false);
        if (it.active) {
            u.dl().rectFilled(br, p.accent.withAlpha(0.18), u.theme.radius.sm);
        } else if (hit.hovered) {
            u.dl().rectFilled(br, p.text.withAlpha(0.07), u.theme.radius.sm);
        }
        const fg = if (it.active) p.accent else if (hit.hovered) p.text else p.text_muted;
        icons.draw(u.dl(), it.icon, v2(br.min.x + 14, br.center().y), 15, fg);
        if (it.label) |l| {
            const ts = u.renderer.measureText(l, .{ .size = 12, .weight = .medium }, 0);
            u.dl().text(v2(br.min.x + 26, br.center().y - ts.y * 0.5), fg, l, .{ .size = 12, .weight = .medium }, 0);
        }
        if (it.tooltip) |tip| {
            u.box().last_rect = br;
            u.setTooltip(tip);
        }
        if (hit.clicked and it.id != 0) clicked = it.id;
    }
    return clicked;
}

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn breadcrumbBar(rect: Rect, segments: []const []const u8) ?usize {
    const u = ui.get();
    const p = &u.theme.palette;
    var x = rect.min.x + 10;
    var clicked: ?usize = null;
    for (segments, 0..) |seg, i| {
        const is_last = (i + 1 == segments.len);
        const st: ui.TextStyle = .{ .size = 12, .weight = if (is_last) .semibold else .regular };
        const ts = u.renderer.measureText(seg, st, 0);
        const sr = Rect.xywh(x, rect.min.y + 2, ts.x + 10, rect.h() - 4);
        const hit = u.buttonBehavior(u.hashInt(0xB2EA + i), sr, false);
        if (hit.hovered) u.dl().rectFilled(sr, p.text.withAlpha(0.06), 4);
        u.dl().text(v2(sr.min.x + 5, sr.center().y - ts.y * 0.5), if (is_last) p.text else p.text_muted, seg, st, 0);
        if (hit.clicked) clicked = i;
        x += sr.w() + 2;
        if (!is_last) {
            icons.draw(u.dl(), .chevron_right, v2(x + 6, rect.center().y), 12, p.text_faint);
            x += 14;
        }
    }
    return clicked;
}

pub const StatusSegment = struct {
    text: []const u8,
    icon: ?icons.Icon = null,
    tone: ui.Tone = .neutral,
    right_align: bool = false,
};

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn statusBar(rect: Rect, segments: []const StatusSegment) void {
    const u = ui.get();
    const p = &u.theme.palette;
    u.dl().rectFilled(rect, p.bg_subtle, 0);
    u.dl().line(v2(rect.min.x, rect.min.y + 0.5), v2(rect.max.x, rect.min.y + 0.5), p.border, 1);

    var lx = rect.min.x + 12;
    var rx = rect.max.x - 12;
    const st: ui.TextStyle = .{ .size = 11.5, .weight = .medium };

    for (segments) |seg| {
        const ts = u.renderer.measureText(seg.text, st, 0);
        const iw: f32 = if (seg.icon != null) 16 else 0;
        const total_w = ts.x + iw;
        const col = if (seg.tone == .neutral) p.text_muted else u.theme.tone(seg.tone);

        if (seg.right_align) {
            rx -= total_w;
            var tx = rx;
            if (seg.icon) |ic| {
                icons.draw(u.dl(), ic, v2(tx + 6, rect.center().y), 12, col);
                tx += 16;
            }
            u.dl().text(v2(tx, rect.center().y - ts.y * 0.5), col, seg.text, st, 0);
            rx -= 16;
        } else {
            var tx = lx;
            if (seg.icon) |ic| {
                icons.draw(u.dl(), ic, v2(tx + 6, rect.center().y), 12, col);
                tx += 16;
            }
            u.dl().text(v2(tx, rect.center().y - ts.y * 0.5), col, seg.text, st, 0);
            lx += total_w + 16;
        }
    }
}
