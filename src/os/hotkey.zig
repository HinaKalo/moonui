//! System-wide global hotkeys (RegisterHotKey) and real-time clipboard monitoring.
const std = @import("std");
const win32 = @import("../win32/win32.zig");
const shell = @import("../shell.zig");

pub const Modifiers = packed struct(u32) {
    alt: bool = false, // MOD_ALT = 0x0001
    ctrl: bool = false, // MOD_CONTROL = 0x0002
    shift: bool = false, // MOD_SHIFT = 0x0004
    win: bool = false, // MOD_WIN = 0x0008
    _pad1: u10 = 0,
    norepeat: bool = true, // MOD_NOREPEAT = 0x4000
    _pad2: u17 = 0,
};

pub const HotkeyCallback = *const fn (?*anyopaque, u32) void;
pub const ClipboardCallback = *const fn (?*anyopaque) void;

const HotkeyEntry = struct {
    id: u32,
    cb: HotkeyCallback,
    ctx: ?*anyopaque,
};

var g_hotkeys: [32]?HotkeyEntry = @splat(null);
var g_clip_cb: ?ClipboardCallback = null;
var g_clip_ctx: ?*anyopaque = null;
var g_clip_watching: bool = false;

extern "user32" fn RegisterHotKey(hwnd: ?win32.HWND, id: i32, fsModifiers: u32, vk: u32) callconv(.winapi) win32.BOOL;
extern "user32" fn UnregisterHotKey(hwnd: ?win32.HWND, id: i32) callconv(.winapi) win32.BOOL;
extern "user32" fn AddClipboardFormatListener(hwnd: win32.HWND) callconv(.winapi) win32.BOOL;
extern "user32" fn RemoveClipboardFormatListener(hwnd: win32.HWND) callconv(.winapi) win32.BOOL;

fn dispatchHotkey(id: u32) void {
    for (g_hotkeys) |maybe| {
        if (maybe) |e| {
            if (e.id == id) {
                e.cb(e.ctx, id);
                return;
            }
        }
    }
}

fn dispatchClipboard() void {
    if (g_clip_cb) |cb| cb(g_clip_ctx);
}

fn targetHwnd() ?win32.HWND {
    return shell.hostWindow() orelse @import("../app.zig").window();
}

/// Registers a system-wide global hotkey on the hidden host window (or active main window).
pub fn registerGlobal(id: u32, mods: Modifiers, vk: u32, cb: HotkeyCallback, ctx: ?*anyopaque) bool {
    const hwnd = targetHwnd() orelse return false;
    shell.g_hotkey_hook = dispatchHotkey;

    const raw_mods: u32 = @bitCast(mods);
    if (RegisterHotKey(hwnd, @intCast(id), raw_mods, vk) == 0) return false;

    for (&g_hotkeys) |*slot| {
        if (slot.* == null or slot.*.?.id == id) {
            slot.* = .{ .id = id, .cb = cb, .ctx = ctx };
            return true;
        }
    }
    _ = UnregisterHotKey(hwnd, @intCast(id));
    return false;
}

pub fn unregisterGlobal(id: u32) void {
    const hwnd = targetHwnd();
    if (hwnd) |h| _ = UnregisterHotKey(h, @intCast(id));
    for (&g_hotkeys) |*slot| {
        if (slot.*) |e| {
            if (e.id == id) slot.* = null;
        }
    }
}

pub fn watchClipboard(cb: ClipboardCallback, ctx: ?*anyopaque) bool {
    const hwnd = targetHwnd() orelse return false;
    shell.g_clipboard_hook = dispatchClipboard;
    g_clip_cb = cb;
    g_clip_ctx = ctx;
    if (!g_clip_watching) {
        if (AddClipboardFormatListener(hwnd) == 0) return false;
        g_clip_watching = true;
    }
    return true;
}

pub fn unwatchClipboard() void {
    if (g_clip_watching) {
        if (targetHwnd()) |h| _ = RemoveClipboardFormatListener(h);
        g_clip_watching = false;
    }
    g_clip_cb = null;
    g_clip_ctx = null;
}

test "Modifiers bitlayout matches Win32 MOD_*" {
    const m: Modifiers = .{ .alt = true, .ctrl = true, .norepeat = true };
    const bits: u32 = @bitCast(m);
    try std.testing.expectEqual(@as(u32, 0x4003), bits);
}
