//! Multi-window Win32 + DirectComposition + Direct2D manager with Windows 11
//! frameless chrome, Snap Layouts hit-testing, Mica/Acrylic backdrops,
//! per-monitor DPI scaling, and system theme synchronization.
const std = @import("std");
const com = @import("win32/com.zig");
const win32 = @import("win32/win32.zig");
const gpu_mod = @import("gpu.zig");
const renderer_mod = @import("renderer.zig");
const ui = @import("ui.zig");
const theme_mod = @import("theme.zig");
const math = @import("math.zig");
const monitor = @import("monitor.zig");
const trace = @import("trace.zig");
const shell = @import("shell.zig");
const toast = @import("toast.zig");

const Rect = math.Rect;
const Color = @import("color.zig").Color;

pub const WindowId = u32;

pub const Backdrop = enum {
    none,
    mica,
    mica_alt,
    acrylic,

    fn dwmValue(self: Backdrop) win32.DWORD {
        return switch (self) {
            .none => win32.DWMSBT_NONE,
            .mica => win32.DWMSBT_MAINWINDOW,
            .mica_alt => win32.DWMSBT_TABBEDWINDOW,
            .acrylic => win32.DWMSBT_TRANSIENTWINDOW,
        };
    }
};

pub const CornerStyle = enum {
    default,
    sharp,
    round,
    round_small,

    fn dwmValue(self: CornerStyle) win32.DWORD {
        return switch (self) {
            .default => win32.DWMWCP_DEFAULT,
            .sharp => win32.DWMWCP_DONOTROUND,
            .round => win32.DWMWCP_ROUND,
            .round_small => win32.DWMWCP_ROUNDSMALL,
        };
    }
};

pub const WindowKind = enum {
    normal,
    frameless,
    tool,
    popup,
    borderless,
};

pub const WindowPlacement = struct {
    x: i32 = 100,
    y: i32 = 100,
    width: u32 = 1280,
    height: u32 = 800,
    maximized: bool = false,
    minimized: bool = false,
};

pub const WindowOptions = struct {
    title: []const u8 = "MoonUI",
    width: u32 = 1280,
    height: u32 = 800,
    x: ?i32 = null,
    y: ?i32 = null,
    min_width: u32 = 360,
    min_height: u32 = 240,
    max_width: ?u32 = null,
    max_height: ?u32 = null,
    kind: WindowKind = .normal,
    backdrop: Backdrop = .none,
    corners: CornerStyle = .round,
    border_color: ?Color = null,
    resizable: bool = true,
    always_on_top: bool = false,
    start_maximized: bool = false,
    start_hidden: bool = false,
    owner: ?WindowId = null,
    modal: bool = false,
    accept_files: bool = false,
    sync_system_theme: bool = false,
    titlebar_height: f32 = 38,
    vsync: bool = true,
    theme: theme_mod.Theme = theme_mod.presets.midnight,
    font_family: []const u8 = renderer_mod.Renderer.default_font_family,
    font_locale: []const u8 = renderer_mod.Renderer.default_font_locale,
    icon_resource: ?u16 = null,
    on_frame_start: ?*const fn () void = null,
    on_close: ?*const fn (WindowId) bool = null,
    /// Called with the window's user context when it is destroyed.
    on_destroy: ?*const fn (?*anyopaque) void = null,
};

pub const FrameCallback = *const fn (?*anyopaque, WindowId) void;

pub const ManagedWindow = struct {
    id: WindowId,
    wm: *WindowManager,
    hwnd: win32.HWND,
    renderer: renderer_mod.Renderer,
    ui_ctx: ui.UiContext,
    opts: WindowOptions,
    dpi: f32,
    min_w: i32,
    min_h: i32,
    max_w: ?i32,
    max_h: ?i32,
    pending_resize: bool = false,
    new_w: u32 = 0,
    new_h: u32 = 0,
    needs_render: bool = true,
    settle_frames: u8 = 4,
    high_surrogate: u16 = 0,
    tracking_leave: bool = false,
    last_ime: ?Rect = null,
    closing: bool = false,

    // Fullscreen state backup
    is_fullscreen: bool = false,
    saved_style: isize = 0,
    saved_placement: win32.WINDOWPLACEMENT = .{},

    // Frameless hit-test regions (updated each frame by TitleBar / user code)
    titlebar_drag_rect: ?Rect = null,
    titlebar_excludes: [32]Rect = undefined,
    titlebar_exclude_count: usize = 0,
    snap_maximize_rect: ?Rect = null,

    // Frame callback
    frame_cb: FrameCallback,
    user_ctx: ?*anyopaque,

    pub fn deinit(self: *ManagedWindow) void {
        if (self.opts.modal) {
            if (self.opts.owner) |oid| {
                if (self.wm.find(oid)) |owner_win| {
                    _ = win32.EnableWindow(owner_win.hwnd, 1);
                    _ = win32.SetForegroundWindow(owner_win.hwnd);
                }
            }
        }
        _ = win32.SetWindowLongPtrW(self.hwnd, win32.GWLP_USERDATA, 0);
        _ = win32.DestroyWindow(self.hwnd);
        self.ui_ctx.deinit();
        self.renderer.deinit();
        if (self.opts.on_destroy) |cb| cb(self.user_ctx);
    }
};

const WM_WAKE = win32.WM_APP + 1;

var g_taskbar_button_created: win32.UINT = 0;
var g_active_wm: ?*WindowManager = null;
var g_current_win_id: WindowId = 0;

pub const WindowManager = struct {
    allocator: std.mem.Allocator,
    gpu: gpu_mod.GraphicsDevice,
    windows: std.ArrayList(*ManagedWindow) = .empty,
    next_id: WindowId = 1,
    primary_id: WindowId = 0,
    running: bool = true,
    class_registered: bool = false,

    // System cursors cached once
    cursor_arrow: ?win32.HCURSOR = null,
    cursor_hand: ?win32.HCURSOR = null,
    cursor_ibeam: ?win32.HCURSOR = null,
    cursor_ns: ?win32.HCURSOR = null,
    cursor_ew: ?win32.HCURSOR = null,
    cursor_nwse: ?win32.HCURSOR = null,
    cursor_nesw: ?win32.HCURSOR = null,
    cursor_move: ?win32.HCURSOR = null,
    cursor_wait: ?win32.HCURSOR = null,
    cursor_no: ?win32.HCURSOR = null,
    cursor_cross: ?win32.HCURSOR = null,

    // Per-frame hooks (e.g. Async dispatcher drain)
    frame_hooks: std.ArrayList(*const fn () void) = .empty,

    // Performance counters
    freq: i64 = 1,
    t_start: i64 = 0,
    t_prev: i64 = 0,

    pub fn init(allocator: std.mem.Allocator) !WindowManager {
        _ = com.CoInitializeEx(null, com.COINIT_APARTMENTTHREADED | com.COINIT_DISABLE_OLE1DDE);
        _ = win32.SetProcessDpiAwarenessContext(win32.DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        g_taskbar_button_created = RegisterWindowMessageW(std.unicode.utf8ToUtf16LeStringLiteral("TaskbarButtonCreated"));

        var gpu = try gpu_mod.GraphicsDevice.init(allocator);
        errdefer gpu.deinit();

        const hinst = win32.GetModuleHandleW(null);
        const class_name = std.unicode.utf8ToUtf16LeStringLiteral("MoonWinNativeWnd");
        const wc: win32.WNDCLASSEXW = .{
            .style = win32.CS_HREDRAW | win32.CS_VREDRAW | win32.CS_DBLCLKS,
            .lpfnWndProc = wndProc,
            .hInstance = hinst,
            .hCursor = win32.LoadCursorW(null, win32.IDC_ARROW),
            .lpszClassName = class_name,
        };
        _ = win32.RegisterClassExW(&wc);

        var freq: i64 = 1;
        var t_start: i64 = 0;
        _ = win32.QueryPerformanceFrequency(&freq);
        _ = win32.QueryPerformanceCounter(&t_start);

        return .{
            .allocator = allocator,
            .gpu = gpu,
            .class_registered = true,
            .cursor_arrow = win32.LoadCursorW(null, win32.IDC_ARROW),
            .cursor_hand = win32.LoadCursorW(null, win32.IDC_HAND),
            .cursor_ibeam = win32.LoadCursorW(null, win32.IDC_IBEAM),
            .cursor_ns = win32.LoadCursorW(null, win32.IDC_SIZENS),
            .cursor_ew = win32.LoadCursorW(null, win32.IDC_SIZEWE),
            .cursor_nwse = win32.LoadCursorW(null, win32.IDC_SIZENWSE),
            .cursor_nesw = win32.LoadCursorW(null, win32.IDC_SIZENESW),
            .cursor_move = win32.LoadCursorW(null, win32.IDC_SIZEALL),
            .cursor_wait = win32.LoadCursorW(null, win32.IDC_WAIT),
            .cursor_no = win32.LoadCursorW(null, win32.IDC_NO),
            .cursor_cross = win32.LoadCursorW(null, win32.IDC_CROSS),
            .freq = freq,
            .t_start = t_start,
            .t_prev = t_start,
        };
    }

    pub fn deinit(self: *WindowManager) void {
        if (g_active_wm == self) g_active_wm = null;
        g_current_win_id = 0;
        ui.ctx = null;

        while (self.windows.items.len > 0) {
            const w = self.windows.pop().?;
            w.deinit();
            self.allocator.destroy(w);
        }
        self.windows.deinit(self.allocator);
        self.frame_hooks.deinit(self.allocator);

        toast.shutdown();
        shell.releaseTaskbar();
        self.gpu.deinit();
        com.CoUninitialize();
    }

    pub fn addFrameHook(self: *WindowManager, hook: *const fn () void) void {
        for (self.frame_hooks.items) |h| if (h == hook) return;
        self.frame_hooks.append(self.allocator, hook) catch {};
    }

    pub fn find(self: *WindowManager, id: WindowId) ?*ManagedWindow {
        for (self.windows.items) |w| {
            if (w.id == id) return w;
        }
        return null;
    }

    pub fn primary(self: *WindowManager) ?*ManagedWindow {
        if (self.primary_id != 0) {
            if (self.find(self.primary_id)) |w| return w;
        }
        return if (self.windows.items.len > 0) self.windows.items[0] else null;
    }

    pub fn openWindow(self: *WindowManager, opts: WindowOptions, user_ctx: ?*anyopaque, frame_cb: FrameCallback) !WindowId {
        const hinst = win32.GetModuleHandleW(null);
        const class_name = std.unicode.utf8ToUtf16LeStringLiteral("MoonWinNativeWnd");

        var title_buf: [256]u16 = undefined;
        const title_w = win32.utf8ToUtf16Z(&title_buf, opts.title);

        var ex_style: win32.DWORD = win32.WS_EX_NOREDIRECTIONBITMAP;
        if (opts.always_on_top) ex_style |= win32.WS_EX_TOPMOST;
        if (opts.kind == .tool) ex_style |= win32.WS_EX_TOOLWINDOW;
        if (opts.kind == .popup) ex_style |= win32.WS_EX_TOOLWINDOW | win32.WS_EX_NOACTIVATE;

        var style: win32.DWORD = switch (opts.kind) {
            .normal, .frameless => win32.WS_OVERLAPPEDWINDOW,
            .tool => win32.WS_OVERLAPPED | win32.WS_CAPTION | win32.WS_SYSMENU | (if (opts.resizable) win32.WS_THICKFRAME else 0),
            .popup, .borderless => win32.WS_POPUP,
        };
        if (!opts.resizable and (opts.kind == .normal or opts.kind == .frameless)) {
            style &= ~(win32.WS_THICKFRAME | win32.WS_MAXIMIZEBOX);
        }

        const owner_hwnd: ?win32.HWND = if (opts.owner) |oid|
            if (self.find(oid)) |ow| ow.hwnd else null
        else
            null;

        var wr: win32.RECT = .{ .left = 0, .top = 0, .right = @intCast(opts.width), .bottom = @intCast(opts.height) };
        if (opts.kind == .normal or opts.kind == .tool) {
            _ = win32.AdjustWindowRectExForDpi(&wr, style, 0, ex_style, 96);
        }

        const is_popup_kind = (opts.kind == .popup or opts.kind == .borderless);
        const pos_x: i32 = opts.x orelse if (is_popup_kind) blk: {
            const wa = monitor.primary().work_area;
            break :blk @intFromFloat(wa.min.x + @max((wa.w() - @as(f32, @floatFromInt(opts.width))) * 0.5, 0));
        } else win32.CW_USEDEFAULT;
        const pos_y: i32 = opts.y orelse if (is_popup_kind) blk: {
            const wa = monitor.primary().work_area;
            break :blk @intFromFloat(wa.min.y + @max((wa.h() - @as(f32, @floatFromInt(opts.height))) * 0.5, 0));
        } else win32.CW_USEDEFAULT;

        const hwnd = win32.CreateWindowExW(
            ex_style,
            class_name,
            title_w.ptr,
            style,
            pos_x,
            pos_y,
            wr.right - wr.left,
            wr.bottom - wr.top,
            owner_hwnd,
            null,
            hinst,
            null,
        ) orelse return error.CreateWindowFailed;
        errdefer _ = win32.DestroyWindow(hwnd);

        const dpi: f32 = @floatFromInt(@max(win32.GetDpiForWindow(hwnd), 96));
        if (dpi != 96.0) {
            const scale = dpi / 96.0;
            var wr_dpi: win32.RECT = .{
                .left = 0,
                .top = 0,
                .right = @intFromFloat(@round(@as(f32, @floatFromInt(opts.width)) * scale)),
                .bottom = @intFromFloat(@round(@as(f32, @floatFromInt(opts.height)) * scale)),
            };
            if (opts.kind == .normal or opts.kind == .tool) {
                _ = win32.AdjustWindowRectExForDpi(&wr_dpi, style, 0, ex_style, @intFromFloat(dpi));
            }
            _ = win32.SetWindowPos(
                hwnd,
                null,
                0,
                0,
                wr_dpi.right - wr_dpi.left,
                wr_dpi.bottom - wr_dpi.top,
                win32.SWP_NOMOVE | win32.SWP_NOZORDER | win32.SWP_NOACTIVATE,
            );
        }

        // Apply Win11 DWM visual attributes
        applyDwmChrome(hwnd, opts);
        if (opts.icon_resource) |res| {
            if (win32.LoadIconW(hinst, res)) |ic| {
                _ = win32.SendMessageW(hwnd, win32.WM_SETICON, win32.ICON_BIG, @bitCast(@intFromPtr(ic)));
                _ = win32.SendMessageW(hwnd, win32.WM_SETICON, win32.ICON_SMALL, @bitCast(@intFromPtr(ic)));
            }
        }

        var cr: win32.RECT = .{ .left = 0, .top = 0, .right = 0, .bottom = 0 };
        _ = win32.GetClientRect(hwnd, &cr);
        const client_w: u32 = @intCast(@max(cr.right - cr.left, 1));
        const client_h: u32 = @intCast(@max(cr.bottom - cr.top, 1));

        var renderer = try renderer_mod.Renderer.initWithDevice(self.allocator, &self.gpu, hwnd, client_w, client_h, dpi);
        errdefer renderer.deinit();
        renderer.setFont(opts.font_family, opts.font_locale);

        var initial_theme = opts.theme;
        if (opts.sync_system_theme) {
            initial_theme = applySystemTheme(initial_theme);
        }

        const win = try self.allocator.create(ManagedWindow);
        errdefer self.allocator.destroy(win);

        const id = self.next_id;
        self.next_id += 1;

        win.* = .{
            .id = id,
            .wm = self,
            .hwnd = hwnd,
            .renderer = renderer,
            .ui_ctx = undefined,
            .opts = opts,
            .dpi = dpi,
            .min_w = @intCast(opts.min_width),
            .min_h = @intCast(opts.min_height),
            .max_w = if (opts.max_width) |mw| @intCast(mw) else null,
            .max_h = if (opts.max_height) |mh| @intCast(mh) else null,
            .frame_cb = frame_cb,
            .user_ctx = user_ctx,
        };
        win.ui_ctx = ui.UiContext.init(self.allocator, &win.renderer, initial_theme);
        errdefer win.ui_ctx.deinit();

        _ = win32.SetWindowLongPtrW(hwnd, win32.GWLP_USERDATA, @intCast(@intFromPtr(win)));
        if (opts.accept_files) win32.DragAcceptFiles(hwnd, 1);

        if (opts.kind == .frameless) {
            // Trigger initial WM_NCCALCSIZE calculation
            _ = win32.SetWindowPos(hwnd, null, 0, 0, 0, 0, win32.SWP_NOMOVE | win32.SWP_NOSIZE | win32.SWP_NOZORDER | win32.SWP_FRAMECHANGED | win32.SWP_NOACTIVATE);
        }

        if (opts.modal) {
            if (owner_hwnd) |oh| _ = win32.EnableWindow(oh, 0);
        }

        try self.windows.append(self.allocator, win);
        if (self.primary_id == 0) {
            self.primary_id = id;
            ui.ctx = &win.ui_ctx;
        }

        if (!opts.start_hidden) {
            const cmd: i32 = if (opts.start_maximized) win32.SW_MAXIMIZE else if (opts.kind == .popup) win32.SW_SHOWNOACTIVATE else win32.SW_SHOW;
            _ = win32.ShowWindow(hwnd, cmd);
            _ = win32.UpdateWindow(hwnd);
        }
        return id;
    }

    pub fn closeWindow(self: *WindowManager, id: WindowId) void {
        var idx: ?usize = null;
        for (self.windows.items, 0..) |w, i| {
            if (w.id == id) {
                idx = i;
                break;
            }
        }
        const i = idx orelse return;
        const w = self.windows.orderedRemove(i);
        if (ui.ctx == &w.ui_ctx) ui.ctx = null;
        w.deinit();
        self.allocator.destroy(w);
        if (id == self.primary_id or self.windows.items.len == 0) {
            self.running = false;
        } else if (ui.ctx == null) {
            if (self.primary()) |pw| ui.ctx = &pw.ui_ctx;
        }
    }

    pub fn wakeAll(self: *WindowManager) void {
        for (self.windows.items) |w| {
            _ = win32.PostMessageW(w.hwnd, WM_WAKE, 0, 0);
        }
    }

    pub fn run(self: *WindowManager) void {
        g_active_wm = self;
        defer if (g_active_wm == self) {
            g_active_wm = null;
        };

        var msg: win32.MSG = undefined;
        while (self.running and self.windows.items.len > 0) {
            var any_active = false;
            for (self.windows.items) |w| {
                if (w.needs_render or w.settle_frames > 0 or w.pending_resize or w.ui_ctx.anim.isAnimating()) {
                    any_active = true;
                    break;
                }
            }
            if (!any_active) {
                _ = win32.MsgWaitForMultipleObjectsEx(0, null, win32.INFINITE, win32.QS_ALLINPUT, win32.MWMO_INPUTAVAILABLE);
            }

            while (win32.PeekMessageW(&msg, null, 0, 0, win32.PM_REMOVE) != 0) {
                if (msg.message == win32.WM_QUIT) {
                    self.running = false;
                    break;
                }
                _ = win32.TranslateMessage(&msg);
                _ = win32.DispatchMessageW(&msg);
            }
            if (!self.running) break;

            // Remove any windows flagged for close
            var ci: usize = self.windows.items.len;
            while (ci > 0) {
                ci -= 1;
                if (self.windows.items[ci].closing) {
                    self.closeWindow(self.windows.items[ci].id);
                }
            }
            if (!self.running or self.windows.items.len == 0) break;

            // Invoke per-frame hooks once per active loop tick
            for (self.frame_hooks.items) |hook| hook();

            var t_now: i64 = 0;
            _ = win32.QueryPerformanceCounter(&t_now);
            const now_s = @as(f64, @floatFromInt(t_now - self.t_start)) / @as(f64, @floatFromInt(self.freq));
            const dt_s = @as(f32, @floatCast(@as(f64, @floatFromInt(t_now - self.t_prev)) / @as(f64, @floatFromInt(self.freq))));
            self.t_prev = t_now;

            // Render any window needing an update (index loop in case frame_cb opens/closes a window)
            var idx: usize = 0;
            while (idx < self.windows.items.len) : (idx += 1) {
                const w = self.windows.items[idx];
                if (w.pending_resize) {
                    w.pending_resize = false;
                    w.renderer.resize(w.new_w, w.new_h, w.dpi);
                    w.needs_render = true;
                }
                if (w.needs_render or w.settle_frames > 0 or w.ui_ctx.anim.isAnimating()) {
                    renderManagedWindow(w, now_s, dt_s);
                }
            }
        }
    }
};

pub fn renderManagedWindow(w: *ManagedWindow, now_s: f64, dt_s: f32) void {
    if (dt_s > 0.0001 and dt_s < 0.5) {
        const inst_fps = 1.0 / dt_s;
        w.ui_ctx.stats.fps = if (w.ui_ctx.stats.fps == 0) inst_fps else w.ui_ctx.stats.fps * 0.9 + inst_fps * 0.1;
    }

    const prev_ctx = ui.ctx;
    const prev_wid = g_current_win_id;
    ui.ctx = &w.ui_ctx;
    g_current_win_id = w.id;
    defer {
        ui.ctx = prev_ctx;
        g_current_win_id = prev_wid;
    }

    // Reset per-frame frameless hit-test regions
    w.titlebar_drag_rect = null;
    w.titlebar_exclude_count = 0;
    w.snap_maximize_rect = null;

    if (w.opts.on_frame_start) |cb| cb();
    w.ui_ctx.beginFrame(now_s, dt_s);
    const before = if (trace.enabled()) traceSnapshot(&w.ui_ctx) else undefined;
    w.frame_cb(w.user_ctx, w.id);
    if (trace.enabled()) traceFrame(&w.ui_ctx, before);
    w.ui_ctx.endFrame();

    if (w.ui_ctx.theme_changed) {
        w.ui_ctx.theme_changed = false;
        applyDwmTheme(w.hwnd, w.opts, &w.ui_ctx.theme);
    }

    placeImeWindow(w.hwnd, w, w.ui_ctx.ime_caret);
    w.ui_ctx.stats.animating = w.ui_ctx.anim.isAnimating();

    // When Mica / Acrylic is active, let DWM backdrop shine through a transparent/translucent clear.
    const clear_col = switch (w.opts.backdrop) {
        .none => w.ui_ctx.theme.palette.bg,
        .mica, .mica_alt => w.ui_ctx.theme.palette.bg.withAlpha(0.0),
        .acrylic => w.ui_ctx.theme.palette.bg.withAlpha(0.55),
    };
    w.renderer.render(clear_col, &w.ui_ctx.main_dl, &w.ui_ctx.overlay_dl, w.opts.vsync);
    w.ui_ctx.stats.frames_presented += 1;
    w.ui_ctx.input.endFrame();

    if (w.needs_render) {
        w.needs_render = false;
        w.settle_frames = 2;
    } else if (w.settle_frames > 0) {
        w.settle_frames -= 1;
    }
}

fn applyDwmChrome(hwnd: win32.HWND, opts: WindowOptions) void {
    applyDwmTheme(hwnd, opts, &opts.theme);
    win32.setCornerPreference(hwnd, opts.corners.dwmValue());
    if (opts.border_color) |bc| {
        win32.setBorderColor(hwnd, bc.colorref());
    }
    if (opts.backdrop != .none) {
        win32.extendFrameForFrameless(hwnd, true);
        win32.setSystemBackdrop(hwnd, opts.backdrop.dwmValue());
    } else if (opts.kind == .frameless) {
        win32.extendFrameForFrameless(hwnd, false);
    }
}

fn applyDwmTheme(hwnd: win32.HWND, opts: WindowOptions, t: *const theme_mod.Theme) void {
    if (opts.kind != .frameless and opts.kind != .borderless and opts.kind != .popup) {
        win32.setDarkTitleBar(hwnd, t.dark, t.palette.bg_subtle.colorref());
    } else {
        var use_dark: win32.BOOL = if (t.dark) 1 else 0;
        _ = win32.DwmSetWindowAttribute(hwnd, win32.DWMWA_USE_IMMERSIVE_DARK_MODE, &use_dark, @sizeOf(win32.BOOL));
    }
}

fn applySystemTheme(base: theme_mod.Theme) theme_mod.Theme {
    const sa = monitor.systemAppearance();
    var t = if (sa.dark_mode) theme_mod.presets.midnight else theme_mod.presets.daylight;
    t = t.withAccent(sa.accent_color);
    t.motion.enabled = !sa.reduce_motion and base.motion.enabled;
    return t;
}

// ---- Global active manager helpers (used by app.zig & widgets) ----

pub fn activeManager() ?*WindowManager {
    return g_active_wm;
}

pub fn currentId() WindowId {
    if (g_current_win_id != 0) return g_current_win_id;
    if (g_active_wm) |wm| {
        if (wm.primary()) |pw| return pw.id;
    }
    return 0;
}

pub fn resolveWindow(id: WindowId) ?*ManagedWindow {
    const wm = g_active_wm orelse return null;
    if (id == 0) return wm.primary();
    return wm.find(id);
}

pub fn setTitlebarRegion(r: Rect) void {
    if (resolveWindow(currentId())) |w| w.titlebar_drag_rect = r;
}

pub fn addTitlebarExclude(r: Rect) void {
    if (resolveWindow(currentId())) |w| {
        if (w.titlebar_exclude_count < w.titlebar_excludes.len) {
            w.titlebar_excludes[w.titlebar_exclude_count] = r;
            w.titlebar_exclude_count += 1;
        }
    }
}

pub fn setSnapMaximizeRect(r: Rect) void {
    if (resolveWindow(currentId())) |w| w.snap_maximize_rect = r;
}

pub fn setBackdrop(id: WindowId, backdrop: Backdrop) void {
    if (resolveWindow(id)) |w| {
        w.opts.backdrop = backdrop;
        if (backdrop != .none) {
            win32.extendFrameForFrameless(w.hwnd, true);
            win32.setSystemBackdrop(w.hwnd, backdrop.dwmValue());
        } else {
            win32.setSystemBackdrop(w.hwnd, win32.DWMSBT_NONE);
            win32.extendFrameForFrameless(w.hwnd, false);
        }
        w.needs_render = true;
    }
}

pub fn setCornerStyle(id: WindowId, style: CornerStyle) void {
    if (resolveWindow(id)) |w| {
        w.opts.corners = style;
        win32.setCornerPreference(w.hwnd, style.dwmValue());
    }
}

pub fn setAlwaysOnTop(id: WindowId, on: bool) void {
    if (resolveWindow(id)) |w| {
        w.opts.always_on_top = on;
        _ = win32.SetWindowPos(w.hwnd, if (on) win32.HWND_TOPMOST else win32.HWND_NOTOPMOST, 0, 0, 0, 0, win32.SWP_NOMOVE | win32.SWP_NOSIZE | win32.SWP_NOACTIVATE);
    }
}

pub fn maximize(id: WindowId) void {
    if (resolveWindow(id)) |w| _ = win32.ShowWindow(w.hwnd, win32.SW_MAXIMIZE);
}

pub fn minimize(id: WindowId) void {
    if (resolveWindow(id)) |w| _ = win32.ShowWindow(w.hwnd, win32.SW_MINIMIZE);
}

pub fn restore(id: WindowId) void {
    if (resolveWindow(id)) |w| _ = win32.ShowWindow(w.hwnd, win32.SW_RESTORE);
}

pub fn isMaximized(id: WindowId) bool {
    if (resolveWindow(id)) |w| return win32.IsZoomed(w.hwnd) != 0;
    return false;
}

pub fn setFullscreen(id: WindowId, on: bool) void {
    const w = resolveWindow(id) orelse return;
    if (w.is_fullscreen == on) return;
    if (on) {
        w.saved_style = win32.GetWindowLongPtrW(w.hwnd, win32.GWL_STYLE);
        w.saved_placement = .{};
        _ = win32.GetWindowPlacement(w.hwnd, &w.saved_placement);
        const mon = monitor.forWindow(w.hwnd);
        _ = win32.SetWindowLongPtrW(w.hwnd, win32.GWL_STYLE, w.saved_style & ~@as(isize, @intCast(win32.WS_OVERLAPPEDWINDOW)));
        _ = win32.SetWindowPos(
            w.hwnd,
            win32.HWND_TOP,
            @intFromFloat(mon.bounds.min.x),
            @intFromFloat(mon.bounds.min.y),
            @intFromFloat(mon.bounds.w()),
            @intFromFloat(mon.bounds.h()),
            win32.SWP_NOOWNERZORDER | win32.SWP_FRAMECHANGED,
        );
        w.is_fullscreen = true;
    } else {
        _ = win32.SetWindowLongPtrW(w.hwnd, win32.GWL_STYLE, w.saved_style);
        _ = win32.SetWindowPlacement(w.hwnd, &w.saved_placement);
        _ = win32.SetWindowPos(w.hwnd, null, 0, 0, 0, 0, win32.SWP_NOMOVE | win32.SWP_NOSIZE | win32.SWP_NOZORDER | win32.SWP_FRAMECHANGED);
        w.is_fullscreen = false;
    }
    w.needs_render = true;
}

pub fn isFullscreen(id: WindowId) bool {
    if (resolveWindow(id)) |w| return w.is_fullscreen;
    return false;
}

pub fn getPlacement(id: WindowId) ?WindowPlacement {
    const w = resolveWindow(id) orelse return null;
    var wp: win32.WINDOWPLACEMENT = .{};
    if (win32.GetWindowPlacement(w.hwnd, &wp) == 0) return null;
    return .{
        .x = wp.rcNormalPosition.left,
        .y = wp.rcNormalPosition.top,
        .width = @intCast(@max(wp.rcNormalPosition.right - wp.rcNormalPosition.left, 100)),
        .height = @intCast(@max(wp.rcNormalPosition.bottom - wp.rcNormalPosition.top, 80)),
        .maximized = win32.IsZoomed(w.hwnd) != 0 or wp.showCmd == win32.SW_MAXIMIZE,
        .minimized = win32.IsIconic(w.hwnd) != 0,
    };
}

pub fn setPlacement(id: WindowId, p: WindowPlacement) void {
    const w = resolveWindow(id) orelse return;
    var wp: win32.WINDOWPLACEMENT = .{};
    wp.showCmd = if (p.maximized) win32.SW_MAXIMIZE else if (p.minimized) win32.SW_SHOWMINIMIZED else win32.SW_SHOWNORMAL;
    wp.rcNormalPosition = .{
        .left = p.x,
        .top = p.y,
        .right = p.x + @as(i32, @intCast(p.width)),
        .bottom = p.y + @as(i32, @intCast(p.height)),
    };
    _ = win32.SetWindowPlacement(w.hwnd, &wp);
    w.needs_render = true;
}

// ---- IME & Trace ----

fn placeImeWindow(hwnd: win32.HWND, w: *ManagedWindow, caret: ?Rect) void {
    const r = caret orelse {
        w.last_ime = null;
        return;
    };
    if (w.last_ime) |prev| {
        if (@abs(prev.min.x - r.min.x) < 0.5 and @abs(prev.min.y - r.min.y) < 0.5) return;
    }
    w.last_ime = r;
    const himc = win32.ImmGetContext(hwnd) orelse return;
    defer _ = win32.ImmReleaseContext(hwnd, himc);
    const scale = w.dpi / 96.0;
    const x: i32 = @intFromFloat(@round(r.min.x * scale));
    const y: i32 = @intFromFloat(@round(r.min.y * scale));
    const bottom: i32 = @intFromFloat(@round(r.max.y * scale));
    const comp: win32.COMPOSITIONFORM = .{ .dwStyle = win32.CFS_FORCE_POSITION, .ptCurrentPos = .{ .x = x, .y = y } };
    _ = win32.ImmSetCompositionWindow(himc, &comp);
    const cand: win32.CANDIDATEFORM = .{
        .dwStyle = win32.CFS_EXCLUDE,
        .ptCurrentPos = .{ .x = x, .y = bottom },
        .rcArea = .{ .left = x, .top = y, .right = x + 2, .bottom = bottom },
    };
    _ = win32.ImmSetCandidateWindow(himc, &cand);
}

const TraceSnap = struct { caret: usize, anchor: usize, focused: u64, caret_id: u64 };

fn traceSnapshot(u: *const ui.UiContext) TraceSnap {
    return .{ .caret = u.caret_pos, .anchor = u.sel_anchor, .focused = u.focused_id, .caret_id = u.caret_id };
}

fn traceFrame(u: *const ui.UiContext, b: TraceSnap) void {
    const a = traceSnapshot(u);
    if (a.caret == b.caret and a.anchor == b.anchor and a.focused == b.focused and a.caret_id == b.caret_id) return;
    const in = &u.input;
    trace.log("frame caret {d}->{d} anchor {d}->{d} focused {x}->{x} caret_id {x}->{x} | mouse ({d:.0},{d:.0}) down={} pressed={} released={} dbl={} active={x} hot={x} typed={d} keys L{} R{} U{} D{} home{} end{} bs{} enter{}", .{
        b.caret,          a.caret,          b.anchor,          a.anchor,         b.focused,           a.focused,  b.caret_id,      a.caret_id,
        in.mouse_pos.x,   in.mouse_pos.y,   in.mouse_down,     in.mouse_pressed, in.mouse_released,   in.mouse_double_clicked, u.active_id, u.hot_id,
        in.typed().len,   in.key_left,      in.key_right,      in.key_up,        in.key_down,         in.key_home, in.key_end,     in.key_backspace,
        in.key_enter,
    });
}

// ---- Win32 Window Procedure ----

extern "user32" fn RegisterWindowMessageW(name: [*:0]const u16) callconv(.winapi) win32.UINT;

fn updateModifierKeys(in: *ui.InputState) void {
    in.ctrl_down = (win32.GetKeyState(@intCast(win32.VK_CONTROL)) & @as(i16, -32768)) != 0;
    in.shift_down = (win32.GetKeyState(@intCast(win32.VK_SHIFT)) & @as(i16, -32768)) != 0;
    in.alt_down = (win32.GetKeyState(@intCast(win32.VK_MENU)) & @as(i16, -32768)) != 0;
    in.super_down = ((win32.GetKeyState(@intCast(win32.VK_LWIN)) & @as(i16, -32768)) != 0) or
        ((win32.GetKeyState(@intCast(win32.VK_RWIN)) & @as(i16, -32768)) != 0);
}

fn wndProc(hwnd: win32.HWND, msg: win32.UINT, wp: win32.WPARAM, lp: win32.LPARAM) callconv(.winapi) win32.LRESULT {
    const raw = win32.GetWindowLongPtrW(hwnd, win32.GWLP_USERDATA);
    if (raw == 0) return win32.DefWindowProcW(hwnd, msg, wp, lp);
    const w: *ManagedWindow = @ptrFromInt(@as(usize, @intCast(raw)));
    const scale = w.dpi / 96.0;

    if (trace.enabled()) {
        if (trace.messageName(msg)) |name| {
            const lpu: usize = @bitCast(lp);
            const x: i16 = @bitCast(@as(u16, @truncate(lpu)));
            const y: i16 = @bitCast(@as(u16, @truncate(lpu >> 16)));
            trace.log("{s} wp={x} lp=({d},{d}) lp={x} | down={} pos=({d:.0},{d:.0}) tracking={} capture={}", .{
                name,                     wp,                       x, y, lpu,
                w.ui_ctx.input.mouse_down, w.ui_ctx.input.mouse_pos.x, w.ui_ctx.input.mouse_pos.y,
                w.tracking_leave,          win32.GetCapture() == hwnd,
            });
        }
    }

    switch (msg) {
        win32.WM_CLOSE => {
            if (w.opts.on_close) |cb| {
                if (!cb(w.id)) return 0;
            }
            w.closing = true;
            return 0;
        },
        win32.WM_DESTROY => {
            w.closing = true;
            return 0;
        },
        win32.WM_NCCALCSIZE => {
            if (w.opts.kind == .frameless and wp != 0 and !w.is_fullscreen) {
                if (win32.IsZoomed(hwnd) != 0) {
                    const params: *win32.NCCALCSIZE_PARAMS = @ptrFromInt(@as(usize, @bitCast(lp)));
                    const dpi_u: win32.UINT = @intFromFloat(w.dpi);
                    const pad = win32.GetSystemMetricsForDpi(win32.SM_CXPADDEDBORDER, dpi_u);
                    const fx = win32.GetSystemMetricsForDpi(win32.SM_CXSIZEFRAME, dpi_u) + pad;
                    const fy = win32.GetSystemMetricsForDpi(win32.SM_CYSIZEFRAME, dpi_u) + pad;
                    params.rgrc[0].left += fx;
                    params.rgrc[0].top += fy;
                    params.rgrc[0].right -= fx;
                    params.rgrc[0].bottom -= fy;
                }
                return 0;
            }
        },
        win32.WM_NCHITTEST => {
            if (w.opts.kind == .frameless and !w.is_fullscreen) {
                var pt: win32.POINT = .{ .x = win32.getXParam(lp), .y = win32.getYParam(lp) };
                var wr: win32.RECT = undefined;
                _ = win32.GetWindowRect(hwnd, &wr);
                const zoomed = win32.IsZoomed(hwnd) != 0;

                // 8-direction resize borders (physical pixels)
                if (w.opts.resizable and !zoomed) {
                    const border: i32 = @intFromFloat(@round(6.0 * scale));
                    const on_left = pt.x >= wr.left and pt.x < wr.left + border;
                    const on_right = pt.x <= wr.right and pt.x > wr.right - border;
                    const on_top = pt.y >= wr.top and pt.y < wr.top + border;
                    const on_bottom = pt.y <= wr.bottom and pt.y > wr.bottom - border;
                    if (on_top and on_left) return win32.HTTOPLEFT;
                    if (on_top and on_right) return win32.HTTOPRIGHT;
                    if (on_bottom and on_left) return win32.HTBOTTOMLEFT;
                    if (on_bottom and on_right) return win32.HTBOTTOMRIGHT;
                    if (on_left) return win32.HTLEFT;
                    if (on_right) return win32.HTRIGHT;
                    if (on_top) return win32.HTTOP;
                    if (on_bottom) return win32.HTBOTTOM;
                }

                _ = win32.ScreenToClient(hwnd, &pt);
                const lpos = math.v2(@as(f32, @floatFromInt(pt.x)) / scale, @as(f32, @floatFromInt(pt.y)) / scale);

                // Win11 Snap Layouts support when hovering the registered maximize button
                if (w.snap_maximize_rect) |max_r| {
                    if (max_r.contains(lpos)) return win32.HTMAXBUTTON;
                }

                // Custom titlebar drag region (excluding interactive controls)
                const drag_r = w.titlebar_drag_rect orelse Rect.xywh(0, 0, w.ui_ctx.viewport.x, w.opts.titlebar_height);
                if (drag_r.contains(lpos)) {
                    var excluded = false;
                    for (w.titlebar_excludes[0..w.titlebar_exclude_count]) |ex_r| {
                        if (ex_r.contains(lpos)) {
                            excluded = true;
                            break;
                        }
                    }
                    if (!excluded) return win32.HTCAPTION;
                }
                return win32.HTCLIENT;
            }
        },
        win32.WM_NCLBUTTONDOWN => {
            if (w.opts.kind == .frameless and wp == win32.HTMAXBUTTON) {
                if (win32.IsZoomed(hwnd) != 0) _ = win32.ShowWindow(hwnd, win32.SW_RESTORE) else _ = win32.ShowWindow(hwnd, win32.SW_MAXIMIZE);
                return 0;
            }
        },
        win32.WM_ERASEBKGND => return 1,
        win32.WM_PAINT => {
            _ = win32.ValidateRect(hwnd, null);
            w.needs_render = true;
            return 0;
        },
        win32.WM_SIZE => {
            w.new_w = @max(@as(u32, win32.loWord(lp)), 1);
            w.new_h = @max(@as(u32, win32.hiWord(lp)), 1);
            w.pending_resize = true;
            w.needs_render = true;
            return 0;
        },
        win32.WM_DPICHANGED => {
            w.dpi = @floatFromInt(@max(win32.hiWord(@bitCast(wp)), 96));
            const suggested: *const win32.RECT = @ptrFromInt(@as(usize, @bitCast(lp)));
            _ = win32.SetWindowPos(
                hwnd,
                null,
                suggested.left,
                suggested.top,
                suggested.right - suggested.left,
                suggested.bottom - suggested.top,
                win32.SWP_NOZORDER | win32.SWP_NOACTIVATE,
            );
            w.pending_resize = true;
            w.needs_render = true;
            return 0;
        },
        win32.WM_GETMINMAXINFO => {
            const mmi: *win32.MINMAXINFO = @ptrFromInt(@as(usize, @bitCast(lp)));
            mmi.ptMinTrackSize.x = @intFromFloat(@as(f32, @floatFromInt(w.min_w)) * scale);
            mmi.ptMinTrackSize.y = @intFromFloat(@as(f32, @floatFromInt(w.min_h)) * scale);
            if (w.max_w) |mw| mmi.ptMaxTrackSize.x = @intFromFloat(@as(f32, @floatFromInt(mw)) * scale);
            if (w.max_h) |mh| mmi.ptMaxTrackSize.y = @intFromFloat(@as(f32, @floatFromInt(mh)) * scale);
            return 0;
        },
        win32.WM_SETTINGCHANGE, win32.WM_DWMCOLORIZATIONCOLORCHANGED => {
            if (w.opts.sync_system_theme) {
                w.ui_ctx.theme = applySystemTheme(w.ui_ctx.theme);
                w.ui_ctx.theme_changed = true;
                w.needs_render = true;
            }
        },
        win32.WM_MOUSEMOVE => {
            if (!w.tracking_leave) {
                var tme: win32.TRACKMOUSEEVENT = .{ .dwFlags = win32.TME_LEAVE, .hwndTrack = hwnd };
                _ = win32.TrackMouseEvent(&tme);
                w.tracking_leave = true;
            }
            w.ui_ctx.input.mouse_pos = .{
                .x = @as(f32, @floatFromInt(win32.getXParam(lp))) / scale,
                .y = @as(f32, @floatFromInt(win32.getYParam(lp))) / scale,
            };
            w.needs_render = true;
            return 0;
        },
        win32.WM_MOUSELEAVE => {
            w.tracking_leave = false;
            if (!w.ui_ctx.input.mouse_down) w.ui_ctx.input.mouse_pos = .{ .x = -1000, .y = -1000 };
            w.needs_render = true;
            return 0;
        },
        win32.WM_CAPTURECHANGED => {
            if (lp != @as(isize, @bitCast(@intFromPtr(hwnd))) and w.ui_ctx.input.mouse_down) {
                w.ui_ctx.input.mouse_down = false;
                w.ui_ctx.input.mouse_released = true;
                w.needs_render = true;
            }
            return 0;
        },
        win32.WM_LBUTTONDOWN => {
            _ = win32.SetCapture(hwnd);
            w.ui_ctx.input.mouse_pos = .{
                .x = @as(f32, @floatFromInt(win32.getXParam(lp))) / scale,
                .y = @as(f32, @floatFromInt(win32.getYParam(lp))) / scale,
            };
            w.ui_ctx.input.mouse_down = true;
            w.ui_ctx.input.mouse_pressed = true;
            w.needs_render = true;
            return 0;
        },
        win32.WM_LBUTTONDBLCLK => {
            _ = win32.SetCapture(hwnd);
            w.ui_ctx.input.mouse_pos = .{
                .x = @as(f32, @floatFromInt(win32.getXParam(lp))) / scale,
                .y = @as(f32, @floatFromInt(win32.getYParam(lp))) / scale,
            };
            w.ui_ctx.input.mouse_down = true;
            w.ui_ctx.input.mouse_pressed = true;
            w.ui_ctx.input.mouse_double_clicked = true;
            w.needs_render = true;
            return 0;
        },
        win32.WM_LBUTTONUP => {
            _ = win32.ReleaseCapture();
            w.ui_ctx.input.mouse_pos = .{
                .x = @as(f32, @floatFromInt(win32.getXParam(lp))) / scale,
                .y = @as(f32, @floatFromInt(win32.getYParam(lp))) / scale,
            };
            w.ui_ctx.input.mouse_down = false;
            w.ui_ctx.input.mouse_released = true;
            w.needs_render = true;
            return 0;
        },
        win32.WM_RBUTTONDOWN => {
            w.ui_ctx.input.mouse_pos = .{
                .x = @as(f32, @floatFromInt(win32.getXParam(lp))) / scale,
                .y = @as(f32, @floatFromInt(win32.getYParam(lp))) / scale,
            };
            w.ui_ctx.input.mouse_right_down = true;
            w.ui_ctx.input.mouse_right_pressed = true;
            w.needs_render = true;
            return 0;
        },
        win32.WM_RBUTTONUP => {
            w.ui_ctx.input.mouse_right_down = false;
            w.ui_ctx.input.mouse_right_released = true;
            w.needs_render = true;
            return 0;
        },
        win32.WM_MBUTTONDOWN => {
            w.ui_ctx.input.mouse_pos = .{
                .x = @as(f32, @floatFromInt(win32.getXParam(lp))) / scale,
                .y = @as(f32, @floatFromInt(win32.getYParam(lp))) / scale,
            };
            w.ui_ctx.input.mouse_middle_down = true;
            w.ui_ctx.input.mouse_middle_pressed = true;
            w.needs_render = true;
            return 0;
        },
        win32.WM_MBUTTONUP => {
            w.ui_ctx.input.mouse_middle_down = false;
            w.ui_ctx.input.mouse_middle_released = true;
            w.needs_render = true;
            return 0;
        },
        win32.WM_XBUTTONDOWN => {
            const btn = win32.hiWord(@bitCast(wp));
            if (btn == 1) w.ui_ctx.input.mouse_x1_pressed = true else if (btn == 2) w.ui_ctx.input.mouse_x2_pressed = true;
            w.needs_render = true;
            return 1;
        },
        win32.WM_MOUSEWHEEL => {
            const delta = win32.getWheelDelta(wp);
            w.ui_ctx.input.mouse_wheel += @as(f32, @floatFromInt(delta)) / 120.0;
            w.needs_render = true;
            return 0;
        },
        win32.WM_MOUSEHWHEEL => {
            const delta = win32.getWheelDelta(wp);
            w.ui_ctx.input.mouse_wheel_x += @as(f32, @floatFromInt(delta)) / 120.0;
            w.needs_render = true;
            return 0;
        },
        win32.WM_SETCURSOR => {
            if (win32.loWord(lp) == win32.HTCLIENT) {
                const wm = w.wm;
                const cur = switch (w.ui_ctx.cursor_kind) {
                    .arrow => wm.cursor_arrow,
                    .hand => wm.cursor_hand,
                    .ibeam => wm.cursor_ibeam,
                    .resize_ns => wm.cursor_ns,
                    .resize_ew => wm.cursor_ew,
                    .resize_nwse => wm.cursor_nwse,
                    .resize_nesw => wm.cursor_nesw,
                    .move => wm.cursor_move,
                    .wait => wm.cursor_wait,
                    .not_allowed => wm.cursor_no,
                    .crosshair => wm.cursor_cross,
                };
                _ = win32.SetCursor(cur);
                return 1;
            }
        },
        win32.WM_KEYDOWN, win32.WM_SYSKEYDOWN => {
            const vk: u32 = @truncate(wp);
            updateModifierKeys(&w.ui_ctx.input);
            // Allow Alt+F4 and system window menu shortcuts to pass through
            if (msg == win32.WM_SYSKEYDOWN and vk == win32.VK_F4) {
                return win32.DefWindowProcW(hwnd, msg, wp, lp);
            }
            const k = ui.Key.fromVk(vk);
            w.ui_ctx.input.pushKeyDown(k);
            switch (vk) {
                win32.VK_LEFT => w.ui_ctx.input.key_left = true,
                win32.VK_RIGHT => w.ui_ctx.input.key_right = true,
                win32.VK_UP => w.ui_ctx.input.key_up = true,
                win32.VK_DOWN => w.ui_ctx.input.key_down = true,
                win32.VK_BACK => w.ui_ctx.input.key_backspace = true,
                win32.VK_DELETE => w.ui_ctx.input.key_delete = true,
                win32.VK_RETURN => w.ui_ctx.input.key_enter = true,
                win32.VK_ESCAPE => w.ui_ctx.input.key_escape = true,
                win32.VK_HOME => w.ui_ctx.input.key_home = true,
                win32.VK_END => w.ui_ctx.input.key_end = true,
                win32.VK_TAB => w.ui_ctx.input.key_tab = true,
                win32.VK_PRIOR => w.ui_ctx.input.key_page_up = true,
                win32.VK_NEXT => w.ui_ctx.input.key_page_down = true,
                else => {},
            }
            if (w.ui_ctx.input.ctrl_down and !w.ui_ctx.input.alt_down) switch (vk) {
                'A' => w.ui_ctx.input.shortcut_select_all = true,
                'C' => w.ui_ctx.input.shortcut_copy = true,
                'X' => w.ui_ctx.input.shortcut_cut = true,
                'V' => w.ui_ctx.input.shortcut_paste = true,
                else => {},
            };
            w.needs_render = true;
            return 0;
        },
        win32.WM_KEYUP, win32.WM_SYSKEYUP => {
            const vk: u32 = @truncate(wp);
            updateModifierKeys(&w.ui_ctx.input);
            w.ui_ctx.input.pushKeyUp(ui.Key.fromVk(vk));
            w.needs_render = true;
            return 0;
        },
        win32.WM_CHAR => {
            const ch: u16 = @truncate(wp);
            if (ch >= 0xD800 and ch <= 0xDBFF) {
                w.high_surrogate = ch;
            } else if (ch >= 0xDC00 and ch <= 0xDFFF and w.high_surrogate != 0) {
                const cp: u21 = 0x10000 + ((@as(u21, w.high_surrogate - 0xD800) << 10) | @as(u21, ch - 0xDC00));
                w.high_surrogate = 0;
                var utf8: [4]u8 = undefined;
                const n = std.unicode.utf8Encode(cp, &utf8) catch 0;
                if (n > 0) w.ui_ctx.input.pushUtf8(utf8[0..n]);
                w.needs_render = true;
            } else if (ch >= 0x20 and ch != 0x7F) {
                w.high_surrogate = 0;
                var utf8: [4]u8 = undefined;
                const n = std.unicode.utf8Encode(@as(u21, ch), &utf8) catch 0;
                if (n > 0) w.ui_ctx.input.pushUtf8(utf8[0..n]);
                w.needs_render = true;
            }
            return 0;
        },
        win32.WM_DROPFILES => {
            const drop: win32.HDROP = @ptrFromInt(@as(usize, @intCast(wp)));
            defer win32.DragFinish(drop);
            var pt: win32.POINT = .{ .x = 0, .y = 0 };
            _ = win32.DragQueryPoint(drop, &pt);
            w.ui_ctx.drop_pos = .{ .x = @as(f32, @floatFromInt(pt.x)) / scale, .y = @as(f32, @floatFromInt(pt.y)) / scale };
            const count = win32.DragQueryFileW(drop, 0xFFFFFFFF, null, 0);
            var i: u32 = 0;
            while (i < count and i < 64) : (i += 1) {
                var wbuf: [1024]u16 = undefined;
                const n = win32.DragQueryFileW(drop, i, &wbuf, wbuf.len);
                if (n == 0 or n >= wbuf.len) continue;
                var ubuf: [3072]u8 = undefined;
                const len = std.unicode.utf16LeToUtf8(&ubuf, wbuf[0..n]) catch continue;
                w.ui_ctx.addDropped(ubuf[0..len]);
            }
            w.needs_render = true;
            return 0;
        },
        WM_WAKE => {
            w.needs_render = true;
            return 0;
        },
        else => if (msg == g_taskbar_button_created and msg != 0) shell.reapplyOverlay(hwnd),
    }
    return win32.DefWindowProcW(hwnd, msg, wp, lp);
}
