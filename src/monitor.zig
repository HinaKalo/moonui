//! Multi-monitor enumeration, per-monitor DPI queries, and Windows system appearance detection.
const std = @import("std");
const win32 = @import("win32/win32.zig");
const math = @import("math.zig");
const Color = @import("color.zig").Color;

const Rect = math.Rect;

pub const MonitorInfo = struct {
    handle: win32.HMONITOR,
    bounds: Rect,
    work_area: Rect,
    dpi: f32,
    is_primary: bool,
    name: [32]u8 = @splat(0),
    name_len: usize = 0,

    pub fn displayName(self: *const MonitorInfo) []const u8 {
        return self.name[0..self.name_len];
    }
};

pub const SystemAppearance = struct {
    dark_mode: bool = true,
    accent_color: Color = Color.hex(0x7C6CFF),
    high_contrast: bool = false,
    reduce_motion: bool = false,
};

const MDT_EFFECTIVE_DPI: u32 = 0;
extern "shcore" fn GetDpiForMonitor(hmonitor: win32.HMONITOR, dpiType: u32, dpiX: *u32, dpiY: *u32) callconv(.winapi) i32;

const SPI_GETCLIENTAREAANIMATION: win32.UINT = 0x1042;
const SPI_GETHIGHCONTRAST: win32.UINT = 0x0042;
const HCF_HIGHCONTRASTON: win32.DWORD = 0x00000001;

const HIGHCONTRASTW = extern struct {
    cbSize: win32.UINT = @sizeOf(HIGHCONTRASTW),
    dwFlags: win32.DWORD = 0,
    lpszDefaultScheme: ?[*:0]u16 = null,
};

const HKEY = *opaque {};
const HKEY_CURRENT_USER: HKEY = @ptrFromInt(0x80000001);
const KEY_READ: win32.DWORD = 0x20019;
extern "advapi32" fn RegOpenKeyExW(key: HKEY, subkey: [*:0]const u16, options: win32.DWORD, sam: win32.DWORD, result: *?HKEY) callconv(.winapi) i32;
extern "advapi32" fn RegQueryValueExW(key: HKEY, name: ?[*:0]const u16, reserved: ?*win32.DWORD, kind: ?*win32.DWORD, data: ?[*]u8, size: ?*win32.DWORD) callconv(.winapi) i32;
extern "advapi32" fn RegCloseKey(key: HKEY) callconv(.winapi) i32;

fn queryMonitorInfo(hm: win32.HMONITOR) MonitorInfo {
    var mi: win32.MONITORINFOEXW = .{};
    _ = win32.GetMonitorInfoW(hm, &mi);

    var dpi_x: u32 = 96;
    var dpi_y: u32 = 96;
    if (GetDpiForMonitor(hm, MDT_EFFECTIVE_DPI, &dpi_x, &dpi_y) < 0) {
        dpi_x = 96;
    }

    var out: MonitorInfo = .{
        .handle = hm,
        .bounds = .{
            .min = .{ .x = @floatFromInt(mi.rcMonitor.left), .y = @floatFromInt(mi.rcMonitor.top) },
            .max = .{ .x = @floatFromInt(mi.rcMonitor.right), .y = @floatFromInt(mi.rcMonitor.bottom) },
        },
        .work_area = .{
            .min = .{ .x = @floatFromInt(mi.rcWork.left), .y = @floatFromInt(mi.rcWork.top) },
            .max = .{ .x = @floatFromInt(mi.rcWork.right), .y = @floatFromInt(mi.rcWork.bottom) },
        },
        .dpi = @floatFromInt(@max(dpi_x, 96)),
        .is_primary = (mi.dwFlags & win32.MONITORINFOF_PRIMARY) != 0,
    };

    var wlen: usize = 0;
    while (wlen < mi.szDevice.len and mi.szDevice[wlen] != 0) : (wlen += 1) {}
    const n = std.unicode.utf16LeToUtf8(&out.name, mi.szDevice[0..wlen]) catch 0;
    out.name_len = n;
    return out;
}

const EnumCtx = struct {
    allocator: std.mem.Allocator,
    items: std.ArrayList(MonitorInfo) = .empty,
};

fn enumMonitorCb(hm: win32.HMONITOR, _: ?win32.HDC, _: *win32.RECT, data: win32.LPARAM) callconv(.winapi) win32.BOOL {
    const ctx: *EnumCtx = @ptrFromInt(@as(usize, @bitCast(data)));
    ctx.items.append(ctx.allocator, queryMonitorInfo(hm)) catch {};
    return 1;
}

/// Enumerates all active display monitors. Caller owns returned slice.
pub fn list(allocator: std.mem.Allocator) ![]MonitorInfo {
    var ctx: EnumCtx = .{ .allocator = allocator };
    errdefer ctx.items.deinit(allocator);
    _ = win32.EnumDisplayMonitors(null, null, enumMonitorCb, @bitCast(@intFromPtr(&ctx)));
    return ctx.items.toOwnedSlice(allocator);
}

pub fn primary() MonitorInfo {
    const hm = win32.MonitorFromPoint(.{ .x = 0, .y = 0 }, win32.MONITOR_DEFAULTTOPRIMARY);
    if (hm) |m| return queryMonitorInfo(m);
    const w: f32 = @floatFromInt(@max(win32.GetSystemMetrics(win32.SM_CXSCREEN), 1280));
    const h: f32 = @floatFromInt(@max(win32.GetSystemMetrics(win32.SM_CYSCREEN), 720));
    return .{
        .handle = @ptrFromInt(1),
        .bounds = Rect.xywh(0, 0, w, h),
        .work_area = Rect.xywh(0, 0, w, h),
        .dpi = 96.0,
        .is_primary = true,
    };
}

pub fn forWindow(hwnd: win32.HWND) MonitorInfo {
    if (win32.MonitorFromWindow(hwnd, win32.MONITOR_DEFAULTTONEAREST)) |m| {
        return queryMonitorInfo(m);
    }
    return primary();
}

pub fn forPoint(x: i32, y: i32) MonitorInfo {
    if (win32.MonitorFromPoint(.{ .x = x, .y = y }, win32.MONITOR_DEFAULTTONEAREST)) |m| {
        return queryMonitorInfo(m);
    }
    return primary();
}

/// Reads Windows 10/11 system dark mode, DWM accent color, high contrast, and reduce-motion settings.
pub fn systemAppearance() SystemAppearance {
    var app_info: SystemAppearance = .{};

    // 1. HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize -> AppsUseLightTheme
    const subkey = std.unicode.utf8ToUtf16LeStringLiteral("Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize");
    const val_name = std.unicode.utf8ToUtf16LeStringLiteral("AppsUseLightTheme");
    var hk: ?HKEY = null;
    if (RegOpenKeyExW(HKEY_CURRENT_USER, subkey, 0, KEY_READ, &hk) == 0 and hk != null) {
        defer _ = RegCloseKey(hk.?);
        var val: u32 = 0;
        var sz: win32.DWORD = @sizeOf(u32);
        if (RegQueryValueExW(hk.?, val_name, null, null, @ptrCast(&val), &sz) == 0) {
            app_info.dark_mode = (val == 0);
        }
    }

    // 2. DWM Colorization Accent Color (0xAARRGGBB)
    var argb: win32.DWORD = 0;
    var opaque_blend: win32.BOOL = 0;
    if (win32.DwmGetColorizationColor(&argb, &opaque_blend) >= 0) {
        const r = @as(f32, @floatFromInt((argb >> 16) & 0xFF)) / 255.0;
        const g = @as(f32, @floatFromInt((argb >> 8) & 0xFF)) / 255.0;
        const b = @as(f32, @floatFromInt(argb & 0xFF)) / 255.0;
        if (r + g + b > 0.02) {
            app_info.accent_color = Color.rgba(r, g, b, 1.0);
        }
    }

    // 3. High Contrast & Client Area Animation
    var hc: HIGHCONTRASTW = .{};
    if (win32.SystemParametersInfoW(SPI_GETHIGHCONTRAST, @sizeOf(HIGHCONTRASTW), &hc, 0) != 0) {
        app_info.high_contrast = (hc.dwFlags & HCF_HIGHCONTRASTON) != 0;
    }
    var anim_on: win32.BOOL = 1;
    if (win32.SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &anim_on, 0) != 0) {
        app_info.reduce_motion = (anim_on == 0);
    }

    return app_info;
}

test "monitor primary & system appearance queries" {
    const m = primary();
    try std.testing.expect(m.bounds.w() > 0);
    try std.testing.expect(m.bounds.h() > 0);
    try std.testing.expect(m.dpi >= 96.0);
    const sa = systemAppearance();
    try std.testing.expect(sa.accent_color.a == 1.0);
}
