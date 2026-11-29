//! Event-driven Win32 + DirectComposition multi-window application runner.
//! Sleeps in MsgWaitForMultipleObjectsEx at ~0% CPU when no animations are active.
const std = @import("std");
const win32 = @import("win32/win32.zig");
const renderer_mod = @import("renderer.zig");
const ui = @import("ui.zig");
const theme_mod = @import("theme.zig");
const trace = @import("trace.zig");
const shell = @import("shell.zig");
const window_mod = @import("window.zig");
const monitor = @import("monitor.zig");

pub const WindowId = window_mod.WindowId;
pub const Backdrop = window_mod.Backdrop;
pub const CornerStyle = window_mod.CornerStyle;
pub const WindowKind = window_mod.WindowKind;
pub const WindowPlacement = window_mod.WindowPlacement;
pub const WindowOptions = window_mod.WindowOptions;

pub const AppOptions = struct {
    title: []const u8 = "MoonWin Native",
    width: u32 = 1320,
    height: u32 = 860,
    min_width: u32 = 640,
    min_height: u32 = 420,
    max_width: ?u32 = null,
    max_height: ?u32 = null,
    kind: WindowKind = .normal,
    backdrop: Backdrop = .none,
    corners: CornerStyle = .round,
    border_color: ?@import("color.zig").Color = null,
    resizable: bool = true,
    always_on_top: bool = false,
    start_maximized: bool = false,
    sync_system_theme: bool = false,
    titlebar_height: f32 = 38,
    theme: theme_mod.Theme = theme_mod.presets.midnight,
    vsync: bool = true,
    capture_path: ?[]const u8 = null,
    /// Frames rendered before a headless capture (layout/scroll settling).
    capture_frames: u8 = 4,
    /// Optional callback invoked at the start of every frame (e.g. `mooncore.os.drain`).
    on_frame_start: ?*const fn () void = null,
    /// UI font family and DirectWrite fallback locale.
    font_family: []const u8 = renderer_mod.Renderer.default_font_family,
    font_locale: []const u8 = renderer_mod.Renderer.default_font_locale,
    /// Icon resource id compiled into the executable (.rc), if any.
    icon_resource: ?u16 = null,
    /// Called when the user closes the window; return false to keep it open
    /// (e.g. minimize to tray instead). null = always close.
    on_close: ?*const fn () bool = null,
    /// Accept files dragged from Explorer (`ui.droppedFiles()` in the next frame).
    accept_files: bool = false,
    /// Create the window without showing it (e.g. start-at-login into the
    /// tray); `activate` shows it later.
    start_hidden: bool = false,
};

var g_primary_on_close: ?*const fn () bool = null;
var g_pending_frame_hook: ?*const fn () void = null;

fn primaryOnCloseBridge(_: WindowId) bool {
    if (g_primary_on_close) |cb| return cb();
    return true;
}

/// Registers a global per-frame hook invoked before rendering any window
/// (used e.g. by `os.async` to drain UI-thread dispatched tasks).
pub fn setGlobalFrameHook(hook: *const fn () void) void {
    g_pending_frame_hook = hook;
    if (window_mod.activeManager()) |wm| wm.addFrameHook(hook);
}

/// The primary application window (null outside `run`).
pub fn window() ?win32.HWND {
    return windowHwnd(0);
}

pub fn windowHwnd(id: WindowId) ?win32.HWND {
    if (window_mod.resolveWindow(id)) |w| return w.hwnd;
    return null;
}

pub fn currentWindowId() WindowId {
    return window_mod.currentId();
}

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn openWindow(opts: WindowOptions, state_ptr: anytype, comptime frame_fn: fn (@TypeOf(state_ptr)) void) !WindowId {
    const wm = window_mod.activeManager() orelse return error.NoActiveApp;
    const Ptr = @TypeOf(state_ptr);
    const Adapter = struct {
        fn call(raw: ?*anyopaque, _: WindowId) void {
            const p: Ptr = @ptrCast(@alignCast(raw.?));
            frame_fn(p);
        }
    };
    return wm.openWindow(opts, @ptrCast(@constCast(state_ptr)), Adapter.call);
}

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// No retained-mode replacement yet. See docs/immediate-mode-deprecation.md.
pub fn openWindowEx(opts: WindowOptions, state_ptr: anytype, comptime frame_fn: fn (@TypeOf(state_ptr), WindowId) void) !WindowId {
    const wm = window_mod.activeManager() orelse return error.NoActiveApp;
    const Ptr = @TypeOf(state_ptr);
    const Adapter = struct {
        fn call(raw: ?*anyopaque, wid: WindowId) void {
            const p: Ptr = @ptrCast(@alignCast(raw.?));
            frame_fn(p, wid);
        }
    };
    return wm.openWindow(opts, @ptrCast(@constCast(state_ptr)), Adapter.call);
}

pub fn closeWindow(id: WindowId) void {
    if (window_mod.resolveWindow(id)) |w| {
        w.closing = true;
    }
}

pub fn isWindowOpen(id: WindowId) bool {
    return window_mod.resolveWindow(id) != null;
}

pub fn windowCount() usize {
    if (window_mod.activeManager()) |wm| return wm.windows.items.len;
    return 0;
}

/// Brings the primary window (or specified window via `activateWindow`) to front.
pub fn activate() void {
    activateWindow(0);
}

pub fn activateWindow(id: WindowId) void {
    const h = windowHwnd(id) orelse return;
    if (win32.IsIconic(h) != 0) _ = win32.ShowWindow(h, win32.SW_RESTORE);
    _ = win32.ShowWindow(h, win32.SW_SHOW);
    _ = win32.SetForegroundWindow(h);
}

pub fn isForeground() bool {
    const h = window() orelse return false;
    return win32.GetForegroundWindow() == h;
}

pub fn flash() void {
    const h = window() orelse return;
    shell.flash(h);
}

pub fn stopFlash() void {
    const h = window() orelse return;
    shell.stopFlash(h);
}

pub fn hide() void {
    const h = window() orelse return;
    _ = win32.ShowWindow(h, win32.SW_HIDE);
}

pub fn isVisible() bool {
    const h = window() orelse return false;
    return win32.IsWindowVisible(h) != 0;
}

pub fn setOverlay(icon: ?win32.HICON, description: []const u8) void {
    const h = window() orelse return;
    shell.setOverlay(h, icon, description);
}

pub fn setTitle(title: []const u8) void {
    setWindowTitle(0, title);
}

pub fn setWindowTitle(id: WindowId, title: []const u8) void {
    const h = windowHwnd(id) orelse return;
    var buf: [256]u16 = undefined;
    _ = win32.SetWindowTextW(h, win32.utf8ToUtf16Z(&buf, title).ptr);
}

pub const setBackdrop = window_mod.setBackdrop;
pub const setCornerStyle = window_mod.setCornerStyle;
pub const setAlwaysOnTop = window_mod.setAlwaysOnTop;
pub const maximize = window_mod.maximize;
pub const minimize = window_mod.minimize;
pub const restore = window_mod.restore;
pub const isMaximized = window_mod.isMaximized;
pub const setFullscreen = window_mod.setFullscreen;
pub const isFullscreen = window_mod.isFullscreen;
pub const getPlacement = window_mod.getPlacement;
pub const setPlacement = window_mod.setPlacement;
pub const setTitlebarRegion = window_mod.setTitlebarRegion;
pub const addTitlebarExclude = window_mod.addTitlebarExclude;
pub const setSnapMaximizeRect = window_mod.setSnapMaximizeRect;

pub fn loadFontFile(path_utf8: []const u8) bool {
    const wm = window_mod.activeManager() orelse return false;
    return wm.gpu.loadFontFile(path_utf8);
}

pub fn loadFontMemory(bytes: []const u8) bool {
    const wm = window_mod.activeManager() orelse return false;
    return wm.gpu.loadFontMemory(bytes);
}

pub fn systemAppearance() monitor.SystemAppearance {
    return monitor.systemAppearance();
}

pub fn wake() void {
    if (window_mod.activeManager()) |wm| {
        wm.wakeAll();
    }
}

pub fn quit() void {
    if (window_mod.activeManager()) |wm| {
        wm.running = false;
        wm.wakeAll();
    }
    win32.PostQuitMessage(0);
}

/// Deprecated: immediate-mode API, kept stable for now, to be removed in a future release.
/// Use `runApp` (`moonui.el`). See docs/immediate-mode-deprecation.md.
pub fn run(opts: AppOptions, state_ptr: anytype, comptime frame_fn: fn (@TypeOf(state_ptr)) void) !void {
    trace.init();
    var gpa_inst: std.heap.DebugAllocator(.{}) = .init;
    defer _ = gpa_inst.deinit();
    const allocator = gpa_inst.allocator();

    var wm = try window_mod.WindowManager.init(allocator);
    defer wm.deinit();
    if (g_pending_frame_hook) |hook| wm.addFrameHook(hook);

    g_primary_on_close = opts.on_close;
    defer g_primary_on_close = null;

    const Ptr = @TypeOf(state_ptr);
    const Adapter = struct {
        fn call(raw: ?*anyopaque, _: WindowId) void {
            const p: Ptr = @ptrCast(@alignCast(raw.?));
            frame_fn(p);
        }
    };

    const win_opts: WindowOptions = .{
        .title = opts.title,
        .width = opts.width,
        .height = opts.height,
        .min_width = opts.min_width,
        .min_height = opts.min_height,
        .max_width = opts.max_width,
        .max_height = opts.max_height,
        .kind = opts.kind,
        .backdrop = opts.backdrop,
        .corners = opts.corners,
        .border_color = opts.border_color,
        .resizable = opts.resizable,
        .always_on_top = opts.always_on_top,
        .start_maximized = opts.start_maximized,
        .start_hidden = if (opts.capture_path != null) true else opts.start_hidden,
        .accept_files = opts.accept_files,
        .sync_system_theme = opts.sync_system_theme,
        .titlebar_height = opts.titlebar_height,
        .theme = opts.theme,
        .vsync = opts.vsync,
        .font_family = opts.font_family,
        .font_locale = opts.font_locale,
        .icon_resource = opts.icon_resource,
        .on_frame_start = opts.on_frame_start,
        .on_close = if (opts.on_close != null) primaryOnCloseBridge else null,
    };

    const main_id = try wm.openWindow(win_opts, @ptrCast(@constCast(state_ptr)), Adapter.call);
    const main_win = wm.find(main_id).?;

    // Headless capture mode: render frames at 1:1 96 DPI, dump BMP, exit.
    if (opts.capture_path) |cap_path| {
        main_win.dpi = 96.0;
        main_win.renderer.resize(opts.width, opts.height, 96.0);
        main_win.ui_ctx.theme.motion.enabled = false;
        ui.ctx = &main_win.ui_ctx;

        var f: usize = 0;
        while (f < @max(opts.capture_frames, 1)) : (f += 1) {
            if (opts.on_frame_start) |cb| cb();
            main_win.ui_ctx.beginFrame(@as(f64, @floatFromInt(f)) * 0.016, 0.016);
            frame_fn(state_ptr);
            main_win.ui_ctx.endFrame();
            main_win.renderer.render(main_win.ui_ctx.theme.palette.bg, &main_win.ui_ctx.main_dl, &main_win.ui_ctx.overlay_dl, false);
            main_win.ui_ctx.input.endFrame();
            main_win.ui_ctx.stats.frames_presented += 1;
        }
        if (!main_win.renderer.captureBmp(cap_path)) return error.CaptureFailed;
        return;
    }

    wm.run();
}
