//! Windows system integration: Startup-at-login, typed Registry access,
//! taskbar progress bar, power status, sleep prevention, idle time, and system audio.
const std = @import("std");
const win32 = @import("../win32/win32.zig");
const shell = @import("../shell.zig");
const app = @import("../app.zig");

const Allocator = std.mem.Allocator;
const HKEY = *opaque {};
const DWORD = win32.DWORD;
const BOOL = win32.BOOL;

pub const TaskbarProgressState = shell.TaskbarProgressState;

pub fn setTaskbarProgress(state: TaskbarProgressState, completed: u64, total: u64) void {
    if (app.window()) |h| shell.setProgress(h, state, completed, total);
}

pub fn setWindowTaskbarProgress(id: app.WindowId, state: TaskbarProgressState, completed: u64, total: u64) void {
    if (app.windowHwnd(id)) |h| shell.setProgress(h, state, completed, total);
}

// ---- Registry ----

pub const RegRoot = enum {
    hkcu,
    hklm,

    fn handle(self: RegRoot) HKEY {
        return switch (self) {
            .hkcu => @ptrFromInt(0x80000001),
            .hklm => @ptrFromInt(0x80000002),
        };
    }
};

const KEY_READ: DWORD = 0x20019;
const KEY_WRITE: DWORD = 0x20006;
const REG_SZ: DWORD = 1;
const REG_DWORD: DWORD = 4;

extern "advapi32" fn RegOpenKeyExW(key: HKEY, subkey: [*:0]const u16, options: DWORD, sam: DWORD, result: *?HKEY) callconv(.winapi) i32;
extern "advapi32" fn RegCreateKeyExW(key: HKEY, subkey: [*:0]const u16, reserved: DWORD, class: ?[*:0]const u16, options: DWORD, sam: DWORD, attrs: ?*anyopaque, result: *?HKEY, disposition: ?*DWORD) callconv(.winapi) i32;
extern "advapi32" fn RegQueryValueExW(key: HKEY, name: ?[*:0]const u16, reserved: ?*DWORD, kind: ?*DWORD, data: ?[*]u8, size: ?*DWORD) callconv(.winapi) i32;
extern "advapi32" fn RegSetValueExW(key: HKEY, name: [*:0]const u16, reserved: DWORD, kind: DWORD, data: [*]const u8, size: DWORD) callconv(.winapi) i32;
extern "advapi32" fn RegDeleteValueW(key: HKEY, name: [*:0]const u16) callconv(.winapi) i32;
extern "advapi32" fn RegDeleteKeyW(key: HKEY, subkey: [*:0]const u16) callconv(.winapi) i32;
extern "advapi32" fn RegCloseKey(key: HKEY) callconv(.winapi) i32;
extern "kernel32" fn GetModuleFileNameW(hModule: ?win32.HMODULE, buf: [*]u16, size: DWORD) callconv(.winapi) DWORD;

pub fn regReadString(gpa: Allocator, root: RegRoot, subkey: []const u8, name: []const u8) ?[]u8 {
    const wk = std.unicode.utf8ToUtf16LeAllocZ(gpa, subkey) catch return null;
    defer gpa.free(wk);
    const wn = std.unicode.utf8ToUtf16LeAllocZ(gpa, name) catch return null;
    defer gpa.free(wn);

    var hkey: ?HKEY = null;
    if (RegOpenKeyExW(root.handle(), wk.ptr, 0, KEY_READ, &hkey) != 0 or hkey == null) return null;
    defer _ = RegCloseKey(hkey.?);

    var size: DWORD = 0;
    var kind: DWORD = 0;
    if (RegQueryValueExW(hkey.?, wn.ptr, null, &kind, null, &size) != 0 or size == 0) return null;
    if (kind != REG_SZ and kind != 2) return null;

    const bytes = gpa.alloc(u8, size) catch return null;
    defer gpa.free(bytes);
    if (RegQueryValueExW(hkey.?, wn.ptr, null, &kind, bytes.ptr, &size) != 0) return null;

    const units: [*]const u16 = @ptrCast(@alignCast(bytes.ptr));
    const max_u = size / 2;
    var n: usize = 0;
    while (n < max_u and units[n] != 0) : (n += 1) {}
    return std.unicode.utf16LeToUtf8Alloc(gpa, units[0..n]) catch null;
}

pub fn regWriteString(gpa: Allocator, root: RegRoot, subkey: []const u8, name: []const u8, val: []const u8) bool {
    const wk = std.unicode.utf8ToUtf16LeAllocZ(gpa, subkey) catch return false;
    defer gpa.free(wk);
    const wn = std.unicode.utf8ToUtf16LeAllocZ(gpa, name) catch return false;
    defer gpa.free(wn);
    const wv = std.unicode.utf8ToUtf16LeAllocZ(gpa, val) catch return false;
    defer gpa.free(wv);

    var hkey: ?HKEY = null;
    if (RegCreateKeyExW(root.handle(), wk.ptr, 0, null, 0, KEY_WRITE, null, &hkey, null) != 0 or hkey == null) return false;
    defer _ = RegCloseKey(hkey.?);
    const bytes: [*]const u8 = @ptrCast(wv.ptr);
    return RegSetValueExW(hkey.?, wn.ptr, 0, REG_SZ, bytes, @intCast((wv.len + 1) * 2)) == 0;
}

pub fn regReadDword(gpa: Allocator, root: RegRoot, subkey: []const u8, name: []const u8) ?u32 {
    const wk = std.unicode.utf8ToUtf16LeAllocZ(gpa, subkey) catch return null;
    defer gpa.free(wk);
    const wn = std.unicode.utf8ToUtf16LeAllocZ(gpa, name) catch return null;
    defer gpa.free(wn);

    var hkey: ?HKEY = null;
    if (RegOpenKeyExW(root.handle(), wk.ptr, 0, KEY_READ, &hkey) != 0 or hkey == null) return null;
    defer _ = RegCloseKey(hkey.?);
    var out: u32 = 0;
    var sz: DWORD = @sizeOf(u32);
    var kind: DWORD = 0;
    if (RegQueryValueExW(hkey.?, wn.ptr, null, &kind, @ptrCast(&out), &sz) != 0 or kind != REG_DWORD) return null;
    return out;
}

pub fn regWriteDword(gpa: Allocator, root: RegRoot, subkey: []const u8, name: []const u8, val: u32) bool {
    const wk = std.unicode.utf8ToUtf16LeAllocZ(gpa, subkey) catch return false;
    defer gpa.free(wk);
    const wn = std.unicode.utf8ToUtf16LeAllocZ(gpa, name) catch return false;
    defer gpa.free(wn);

    var hkey: ?HKEY = null;
    if (RegCreateKeyExW(root.handle(), wk.ptr, 0, null, 0, KEY_WRITE, null, &hkey, null) != 0 or hkey == null) return false;
    defer _ = RegCloseKey(hkey.?);
    var v = val;
    return RegSetValueExW(hkey.?, wn.ptr, 0, REG_DWORD, @ptrCast(&v), @sizeOf(u32)) == 0;
}

pub fn regDeleteValue(gpa: Allocator, root: RegRoot, subkey: []const u8, name: []const u8) bool {
    const wk = std.unicode.utf8ToUtf16LeAllocZ(gpa, subkey) catch return false;
    defer gpa.free(wk);
    const wn = std.unicode.utf8ToUtf16LeAllocZ(gpa, name) catch return false;
    defer gpa.free(wn);
    var hkey: ?HKEY = null;
    if (RegOpenKeyExW(root.handle(), wk.ptr, 0, KEY_WRITE, &hkey) != 0 or hkey == null) return false;
    defer _ = RegCloseKey(hkey.?);
    return RegDeleteValueW(hkey.?, wn.ptr) == 0;
}

pub fn regDeleteKey(gpa: Allocator, root: RegRoot, subkey: []const u8) bool {
    const wk = std.unicode.utf8ToUtf16LeAllocZ(gpa, subkey) catch return false;
    defer gpa.free(wk);
    return RegDeleteKeyW(root.handle(), wk.ptr) == 0;
}

// ---- Startup at Login ----

const run_key = "Software\\Microsoft\\Windows\\CurrentVersion\\Run";

pub fn setAutoStart(gpa: Allocator, app_name: []const u8, enabled: bool, extra_args: ?[]const u8) bool {
    if (!enabled) {
        return regDeleteValue(gpa, .hkcu, run_key, app_name);
    }
    var exe_w: [1024]u16 = undefined;
    const n = GetModuleFileNameW(null, &exe_w, exe_w.len);
    if (n == 0 or n >= exe_w.len) return false;
    const exe_u8 = std.unicode.utf16LeToUtf8Alloc(gpa, exe_w[0..n]) catch return false;
    defer gpa.free(exe_u8);

    const cmd = if (extra_args) |a|
        std.fmt.allocPrint(gpa, "\"{s}\" {s}", .{ exe_u8, a }) catch return false
    else
        std.fmt.allocPrint(gpa, "\"{s}\"", .{exe_u8}) catch return false;
    defer gpa.free(cmd);

    return regWriteString(gpa, .hkcu, run_key, app_name, cmd);
}

pub fn isAutoStartEnabled(gpa: Allocator, app_name: []const u8) bool {
    if (regReadString(gpa, .hkcu, run_key, app_name)) |s| {
        gpa.free(s);
        return true;
    }
    return false;
}

// ---- Power, Idle, Sleep Prevention & System Audio ----

pub const PowerStatus = struct {
    on_ac_power: bool,
    battery_percent: ?u8,
    battery_saver: bool,
};

const SYSTEM_POWER_STATUS = extern struct {
    ACLineStatus: u8,
    BatteryFlag: u8,
    BatteryLifePercent: u8,
    SystemStatusFlag: u8,
    BatteryLifeTime: DWORD,
    BatteryFullLifeTime: DWORD,
};

const LASTINPUTINFO = extern struct {
    cbSize: win32.UINT = @sizeOf(LASTINPUTINFO),
    dwTime: DWORD = 0,
};

const ES_SYSTEM_REQUIRED: DWORD = 0x00000001;
const ES_DISPLAY_REQUIRED: DWORD = 0x00000002;
const ES_CONTINUOUS: DWORD = 0x80000000;

extern "kernel32" fn GetSystemPowerStatus(lpSystemPowerStatus: *SYSTEM_POWER_STATUS) callconv(.winapi) BOOL;
extern "kernel32" fn SetThreadExecutionState(esFlags: DWORD) callconv(.winapi) DWORD;
extern "kernel32" fn GetTickCount() callconv(.winapi) DWORD;
extern "user32" fn GetLastInputInfo(plii: *LASTINPUTINFO) callconv(.winapi) BOOL;
extern "user32" fn MessageBeep(uType: win32.UINT) callconv(.winapi) BOOL;
extern "winmm" fn PlaySoundW(pszSound: ?[*:0]const u16, hmod: ?win32.HMODULE, fdwSound: DWORD) callconv(.winapi) BOOL;

pub fn powerStatus() PowerStatus {
    var sps: SYSTEM_POWER_STATUS = undefined;
    if (GetSystemPowerStatus(&sps) == 0) {
        return .{ .on_ac_power = true, .battery_percent = null, .battery_saver = false };
    }
    return .{
        .on_ac_power = sps.ACLineStatus == 1 or sps.ACLineStatus == 255,
        .battery_percent = if (sps.BatteryLifePercent <= 100) sps.BatteryLifePercent else null,
        .battery_saver = (sps.SystemStatusFlag & 1) != 0,
    };
}

/// Prevents Windows from sleeping (or turning off the display). Call `allowSleep()` to restore.
pub fn preventSleep(keep_display: bool) void {
    var flags: DWORD = ES_CONTINUOUS | ES_SYSTEM_REQUIRED;
    if (keep_display) flags |= ES_DISPLAY_REQUIRED;
    _ = SetThreadExecutionState(flags);
}

pub fn allowSleep() void {
    _ = SetThreadExecutionState(ES_CONTINUOUS);
}

/// Milliseconds elapsed since the last keyboard or mouse input across the system.
pub fn idleTimeMs() u32 {
    var lii: LASTINPUTINFO = .{};
    if (GetLastInputInfo(&lii) == 0) return 0;
    return GetTickCount() -% lii.dwTime;
}

pub const SoundKind = enum(u32) {
    default = 0xFFFFFFFF,
    asterisk = 0x00000040,
    exclamation = 0x00000030,
    hand = 0x00000010,
    question = 0x00000020,
};

pub fn beep(kind: SoundKind) void {
    _ = MessageBeep(@intFromEnum(kind));
}

pub fn playWav(gpa: Allocator, path: []const u8) bool {
    const w = std.unicode.utf8ToUtf16LeAllocZ(gpa, path) catch return false;
    defer gpa.free(w);
    const SND_FILENAME: DWORD = 0x00020000;
    const SND_ASYNC: DWORD = 0x0001;
    return PlaySoundW(w.ptr, null, SND_FILENAME | SND_ASYNC) != 0;
}

test "power status & idle time & registry read" {
    const ps = powerStatus();
    if (ps.battery_percent) |pct| try std.testing.expect(pct <= 100);
    _ = idleTimeMs();
    const reg_val = regReadDword(std.testing.allocator, .hkcu, "Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize", "AppsUseLightTheme");
    if (reg_val) |v| try std.testing.expect(v <= 1);
}
