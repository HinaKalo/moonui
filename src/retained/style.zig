//! Style Engine 2.0: Density presets, StyleOverride scope stack,
//! Win11 Fluent Mica-friendly themes, and JSON theme serialization.
const std = @import("std");
const Color = @import("../color.zig").Color;
const theme_mod = @import("../theme.zig");
const monitor = @import("../monitor.zig");

const Theme = theme_mod.Theme;
const Allocator = std.mem.Allocator;

pub const Density = enum {
    compact,
    comfortable,
    spacious,

    pub fn controlHeight(self: Density) f32 {
        return switch (self) {
            .compact => 28,
            .comfortable => 34,
            .spacious => 40,
        };
    }

    pub fn spaceScale(self: Density) f32 {
        return switch (self) {
            .compact => 0.78,
            .comfortable => 1.0,
            .spacious => 1.25,
        };
    }

    pub fn fontScale(self: Density) f32 {
        return switch (self) {
            .compact => 0.92,
            .comfortable => 1.0,
            .spacious => 1.08,
        };
    }
};

pub const StyleOverride = struct {
    accent: ?Color = null,
    surface: ?Color = null,
    bg: ?Color = null,
    text: ?Color = null,
    border: ?Color = null,
    radius_scale: ?f32 = null,
    density: ?Density = null,
};

pub const StyleStack = struct {
    items: [16]StyleOverride = undefined,
    depth: usize = 0,

    pub fn push(self: *StyleStack, ov: StyleOverride) void {
        if (self.depth < self.items.len) {
            self.items[self.depth] = ov;
            self.depth += 1;
        }
    }

    pub fn pop(self: *StyleStack) void {
        if (self.depth > 0) self.depth -= 1;
    }

    pub fn apply(self: *const StyleStack, base: Theme) Theme {
        var t = base;
        for (self.items[0..self.depth]) |ov| {
            if (ov.accent) |a| t = t.withAccent(a);
            if (ov.surface) |s| t.palette.surface = s;
            if (ov.bg) |b| t.palette.bg = b;
            if (ov.text) |tx| t.palette.text = tx;
            if (ov.border) |bd| t.palette.border = bd;
            if (ov.radius_scale) |rs| t = t.withRadius(rs);
            if (ov.density) |d| t = withDensity(t, d);
        }
        return t;
    }
};

pub fn withDensity(base: Theme, d: Density) Theme {
    var t = base;
    t.control_height = d.controlHeight();
    const ss = d.spaceScale();
    t.space.xs *= ss;
    t.space.sm *= ss;
    t.space.md *= ss;
    t.space.lg *= ss;
    t.space.xl *= ss;
    t.space.xxl *= ss;
    const fs = d.fontScale();
    t.type.caption *= fs;
    t.type.label *= fs;
    t.type.body *= fs;
    t.type.title *= fs;
    return t;
}

/// Win11 Fluent Dark theme tuned for Mica / Acrylic translucent surfaces.
pub const fluent_dark: Theme = blk: {
    var t = theme_mod.presets.midnight.withAccent(Color.hex(0x60CDFF));
    t.name = "Fluent Dark";
    t.palette.bg = Color.rgba(0.08, 0.09, 0.11, 0.72);
    t.palette.bg_subtle = Color.rgba(0.11, 0.12, 0.15, 0.78);
    t.palette.surface = Color.rgba(0.14, 0.15, 0.19, 0.85);
    t.palette.surface_raised = Color.rgba(0.18, 0.20, 0.24, 0.92);
    t.palette.border = Color.rgba(1.0, 1.0, 1.0, 0.08);
    t.palette.border_strong = Color.rgba(1.0, 1.0, 1.0, 0.15);
    break :blk t;
};

/// Win11 Fluent Light theme tuned for Mica / Acrylic translucent surfaces.
pub const fluent_light: Theme = blk: {
    var t = theme_mod.presets.daylight.withAccent(Color.hex(0x0067C0));
    t.name = "Fluent Light";
    t.palette.bg = Color.rgba(0.96, 0.97, 0.98, 0.76);
    t.palette.bg_subtle = Color.rgba(0.93, 0.94, 0.96, 0.82);
    t.palette.surface = Color.rgba(1.0, 1.0, 1.0, 0.88);
    t.palette.surface_raised = Color.rgba(0.98, 0.98, 0.99, 0.94);
    t.palette.border = Color.rgba(0.0, 0.0, 0.0, 0.08);
    t.palette.border_strong = Color.rgba(0.0, 0.0, 0.0, 0.16);
    break :blk t;
};

pub fn fromSystem(sa: monitor.SystemAppearance, translucent: bool) Theme {
    var t = if (translucent)
        (if (sa.dark_mode) fluent_dark else fluent_light)
    else
        (if (sa.dark_mode) theme_mod.presets.midnight else theme_mod.presets.daylight);
    t = t.withAccent(sa.accent_color);
    t.motion.enabled = !sa.reduce_motion;
    return t;
}

fn formatColorHex(c: Color, buf: *[9]u8) []const u8 {
    const r: u8 = @intFromFloat(@round(std.math.clamp(c.r, 0, 1) * 255.0));
    const g: u8 = @intFromFloat(@round(std.math.clamp(c.g, 0, 1) * 255.0));
    const b: u8 = @intFromFloat(@round(std.math.clamp(c.b, 0, 1) * 255.0));
    const a: u8 = @intFromFloat(@round(std.math.clamp(c.a, 0, 1) * 255.0));
    return std.fmt.bufPrint(buf, "#{X:0>2}{X:0>2}{X:0>2}{X:0>2}", .{ r, g, b, a }) catch "#FFFFFFFF";
}

pub fn themeToJson(gpa: Allocator, t: *const Theme) ![]u8 {
    var h_bg: [9]u8 = undefined;
    var h_sub: [9]u8 = undefined;
    var h_surf: [9]u8 = undefined;
    var h_srf2: [9]u8 = undefined;
    var h_brd: [9]u8 = undefined;
    var h_txt: [9]u8 = undefined;
    var h_mut: [9]u8 = undefined;
    var h_acc: [9]u8 = undefined;

    return std.fmt.allocPrint(
        gpa,
        \\{{
        \\  "name": "{s}",
        \\  "dark": {},
        \\  "control_height": {d:.1},
        \\  "radius_md": {d:.1},
        \\  "bg": "{s}",
        \\  "bg_subtle": "{s}",
        \\  "surface": "{s}",
        \\  "surface_raised": "{s}",
        \\  "border": "{s}",
        \\  "text": "{s}",
        \\  "text_muted": "{s}",
        \\  "accent": "{s}"
        \\}}
        \\
    ,
        .{
            t.name,
            t.dark,
            t.control_height,
            t.radius.md,
            formatColorHex(t.palette.bg, &h_bg),
            formatColorHex(t.palette.bg_subtle, &h_sub),
            formatColorHex(t.palette.surface, &h_surf),
            formatColorHex(t.palette.surface_raised, &h_srf2),
            formatColorHex(t.palette.border, &h_brd),
            formatColorHex(t.palette.text, &h_txt),
            formatColorHex(t.palette.text_muted, &h_mut),
            formatColorHex(t.palette.accent, &h_acc),
        },
    );
}

pub fn themeFromJson(gpa: Allocator, json_bytes: []const u8) !Theme {
    var parsed = try std.json.parseFromSlice(std.json.Value, gpa, json_bytes, .{});
    defer parsed.deinit();
    if (parsed.value != .object) return error.InvalidThemeJson;
    const obj = parsed.value.object;

    const dark = if (obj.get("dark")) |v| (v == .bool and v.bool) else true;
    var t = if (dark) theme_mod.presets.midnight else theme_mod.presets.daylight;
    t.dark = dark;
    if (obj.get("control_height")) |v| if (v == .float) {
        t.control_height = @floatCast(v.float);
    };
    if (obj.get("radius_md")) |v| if (v == .float) {
        const s = @as(f32, @floatCast(v.float)) / 8.0;
        t = t.withRadius(s);
    };
    if (obj.get("bg")) |v| if (v == .string) {
        t.palette.bg = Color.parse(v.string) catch t.palette.bg;
    };
    if (obj.get("bg_subtle")) |v| if (v == .string) {
        t.palette.bg_subtle = Color.parse(v.string) catch t.palette.bg_subtle;
    };
    if (obj.get("surface")) |v| if (v == .string) {
        t.palette.surface = Color.parse(v.string) catch t.palette.surface;
    };
    if (obj.get("surface_raised")) |v| if (v == .string) {
        t.palette.surface_raised = Color.parse(v.string) catch t.palette.surface_raised;
    };
    if (obj.get("border")) |v| if (v == .string) {
        t.palette.border = Color.parse(v.string) catch t.palette.border;
    };
    if (obj.get("text")) |v| if (v == .string) {
        t.palette.text = Color.parse(v.string) catch t.palette.text;
    };
    if (obj.get("text_muted")) |v| if (v == .string) {
        t.palette.text_muted = Color.parse(v.string) catch t.palette.text_muted;
    };
    if (obj.get("accent")) |v| if (v == .string) {
        t = t.withAccent(Color.parse(v.string) catch t.palette.accent);
    };
    return t;
}

test "StyleStack and theme JSON roundtrip" {
    const gpa = std.testing.allocator;
    var ss: StyleStack = .{};
    ss.push(.{ .accent = Color.hex(0x22C55E), .density = .compact });
    const eff = ss.apply(theme_mod.presets.midnight);
    try std.testing.expectEqual(@as(f32, 28), eff.control_height);
    try std.testing.expect(eff.palette.accent.g > 0.7);

    const json = try themeToJson(gpa, &eff);
    defer gpa.free(json);
    const decoded = try themeFromJson(gpa, json);
    try std.testing.expectApproxEqAbs(eff.palette.accent.g, decoded.palette.accent.g, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 28), decoded.control_height, 0.1);
}
