//! MoonUI — Pure Zig 0.17.1 Native Windows UI Library (Direct2D 1.1 + DirectComposition + DirectWrite).
//!
//! Consumers:
//!   zig fetch --save=moonui <path-or-git-url>
//!   const moonui = b.dependency("moonui", .{ .target = target, .optimize = optimize });
//!   exe.root_module.addImport("moonui", moonui.module("moonui"));
const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const moonui = b.addModule("moonui", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    if (target.result.os.tag == .windows) {
        const libs = [_][]const u8{
            "user32",
            "gdi32",
            "dwmapi",
            "d3d11",
            "dxgi",
            "d2d1",
            "dwrite",
            "dcomp",
            "ole32",
            "imm32",
            "shell32",
            "advapi32",
            "kernel32",
            "comctl32",
            "winmm",
            "oleaut32",
        };
        for (libs) |lib| {
            moonui.linkSystemLibrary(lib, .{});
        }
    }

    // ---- Component Gallery executable (`zig build run`)
    const gallery = b.addExecutable(.{
        .name = "moonui-gallery",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/gallery/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "moonui", .module = moonui }},
        }),
    });
    if (optimize != .debug and target.result.os.tag == .windows) {
        gallery.subsystem = .windows;
    }
    const install_gallery = b.addInstallArtifact(gallery, .{});
    b.default_step.dependOn(&install_gallery.step);

    const run_gallery = b.addRunArtifact(gallery);
    run_gallery.step.dependOn(&install_gallery.step);
    run_gallery.addPassthruArgs();
    b.step("run", "Run the native Direct2D component gallery").dependOn(&run_gallery.step);

    // ---- IM demo (`zig build chat`)
    const chat_exe = b.addExecutable(.{
        .name = "moonui-chat",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/chat/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "moonui", .module = moonui }},
        }),
    });
    if (optimize != .debug and target.result.os.tag == .windows) {
        chat_exe.subsystem = .windows;
    }
    const install_chat = b.addInstallArtifact(chat_exe, .{});
    b.default_step.dependOn(&install_chat.step);
    const run_chat = b.addRunArtifact(chat_exe);
    run_chat.step.dependOn(&install_chat.step);
    run_chat.addPassthruArgs();
    b.step("chat", "Run the Direct2D IM demo").dependOn(&run_chat.step);

    // ---- Flagship MoonUI Studio (`zig build studio`)
    const studio_exe = b.addExecutable(.{
        .name = "moonui-studio",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/studio/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "moonui", .module = moonui }},
        }),
    });
    if (optimize != .debug and target.result.os.tag == .windows) {
        studio_exe.subsystem = .windows;
    }
    addWindowsResources(b, studio_exe, .{ .manifest = true });
    const install_studio = b.addInstallArtifact(studio_exe, .{});
    b.default_step.dependOn(&install_studio.step);
    const run_studio = b.addRunArtifact(studio_exe);
    run_studio.step.dependOn(&install_studio.step);
    run_studio.addPassthruArgs();
    b.step("studio", "Run MoonUI Studio flagship desktop showcase").dependOn(&run_studio.step);

    // ---- One-command project scaffolder (`zig build new -- <dir> [--name app]`)
    const scaffolder = b.addExecutable(.{
        .name = "moonui-new",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/new.zig"),
            .target = b.graph.host,
            .optimize = .debug,
        }),
    });
    const run_new = b.addRunArtifact(scaffolder);
    run_new.addArg("--moonui");
    run_new.addDirectoryArg(b.path("."));
    run_new.addPassthruArgs();
    b.step("new", "Scaffold a new MoonUI app: zig build new -- <dir> [--name app]").dependOn(&run_new.step);

    // ---- Unit tests (`zig build test`)
    const tests = b.addTest(.{ .root_module = moonui });
    b.step("test", "Run unit tests").dependOn(&b.addRunArtifact(tests).step);
}

pub const WindowsResourceOptions = struct {
    manifest: bool = true,
    icon_path: ?[]const u8 = null,
    app_name: []const u8 = "MoonUI Application",
};

/// Optional helper for consumer executables to embed a Win11 Per-Monitor DPI v2 +
/// Common Controls v6 application manifest (and optional .ico via RC).
pub fn addWindowsResources(b: *std.Build, exe: *std.Build.Step.Compile, opts: WindowsResourceOptions) void {
    if (exe.rootModuleTarget().os.tag != .windows) return;
    if (opts.manifest) {
        const wf = b.addWriteFiles();
        const manifest_xml =
            \\<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            \\<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
            \\  <assemblyIdentity version="1.0.0.0" processorArchitecture="*" name="MoonUI.App" type="win32"/>
            \\  <description>MoonUI Native Desktop Application</description>
            \\  <dependency>
            \\    <dependentAssembly>
            \\      <assemblyIdentity type="win32" name="Microsoft.Windows.Common-Controls" version="6.0.0.0" processorArchitecture="*" publicKeyToken="6595b64144ccf1df" language="*"/>
            \\    </dependentAssembly>
            \\  </dependency>
            \\  <application xmlns="urn:schemas-microsoft-com:asm.v3">
            \\    <windowsSettings>
            \\      <dpiAware xmlns="http://schemas.microsoft.com/SMI/2005/WindowsSettings">true/pm</dpiAware>
            \\      <dpiAwareness xmlns="http://schemas.microsoft.com/SMI/2016/WindowsSettings">PerMonitorV2</dpiAwareness>
            \\      <longPathAware xmlns="http://schemas.microsoft.com/SMI/2016/WindowsSettings">true</longPathAware>
            \\    </windowsSettings>
            \\  </application>
            \\  <compatibility xmlns="urn:schemas-microsoft-com:compatibility.v1">
            \\    <application>
            \\      <supportedOS Id="{8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a}"/>
            \\    </application>
            \\  </compatibility>
            \\</assembly>
            \\
        ;
        const mf = wf.add("app.manifest", manifest_xml);
        exe.win32_manifest = mf.dupe(b.graph);
        mf.addStepDependencies(&exe.step);
    }
    if (opts.icon_path) |ic| {
        const wf = b.addWriteFiles();
        const rc_src = b.fmt("1 ICON \"{s}\"\n", .{ic});
        const rc = wf.add("app_icon.rc", rc_src);
        exe.root_module.addWin32ResourceFile(.{ .file = rc });
    }
}
