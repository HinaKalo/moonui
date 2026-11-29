//! Multi-template project scaffolder for `moonui`:
//!   zig build new -- <output-dir> [--name my-app] [--template minimal|declarative|workbench|dashboard|utility]
//!
//! Generates a ready-to-run pure Zig Direct2D + DirectComposition app wired to
//! `moonui` via relative path dependency (builds offline immediately).
const std = @import("std");

const Template = enum { minimal, declarative, workbench, dashboard, utility };

const tpl_gitignore =
    \\.zig-cache/
    \\zig-out/
    \\*.pdb
    \\
;

const tpl_build_zig =
    \\const std = @import("std");
    \\
    \\pub fn build(b: *std.Build) void {
    \\    const target = b.standardTargetOptions(.{});
    \\    const optimize = b.standardOptimizeOption(.{});
    \\
    \\    const moonui = b.dependency("moonui", .{ .target = target, .optimize = optimize });
    \\
    \\    const exe = b.addExecutable(.{
    \\        .name = "@NAME@",
    \\        .root_module = b.createModule(.{
    \\            .root_source_file = b.path("src/main.zig"),
    \\            .target = target,
    \\            .optimize = optimize,
    \\            .imports = &.{
    \\                .{ .name = "moonui", .module = moonui.module("moonui") },
    \\            },
    \\        }),
    \\    });
    \\    if (optimize != .debug and target.result.os.tag == .windows) {
    \\        exe.subsystem = .windows;
    \\    }
    \\    b.installArtifact(exe);
    \\
    \\    const run_cmd = b.addRunArtifact(exe);
    \\    run_cmd.step.dependOn(b.getInstallStep());
    \\    run_cmd.addPassthruArgs();
    \\    b.step("run", "Run @NAME@").dependOn(&run_cmd.step);
    \\}
    \\
;

const tpl_zon =
    \\.{
    \\    .name = .@IDENT@,
    \\    .version = "0.1.0",
    \\    .fingerprint = @FINGERPRINT@,
    \\    .minimum_zig_version = "0.17.1",
    \\    .dependencies = .{
    \\        .moonui = .{ .path = "@MOONUI_PATH@" },
    \\    },
    \\    .paths = .{ "build.zig", "build.zig.zon", "src" },
    \\}
    \\
;

const tpl_minimal =
    \\const std = @import("std");
    \\const ui = @import("moonui");
    \\
    \\const State = struct {
    \\    count: u32 = 0,
    \\    dark: bool = true,
    \\};
    \\
    \\pub fn main() !void {
    \\    var state: State = .{};
    \\    try ui.run(.{
    \\        .title = "@NAME@",
    \\        .width = 960,
    \\        .height = 640,
    \\    }, &state, frame);
    \\}
    \\
    \\fn frame(s: *State) void {
    \\    ui.beginMain(.{ .max_width = 720 });
    \\    defer ui.endMain();
    \\
    \\    ui.pageHeader("@NAME@", "Built with pure Zig + Direct2D + DirectComposition + DirectWrite.");
    \\    ui.space(.lg);
    \\
    \\    ui.beginCard("welcome", .{});
    \\    ui.section("Counter", "Zero Dear ImGui, zero C/C++ dependencies.");
    \\    ui.beginRow(.sm);
    \\    if (ui.button("Click me", .{ .variant = .primary, .icon = .sparkles })) s.count += 1;
    \\    ui.next();
    \\    if (ui.button("Reset", .{ .variant = .outline })) s.count = 0;
    \\    ui.endRow();
    \\    ui.space(.sm);
    \\    ui.text(ui.fmt("Clicked {d} times", .{s.count}), .{ .ink = .muted });
    \\    ui.space(.sm);
    \\    if (ui.toggle("Dark mode", &s.dark)) {
    \\        ui.setTheme(if (s.dark) ui.themes.midnight else ui.themes.daylight);
    \\    }
    \\    _ = ui.endCard();
    \\}
    \\
;

const tpl_declarative =
    \\const std = @import("std");
    \\const ui = @import("moonui");
    \\const el = ui.el;
    \\
    \\const State = struct {
    \\    count: ui.Signal(u32) = ui.Signal(u32).init(0),
    \\    ratio: f32 = 0.28,
    \\    dark: bool = true,
    \\
    \\    fn onInc(raw: ?*anyopaque) void {
    \\        const s: *State = @ptrCast(@alignCast(raw.?));
    \\        s.count.set(s.count.get() + 1);
    \\    }
    \\    fn onTheme(raw: ?*anyopaque, on: bool) void {
    \\        _ = raw;
    \\        ui.setTheme(if (on) ui.fluent_dark else ui.fluent_light);
    \\    }
    \\};
    \\
    \\pub fn main() !void {
    \\    var state: State = .{};
    \\    try ui.runApp(.{
    \\        .title = "@NAME@ (Declarative)",
    \\        .width = 1100,
    \\        .height = 720,
    \\        .backdrop = .mica,
    \\        .theme = ui.fluent_dark,
    \\    }, &state, build);
    \\}
    \\
    \\fn build(cx: *ui.retained.BuildContext, s: *State) ui.retained.Node {
    \\    return el.splitH(.{ .ratio = &s.ratio, .min_first = 180 }, &.{
    \\        el.padding(ui.retained.EdgeInsets.all(20), &.{
    \\            el.column(.{ .gap = 12 }, &.{
    \\                el.text("@NAME@", .{ .size = 20, .weight = .bold }),
    \\                el.text("Declarative Retained Tree + BoxConstraints + Signals", .{ .size = 12, .muted = true, .wrap = true }),
    \\                el.divider(),
    \\                el.toggle("Dark Fluent", &s.dark, .{ .ctx = s, .on_change = State.onTheme }),
    \\                el.badge("Win11 Mica", .accent),
    \\            }),
    \\        }),
    \\        el.center(&.{
    \\            el.card(.{ .padding = 28 }, &.{
    \\                el.column(.{ .gap = 14, .cross_align = .center }, &.{
    \\                    el.text(cx.fmt("Count: {d}", .{s.count.get()}), .{ .size = 26, .weight = .bold }),
    \\                    el.button("Increment Signal", .{ .variant = .primary, .icon = .sparkles, .ctx = s, .on_click = State.onInc }),
    \\                }),
    \\            }),
    \\        }),
    \\    });
    \\}
    \\
;

const tpl_workbench =
    \\const std = @import("std");
    \\const ui = @import("moonui");
    \\const cmp = ui.components;
    \\
    \\const State = struct {
    \\    menu: cmp.menubar.MenuBarState = .{},
    \\    wb: ui.WorkbenchState = .{},
    \\    tabs: ui.TabWorkspace = undefined,
    \\    tree: ui.TreeViewState = undefined,
    \\    editor: ui.CodeEditorState = undefined,
    \\    palette: ui.PaletteState = .{},
    \\    registry: ui.CommandRegistry = undefined,
    \\    initialized: bool = false,
    \\
    \\    fn ensureInit(self: *State) void {
    \\        if (self.initialized) return;
    \\        self.initialized = true;
    \\        const gpa = std.heap.page_allocator;
    \\        self.tabs = ui.TabWorkspace.init(gpa);
    \\        _ = self.tabs.addTab(1, "main.zig", .file_code, 0, false) catch {};
    \\        self.tree = ui.TreeViewState.init(gpa);
    \\        self.tree.setExpanded(1, true);
    \\        self.editor = ui.CodeEditorState.init(gpa, "pub fn main() !void {\n    // @NAME@ workspace\n}\n", .zig) catch unreachable;
    \\        self.registry = ui.CommandRegistry.init(gpa);
    \\        self.registry.register(.{ .id = "quit", .title = "Exit Application", .category = "App", .exec_fn = onQuit }) catch {};
    \\    }
    \\    fn onQuit(_: ?*anyopaque) void {
    \\        ui.quit();
    \\    }
    \\};
    \\
    \\pub fn main() !void {
    \\    var state: State = .{};
    \\    try ui.run(.{
    \\        .title = "@NAME@",
    \\        .width = 1360,
    \\        .height = 860,
    \\        .kind = .frameless,
    \\        .backdrop = .mica,
    \\        .theme = ui.fluent_dark,
    \\    }, &state, frame);
    \\}
    \\
    \\fn frame(s: *State) void {
    \\    s.ensureInit();
    \\    const u = ui.get();
    \\    if (u.input.ctrl_down and u.input.isKeyPressed(.k)) s.palette.open = !s.palette.open;
    \\
    \\    const file_items = [_]cmp.menubar.MenuEntry{
    \\        .{ .id = 1, .label = "Command Palette", .shortcut = "Ctrl+K", .icon = .command },
    \\        .{ .kind = .separator },
    \\        .{ .id = 2, .label = "Exit", .shortcut = "Alt+F4", .icon = .logout },
    \\    };
    \\    const menus = [_]cmp.menubar.TopMenu{.{ .label = "File", .items = &file_items }};
    \\    const tb = cmp.menubar.titleBar(.{ .title = "@NAME@", .menus = &menus, .menu_state = &s.menu });
    \\    if (tb.search_clicked or tb.menu_id == 1) s.palette.open = true;
    \\    if (tb.menu_id == 2) ui.quit();
    \\
    \\    const body = ui.Rect.xywh(0, tb.rect.max.y, u.viewport.x, @max(u.viewport.y - tb.rect.max.y - 26, 60));
    \\    const acts = [_]cmp.workbench.ActivityItem{
    \\        .{ .id = 0, .icon = .folder, .tooltip = "Explorer" },
    \\        .{ .id = 1, .icon = .search, .tooltip = "Search" },
    \\    };
    \\    const regions = cmp.workbench.layoutWorkbench(body, &s.wb, &acts);
    \\
    \\    if (regions.left) |lr| {
    \\        const child = [_]cmp.treeview.TreeNode{.{ .id = 2, .label = "main.zig", .icon = .file_code }};
    \\        const roots = [_]cmp.treeview.TreeNode{.{ .id = 1, .label = "src", .icon = .folder, .children = &child }};
    \\        _ = cmp.treeview.treeView("##wb_tree", lr.expand(-4), &roots, &s.tree);
    \\    }
    \\    const content = s.tabs.drawStrip(regions.center, 34, false, null);
    \\    _ = cmp.code_editor.codeEditor("##wb_ed", content.expand(-4), &s.editor);
    \\    if (regions.bottom) |br| {
    \\        u.dl().text(ui.v2(br.min.x + 12, br.min.y + 10), u.theme.palette.text_muted, "Output: Ready.", .{ .size = 12, .mono = true }, 0);
    \\    }
    \\
    \\    const segs = [_]cmp.menubar.StatusSegment{
    \\        .{ .text = "Ready", .icon = .circle_check, .tone = .success },
    \\        .{ .text = "UTF-8", .right_align = true },
    \\    };
    \\    cmp.menubar.statusBar(ui.Rect.xywh(0, u.viewport.y - 26, u.viewport.x, 26), &segs);
    \\    _ = cmp.command.commandPalette(&s.registry, &s.palette);
    \\}
    \\
;

const tpl_dashboard =
    \\const std = @import("std");
    \\const ui = @import("moonui");
    \\const cmp = ui.components;
    \\
    \\const State = struct {
    \\    grid: ?ui.DataGridState = null,
    \\};
    \\
    \\pub fn main() !void {
    \\    var state: State = .{};
    \\    try ui.run(.{ .title = "@NAME@ Dashboard", .width = 1280, .height = 820 }, &state, frame);
    \\}
    \\
    \\fn cellText(_: ?*anyopaque, row: usize, col: usize, buf: []u8) []const u8 {
    \\    return switch (col) {
    \\        0 => std.fmt.bufPrint(buf, "#{d}", .{row + 1}) catch "",
    \\        1 => std.fmt.bufPrint(buf, "Node-{d:0>4}", .{row + 1}) catch "",
    \\        else => std.fmt.bufPrint(buf, "{d:.1}%", .{@as(f32, @floatFromInt((row * 17) % 100))}) catch "",
    \\    };
    \\}
    \\
    \\fn frame(s: *State) void {
    \\    if (s.grid == null) s.grid = ui.DataGridState.init(std.heap.page_allocator);
    \\    const u = ui.get();
    \\    ui.beginMain(.{ .max_width = 1120 });
    \\    defer ui.endMain();
    \\
    \\    ui.pageHeader("@NAME@ Analytics", "Real-time telemetry & virtualized grid");
    \\    ui.space(.md);
    \\
    \\    const vals = [_]f32{ 24, 38, 31, 52, 64, 58, 79, 86 };
    \\    const ser = [_]cmp.charts.Series{.{ .name = "Throughput", .values = &vals, .color = u.theme.palette.accent, .fill_area = true }};
    \\    const cr = u.allocRect(ui.v2(u.availW(), 220));
    \\    cmp.charts.lineChart("##dash_line", cr, &ser, .{});
    \\    ui.space(.md);
    \\
    \\    var cols = [_]cmp.datatable.Column{
    \\        .{ .title = "ID", .width = 90 },
    \\        .{ .title = "Service", .width = 240 },
    \\        .{ .title = "Load", .width = 120, .align_h = .right },
    \\    };
    \\    const gr = u.allocRect(ui.v2(u.availW(), 320));
    \\    _ = cmp.datatable.dataGrid("##dash_grid", gr, &s.grid.?, &cols, 50_000, null, cellText);
    \\}
    \\
;

const tpl_utility =
    \\const std = @import("std");
    \\const ui = @import("moonui");
    \\
    \\const State = struct {
    \\    auto_start: bool = false,
    \\    checked_init: bool = false,
    \\};
    \\
    \\pub fn main() !void {
    \\    var inst = ui.shell.acquireInstance("@IDENT@");
    \\    defer inst.release();
    \\    if (!inst.first) {
    \\        _ = ui.shell.forwardToFirst("@IDENT@", "", 1500);
    \\        return;
    \\    }
    \\    var state: State = .{};
    \\    try ui.run(.{ .title = "@NAME@ Utility", .width = 520, .height = 420, .resizable = false }, &state, frame);
    \\}
    \\
    \\fn frame(s: *State) void {
    \\    if (!s.checked_init) {
    \\        s.checked_init = true;
    \\        s.auto_start = ui.os.system.isAutoStartEnabled(ui.get().allocator, "@NAME@");
    \\    }
    \\    ui.beginMain(.{});
    \\    defer ui.endMain();
    \\    ui.pageHeader("@NAME@", "System utility template");
    \\    ui.space(.md);
    \\    const ps = ui.os.system.powerStatus();
    \\    ui.text(ui.fmt("AC Power: {}  Idle: {d} ms", .{ ps.on_ac_power, ui.os.system.idleTimeMs() }), .{ .ink = .muted });
    \\    ui.space(.sm);
    \\    if (ui.toggle("Start with Windows", &s.auto_start)) {
    \\        _ = ui.os.system.setAutoStart(ui.get().allocator, "@NAME@", s.auto_start, null);
    \\    }
    \\}
    \\
;

fn toIdent(gpa: std.mem.Allocator, name: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    for (name) |ch| {
        const lc = std.ascii.toLower(ch);
        try out.append(gpa, if (std.ascii.isAlphanumeric(lc)) lc else '_');
    }
    if (out.items.len == 0 or std.ascii.isDigit(out.items[0])) try out.insert(gpa, 0, '_');
    return out.toOwnedSlice(gpa);
}

fn calcFingerprint(ident: []const u8) u64 {
    var id: u32 = @truncate(std.hash.Wyhash.hash(0x6D6F6F6E, ident));
    if (id == 0 or id == 0xffffffff) id = 0x1234_5678;
    const checksum: u32 = std.hash.Crc32.hash(ident);
    return @as(u64, id) | (@as(u64, checksum) << 32);
}

fn replaceAll(gpa: std.mem.Allocator, input: []const u8, key: []const u8, value: []const u8) ![]u8 {
    const n = std.mem.replacementSize(u8, input, key, value);
    const out = try gpa.alloc(u8, n);
    _ = std.mem.replace(u8, input, key, value, out);
    return out;
}

fn nextComp(it: *std.mem.TokenIterator(u8, .any)) ?[]const u8 {
    while (it.next()) |part| {
        if (part.len == 0 or std.mem.eql(u8, part, ".")) continue;
        return part;
    }
    return null;
}

fn relativePath(gpa: std.mem.Allocator, from: []const u8, to: []const u8) ![]u8 {
    var a: std.ArrayList([]const u8) = .empty;
    var b: std.ArrayList([]const u8) = .empty;
    var ita = std.mem.tokenizeAny(u8, from, "/\\");
    while (nextComp(&ita)) |p| try a.append(gpa, p);
    var itb = std.mem.tokenizeAny(u8, to, "/\\");
    while (nextComp(&itb)) |p| try b.append(gpa, p);
    if (a.items.len == 0 or b.items.len == 0 or !std.ascii.eqlIgnoreCase(a.items[0], b.items[0])) {
        return replaceAll(gpa, to, "\\", "/");
    }
    var common: usize = 0;
    while (common < a.items.len and common < b.items.len and std.ascii.eqlIgnoreCase(a.items[common], b.items[common])) : (common += 1) {}
    var out: std.ArrayList(u8) = .empty;
    var idx = common;
    while (idx < a.items.len) : (idx += 1) {
        if (out.items.len > 0) try out.append(gpa, '/');
        try out.appendSlice(gpa, "..");
    }
    for (b.items[common..]) |p| {
        if (out.items.len > 0) try out.append(gpa, '/');
        try out.appendSlice(gpa, p);
    }
    if (out.items.len == 0) try out.append(gpa, '.');
    return out.toOwnedSlice(gpa);
}

pub fn main(init: std.process.Init) !void {
    const gpa = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(gpa);

    var out_dir: ?[]const u8 = null;
    var name: ?[]const u8 = null;
    var moonui_path: []const u8 = ".";
    var template: Template = .minimal;

    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--name") and i + 1 < args.len) {
            i += 1;
            name = args[i];
        } else if (std.mem.eql(u8, a, "--moonui") and i + 1 < args.len) {
            i += 1;
            moonui_path = args[i];
        } else if (std.mem.eql(u8, a, "--template") and i + 1 < args.len) {
            i += 1;
            template = std.meta.stringToEnum(Template, args[i]) orelse .minimal;
        } else if (out_dir == null) {
            out_dir = a;
        }
    }

    const dir_path = out_dir orelse {
        std.debug.print("usage: zig build new -- <output-dir> [--name <app-name>] [--template minimal|declarative|workbench|dashboard|utility]\n", .{});
        std.process.exit(2);
    };

    const app_name = name orelse std.fs.path.basename(dir_path);
    const ident = try toIdent(gpa, app_name);
    const fp = try std.fmt.allocPrint(gpa, "0x{x}", .{calcFingerprint(ident)});

    const cwd = std.Io.Dir.cwd();
    try cwd.createDirPath(io, dir_path);
    var dst = try cwd.openDir(io, dir_path, .{});
    defer dst.close(io);
    try dst.createDirPath(io, "src");

    const abs_dst = try dst.realPathFileAlloc(io, ".", gpa);
    var src_dir = try cwd.openDir(io, moonui_path, .{});
    defer src_dir.close(io);
    const abs_src = try src_dir.realPathFileAlloc(io, ".", gpa);
    const norm_path = try relativePath(gpa, abs_dst, abs_src);

    const main_src = switch (template) {
        .minimal => tpl_minimal,
        .declarative => tpl_declarative,
        .workbench => tpl_workbench,
        .dashboard => tpl_dashboard,
        .utility => tpl_utility,
    };

    const files = [_]struct { path: []const u8, data: []const u8 }{
        .{ .path = ".gitignore", .data = tpl_gitignore },
        .{ .path = "build.zig", .data = tpl_build_zig },
        .{ .path = "build.zig.zon", .data = tpl_zon },
        .{ .path = "src/main.zig", .data = main_src },
    };

    for (files) |f| {
        var content = try replaceAll(gpa, f.data, "@NAME@", app_name);
        content = try replaceAll(gpa, content, "@IDENT@", ident);
        content = try replaceAll(gpa, content, "@FINGERPRINT@", fp);
        content = try replaceAll(gpa, content, "@MOONUI_PATH@", norm_path);
        var file = try dst.createFile(io, f.path, .{});
        defer file.close(io);
        try file.writeStreamingAll(io, content);
    }

    std.debug.print("Created MoonUI '{s}' ({s} template) at {s}\nRun:\n  cd {s}\n  zig build run\n", .{ app_name, @tagName(template), dir_path, dir_path });
    if (template != .declarative) {
        std.debug.print("Note: the {s} template uses the deprecated immediate-mode API. Prefer --template declarative.\n", .{@tagName(template)});
    }
}
