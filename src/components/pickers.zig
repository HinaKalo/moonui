//! Professional form & picker controls: NumberInput/SpinBox, HSV ColorPicker,
//! Gregorian Calendar & DatePicker, Searchable ComboBox, TagInput, PathPicker,
//! Accordion, Drawer, Popover, Pagination, and Stepper.
const std = @import("std");
const math = @import("../math.zig");
const Color = @import("../color.zig").Color;
const ui = @import("../ui.zig");
const icons = @import("../icons.zig");
const widgets = @import("../widgets.zig");
const os_dialog = @import("../os/dialog.zig");

const Vec2 = math.Vec2;
const Rect = math.Rect;
const v2 = math.v2;

// ---- NumberInput / SpinBox ----

pub const NumberInputOptions = struct {
    min: f32 = -1e9,
    max: f32 = 1e9,
    step: f32 = 1,
    precision: u8 = 0,
    suffix: []const u8 = "",
    width: f32 = 160,
};

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn numberInput(lbl: [:0]const u8, value: *f32, o: NumberInputOptions) bool {
    const u = ui.get();
    const p = &u.theme.palette;
    const vis = ui.UiContext.visibleLabel(lbl);
    var changed = false;

    if (vis.len > 0) widgets.label(vis);

    const h = u.theme.control_height;
    const r = u.allocRect(v2(o.width, h));
    const id = u.hashId(lbl);
    const minus_r = Rect.xywh(r.min.x + 2, r.min.y + 2, h - 4, h - 4);
    const plus_r = Rect.xywh(r.max.x - h + 2, r.min.y + 2, h - 4, h - 4);
    const val_r = Rect.xywh(minus_r.max.x, r.min.y, plus_r.min.x - minus_r.max.x, h);

    u.dl().rectFilled(r, p.surface_raised, u.theme.radius.md);
    u.dl().rectStroke(r, p.border_strong, u.theme.radius.md, 1);

    const hm = u.buttonBehavior(id +% 1, minus_r, value.* <= o.min);
    if (hm.hovered) u.dl().rectFilled(minus_r, p.text.withAlpha(0.08), u.theme.radius.sm);
    icons.draw(u.dl(), .minus, minus_r.center(), 13, if (value.* <= o.min) p.text_faint else p.text_muted);
    if (hm.clicked) {
        value.* = std.math.clamp(value.* - o.step, o.min, o.max);
        changed = true;
    }

    const hp = u.buttonBehavior(id +% 2, plus_r, value.* >= o.max);
    if (hp.hovered) u.dl().rectFilled(plus_r, p.text.withAlpha(0.08), u.theme.radius.sm);
    icons.draw(u.dl(), .plus, plus_r.center(), 13, if (value.* >= o.max) p.text_faint else p.text_muted);
    if (hp.clicked) {
        value.* = std.math.clamp(value.* + o.step, o.min, o.max);
        changed = true;
    }

    // Horizontal scrub-drag on value center
    const hv = u.buttonBehavior(id +% 3, val_r, false);
    if (hv.hovered or hv.held) u.cursor_kind = .resize_ew;
    if (hv.held and u.input.mouse_delta.x != 0) {
        value.* = std.math.clamp(value.* + u.input.mouse_delta.x * o.step * 0.2, o.min, o.max);
        changed = true;
    }

    var buf: [48]u8 = undefined;
    const txt = switch (o.precision) {
        0 => std.fmt.bufPrint(&buf, "{d:.0}{s}", .{ value.*, o.suffix }) catch "",
        1 => std.fmt.bufPrint(&buf, "{d:.1}{s}", .{ value.*, o.suffix }) catch "",
        else => std.fmt.bufPrint(&buf, "{d:.2}{s}", .{ value.*, o.suffix }) catch "",
    };
    const st: ui.TextStyle = .{ .size = u.theme.type.body, .mono = true };
    const ts = u.renderer.measureText(txt, st, 0);
    u.dl().text(v2(val_r.center().x - ts.x * 0.5, val_r.center().y - ts.y * 0.5), p.text, txt, st, 0);
    return changed;
}

// ---- HSV Color Math & ColorPicker ----

pub const Hsv = struct { h: f32, s: f32, v: f32, a: f32 = 1.0 };

pub fn rgbToHsv(c: Color) Hsv {
    const mx = @max(c.r, @max(c.g, c.b));
    const mn = @min(c.r, @min(c.g, c.b));
    const d = mx - mn;
    var h: f32 = 0;
    if (d > 1e-5) {
        if (mx == c.r) {
            h = @mod((c.g - c.b) / d, 6.0);
        } else if (mx == c.g) {
            h = (c.b - c.r) / d + 2.0;
        } else {
            h = (c.r - c.g) / d + 4.0;
        }
        h *= 60.0;
        if (h < 0) h += 360.0;
    }
    const s = if (mx > 1e-5) d / mx else 0;
    return .{ .h = h, .s = s, .v = mx, .a = c.a };
}

pub fn hsvToRgb(hsv: Hsv) Color {
    const c = hsv.v * hsv.s;
    const x = c * (1.0 - @abs(@mod(hsv.h / 60.0, 2.0) - 1.0));
    const m = hsv.v - c;
    var r: f32 = 0;
    var g: f32 = 0;
    var b: f32 = 0;
    const h = @mod(hsv.h, 360.0);
    if (h < 60) {
        r = c;
        g = x;
    } else if (h < 120) {
        r = x;
        g = c;
    } else if (h < 180) {
        g = c;
        b = x;
    } else if (h < 240) {
        g = x;
        b = c;
    } else if (h < 300) {
        r = x;
        b = c;
    } else {
        r = c;
        b = x;
    }
    return Color.rgba(r + m, g + m, b + m, hsv.a);
}

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn colorPicker(id_str: [:0]const u8, col: *Color) bool {
    const u = ui.get();
    const p = &u.theme.palette;
    const id = u.hashId(id_str);
    var changed = false;

    const presets = [_]Color{
        Color.hex(0x7C6CFF), Color.hex(0x3B82F6), Color.hex(0x06B6D4), Color.hex(0x22C55E),
        Color.hex(0xF59E0B), Color.hex(0xEF4444), Color.hex(0xEC4899), Color.hex(0xFFFFFF),
    };

    var hsv = rgbToHsv(col.*);
    const total = u.allocRect(v2(228, 206));

    // SV 2D box (16x10 grid for smooth gradient)
    const sv_r = Rect.xywh(total.min.x, total.min.y, 196, 148);
    const cols_n: usize = 16;
    const rows_n: usize = 12;
    const cw = sv_r.w() / @as(f32, cols_n);
    const ch = sv_r.h() / @as(f32, rows_n);
    for (0..rows_n) |ry| {
        const v_val = 1.0 - (@as(f32, @floatFromInt(ry)) + 0.5) / @as(f32, rows_n);
        for (0..cols_n) |rx| {
            const s_val = (@as(f32, @floatFromInt(rx)) + 0.5) / @as(f32, cols_n);
            const cell = Rect.xywh(sv_r.min.x + @as(f32, @floatFromInt(rx)) * cw, sv_r.min.y + @as(f32, @floatFromInt(ry)) * ch, cw + 0.5, ch + 0.5);
            u.dl().rectFilled(cell, hsvToRgb(.{ .h = hsv.h, .s = s_val, .v = v_val, .a = 1 }), 0);
        }
    }
    u.dl().rectStroke(sv_r, p.border_strong, 4, 1);

    const sv_hit = u.buttonBehavior(id +% 10, sv_r, false);
    if (sv_hit.held) {
        hsv.s = std.math.clamp((u.input.mouse_pos.x - sv_r.min.x) / sv_r.w(), 0, 1);
        hsv.v = std.math.clamp(1.0 - (u.input.mouse_pos.y - sv_r.min.y) / sv_r.h(), 0, 1);
        col.* = hsvToRgb(hsv);
        changed = true;
    }
    const kx = sv_r.min.x + hsv.s * sv_r.w();
    const ky = sv_r.min.y + (1.0 - hsv.v) * sv_r.h();
    u.dl().circleStroke(v2(kx, ky), 6, Color.white, 2);
    u.dl().circleStroke(v2(kx, ky), 7.5, Color.black.withAlpha(0.5), 1);

    // Vertical Hue bar
    const hue_r = Rect.xywh(sv_r.max.x + 10, sv_r.min.y, 20, sv_r.h());
    const h_segs: usize = 24;
    const h_sh = hue_r.h() / @as(f32, h_segs);
    for (0..h_segs) |hi| {
        const hh = (@as(f32, @floatFromInt(hi)) / @as(f32, h_segs)) * 360.0;
        u.dl().rectFilled(Rect.xywh(hue_r.min.x, hue_r.min.y + @as(f32, @floatFromInt(hi)) * h_sh, hue_r.w(), h_sh + 0.5), hsvToRgb(.{ .h = hh, .s = 1, .v = 1 }), 0);
    }
    u.dl().rectStroke(hue_r, p.border_strong, 4, 1);
    const h_hit = u.buttonBehavior(id +% 11, hue_r, false);
    if (h_hit.held) {
        hsv.h = std.math.clamp((u.input.mouse_pos.y - hue_r.min.y) / hue_r.h(), 0, 1) * 359.9;
        col.* = hsvToRgb(hsv);
        changed = true;
    }
    const hy = hue_r.min.y + (hsv.h / 360.0) * hue_r.h();
    u.dl().rectStroke(Rect.xywh(hue_r.min.x - 1, hy - 3, hue_r.w() + 2, 6), Color.white, 2, 1.5);

    // Alpha slider + Swatch + Hex readout
    const bot_y = sv_r.max.y + 10;
    const preview_r = Rect.xywh(total.min.x, bot_y, 24, 24);
    u.dl().rectFilled(preview_r, col.*, 5);
    u.dl().rectStroke(preview_r, p.border_strong, 5, 1);

    var hbuf: [10]u8 = undefined;
    const r8: u8 = @intFromFloat(@round(col.r * 255.0));
    const g8: u8 = @intFromFloat(@round(col.g * 255.0));
    const b8: u8 = @intFromFloat(@round(col.b * 255.0));
    const hex_str = std.fmt.bufPrint(&hbuf, "#{X:0>2}{X:0>2}{X:0>2}", .{ r8, g8, b8 }) catch "";
    u.dl().text(v2(preview_r.max.x + 8, bot_y + 4), p.text, hex_str, .{ .size = 12.5, .mono = true }, 0);

    // Presets row
    for (presets, 0..) |pc, pi| {
        const pr = Rect.xywh(total.min.x + @as(f32, @floatFromInt(pi)) * 28, bot_y + 32, 22, 20);
        const ph = u.buttonBehavior(id +% 20 + pi, pr, false);
        u.dl().rectFilled(pr, pc, 4);
        u.dl().rectStroke(pr, if (ph.hovered) p.text else p.border_strong, 4, 1);
        if (ph.clicked) {
            col.* = pc;
            changed = true;
        }
    }
    return changed;
}

// ---- Gregorian Calendar & DatePicker ----

pub const Date = struct {
    year: i32 = 2026,
    month: u8 = 11, // 1..12
    day: u8 = 27, // 1..31

    pub fn isLeapYear(y: i32) bool {
        return (@mod(y, 4) == 0 and @mod(y, 100) != 0) or (@mod(y, 400) == 0);
    }

    pub fn daysInMonth(y: i32, m: u8) u8 {
        return switch (m) {
            1, 3, 5, 7, 8, 10, 12 => 31,
            4, 6, 9, 11 => 30,
            2 => if (isLeapYear(y)) 29 else 28,
            else => 30,
        };
    }

    /// Day of week: 0 = Sunday .. 6 = Saturday (Sakamoto's algorithm).
    pub fn weekday(y_in: i32, m: u8, d: u8) u8 {
        const t = [_]i32{ 0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4 };
        var y = y_in;
        if (m < 3) y -= 1;
        const w = @mod(y + @divFloor(y, 4) - @divFloor(y, 100) + @divFloor(y, 400) + t[m - 1] + @as(i32, d), 7);
        return @intCast(w);
    }
};

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn calendar(id_str: [:0]const u8, date: *Date) bool {
    const u = ui.get();
    const p = &u.theme.palette;
    const id = u.hashId(id_str);
    var changed = false;

    const total = u.allocRect(v2(252, 232));
    u.dl().rectFilled(total, p.surface, u.theme.radius.lg);
    u.dl().rectStroke(total, p.border, u.theme.radius.lg, 1);

    // Header: < Month YYYY >
    const prev_r = Rect.xywh(total.min.x + 8, total.min.y + 8, 26, 26);
    const next_r = Rect.xywh(total.max.x - 34, total.min.y + 8, 26, 26);
    if (u.buttonBehavior(id +% 1, prev_r, false).clicked) {
        if (date.month == 1) {
            date.month = 12;
            date.year -= 1;
        } else date.month -= 1;
        date.day = @min(date.day, Date.daysInMonth(date.year, date.month));
    }
    if (u.buttonBehavior(id +% 2, next_r, false).clicked) {
        if (date.month == 12) {
            date.month = 1;
            date.year += 1;
        } else date.month += 1;
        date.day = @min(date.day, Date.daysInMonth(date.year, date.month));
    }
    icons.draw(u.dl(), .chevron_left, prev_r.center(), 14, p.text_muted);
    icons.draw(u.dl(), .chevron_right, next_r.center(), 14, p.text_muted);

    const months = [_][]const u8{ "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" };
    var hdr_buf: [32]u8 = undefined;
    const hdr = std.fmt.bufPrint(&hdr_buf, "{s} {d}", .{ months[@min(date.month - 1, 11)], date.year }) catch "";
    const hst: ui.TextStyle = .{ .size = 13.5, .weight = .semibold };
    const hsz = u.renderer.measureText(hdr, hst, 0);
    u.dl().text(v2(total.center().x - hsz.x * 0.5, prev_r.center().y - hsz.y * 0.5), p.text, hdr, hst, 0);

    // Weekday headers
    const dows = [_][]const u8{ "Su", "Mo", "Tu", "We", "Th", "Fr", "Sa" };
    const cell_w: f32 = 34;
    const cell_h: f32 = 28;
    const gx0 = total.min.x + 7;
    const gy0 = total.min.y + 42;
    const dst: ui.TextStyle = .{ .size = 11.5, .weight = .medium };
    for (dows, 0..) |dw, di| {
        const dsz = u.renderer.measureText(dw, dst, 0);
        u.dl().text(v2(gx0 + @as(f32, @floatFromInt(di)) * cell_w + (cell_w - dsz.x) * 0.5, gy0), p.text_faint, dw, dst, 0);
    }

    const first_dow = Date.weekday(date.year, date.month, 1);
    const dim = Date.daysInMonth(date.year, date.month);
    var d: u8 = 1;
    while (d <= dim) : (d += 1) {
        const slot = @as(usize, first_dow) + (d - 1);
        const col = slot % 7;
        const row = slot / 7;
        const cr = Rect.xywh(gx0 + @as(f32, @floatFromInt(col)) * cell_w, gy0 + 22 + @as(f32, @floatFromInt(row)) * cell_h, cell_w - 2, cell_h - 2);
        const hit = u.buttonBehavior(id +% 100 + d, cr, false);
        const is_sel = (d == date.day);
        if (is_sel) {
            u.dl().rectFilled(cr, p.accent, 6);
        } else if (hit.hovered) {
            u.dl().rectFilled(cr, p.text.withAlpha(0.08), 6);
        }
        var dbuf: [4]u8 = undefined;
        const dstr = std.fmt.bufPrint(&dbuf, "{d}", .{d}) catch "";
        const num_st: ui.TextStyle = .{ .size = 12.5, .weight = if (is_sel) .semibold else .regular };
        const nsz = u.renderer.measureText(dstr, num_st, 0);
        u.dl().text(v2(cr.center().x - nsz.x * 0.5, cr.center().y - nsz.y * 0.5), if (is_sel) p.on_accent else p.text, dstr, num_st, 0);
        if (hit.clicked) {
            date.day = d;
            changed = true;
        }
    }
    return changed;
}

// ---- ComboBox, TagInput, PathPicker, Pagination, Stepper ----

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn comboBox(lbl: [:0]const u8, items: []const [:0]const u8, selected: *usize, filter_buf: []u8) bool {
    const u = ui.get();
    const p = &u.theme.palette;
    const vis = ui.UiContext.visibleLabel(lbl);
    if (vis.len > 0) widgets.label(vis);

    const cur_txt = if (selected.* < items.len) items[selected.*] else "Select...";
    const r = u.allocRect(v2(@min(u.availW(), 280), u.theme.control_height));
    const id = u.hashId(lbl);
    const hit = u.buttonBehavior(id, r, false);
    const open = (u.open_popup_id == id);

    u.dl().rectFilled(r, p.surface_raised, u.theme.radius.md);
    u.dl().rectStroke(r, if (open) p.accent else p.border_strong, u.theme.radius.md, 1);
    const ts = u.renderer.measureText(cur_txt, .{ .size = u.theme.type.body }, 0);
    u.dl().text(v2(r.min.x + 12, r.center().y - ts.y * 0.5), p.text, cur_txt, .{ .size = u.theme.type.body }, 0);
    icons.draw(u.dl(), .chevron_down, v2(r.max.x - 16, r.center().y), 14, p.text_muted);

    if (hit.clicked) {
        u.open_popup_id = if (open) 0 else id;
        u.popup_anchor = r;
    }

    var changed = false;
    if (u.open_popup_id == id) {
        u.popup_drawn = true;
        const pop_w = r.w();
        const pop_r = Rect.xywh(r.min.x, r.max.y + 4, pop_w, 220);
        u.popup_rect = pop_r;

        u.using_overlay = true;
        defer u.using_overlay = false;

        u.overlay_dl.shadow(pop_r, u.theme.radius.md, p.shadow.fade(0.8), 16, 5);
        u.overlay_dl.rectFilled(pop_r, p.surface_raised, u.theme.radius.md);
        u.overlay_dl.rectStroke(pop_r, p.border_strong, u.theme.radius.md, 1);

        u.pushBox(.{
            .origin_x = pop_r.min.x + 8,
            .origin_y = pop_r.min.y + 8,
            .avail_w = pop_w - 16,
            .cursor_x = pop_r.min.x + 8,
            .cursor_y = pop_r.min.y + 8,
            .max_x = pop_r.min.x + 8,
            .max_y = pop_r.min.y + 8,
        });
        _ = widgets.textField("##combo_filter", filter_buf, .{ .hint = "Filter...", .width = .fill });
        const fslice = std.mem.sliceTo(filter_buf, 0);
        var iy = pop_r.min.y + 48;
        for (items, 0..) |it, idx| {
            if (fslice.len > 0 and !containsIgnoreCase(it, fslice)) continue;
            if (iy + 28 > pop_r.max.y - 6) break;
            const ir = Rect.xywh(pop_r.min.x + 6, iy, pop_w - 12, 28);
            iy += 28;
            const ih = u.buttonBehavior(id +% 500 + idx, ir, false);
            if (idx == selected.*) {
                u.overlay_dl.rectFilled(ir, p.accent.withAlpha(0.18), 5);
            } else if (ih.hovered) {
                u.overlay_dl.rectFilled(ir, p.text.withAlpha(0.06), 5);
            }
            const its = u.renderer.measureText(it, .{ .size = 13 }, 0);
            u.overlay_dl.text(v2(ir.min.x + 10, ir.center().y - its.y * 0.5), p.text, it, .{ .size = 13 }, 0);
            if (ih.clicked) {
                selected.* = idx;
                u.open_popup_id = 0;
                changed = true;
            }
        }
        _ = u.popBox();
    }
    return changed;
}

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn tagInput(lbl: [:0]const u8, tags: *std.ArrayList([]const u8), gpa: std.mem.Allocator, input_buf: []u8) bool {
    const u = ui.get();
    const p = &u.theme.palette;
    const vis = ui.UiContext.visibleLabel(lbl);
    if (vis.len > 0) widgets.label(vis);
    var changed = false;

    const r = u.allocRect(v2(u.availW(), 38));
    u.dl().rectFilled(r, p.surface, u.theme.radius.md);
    u.dl().rectStroke(r, p.border_strong, u.theme.radius.md, 1);

    var x = r.min.x + 8;
    var remove_idx: ?usize = null;
    for (tags.items, 0..) |t, i| {
        const ts = u.renderer.measureText(t, .{ .size = 12, .weight = .medium }, 0);
        const tw = ts.x + 26;
        if (x + tw > r.max.x - 100) break;
        const cr = Rect.xywh(x, r.center().y - 11, tw, 22);
        u.dl().rectFilled(cr, p.accent.withAlpha(0.16), 11);
        u.dl().text(v2(cr.min.x + 8, cr.center().y - ts.y * 0.5), p.accent, t, .{ .size = 12, .weight = .medium }, 0);
        const xr = Rect.xywh(cr.max.x - 18, cr.min.y + 2, 16, 18);
        if (u.buttonBehavior(u.hashInt(0x7A90 + i), xr, false).clicked) remove_idx = i;
        icons.draw(u.dl(), .x, xr.center(), 10, p.accent);
        x += tw + 6;
    }
    if (remove_idx) |ri| {
        _ = tags.orderedRemove(ri);
        changed = true;
    }

    const rem_w = @max(r.max.x - x - 6, 80);
    u.pushBox(.{ .origin_x = x, .origin_y = r.min.y + 2, .avail_w = rem_w, .cursor_x = x, .cursor_y = r.min.y + 2, .max_x = x, .max_y = r.min.y + 2 });
    _ = widgets.textField("##tag_add", input_buf, .{ .hint = "Add tag + Enter", .width = .fill });
    _ = u.popBox();
    if (u.input.key_enter) {
        const s = std.mem.trim(u8, std.mem.sliceTo(input_buf, 0), " ");
        if (s.len > 0) {
            if (gpa.dupe(u8, s)) |copy| {
                tags.append(gpa, copy) catch gpa.free(copy);
                input_buf[0] = 0;
                changed = true;
            } else |_| {}
        }
    }
    return changed;
}

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn pathPicker(lbl: [:0]const u8, buf: []u8, pick_folder: bool) bool {
    const u = ui.get();
    const vis = ui.UiContext.visibleLabel(lbl);
    if (vis.len > 0) widgets.label(vis);
    var changed = false;

    const total_w = u.availW();
    const btn_w: f32 = 92;
    const field_w = @max(total_w - btn_w - 8, 120);
    if (widgets.textField("##path_in", buf, .{ .width = .{ .px = field_w }, .hint = "Choose path..." })) {
        changed = true;
    }
    u.placeSameLine(8);
    if (widgets.button("Browse", .{ .icon = .folder_open, .width = .{ .px = btn_w } })) {
        const res = if (pick_folder)
            os_dialog.pickFolder(u.allocator, .{ .title = "Select Folder" }) catch null
        else
            os_dialog.openFile(u.allocator, .{ .title = "Select File" }) catch null;
        if (res) |path| {
            defer u.allocator.free(path);
            const n = @min(path.len, buf.len - 1);
            @memcpy(buf[0..n], path[0..n]);
            buf[n] = 0;
            changed = true;
        }
    }
    return changed;
}

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn pagination(id_str: [:0]const u8, page: *usize, total_pages: usize) bool {
    const u = ui.get();
    const p = &u.theme.palette;
    const id = u.hashId(id_str);
    var changed = false;
    const total = @max(total_pages, 1);

    const row_r = u.allocRect(v2(@min(u.availW(), 360), 32));
    var x = row_r.min.x;

    const prev_r = Rect.xywh(x, row_r.min.y, 30, 30);
    if (u.buttonBehavior(id +% 1, prev_r, page.* == 0).clicked) {
        page.* -= 1;
        changed = true;
    }
    u.dl().rectFilled(prev_r, p.surface_raised, 6);
    icons.draw(u.dl(), .chevron_left, prev_r.center(), 13, if (page.* == 0) p.text_faint else p.text);
    x += 36;

    const show_n = @min(total, 5);
    for (0..show_n) |i| {
        const br = Rect.xywh(x, row_r.min.y, 30, 30);
        const hit = u.buttonBehavior(id +% 10 + i, br, false);
        const act = (i == page.*);
        u.dl().rectFilled(br, if (act) p.accent else if (hit.hovered) p.surface_raised else p.surface, 6);
        u.dl().rectStroke(br, if (act) p.accent else p.border, 6, 1);
        var b: [8]u8 = undefined;
        const s = std.fmt.bufPrint(&b, "{d}", .{i + 1}) catch "";
        const ts = u.renderer.measureText(s, .{ .size = 12.5, .weight = .medium }, 0);
        u.dl().text(v2(br.center().x - ts.x * 0.5, br.center().y - ts.y * 0.5), if (act) p.on_accent else p.text, s, .{ .size = 12.5, .weight = .medium }, 0);
        if (hit.clicked) {
            page.* = i;
            changed = true;
        }
        x += 34;
    }

    const next_r = Rect.xywh(x + 2, row_r.min.y, 30, 30);
    if (u.buttonBehavior(id +% 2, next_r, page.* + 1 >= total).clicked) {
        page.* += 1;
        changed = true;
    }
    u.dl().rectFilled(next_r, p.surface_raised, 6);
    icons.draw(u.dl(), .chevron_right, next_r.center(), 13, if (page.* + 1 >= total) p.text_faint else p.text);
    return changed;
}

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn stepper(steps: []const []const u8, current: usize) void {
    const u = ui.get();
    const p = &u.theme.palette;
    if (steps.len == 0) return;
    const r = u.allocRect(v2(u.availW(), 44));
    const step_w = r.w() / @as(f32, @floatFromInt(steps.len));

    for (steps, 0..) |s, i| {
        const cx = r.min.x + (@as(f32, @floatFromInt(i)) + 0.5) * step_w;
        const cy = r.min.y + 12;
        if (i + 1 < steps.len) {
            const nx = r.min.x + (@as(f32, @floatFromInt(i + 1)) + 0.5) * step_w;
            u.dl().line(v2(cx + 14, cy), v2(nx - 14, cy), if (i < current) p.accent else p.border_strong, 2);
        }
        const done = (i < current);
        const cur = (i == current);
        u.dl().circleFilled(v2(cx, cy), 11, if (done or cur) p.accent else p.surface_raised);
        if (!done and !cur) u.dl().circleStroke(v2(cx, cy), 11, p.border_strong, 1);
        if (done) {
            icons.draw(u.dl(), .check, v2(cx, cy), 12, p.on_accent);
        } else {
            var b: [4]u8 = undefined;
            const n = std.fmt.bufPrint(&b, "{d}", .{i + 1}) catch "";
            const nsz = u.renderer.measureText(n, .{ .size = 11, .weight = .bold }, 0);
            u.dl().text(v2(cx - nsz.x * 0.5, cy - nsz.y * 0.5), if (cur) p.on_accent else p.text_muted, n, .{ .size = 11, .weight = .bold }, 0);
        }
        const lsz = u.renderer.measureText(s, .{ .size = 12, .weight = if (cur) .semibold else .regular }, 0);
        u.dl().text(v2(cx - lsz.x * 0.5, cy + 16), if (cur) p.text else p.text_muted, s, .{ .size = 12, .weight = if (cur) .semibold else .regular }, 0);
    }
}

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn accordion(title: [:0]const u8, open: *bool) bool {
    const u = ui.get();
    const p = &u.theme.palette;
    const r = u.allocRect(v2(u.availW(), 36));
    const hit = u.buttonBehavior(u.hashId(title), r, false);
    if (hit.clicked) open.* = !open.*;
    u.dl().rectFilled(r, if (hit.hovered) p.surface_raised else p.surface, u.theme.radius.sm);
    u.dl().rectStroke(r, p.border, u.theme.radius.sm, 1);
    icons.draw(u.dl(), if (open.*) .chevron_down else .chevron_right, v2(r.min.x + 16, r.center().y), 14, p.text_muted);
    const ts = u.renderer.measureText(ui.UiContext.visibleLabel(title), .{ .size = 13.5, .weight = .semibold }, 0);
    u.dl().text(v2(r.min.x + 32, r.center().y - ts.y * 0.5), p.text, ui.UiContext.visibleLabel(title), .{ .size = 13.5, .weight = .semibold }, 0);
    return open.*;
}

fn containsIgnoreCase(haystack: []const u8, needle: []const u8) bool {
    if (needle.len == 0) return true;
    if (needle.len > haystack.len) return false;
    var i: usize = 0;
    while (i + needle.len <= haystack.len) : (i += 1) {
        if (std.ascii.eqlIgnoreCase(haystack[i .. i + needle.len], needle)) return true;
    }
    return false;
}

test "HSV roundtrip and Gregorian leap year" {
    const orig = Color.hex(0x7C6CFF);
    const back = hsvToRgb(rgbToHsv(orig));
    try std.testing.expectApproxEqAbs(orig.r, back.r, 0.01);
    try std.testing.expectApproxEqAbs(orig.g, back.g, 0.01);
    try std.testing.expectApproxEqAbs(orig.b, back.b, 0.01);

    try std.testing.expect(Date.isLeapYear(2024));
    try std.testing.expect(!Date.isLeapYear(2100));
    try std.testing.expectEqual(@as(u8, 29), Date.daysInMonth(2024, 2));
    try std.testing.expectEqual(@as(u8, 28), Date.daysInMonth(2026, 2));
}
