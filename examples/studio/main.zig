//! MoonUI Studio — Flagship Heavyweight Windows Native Desktop Showcase.
//! Demonstrates Win11 Frameless + Snap Layouts + Mica/Acrylic, Multi-Window,
//! Workbench 5-zone layout, Command Palette (Ctrl+K), F12 UI Inspector,
//! 100k-row DataGrid, TreeView + OS FileWatcher, CodeEditor, MarkdownView,
//! Charts + 2D Canvas, Pickers, Drag & Drop — all in the retained API.
const std = @import("std");
const ui = @import("moonui");
const cmp = ui.components;
const el = ui.el;
const r = ui.retained;

const Node = r.Node;
const Cx = r.BuildContext;
const Insets = r.EdgeInsets;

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
    /// Set by commands; handled before the next build, because opening a folder
    /// frees strings the current tree still points at.
    pick_folder: bool = false,

    // Code Editor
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

    // Declarative widgets tab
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
        self.sig_count.deinit(self.allocator);
        self.tags.deinit(self.allocator);
    }

    fn pushLog(self: *StudioState, msg: []const u8) void {
        const copy = self.allocator.dupe(u8, msg) catch return;
        self.logs.append(self.allocator, copy) catch {
            self.allocator.free(copy);
        };
    }

    fn from(raw: ?*anyopaque) *StudioState {
        return @ptrCast(@alignCast(raw.?));
    }

    fn cmdPalette(raw: ?*anyopaque) void {
        const s = from(raw);
        s.palette.open = !s.palette.open;
    }
    fn cmdInspector(raw: ?*anyopaque) void {
        const s = from(raw);
        s.wb.show_right = !s.wb.show_right;
    }
    fn cmdInspectorWin(raw: ?*anyopaque) void {
        ui.devtools.openWindow(&from(raw).inspector);
    }
    fn cmdSettings(raw: ?*anyopaque) void {
        openSettingsWindow(from(raw));
    }
    fn cmdOpenFolder(raw: ?*anyopaque) void {
        from(raw).pick_folder = true;
    }
    fn cmdToggleSidebar(raw: ?*anyopaque) void {
        const s = from(raw);
        s.wb.show_left = !s.wb.show_left;
    }
    fn cmdToggleBottom(raw: ?*anyopaque) void {
        const s = from(raw);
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

    /// Work that must happen between frames, before the tree is rebuilt.
    fn update(self: *StudioState) void {
        const u = ui.get();
        self.inspector.recordFrame(u.stats.fps, u.main_dl.cmds.items.len + u.overlay_dl.cmds.items.len);

        if (self.pick_folder) {
            self.pick_folder = false;
            self.openDiskFolder();
        }
        if (self.watcher) |w| {
            const evs = w.poll();
            if (evs.len > 0) {
                for (evs) |ev| self.pushLog(ev.path);
                w.freeEvents(evs);
                self.reloadDiskFolder();
            }
        }
        if (!self.palette.open) {
            _ = self.registry.processShortcuts(&u.input);
        }
    }
};

pub fn main(init: std.process.Init) !void {
    var gpa_inst: std.heap.DebugAllocator(.{}) = .init;
    defer _ = gpa_inst.deinit();

    var state: StudioState = .{ .allocator = gpa_inst.allocator() };
    defer state.deinit();

    var capture: ?[]const u8 = null;
    var tab: usize = 0;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var i: usize = 1;
    while (i + 1 < args.len) : (i += 2) {
        if (std.mem.eql(u8, args[i], "--capture")) capture = args[i + 1];
        if (std.mem.eql(u8, args[i], "--tab")) tab = std.fmt.parseInt(usize, args[i + 1], 10) catch 0;
    }
    try state.ensureInit();
    state.tabs.active = @min(tab, state.tabs.tabs.items.len - 1);

    try ui.runApp(.{
        .title = "MoonUI Studio",
        .width = 1440,
        .height = 900,
        .min_width = 900,
        .min_height = 600,
        .kind = .frameless,
        .backdrop = .none,
        .theme = ui.themes.midnight,
        .capture_path = capture,
        .capture_frames = 8,
    }, &state, build);
}

// ---------------------------------------------------------------- settings window

fn openSettingsWindow(s: *StudioState) void {
    if (s.settings_win) |wid| {
        if (ui.isWindowOpen(wid)) {
            ui.activateWindow(wid);
            return;
        }
    }
    s.settings_win = ui.openRetainedWindow(.{
        .title = "Studio Settings",
        .width = 480,
        .height = 520,
        .min_width = 380,
        .min_height = 400,
        .kind = .tool,
        .owner = ui.currentWindowId(),
        .theme = ui.currentTheme().*,
    }, s, buildSettings) catch null;
}

fn onApplyMica(_: ?*anyopaque) void {
    ui.setBackdrop(1, .mica);
    ui.setTheme(ui.fluent_dark);
}
fn onResetSolid(_: ?*anyopaque) void {
    ui.setBackdrop(1, .none);
    ui.setTheme(ui.themes.midnight);
}
fn onTaskbar(_: ?*anyopaque, value: f32) void {
    const pct: u64 = @intFromFloat(value * 100.0);
    ui.os.system.setWindowTaskbarProgress(1, if (pct == 0) .none else .normal, pct, 100);
}
fn onAutoStart(raw: ?*anyopaque, enabled: bool) void {
    const s = StudioState.from(raw);
    _ = ui.os.system.setAutoStart(s.allocator, "MoonUIStudio", enabled, null);
}

fn buildSettings(_: *Cx, s: *StudioState) Node {
    return el.scrollView(.{}, &.{el.padding(Insets.all(24), &.{el.column(.{ .gap = 16 }, &.{
        el.pageHeader("Settings", "Multi-window tool panel sharing the GPU device"),
        el.card(.{ .padding = 20 }, &.{el.column(.{ .gap = 10 }, &.{
            el.section("Windows 11 Appearance", "DWM Backdrop & Theme Sync"),
            el.button("Apply Mica to Main Window", .{ .icon = .sparkles, .variant = .primary, .ctx = s, .on_click = onApplyMica }),
            el.button("Reset Solid", .{ .variant = .outline, .ctx = s, .on_click = onResetSolid }),
            el.slider("Taskbar Progress", &s.taskbar_prog, 0, 1, .{ .labeled = true, .decimals = 2, .ctx = s, .on_change = onTaskbar }),
            el.toggle("Auto-Start with Windows", &s.auto_start, .{ .ctx = s, .on_change = onAutoStart }),
        })}),
    })})});
}

// ---------------------------------------------------------------- main window

fn onMenu(raw: ?*anyopaque, id: u32) void {
    const s = StudioState.from(raw);
    switch (id) {
        101 => s.pick_folder = true,
        102 => openSettingsWindow(s),
        103 => ui.quit(),
        201 => s.palette.open = true,
        202 => s.wb.show_left = !s.wb.show_left,
        203 => s.wb.show_right = !s.wb.show_right,
        204 => s.wb.show_bottom = !s.wb.show_bottom,
        else => {},
    }
}

fn onSearch(raw: ?*anyopaque) void {
    StudioState.from(raw).palette.open = true;
}

fn onTool(raw: ?*anyopaque, id: u32) void {
    const s = StudioState.from(raw);
    switch (id) {
        1 => s.pick_folder = true,
        2 => openSettingsWindow(s),
        3 => s.wb.show_right = !s.wb.show_right,
        4 => ui.devtools.openWindow(&s.inspector),
        else => {},
    }
}

fn onActivity(raw: ?*anyopaque, id: u32) void {
    const s = StudioState.from(raw);
    const last = s.tabs.tabs.items.len - 1;
    switch (id) {
        1 => s.tabs.active = @min(2, last),
        2 => s.tabs.active = @min(3, last),
        3 => s.tabs.active = @min(5, last),
        else => {},
    }
}

fn onSampleTree(raw: ?*anyopaque, ev: cmp.treeview.TreeEvent) void {
    const s = StudioState.from(raw);
    if (ev.activated_id) |id| switch (id) {
        11 => s.tabs.active = 0,
        12 => s.tabs.active = 1,
        13 => s.tabs.active = 2,
        else => {},
    };
}

fn onAccent(raw: ?*anyopaque) void {
    const s = StudioState.from(raw);
    ui.setTheme(ui.currentTheme().withAccent(s.accent_pick));
}

fn build(cx: *Cx, s: *StudioState) Node {
    s.update();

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
    const tools = [_]cmp.menubar.ToolBarItem{
        .{ .id = 1, .icon = .folder_open, .label = "Open Folder", .tooltip = "Browse real disk folder" },
        .{ .id = 2, .icon = .settings, .label = "Settings", .tooltip = "Open multi-window Settings" },
        .{ .separator = true },
        .{ .id = 3, .icon = .inspect, .label = "Inspector", .active = s.wb.show_right, .tooltip = "Toggle UI Inspector (F12)" },
        .{ .id = 4, .icon = .external, .label = "Pop Out Inspector", .tooltip = "Open Inspector in second OS window" },
    };
    const acts = [_]cmp.workbench.ActivityItem{
        .{ .id = 0, .icon = .folder, .tooltip = "Explorer" },
        .{ .id = 1, .icon = .table, .tooltip = "DataGrid (100k)" },
        .{ .id = 2, .icon = .bar_chart, .tooltip = "Charts & Canvas" },
        .{ .id = 3, .icon = .layers_2, .tooltip = "Declarative Tree" },
    };

    const lc = s.editor.cursorLineCol();
    const ps = ui.os.system.powerStatus();
    const segs = [_]cmp.menubar.StatusSegment{
        .{ .text = "MoonUI 2.0", .icon = .sparkles, .tone = .accent },
        .{ .text = cx.fmt("Windows: {d}", .{ui.windowCount()}), .icon = .layers_2 },
        .{ .text = if (ps.on_ac_power) "AC Power" else "Battery", .icon = .battery },
        .{ .text = cx.fmt("FPS {d:.0}", .{ui.stats().fps}), .right_align = true },
        .{ .text = cx.fmt("Ln {d}, Col {d}", .{ lc[0], lc[1] }), .right_align = true },
        .{ .text = "UTF-8 · Zig 0.17.1", .right_align = true },
    };

    const workbench = el.workbench(.{
        .state = &s.wb,
        .activities = &acts,
        .ctx = s,
        .on_activity = onActivity,
        .center = el.tabWorkspace(.{ .tabs = &s.tabs }, &.{tabContent(cx, s)}),
        .left = explorer(s),
        .right = el.inspector(&s.inspector, .{ .key = r.key("inspector") }),
        .bottom = outputPanel(cx, s),
    });

    return el.stack(&.{
        el.column(.{ .gap = 0 }, &.{
            el.titleBar(.{
                .key = r.key("titlebar"),
                .title = "MoonUI Studio",
                .menus = &menus,
                .menu_state = &s.menu,
                .search_hint = "Search commands (Ctrl+K)",
                .ctx = s,
                .on_menu = onMenu,
                .on_search = onSearch,
            }),
            el.toolBar(&tools, .{ .key = r.key("toolbar"), .ctx = s, .on_click = onTool }),
            el.expanded(1, &.{workbench}),
            el.statusBar(&segs, .{ .key = r.key("statusbar") }),
        }),
        el.commandPalette(.{ .key = r.key("palette"), .registry = &s.registry, .state = &s.palette }),
    });
}

fn panelTitle(str: []const u8) Node {
    return el.text(str, .{ .size = 11, .weight = .bold, .color = ui.palette().text_faint });
}

fn explorer(s: *StudioState) Node {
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
    const files = if (s.disk_nodes.items.len > 0)
        el.treeView(.{ .key = r.key("disk-tree"), .state = &s.tree, .roots = s.disk_nodes.items })
    else
        el.treeView(.{ .key = r.key("sample-tree"), .state = &s.tree, .roots = &roots, .ctx = s, .on_event = onSampleTree });

    return el.column(.{ .gap = 0 }, &.{
        el.padding(Insets.symmetric(10, 8), &.{panelTitle("EXPLORER")}),
        el.expanded(1, &.{files}),
    });
}

fn outputPanel(cx: *Cx, s: *StudioState) Node {
    const shown = s.logs.items[s.logs.items.len -| 4..];
    const lines = cx.alloc().alloc(Node, shown.len + 1) catch return el.divider();
    lines[0] = panelTitle("OUTPUT & DIAGNOSTICS");
    for (shown, lines[1..]) |line, *slot| {
        slot.* = el.text(line, .{ .size = 12, .mono = true, .muted = true, .clip_ellipsis = true });
    }
    return el.padding(Insets.symmetric(12, 8), &.{el.column(.{ .gap = 4 }, lines)});
}

fn tabContent(cx: *Cx, s: *StudioState) Node {
    const tab = s.tabs.activeTab() orelse return el.center(&.{el.text("No open tabs", .{ .muted = true })});
    return switch (tab.kind_tag) {
        1 => el.padding(Insets.all(6), &.{el.codeEditor(.{ .key = r.key("editor"), .state = &s.editor })}),
        2 => el.scrollView(.{ .key = r.key("guide") }, &.{el.padding(Insets.all(24), &.{el.markdownView(sample_markdown, .{ .key = r.key("markdown") })})}),
        3 => el.padding(Insets.all(8), &.{el.dataGrid(.{
            .key = r.key("datagrid"),
            .state = &s.grid,
            .columns = &s.grid_cols,
            .row_count = 100_000,
            .cell = gridCell,
        })}),
        4 => chartsTab(s),
        5 => pickersTab(s),
        6 => declarativeTab(cx, s),
        else => el.spacer(1),
    };
}

fn gridCell(_: ?*anyopaque, row: usize, col: usize, buf: []u8) []const u8 {
    return switch (col) {
        0 => std.fmt.bufPrint(buf, "#{d:0>6}", .{row + 1}) catch "",
        1 => std.fmt.bufPrint(buf, "moonui.worker.{d}", .{(row % 64) + 1}) catch "",
        2 => if (row % 7 == 0) "Warning" else "Healthy",
        else => std.fmt.bufPrint(buf, "{d:.2} ms", .{@as(f32, @floatFromInt((row * 13) % 95)) / 10.0 + 0.4}) catch "",
    };
}

fn drawCanvas(_: ?*anyopaque, dl: *ui.drawlist.DrawList) void {
    const p = ui.palette();
    dl.radialGradient(ui.v2(180, 110), 110, 80, p.accent.withAlpha(0.35), ui.Color.transparent);
    dl.bezierCubic(ui.v2(40, 140), ui.v2(110, 20), ui.v2(250, 200), ui.v2(340, 60), p.accent, 2.5);
    dl.dashedLine(ui.v2(40, 140), ui.v2(340, 60), p.text_faint, 1.2, 6, 4);
    dl.text(ui.v2(24, 16), p.text_muted, "Interactive 2D Canvas (Wheel: Zoom · Middle-drag or Space+Drag: Pan)", .{ .size = 12 }, 0);
}

fn chartsTab(s: *StudioState) Node {
    const p = ui.palette();
    const cpu_vals = [_]f32{ 18, 26, 22, 39, 44, 37, 51, 63, 58, 72, 68, 84 };
    const gpu_vals = [_]f32{ 10, 14, 19, 25, 29, 34, 41, 46, 52, 57, 61, 66 };
    const series = [_]cmp.charts.Series{
        .{ .name = "Direct2D Throughput", .values = &cpu_vals, .color = p.accent, .fill_area = true },
        .{ .name = "Text Cache Hit %", .values = &gpu_vals, .color = p.success, .fill_area = false },
    };
    const xl = [_][]const u8{ "00s", "10s", "20s", "30s", "40s", "50s" };
    const slices = [_]cmp.charts.PieSlice{
        .{ .label = "UI Layout", .value = 42, .color = p.accent },
        .{ .label = "DirectWrite", .value = 28, .color = p.info },
        .{ .label = "DComp Sync", .value = 18, .color = p.success },
        .{ .label = "Idle", .value = 12, .color = p.warning },
    };
    return el.padding(Insets.all(14), &.{el.column(.{ .gap = 12 }, &.{
        el.expanded(48, &.{el.row(.{ .gap = 12, .cross_align = .stretch }, &.{
            el.expanded(62, &.{el.lineChart(&series, .{ .key = r.key("line"), .height = null, .x_labels = &xl })}),
            el.expanded(38, &.{el.donutChart(&slices, .{ .key = r.key("donut"), .height = null })}),
        })}),
        el.expanded(52, &.{el.zoomCanvas(.{ .key = r.key("canvas"), .state = &s.canvas_st, .draw = drawCanvas })}),
    })});
}

fn pickersTab(s: *StudioState) Node {
    const label_size = ui.currentTheme().type.label;
    const steps = [_][]const u8{ "Design", "Configure", "Build", "Deploy" };
    const targets = [_][]const u8{ "x86_64-windows-msvc", "aarch64-windows-msvc", "x86_64-windows-gnu" };
    return el.scrollView(.{ .key = r.key("pickers") }, &.{el.padding(Insets.all(24), &.{el.column(.{ .gap = 16 }, &.{
        el.section("Enterprise Pickers & Form Controls", "ColorPicker · Calendar · NumberInput · ComboBox · TagInput · PathPicker"),
        el.stepper(&steps, 2, .{ .key = r.key("steps") }),
        el.grid(.{ .columns = 2 }, &.{
            el.card(.{ .padding = 20 }, &.{el.column(.{ .gap = 10 }, &.{
                el.text("HSV Color Picker", .{ .size = label_size, .weight = .medium }),
                el.colorPicker(&s.accent_pick, .{ .key = r.key("color"), .ctx = s, .on_change = onAccent }),
            })}),
            el.card(.{ .padding = 20 }, &.{el.column(.{ .gap = 10 }, &.{
                el.text("Gregorian Calendar & NumberInput", .{ .size = label_size, .weight = .medium }),
                el.calendar(&s.date_pick, .{ .key = r.key("calendar") }),
                el.numberInput("Thread Pool Workers", &s.num_val, .{ .key = r.key("workers"), .options = .{ .min = 1, .max = 128, .step = 1, .suffix = " threads" } }),
            })}),
        }),
        el.card(.{ .padding = 20 }, &.{el.column(.{ .gap = 12 }, &.{
            el.comboBox("Target Triple", &targets, &s.combo_sel, &s.combo_filter, .{ .key = r.key("target") }),
            el.tagInput("Tags", &s.tags, s.allocator, &s.tag_input_buf, .{ .key = r.key("tags") }),
            el.pathPicker("Workspace Output Path", &s.path_buf, .{ .key = r.key("path"), .pick_folder = true }),
            el.pagination(&s.page_idx, 5, .{ .key = r.key("pages") }),
        })}),
    })})});
}

fn onDeclInc(raw: ?*anyopaque) void {
    const s = StudioState.from(raw);
    s.sig_count.set(s.sig_count.get() + 1);
}

fn onDeclDrop(raw: ?*anyopaque, _: []const u8, _: u64) void {
    StudioState.from(raw).drop_hits += 1;
}

fn declarativeTab(cx: *Cx, s: *StudioState) Node {
    return el.padding(Insets.all(12), &.{el.splitH(.{ .key = r.key("split"), .ratio = &s.split_ratio, .min_first = 180, .min_second = 200 }, &.{
        el.padding(Insets.all(16), &.{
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
        el.padding(Insets.all(16), &.{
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
    })});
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
    \\- Declarative retained widget tree (`moonui.el`) with Signals and BoxConstraints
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
