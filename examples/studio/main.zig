//! MoonUI Studio — Flagship Heavyweight Windows Native Desktop Showcase.
//! Demonstrates Win11 Frameless + Snap Layouts + Mica/Acrylic, Multi-Window,
//! Workbench 5-zone layout, Command Palette (Ctrl+K), F12 UI Inspector,
//! 100k-row DataGrid, TreeView + OS FileWatcher, CodeEditor, MarkdownView,
//! Charts + 2D Canvas, Pickers, and Declarative Retained Tree interop.
const std = @import("std");
const ui = @import("moonui");
const cmp = ui.components;
const el = ui.el;

const StudioState = struct {
    allocator: std.mem.Allocator,
    initialized: bool = false,

    // Chrome & Workbench
    menu: cmp.menubar.MenuBarState = .{},
    wb: ui.WorkbenchState = .{ .show_right = true, .bottom_height = 140 },
    tabs: ui.TabWorkspace = undefined,
    palette: ui.PaletteState = .{},
    registry: ui.CommandRegistry = undefined,
    inspector: ui.devtools.InspectorState = .{},

    // Explorer & FileWatcher
    tree: ui.TreeViewState = undefined,
    disk_nodes: std.ArrayList(cmp.treeview.TreeNode) = .empty,
    opened_folder: ?[]u8 = null,
    watcher: ?*ui.os.watcher.FileWatcher = null,
    logs: std.ArrayList([]u8) = .empty,

    // Code Editor & Markdown
    editor: ui.CodeEditorState = undefined,

    // DataGrid (100k rows)
    grid: ui.DataGridState = undefined,
    grid_cols: [4]cmp.datatable.Column = .{
        .{ .title = "ID", .width = 90 },
        .{ .title = "Module", .width = 220 },
        .{ .title = "Status", .width = 130 },
        .{ .title = "Latency", .width = 120, .align_h = .right },
    },

    // Charts & Canvas
    canvas_st: cmp.canvas.CanvasState = .{},

    // Pickers
    accent_pick: ui.Color = ui.Color.hex(0x7C6CFF),
    date_pick: cmp.pickers.Date = .{},
    num_val: f32 = 42,
    combo_sel: usize = 0,
    combo_filter: [64]u8 = @splat(0),
    tags: std.ArrayList([]const u8) = .empty,
    tag_input_buf: [64]u8 = @splat(0),
    path_buf: [260]u8 = @splat(0),
    page_idx: usize = 0,
    acc_open: bool = true,

    // Declarative Retained Tree interop
    retained_tree: ui.retained.RetainedTree = undefined,
    sig_count: ui.Signal(u32) = ui.Signal(u32).init(7),
    split_ratio: f32 = 0.42,
    decl_toggle: bool = true,
    drop_hits: u32 = 0,

    // Secondary Settings window
    settings_win: ?ui.WindowId = null,
    taskbar_prog: f32 = 0.0,
    auto_start: bool = false,

    fn ensureInit(self: *StudioState) !void {
        if (self.initialized) return;
        self.initialized = true;
        const gpa = self.allocator;

        self.tabs = ui.TabWorkspace.init(gpa);
        _ = try self.tabs.addTab(1, "main.zig", .file_code, 1, false);
        _ = try self.tabs.addTab(2, "Guide.md", .file_text, 2, true);
        _ = try self.tabs.addTab(3, "DataGrid (100k)", .table, 3, true);
        _ = try self.tabs.addTab(4, "Charts & Canvas", .bar_chart, 4, true);
        _ = try self.tabs.addTab(5, "Pickers", .pipette, 5, true);
        _ = try self.tabs.addTab(6, "Declarative Tree", .layers_2, 6, true);
        self.tabs.active = 0;

        self.tree = ui.TreeViewState.init(gpa);
        self.tree.setExpanded(1, true);

        self.editor = try ui.CodeEditorState.init(gpa, sample_zig_code, .zig);
        self.grid = ui.DataGridState.init(gpa);
        self.retained_tree = ui.retained.RetainedTree.init(gpa);

        try self.tags.append(gpa, "Zig 0.17.1");
        try self.tags.append(gpa, "Direct2D");
        try self.tags.append(gpa, "Win11 Mica");

        self.registry = ui.CommandRegistry.init(gpa);
        try self.registry.register(.{ .id = "palette", .title = "Toggle Command Palette", .category = "View", .icon = .command, .shortcut = .{ .mods = .{ .ctrl = true }, .key = .k }, .ctx = self, .exec_fn = cmdPalette });
        try self.registry.register(.{ .id = "inspector", .title = "Toggle UI Inspector", .category = "Developer", .icon = .inspect, .shortcut = .{ .key = .f12 }, .ctx = self, .exec_fn = cmdInspector });
        try self.registry.register(.{ .id = "inspector_win", .title = "Open Inspector in New Window", .category = "Developer", .icon = .external, .ctx = self, .exec_fn = cmdInspectorWin });
        try self.registry.register(.{ .id = "settings", .title = "Open Settings Window", .category = "Preferences", .icon = .settings, .shortcut = .{ .mods = .{ .ctrl = true }, .key = .comma }, .ctx = self, .exec_fn = cmdSettings });
        try self.registry.register(.{ .id = "open_folder", .title = "Open Folder...", .category = "File", .icon = .folder_open, .shortcut = .{ .mods = .{ .ctrl = true }, .key = .o }, .ctx = self, .exec_fn = cmdOpenFolder });
        try self.registry.register(.{ .id = "toggle_sidebar", .title = "Toggle Explorer Sidebar", .category = "View", .icon = .layout_sidebar, .shortcut = .{ .mods = .{ .ctrl = true }, .key = .b }, .ctx = self, .exec_fn = cmdToggleSidebar });
        try self.registry.register(.{ .id = "toggle_bottom", .title = "Toggle Output Panel", .category = "View", .icon = .layout_panel_bottom, .ctx = self, .exec_fn = cmdToggleBottom });
        try self.registry.register(.{ .id = "theme_dark", .title = "Theme: Fluent Dark", .category = "Theme", .icon = .moon, .ctx = self, .exec_fn = cmdFluentDark });
        try self.registry.register(.{ .id = "theme_light", .title = "Theme: Fluent Light", .category = "Theme", .icon = .sun, .ctx = self, .exec_fn = cmdFluentLight });

        self.pushLog("MoonUI Studio initialized (Direct2D 1.1 + DirectComposition + DirectWrite)");
    }

    fn deinit(self: *StudioState) void {
        if (!self.initialized) return;
        if (self.watcher) |w| w.stop();
        if (self.opened_folder) |f| self.allocator.free(f);
        for (self.disk_nodes.items) |dn| self.allocator.free(dn.label);
        self.disk_nodes.deinit(self.allocator);
        for (self.logs.items) |l| self.allocator.free(l);
        self.logs.deinit(self.allocator);
        self.tabs.deinit();
        self.tree.deinit();
        self.editor.deinit();
        self.grid.deinit();
        self.registry.deinit();
        self.retained_tree.deinit();
        self.sig_count.deinit(self.allocator);
        self.tags.deinit(self.allocator);
    }

    fn pushLog(self: *StudioState, msg: []const u8) void {
        const copy = self.allocator.dupe(u8, msg) catch return;
        self.logs.append(self.allocator, copy) catch {
            self.allocator.free(copy);
        };
    }

    fn cmdPalette(raw: ?*anyopaque) void {
        const s: *StudioState = @ptrCast(@alignCast(raw.?));
        s.palette.open = !s.palette.open;
    }
    fn cmdInspector(raw: ?*anyopaque) void {
        const s: *StudioState = @ptrCast(@alignCast(raw.?));
        s.wb.show_right = !s.wb.show_right;
    }
    fn cmdInspectorWin(raw: ?*anyopaque) void {
        const s: *StudioState = @ptrCast(@alignCast(raw.?));
        ui.devtools.openWindow(&s.inspector);
    }
    fn cmdSettings(raw: ?*anyopaque) void {
        const s: *StudioState = @ptrCast(@alignCast(raw.?));
        openSettingsWindow(s);
    }
    fn cmdOpenFolder(raw: ?*anyopaque) void {
        const s: *StudioState = @ptrCast(@alignCast(raw.?));
        s.openDiskFolder();
    }
    fn cmdToggleSidebar(raw: ?*anyopaque) void {
        const s: *StudioState = @ptrCast(@alignCast(raw.?));
        s.wb.show_left = !s.wb.show_left;
    }
    fn cmdToggleBottom(raw: ?*anyopaque) void {
        const s: *StudioState = @ptrCast(@alignCast(raw.?));
        s.wb.show_bottom = !s.wb.show_bottom;
    }
    fn cmdFluentDark(_: ?*anyopaque) void {
        ui.setTheme(ui.fluent_dark);
    }
    fn cmdFluentLight(_: ?*anyopaque) void {
        ui.setTheme(ui.fluent_light);
    }

    fn openDiskFolder(self: *StudioState) void {
        const picked = ui.os.dialog.pickFolder(self.allocator, .{ .title = "Open Workspace Folder" }) catch null;
        const folder = picked orelse return;
        if (self.opened_folder) |old| self.allocator.free(old);
        self.opened_folder = folder;
        self.reloadDiskFolder();
        if (self.watcher) |w| w.stop();
        self.watcher = ui.os.watcher.FileWatcher.start(self.allocator, folder, true) catch null;
        self.pushLog(folder);
    }

    fn reloadDiskFolder(self: *StudioState) void {
        const folder = self.opened_folder orelse return;
        for (self.disk_nodes.items) |dn| self.allocator.free(dn.label);
        self.disk_nodes.clearRetainingCapacity();

        const entries = ui.os.fs.listDir(self.allocator, folder) catch return;
        defer ui.os.fs.freeDirEntries(self.allocator, entries);

        for (entries, 0..) |e, i| {
            const copy = self.allocator.dupe(u8, e.name) catch continue;
            self.disk_nodes.append(self.allocator, .{
                .id = 1000 + i,
                .label = copy,
                .icon = if (e.is_dir) .folder else .file_code,
            }) catch self.allocator.free(copy);
        }
    }
};

pub fn main(init: std.process.Init) !void {
    var gpa_inst: std.heap.DebugAllocator(.{}) = .init;
    defer _ = gpa_inst.deinit();

    var state: StudioState = .{ .allocator = gpa_inst.allocator() };
    defer state.deinit();

    var capture: ?[]const u8 = null;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var i: usize = 1;
    while (i + 1 < args.len) : (i += 2) {
        if (std.mem.eql(u8, args[i], "--capture")) capture = args[i + 1];
    }

    try ui.run(.{
        .title = "MoonUI Studio",
        .width = 1440,
        .height = 900,
        .min_width = 900,
        .min_height = 600,
        .kind = .frameless,
        .backdrop = .none,
        .theme = ui.themes.midnight,
        .capture_path = capture,
    }, &state, frame);
}

fn openSettingsWindow(s: *StudioState) void {
    if (s.settings_win) |wid| {
        if (ui.isWindowOpen(wid)) {
            ui.activateWindow(wid);
            return;
        }
    }
    s.settings_win = ui.openWindow(.{
        .title = "Studio Settings",
        .width = 480,
        .height = 520,
        .min_width = 380,
        .min_height = 400,
        .kind = .tool,
        .owner = ui.currentWindowId(),
        .theme = ui.currentTheme().*,
    }, s, settingsFrame) catch null;
}

fn settingsFrame(s: *StudioState) void {
    ui.beginMain(.{ .padding = 24 });
    defer ui.endMain();

    ui.pageHeader("Settings", "Multi-window tool panel sharing the GPU device");
    ui.space(.md);

    ui.beginCard("win11", .{});
    ui.section("Windows 11 Appearance", "DWM Backdrop & Theme Sync");
    if (ui.button("Apply Mica to Main Window", .{ .icon = .sparkles, .variant = .primary })) {
        ui.setBackdrop(1, .mica);
        ui.setTheme(ui.fluent_dark);
    }
    ui.sameLine(.sm);
    if (ui.button("Reset Solid", .{ .variant = .outline })) {
        ui.setBackdrop(1, .none);
        ui.setTheme(ui.themes.midnight);
    }
    ui.space(.sm);
    if (ui.slider("Taskbar Progress", &s.taskbar_prog, 0, 1, .{})) {
        const pct: u64 = @intFromFloat(s.taskbar_prog * 100.0);
        ui.os.system.setWindowTaskbarProgress(1, if (pct == 0) .none else .normal, pct, 100);
    }
    if (ui.toggle("Auto-Start with Windows", &s.auto_start)) {
        _ = ui.os.system.setAutoStart(s.allocator, "MoonUIStudio", s.auto_start, null);
    }
    _ = ui.endCard();
}

fn frame(s: *StudioState) void {
    s.ensureInit() catch return;
    const u = ui.get();
    s.inspector.recordFrame(u.stats.fps, u.main_dl.cmds.items.len + u.overlay_dl.cmds.items.len);

    // Poll FileWatcher if active
    if (s.watcher) |w| {
        const evs = w.poll();
        if (evs.len > 0) {
            for (evs) |ev| s.pushLog(ev.path);
            w.freeEvents(evs);
            s.reloadDiskFolder();
        }
    }

    // Global CommandRegistry shortcut processing
    if (!s.palette.open) {
        _ = s.registry.processShortcuts(&u.input);
    }

    // 1. Win11 Frameless TitleBar + MenuBar
    const file_menu = [_]cmp.menubar.MenuEntry{
        .{ .id = 101, .label = "Open Folder...", .shortcut = "Ctrl+O", .icon = .folder_open },
        .{ .id = 102, .label = "Settings Window", .shortcut = "Ctrl+,", .icon = .settings },
        .{ .kind = .separator },
        .{ .id = 103, .label = "Exit", .shortcut = "Alt+F4", .icon = .logout },
    };
    const view_menu = [_]cmp.menubar.MenuEntry{
        .{ .id = 201, .label = "Command Palette", .shortcut = "Ctrl+K", .icon = .command },
        .{ .id = 202, .kind = .check, .label = "Explorer Sidebar", .shortcut = "Ctrl+B", .checked = s.wb.show_left },
        .{ .id = 203, .kind = .check, .label = "UI Inspector (F12)", .shortcut = "F12", .checked = s.wb.show_right },
        .{ .id = 204, .kind = .check, .label = "Output Panel", .checked = s.wb.show_bottom },
    };
    const menus = [_]cmp.menubar.TopMenu{
        .{ .label = "File", .items = &file_menu },
        .{ .label = "View", .items = &view_menu },
    };
    const tb = cmp.menubar.titleBar(.{
        .title = "MoonUI Studio",
        .menus = &menus,
        .menu_state = &s.menu,
        .search_hint = "Search commands (Ctrl+K)",
    });
    if (tb.search_clicked) s.palette.open = true;
    if (tb.menu_id) |mid| switch (mid) {
        101 => s.openDiskFolder(),
        102 => openSettingsWindow(s),
        103 => ui.quit(),
        201 => s.palette.open = true,
        202 => s.wb.show_left = !s.wb.show_left,
        203 => s.wb.show_right = !s.wb.show_right,
        204 => s.wb.show_bottom = !s.wb.show_bottom,
        else => {},
    };

    // 2. ToolBar
    const bar_r = ui.Rect.xywh(0, tb.rect.max.y, u.viewport.x, 36);
    const tools = [_]cmp.menubar.ToolBarItem{
        .{ .id = 1, .icon = .folder_open, .label = "Open Folder", .tooltip = "Browse real disk folder" },
        .{ .id = 2, .icon = .settings, .label = "Settings", .tooltip = "Open multi-window Settings" },
        .{ .separator = true },
        .{ .id = 3, .icon = .inspect, .label = "Inspector", .active = s.wb.show_right, .tooltip = "Toggle UI Inspector (F12)" },
        .{ .id = 4, .icon = .external, .label = "Pop Out Inspector", .tooltip = "Open Inspector in second OS window" },
    };
    if (cmp.menubar.toolBar(bar_r, &tools)) |tid| switch (tid) {
        1 => s.openDiskFolder(),
        2 => openSettingsWindow(s),
        3 => s.wb.show_right = !s.wb.show_right,
        4 => ui.devtools.openWindow(&s.inspector),
        else => {},
    };

    // 3. 5-Zone Workbench
    const status_h: f32 = 26;
    const body = ui.Rect.xywh(0, bar_r.max.y, u.viewport.x, @max(u.viewport.y - bar_r.max.y - status_h, 120));
    const acts = [_]cmp.workbench.ActivityItem{
        .{ .id = 0, .icon = .folder, .tooltip = "Explorer" },
        .{ .id = 1, .icon = .table, .tooltip = "DataGrid (100k)" },
        .{ .id = 2, .icon = .bar_chart, .tooltip = "Charts & Canvas" },
        .{ .id = 3, .icon = .layers_2, .tooltip = "Declarative Tree" },
    };
    const regions = cmp.workbench.layoutWorkbench(body, &s.wb, &acts);
    if (regions.activity_clicked) |aid| switch (aid) {
        1 => s.tabs.active = @min(2, s.tabs.tabs.items.len - 1),
        2 => s.tabs.active = @min(3, s.tabs.tabs.items.len - 1),
        3 => s.tabs.active = @min(5, s.tabs.tabs.items.len - 1),
        else => {},
    };

    // Left Explorer TreeView
    if (regions.left) |lr| {
        const hdr_r = ui.Rect.xywh(lr.min.x + 10, lr.min.y + 8, lr.w() - 20, 22);
        u.dl().text(hdr_r.min, u.theme.palette.text_faint, "EXPLORER", .{ .size = 11, .weight = .bold }, 0);
        const tree_r = ui.Rect.xywh(lr.min.x, lr.min.y + 32, lr.w(), @max(lr.h() - 36, 40));

        if (s.disk_nodes.items.len > 0) {
            _ = cmp.treeview.treeView("##disk_tree", tree_r, s.disk_nodes.items, &s.tree);
        } else {
            const src_kids = [_]cmp.treeview.TreeNode{
                .{ .id = 11, .label = "main.zig", .icon = .file_code, .badge = "Zig" },
                .{ .id = 12, .label = "Guide.md", .icon = .file_text },
                .{ .id = 13, .label = "metrics.grid", .icon = .table },
            };
            const roots = [_]cmp.treeview.TreeNode{
                .{ .id = 1, .label = "moonui-studio", .icon = .folder_open, .children = &src_kids },
                .{ .id = 2, .label = "build.zig", .icon = .wrench },
                .{ .id = 3, .label = "build.zig.zon", .icon = .file_json },
            };
            const tev = cmp.treeview.treeView("##sample_tree", tree_r, &roots, &s.tree);
            if (tev.activated_id) |id| switch (id) {
                11 => s.tabs.active = 0,
                12 => s.tabs.active = 1,
                13 => s.tabs.active = 2,
                else => {},
            };
        }
    }

    // Center Multi-Tab Workspace
    const content_r = s.tabs.drawStrip(regions.center, 34, false, null);
    if (s.tabs.activeTab()) |tab| {
        switch (tab.kind_tag) {
            1 => {
                _ = cmp.code_editor.codeEditor("##studio_editor", content_r.expand(-6), &s.editor);
            },
            2 => drawMarkdownTab(content_r),
            3 => {
                _ = cmp.datatable.dataGrid("##studio_grid", content_r.expand(-8), &s.grid, &s.grid_cols, 100_000, null, gridCell);
            },
            4 => drawChartsTab(s, content_r),
            5 => drawPickersTab(s, content_r),
            6 => drawDeclarativeTab(s, content_r),
            else => {},
        }
    }

    // Bottom Output Panel
    if (regions.bottom) |br| {
        u.dl().text(ui.v2(br.min.x + 12, br.min.y + 8), u.theme.palette.text_faint, "OUTPUT & DIAGNOSTICS", .{ .size = 11, .weight = .bold }, 0);
        var ly = br.min.y + 30;
        const start_i = if (s.logs.items.len > 4) s.logs.items.len - 4 else 0;
        for (s.logs.items[start_i..]) |line| {
            u.dl().text(ui.v2(br.min.x + 14, ly), u.theme.palette.text_muted, line, .{ .size = 12, .mono = true }, 0);
            ly += 20;
        }
    }

    // Right UI Inspector
    if (regions.right) |rr| {
        ui.devtools.drawDocked(rr, &s.inspector, &s.retained_tree);
    }

    // 4. StatusBar
    const lc = s.editor.cursorLineCol();
    const ps = ui.os.system.powerStatus();
    const segs = [_]cmp.menubar.StatusSegment{
        .{ .text = "MoonUI 2.0", .icon = .sparkles, .tone = .accent },
        .{ .text = ui.fmt("Windows: {d}", .{ui.windowCount()}), .icon = .layers_2 },
        .{ .text = if (ps.on_ac_power) "AC Power" else "Battery", .icon = .battery },
        .{ .text = ui.fmt("FPS {d:.0}", .{u.stats.fps}), .right_align = true },
        .{ .text = ui.fmt("Ln {d}, Col {d}", .{ lc[0], lc[1] }), .right_align = true },
        .{ .text = "UTF-8 · Zig 0.17.1", .right_align = true },
    };
    cmp.menubar.statusBar(ui.Rect.xywh(0, u.viewport.y - status_h, u.viewport.x, status_h), &segs);

    // 5. Command Palette Overlay
    _ = cmp.command.commandPalette(&s.registry, &s.palette);
}

fn gridCell(_: ?*anyopaque, row: usize, col: usize, buf: []u8) []const u8 {
    return switch (col) {
        0 => std.fmt.bufPrint(buf, "#{d:0>6}", .{row + 1}) catch "",
        1 => std.fmt.bufPrint(buf, "moonui.worker.{d}", .{(row % 64) + 1}) catch "",
        2 => if (row % 7 == 0) "Warning" else "Healthy",
        else => std.fmt.bufPrint(buf, "{d:.2} ms", .{@as(f32, @floatFromInt((row * 13) % 95)) / 10.0 + 0.4}) catch "",
    };
}

fn drawMarkdownTab(rect: ui.Rect) void {
    _ = ui.beginScroll("##md_scroll", rect, .{ .padding = 24 });
    defer ui.endScroll();
    cmp.markdown.markdownView("##studio_md", sample_markdown);
}

fn drawChartsTab(s: *StudioState, rect: ui.Rect) void {
    const u = ui.get();
    const pad: f32 = 14;
    const inner = rect.expand(-pad);
    const top_h = inner.h() * 0.48;

    const line_r = ui.Rect.xywh(inner.min.x, inner.min.y, inner.w() * 0.62 - 6, top_h);
    const donut_r = ui.Rect.xywh(line_r.max.x + 12, inner.min.y, inner.w() * 0.38 - 6, top_h);
    const canvas_r = ui.Rect.xywh(inner.min.x, line_r.max.y + 12, inner.w(), @max(inner.h() - top_h - 12, 80));

    const cpu_vals = [_]f32{ 18, 26, 22, 39, 44, 37, 51, 63, 58, 72, 68, 84 };
    const gpu_vals = [_]f32{ 10, 14, 19, 25, 29, 34, 41, 46, 52, 57, 61, 66 };
    const series = [_]cmp.charts.Series{
        .{ .name = "Direct2D Throughput", .values = &cpu_vals, .color = u.theme.palette.accent, .fill_area = true },
        .{ .name = "Text Cache Hit %", .values = &gpu_vals, .color = u.theme.palette.success, .fill_area = false },
    };
    const xl = [_][]const u8{ "00s", "10s", "20s", "30s", "40s", "50s" };
    cmp.charts.lineChart("##studio_line", line_r, &series, .{ .x_labels = &xl });

    const slices = [_]cmp.charts.PieSlice{
        .{ .label = "UI Layout", .value = 42, .color = u.theme.palette.accent },
        .{ .label = "DirectWrite", .value = 28, .color = u.theme.palette.info },
        .{ .label = "DComp Sync", .value = 18, .color = u.theme.palette.success },
        .{ .label = "Idle", .value = 12, .color = u.theme.palette.warning },
    };
    cmp.charts.donutChart(donut_r, &slices, 16);

    cmp.canvas.beginCanvas("##studio_canvas", canvas_r, &s.canvas_st);
    u.dl().radialGradient(ui.v2(180, 110), 110, 80, u.theme.palette.accent.withAlpha(0.35), ui.Color.transparent);
    u.dl().bezierCubic(ui.v2(40, 140), ui.v2(110, 20), ui.v2(250, 200), ui.v2(340, 60), u.theme.palette.accent, 2.5);
    u.dl().dashedLine(ui.v2(40, 140), ui.v2(340, 60), u.theme.palette.text_faint, 1.2, 6, 4);
    u.dl().text(ui.v2(24, 16), u.theme.palette.text_muted, "Interactive 2D Canvas (Wheel: Zoom · Middle-drag or Space+Drag: Pan)", .{ .size = 12 }, 0);
    cmp.canvas.endCanvas();
}

fn drawPickersTab(s: *StudioState, rect: ui.Rect) void {
    const u = ui.get();
    _ = ui.beginScroll("##pickers_scroll", rect, .{ .padding = 24 });
    defer ui.endScroll();

    ui.section("Enterprise Pickers & Form Controls", "ColorPicker · Calendar · NumberInput · ComboBox · TagInput · PathPicker");
    const steps = [_][]const u8{ "Design", "Configure", "Build", "Deploy" };
    cmp.pickers.stepper(&steps, 2);
    ui.space(.md);

    _ = ui.beginGrid("##pk_grid", 2, .{});
    ui.gridNext();
    ui.beginCard("c_color", .{});
    ui.label("HSV Color Picker");
    if (cmp.pickers.colorPicker("##studio_color", &s.accent_pick)) {
        ui.setTheme(ui.currentTheme().withAccent(s.accent_pick));
    }
    _ = ui.endCard();

    ui.gridNext();
    ui.beginCard("c_cal", .{});
    ui.label("Gregorian Calendar & NumberInput");
    _ = cmp.pickers.calendar("##studio_cal", &s.date_pick);
    ui.space(.sm);
    _ = cmp.pickers.numberInput("Thread Pool Workers", &s.num_val, .{ .min = 1, .max = 128, .step = 1, .suffix = " threads" });
    _ = ui.endCard();
    ui.endGrid();

    ui.space(.md);
    ui.beginCard("c_inputs", .{});
    const targets = [_][:0]const u8{ "x86_64-windows-msvc", "aarch64-windows-msvc", "x86_64-windows-gnu" };
    _ = cmp.pickers.comboBox("Target Triple", &targets, &s.combo_sel, &s.combo_filter);
    ui.space(.sm);
    _ = cmp.pickers.tagInput("Tags", &s.tags, u.allocator, &s.tag_input_buf);
    ui.space(.sm);
    _ = cmp.pickers.pathPicker("Workspace Output Path", &s.path_buf, true);
    ui.space(.sm);
    _ = cmp.pickers.pagination("##studio_pages", &s.page_idx, 5);
    _ = ui.endCard();
}

fn drawDeclarativeTab(s: *StudioState, rect: ui.Rect) void {
    ui.mountRetained(rect.expand(-12), &s.retained_tree, s, buildDeclarativeSubtree);
}

fn onDeclInc(raw: ?*anyopaque) void {
    const s: *StudioState = @ptrCast(@alignCast(raw.?));
    s.sig_count.set(s.sig_count.get() + 1);
}

fn onDeclDrop(raw: ?*anyopaque, _: []const u8, _: u64) void {
    const s: *StudioState = @ptrCast(@alignCast(raw.?));
    s.drop_hits += 1;
}

fn buildDeclarativeSubtree(cx: *ui.retained.BuildContext, s: *StudioState) ui.retained.Node {
    return el.splitH(.{ .ratio = &s.split_ratio, .min_first = 180, .min_second = 200 }, &.{
        el.padding(ui.retained.EdgeInsets.all(16), &.{
            el.card(.{ .padding = 18 }, &.{
                el.column(.{ .gap = 12 }, &.{
                    el.text("Declarative Retained Tree", .{ .size = 18, .weight = .bold }),
                    el.text("BoxConstraints · Flex · SplitPane · Signals · Drag & Drop", .{ .size = 12, .muted = true, .wrap = true }),
                    el.divider(),
                    el.text(cx.fmt("Signal Value: {d}", .{s.sig_count.get()}), .{ .size = 20, .weight = .semibold }),
                    el.button("Increment Signal", .{ .variant = .primary, .icon = .sparkles, .ctx = s, .on_click = onDeclInc }),
                    el.checkbox("Enable Reactive Mode", &s.decl_toggle, .{}),
                    el.dragSource("studio_item", 99, "Drag me -> Drop Zone", &.{
                        el.badge("Drag Payload Chip", .accent),
                    }),
                }),
            }),
        }),
        el.padding(ui.retained.EdgeInsets.all(16), &.{
            el.dropTarget("studio_item", s, onDeclDrop, &.{
                el.card(.{ .padding = 20 }, &.{
                    el.column(.{ .gap = 10 }, &.{
                        el.text("Drop Target & Wrap Layout", .{ .size = 16, .weight = .semibold }),
                        el.text(cx.fmt("Drops received: {d}", .{s.drop_hits}), .{ .muted = true }),
                        el.wrap(.{ .spacing = 8, .run_spacing = 8 }, &.{
                            el.badge("Capture->Target->Bubble", .info),
                            el.badge("FocusManager Tab", .success),
                            el.badge("StyleScope", .warning),
                            el.badge("VirtualList", .neutral),
                        }),
                        el.progress(0.68, 8),
                    }),
                }),
            }),
        }),
    });
}

const sample_zig_code =
    \\const std = @import("std");
    \\const ui = @import("moonui");
    \\
    \\// Declarative + Retained + Win11 Native Desktop App
    \\pub fn main() !void {
    \\    var state: u32 = 0;
    \\    try ui.runApp(.{
    \\        .title = "MoonUI 2.0 App",
    \\        .kind = .frameless,
    \\        .backdrop = .mica,
    \\        .theme = ui.fluent_dark,
    \\    }, &state, build);
    \\}
    \\
    \\fn build(cx: *ui.retained.BuildContext, count: *u32) ui.retained.Node {
    \\    return ui.el.center(&.{
    \\        ui.el.text(cx.fmt("Clicks: {d}", .{count.*}), .{ .size = 24, .weight = .bold }),
    \\    });
    \\}
;

const sample_markdown =
    \\# MoonUI 2.0 Architecture Guide
    \\
    \\Pure Zig 0.17.1 zero-dependency Windows native desktop framework built on Direct3D 11, DXGI, DirectComposition, Direct2D 1.1, and DirectWrite.
    \\
    \\## Key Capabilities
    \\- Dual paradigm: Immediate-Mode + Flutter/WinUI-style Declarative Retained Widget Tree
    \\- Multi-window shared GPU device with Win11 Mica, Acrylic & Snap Layouts
    \\- Full Windows OS suite: COM File Dialogs, TaskDialog, FileWatcher, Hotkeys, JSON Config, WorkerPool
    \\- Heavyweight controls: 100k-row DataGrid, TreeView, CodeEditor, Charts, Pickers, F12 Inspector
    \\
    \\> Tip: Press Ctrl+K anytime to launch the fuzzy Command Palette, or F12 to toggle the UI Inspector.
    \\
    \\```zig
    \\const folder = try ui.os.dialog.pickFolder(allocator, .{ .title = "Open Project" });
    \\```
    \\---
    \\[MoonUI Documentation](https://github.com/HinaKalo/moonui)
;
