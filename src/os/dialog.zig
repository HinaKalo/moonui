//! Native Windows file/folder dialogs (COM IFileOpenDialog / IFileSaveDialog)
//! and native alert / TaskDialog wrappers (TaskDialogIndirect / MessageBoxW).
const std = @import("std");
const com = @import("../win32/com.zig");
const win32 = @import("../win32/win32.zig");
const app = @import("../app.zig");

const HWND = win32.HWND;
const HRESULT = com.HRESULT;
const GUID = com.GUID;
const Allocator = std.mem.Allocator;

pub const FileFilter = struct {
    name: []const u8,
    pattern: []const u8, // e.g. "*.zig;*.zon"
};

pub const FileDialogOptions = struct {
    owner: ?HWND = null,
    title: ?[]const u8 = null,
    default_dir: ?[]const u8 = null,
    default_name: ?[]const u8 = null,
    default_ext: ?[]const u8 = null,
    filters: []const FileFilter = &.{},
    allow_multi_select: bool = false,
    pick_folders: bool = false,
};

const CLSID_FileOpenDialog = GUID.init(0xDC1C5A9C, 0xE88A, 0x4DDE, .{ 0xA5, 0xA1, 0x60, 0xF8, 0x2A, 0x20, 0xAE, 0xF7 });
const CLSID_FileSaveDialog = GUID.init(0xC0B4E2F3, 0xBA21, 0x4773, .{ 0x8D, 0xBA, 0x33, 0x5E, 0xC9, 0x46, 0xEB, 0x8B });
const IID_IFileOpenDialog = GUID.init(0xD57C7288, 0xD4AD, 0x4768, .{ 0xBE, 0x02, 0x9D, 0x96, 0x95, 0x32, 0xD9, 0x60 });
const IID_IFileSaveDialog = GUID.init(0x84BCCD23, 0x5FDE, 0x4CDB, .{ 0xAE, 0xA4, 0xAF, 0x64, 0xB8, 0x3D, 0x78, 0xAB });
const IID_IShellItem = GUID.init(0x43826D1E, 0xE718, 0x42EE, .{ 0xBC, 0x55, 0xA1, 0xE2, 0x61, 0xC3, 0x7B, 0xFE });

const CLSCTX_INPROC_SERVER: u32 = 1;
const SIGDN_FILESYSPATH: u32 = 0x80058000;

const FOS_OVERWRITEPROMPT: u32 = 0x00000002;
const FOS_NOCHANGEDIR: u32 = 0x00000008;
const FOS_PICKFOLDERS: u32 = 0x00000020;
const FOS_FORCEFILESYSTEM: u32 = 0x00000040;
const FOS_ALLOWMULTISELECT: u32 = 0x00000200;
const FOS_PATHMUSTEXIST: u32 = 0x00000800;
const FOS_FILEMUSTEXIST: u32 = 0x00001000;

const COMDLG_FILTERSPEC = extern struct {
    pszName: [*:0]const u16,
    pszSpec: [*:0]const u16,
};

const IShellItem = extern struct {
    vtbl: *const VTable,
    const VTable = extern struct {
        base: com.IUnknownVTable,
        BindToHandler: *const anyopaque, // 3
        GetParent: *const anyopaque, // 4
        GetDisplayName: *const fn (*IShellItem, u32, *?[*:0]u16) callconv(.winapi) HRESULT, // 5
    };
    fn pathAlloc(self: *IShellItem, gpa: Allocator) ?[]u8 {
        var wptr: ?[*:0]u16 = null;
        if (com.failed(self.vtbl.GetDisplayName(self, SIGDN_FILESYSPATH, &wptr)) or wptr == null) return null;
        defer CoTaskMemFree(wptr);
        const span = std.mem.span(wptr.?);
        return std.unicode.utf16LeToUtf8Alloc(gpa, span) catch null;
    }
};

const IShellItemArray = extern struct {
    vtbl: *const VTable,
    const VTable = extern struct {
        base: com.IUnknownVTable,
        _pre: [4]*const anyopaque, // 3..6
        GetCount: *const fn (*IShellItemArray, *u32) callconv(.winapi) HRESULT, // 7
        GetItemAt: *const fn (*IShellItemArray, u32, *?*IShellItem) callconv(.winapi) HRESULT, // 8
    };
};

const IFileDialog = extern struct {
    vtbl: *const VTable,
    const VTable = extern struct {
        base: com.IUnknownVTable,
        Show: *const fn (*IFileDialog, ?HWND) callconv(.winapi) HRESULT, // 3
        SetFileTypes: *const fn (*IFileDialog, u32, [*]const COMDLG_FILTERSPEC) callconv(.winapi) HRESULT, // 4
        SetFileTypeIndex: *const anyopaque, // 5
        GetFileTypeIndex: *const anyopaque, // 6
        Advise: *const anyopaque, // 7
        Unadvise: *const anyopaque, // 8
        SetOptions: *const fn (*IFileDialog, u32) callconv(.winapi) HRESULT, // 9
        GetOptions: *const fn (*IFileDialog, *u32) callconv(.winapi) HRESULT, // 10
        SetDefaultFolder: *const anyopaque, // 11
        SetFolder: *const fn (*IFileDialog, *IShellItem) callconv(.winapi) HRESULT, // 12
        GetFolder: *const anyopaque, // 13
        GetCurrentSelection: *const anyopaque, // 14
        SetFileName: *const fn (*IFileDialog, [*:0]const u16) callconv(.winapi) HRESULT, // 15
        GetFileName: *const anyopaque, // 16
        SetTitle: *const fn (*IFileDialog, [*:0]const u16) callconv(.winapi) HRESULT, // 17
        SetOkButtonLabel: *const anyopaque, // 18
        SetFileNameLabel: *const anyopaque, // 19
        GetResult: *const fn (*IFileDialog, *?*IShellItem) callconv(.winapi) HRESULT, // 20
        AddPlace: *const anyopaque, // 21
        SetDefaultExtension: *const fn (*IFileDialog, [*:0]const u16) callconv(.winapi) HRESULT, // 22
        Close: *const anyopaque, // 23
        SetClientGuid: *const anyopaque, // 24
        ClearClientData: *const anyopaque, // 25
        SetFilter: *const anyopaque, // 26
        // IFileOpenDialog additions (27..28)
        GetResults: *const fn (*IFileDialog, *?*IShellItemArray) callconv(.winapi) HRESULT, // 27
    };
};

extern "ole32" fn CoCreateInstance(clsid: *const GUID, outer: ?*anyopaque, ctx: u32, iid: *const GUID, out: *?*anyopaque) callconv(.winapi) HRESULT;
extern "ole32" fn CoTaskMemFree(pv: ?*anyopaque) callconv(.winapi) void;
extern "shell32" fn SHCreateItemFromParsingName(pszPath: [*:0]const u16, pbc: ?*anyopaque, riid: *const GUID, ppv: *?*anyopaque) callconv(.winapi) HRESULT;

fn configureDialog(gpa: Allocator, dlg: *IFileDialog, opts: FileDialogOptions, is_save: bool) void {
    var fos: u32 = 0;
    _ = dlg.vtbl.GetOptions(dlg, &fos);
    fos |= FOS_FORCEFILESYSTEM | FOS_NOCHANGEDIR;
    if (opts.pick_folders) {
        fos |= FOS_PICKFOLDERS | FOS_PATHMUSTEXIST;
    } else if (!is_save) {
        fos |= FOS_FILEMUSTEXIST;
    } else {
        fos |= FOS_OVERWRITEPROMPT;
    }
    if (opts.allow_multi_select and !is_save) fos |= FOS_ALLOWMULTISELECT;
    _ = dlg.vtbl.SetOptions(dlg, fos);

    if (opts.title) |t| {
        if (std.unicode.utf8ToUtf16LeAllocZ(gpa, t)) |wt| {
            defer gpa.free(wt);
            _ = dlg.vtbl.SetTitle(dlg, wt.ptr);
        } else |_| {}
    }
    if (opts.default_name) |dn| {
        if (std.unicode.utf8ToUtf16LeAllocZ(gpa, dn)) |wn| {
            defer gpa.free(wn);
            _ = dlg.vtbl.SetFileName(dlg, wn.ptr);
        } else |_| {}
    }
    if (opts.default_ext) |de| {
        if (std.unicode.utf8ToUtf16LeAllocZ(gpa, de)) |we| {
            defer gpa.free(we);
            _ = dlg.vtbl.SetDefaultExtension(dlg, we.ptr);
        } else |_| {}
    }
    if (opts.default_dir) |dd| {
        if (std.unicode.utf8ToUtf16LeAllocZ(gpa, dd)) |wd| {
            defer gpa.free(wd);
            var item: ?*anyopaque = null;
            if (com.succeeded(SHCreateItemFromParsingName(wd.ptr, null, &IID_IShellItem, &item)) and item != null) {
                const si: *IShellItem = @ptrCast(@alignCast(item.?));
                defer _ = @as(*com.IUnknown, @ptrCast(si)).release();
                _ = dlg.vtbl.SetFolder(dlg, si);
            }
        } else |_| {}
    }
    if (opts.filters.len > 0 and !opts.pick_folders) {
        const specs = gpa.alloc(COMDLG_FILTERSPEC, opts.filters.len) catch return;
        defer gpa.free(specs);
        const wbufs = gpa.alloc([:0]u16, opts.filters.len * 2) catch return;
        defer gpa.free(wbufs);
        var built: usize = 0;
        defer for (wbufs[0..built]) |b| gpa.free(b);
        for (opts.filters, 0..) |f, i| {
            const wn = std.unicode.utf8ToUtf16LeAllocZ(gpa, f.name) catch break;
            wbufs[built] = wn;
            built += 1;
            const wp = std.unicode.utf8ToUtf16LeAllocZ(gpa, f.pattern) catch break;
            wbufs[built] = wp;
            built += 1;
            specs[i] = .{ .pszName = wn.ptr, .pszSpec = wp.ptr };
        }
        if (built == opts.filters.len * 2) {
            _ = dlg.vtbl.SetFileTypes(dlg, @intCast(opts.filters.len), specs.ptr);
        }
    }
}

/// Opens a single-file picker dialog. Returns null when cancelled; caller frees returned slice.
pub fn openFile(gpa: Allocator, opts: FileDialogOptions) !?[]u8 {
    var single_opts = opts;
    single_opts.allow_multi_select = false;
    var raw: ?*anyopaque = null;
    if (com.failed(CoCreateInstance(&CLSID_FileOpenDialog, null, CLSCTX_INPROC_SERVER, &IID_IFileOpenDialog, &raw)) or raw == null) {
        return error.DialogUnavailable;
    }
    const dlg: *IFileDialog = @ptrCast(@alignCast(raw.?));
    defer _ = @as(*com.IUnknown, @ptrCast(dlg)).release();

    configureDialog(gpa, dlg, single_opts, false);
    const hr = dlg.vtbl.Show(dlg, opts.owner orelse app.window());
    if (com.failed(hr)) return null;

    var item: ?*IShellItem = null;
    if (com.failed(dlg.vtbl.GetResult(dlg, &item)) or item == null) return null;
    defer _ = @as(*com.IUnknown, @ptrCast(item.?)).release();
    return item.?.pathAlloc(gpa);
}

/// Opens a multi-file picker dialog. Caller frees with `freePaths`.
pub fn openFiles(gpa: Allocator, opts: FileDialogOptions) !?[][]u8 {
    var multi_opts = opts;
    multi_opts.allow_multi_select = true;
    var raw: ?*anyopaque = null;
    if (com.failed(CoCreateInstance(&CLSID_FileOpenDialog, null, CLSCTX_INPROC_SERVER, &IID_IFileOpenDialog, &raw)) or raw == null) {
        return error.DialogUnavailable;
    }
    const dlg: *IFileDialog = @ptrCast(@alignCast(raw.?));
    defer _ = @as(*com.IUnknown, @ptrCast(dlg)).release();

    configureDialog(gpa, dlg, multi_opts, false);
    const hr = dlg.vtbl.Show(dlg, opts.owner orelse app.window());
    if (com.failed(hr)) return null;

    var arr: ?*IShellItemArray = null;
    if (com.failed(dlg.vtbl.GetResults(dlg, &arr)) or arr == null) return null;
    defer _ = @as(*com.IUnknown, @ptrCast(arr.?)).release();

    var count: u32 = 0;
    if (com.failed(arr.?.vtbl.GetCount(arr.?, &count)) or count == 0) return null;

    var list: std.ArrayList([]u8) = .empty;
    errdefer {
        for (list.items) |s| gpa.free(s);
        list.deinit(gpa);
    }
    var i: u32 = 0;
    while (i < count) : (i += 1) {
        var item: ?*IShellItem = null;
        if (com.succeeded(arr.?.vtbl.GetItemAt(arr.?, i, &item)) and item != null) {
            defer _ = @as(*com.IUnknown, @ptrCast(item.?)).release();
            if (item.?.pathAlloc(gpa)) |p| {
                try list.append(gpa, p);
            }
        }
    }
    if (list.items.len == 0) {
        list.deinit(gpa);
        return null;
    }
    return try list.toOwnedSlice(gpa);
}

pub fn freePaths(gpa: Allocator, paths: [][]u8) void {
    for (paths) |p| gpa.free(p);
    gpa.free(paths);
}

pub fn pickFolder(gpa: Allocator, opts: FileDialogOptions) !?[]u8 {
    var fopts = opts;
    fopts.pick_folders = true;
    return openFile(gpa, fopts);
}

pub fn saveFile(gpa: Allocator, opts: FileDialogOptions) !?[]u8 {
    var raw: ?*anyopaque = null;
    if (com.failed(CoCreateInstance(&CLSID_FileSaveDialog, null, CLSCTX_INPROC_SERVER, &IID_IFileSaveDialog, &raw)) or raw == null) {
        return error.DialogUnavailable;
    }
    const dlg: *IFileDialog = @ptrCast(@alignCast(raw.?));
    defer _ = @as(*com.IUnknown, @ptrCast(dlg)).release();

    configureDialog(gpa, dlg, opts, true);
    const hr = dlg.vtbl.Show(dlg, opts.owner orelse app.window());
    if (com.failed(hr)) return null;

    var item: ?*IShellItem = null;
    if (com.failed(dlg.vtbl.GetResult(dlg, &item)) or item == null) return null;
    defer _ = @as(*com.IUnknown, @ptrCast(item.?)).release();
    return item.?.pathAlloc(gpa);
}

// ---- Native MessageBox & TaskDialog ----

pub const MessageIcon = enum { none, info, warning, err, question };
pub const MessageButtons = enum { ok, ok_cancel, yes_no, yes_no_cancel };
pub const MessageResult = enum { ok, cancel, yes, no };

pub const MessageBoxOptions = struct {
    owner: ?HWND = null,
    title: []const u8 = "MoonUI",
    text: []const u8,
    icon: MessageIcon = .info,
    buttons: MessageButtons = .ok,
};

const MB_OK: u32 = 0x00000000;
const MB_OKCANCEL: u32 = 0x00000001;
const MB_YESNOCANCEL: u32 = 0x00000003;
const MB_YESNO: u32 = 0x00000004;
const MB_ICONERROR: u32 = 0x00000010;
const MB_ICONQUESTION: u32 = 0x00000020;
const MB_ICONWARNING: u32 = 0x00000030;
const MB_ICONINFORMATION: u32 = 0x00000040;

const IDOK: i32 = 1;
const IDCANCEL: i32 = 2;
const IDYES: i32 = 6;
const IDNO: i32 = 7;

extern "user32" fn MessageBoxW(hwnd: ?HWND, text: [*:0]const u16, caption: [*:0]const u16, uType: u32) callconv(.winapi) i32;

pub fn messageBox(opts: MessageBoxOptions) MessageResult {
    var tbuf: [256]u16 = undefined;
    var bbuf: [2048]u16 = undefined;
    const wt = win32.utf8ToUtf16Z(&tbuf, opts.title);
    const wb = win32.utf8ToUtf16Z(&bbuf, opts.text);

    var flags: u32 = switch (opts.buttons) {
        .ok => MB_OK,
        .ok_cancel => MB_OKCANCEL,
        .yes_no => MB_YESNO,
        .yes_no_cancel => MB_YESNOCANCEL,
    };
    flags |= switch (opts.icon) {
        .none => 0,
        .info => MB_ICONINFORMATION,
        .warning => MB_ICONWARNING,
        .err => MB_ICONERROR,
        .question => MB_ICONQUESTION,
    };

    const r = MessageBoxW(opts.owner orelse app.window(), wb.ptr, wt.ptr, flags);
    return switch (r) {
        IDOK => .ok,
        IDYES => .yes,
        IDNO => .no,
        else => .cancel,
    };
}

pub fn confirm(title: []const u8, body: []const u8) bool {
    return messageBox(.{ .title = title, .text = body, .icon = .question, .buttons = .yes_no }) == .yes;
}

pub const TaskButton = struct {
    id: i32,
    label: []const u8,
};

pub const TaskDialogOptions = struct {
    owner: ?HWND = null,
    title: []const u8 = "MoonUI",
    instruction: []const u8,
    content: []const u8 = "",
    icon: MessageIcon = .info,
    buttons: []const TaskButton = &.{},
    verification_text: ?[]const u8 = null,
    allow_cancel: bool = true,
};

pub const TaskDialogResult = struct {
    button_id: i32 = 0,
    verified: bool = false,
};

const TASKDIALOG_BUTTON = extern struct {
    nButtonID: i32,
    pszButtonText: [*:0]const u16,
};

const TDF_ALLOW_DIALOG_CANCELLATION: u32 = 0x0008;
const TD_WARNING_ICON: usize = @bitCast(@as(isize, -1));
const TD_ERROR_ICON: usize = @bitCast(@as(isize, -2));
const TD_INFORMATION_ICON: usize = @bitCast(@as(isize, -3));
const TD_SHIELD_ICON: usize = @bitCast(@as(isize, -4));

const TASKDIALOGCONFIG = extern struct {
    cbSize: u32 = @sizeOf(TASKDIALOGCONFIG),
    hwndParent: ?HWND = null,
    hInstance: ?win32.HINSTANCE = null,
    dwFlags: u32 = 0,
    dwCommonButtons: u32 = 0,
    pszWindowTitle: ?[*:0]const u16 = null,
    mainIcon: usize = 0,
    pszMainInstruction: ?[*:0]const u16 = null,
    pszContent: ?[*:0]const u16 = null,
    cButtons: u32 = 0,
    pButtons: ?[*]const TASKDIALOG_BUTTON = null,
    nDefaultButton: i32 = 0,
    cRadioButtons: u32 = 0,
    pRadioButtons: ?*const anyopaque = null,
    nDefaultRadioButton: i32 = 0,
    pszVerificationText: ?[*:0]const u16 = null,
    pszExpandedInformation: ?[*:0]const u16 = null,
    pszExpandedControlText: ?[*:0]const u16 = null,
    pszCollapsedControlText: ?[*:0]const u16 = null,
    footerIcon: usize = 0,
    pszFooter: ?[*:0]const u16 = null,
    pfCallback: ?*const anyopaque = null,
    lpCallbackData: isize = 0,
    cxWidth: u32 = 0,
};

extern "comctl32" fn TaskDialogIndirect(
    pTaskConfig: *const TASKDIALOGCONFIG,
    pnButton: ?*i32,
    pnRadioButton: ?*i32,
    pfVerificationFlagChecked: ?*win32.BOOL,
) callconv(.winapi) HRESULT;

/// Shows a modern Windows TaskDialog with custom buttons and optional verification checkbox.
/// Falls back to `messageBox` if Common Controls v6 manifest is not present.
pub fn taskDialog(gpa: Allocator, opts: TaskDialogOptions) TaskDialogResult {
    const wt = std.unicode.utf8ToUtf16LeAllocZ(gpa, opts.title) catch return .{};
    defer gpa.free(wt);
    const wi = std.unicode.utf8ToUtf16LeAllocZ(gpa, opts.instruction) catch return .{};
    defer gpa.free(wi);
    const wc = std.unicode.utf8ToUtf16LeAllocZ(gpa, opts.content) catch return .{};
    defer gpa.free(wc);

    var wver: ?[:0]u16 = null;
    if (opts.verification_text) |vt| {
        wver = std.unicode.utf8ToUtf16LeAllocZ(gpa, vt) catch null;
    }
    defer if (wver) |v| gpa.free(v);

    var btns = gpa.alloc(TASKDIALOG_BUTTON, opts.buttons.len) catch return .{};
    defer gpa.free(btns);
    var btn_strs = gpa.alloc([:0]u16, opts.buttons.len) catch return .{};
    defer gpa.free(btn_strs);
    var built: usize = 0;
    defer for (btn_strs[0..built]) |s| gpa.free(s);
    for (opts.buttons, 0..) |b, i| {
        const ws = std.unicode.utf8ToUtf16LeAllocZ(gpa, b.label) catch break;
        btn_strs[built] = ws;
        built += 1;
        btns[i] = .{ .nButtonID = b.id, .pszButtonText = ws.ptr };
    }

    var cfg: TASKDIALOGCONFIG = .{
        .hwndParent = opts.owner orelse app.window(),
        .dwFlags = if (opts.allow_cancel) TDF_ALLOW_DIALOG_CANCELLATION else 0,
        .dwCommonButtons = if (built == 0) 1 else 0, // TDCBF_OK_BUTTON
        .pszWindowTitle = wt.ptr,
        .mainIcon = switch (opts.icon) {
            .none => 0,
            .info => TD_INFORMATION_ICON,
            .warning => TD_WARNING_ICON,
            .err => TD_ERROR_ICON,
            .question => TD_SHIELD_ICON,
        },
        .pszMainInstruction = wi.ptr,
        .pszContent = if (opts.content.len > 0) wc.ptr else null,
        .cButtons = @intCast(built),
        .pButtons = if (built > 0) btns.ptr else null,
        .pszVerificationText = if (wver) |v| v.ptr else null,
    };

    var out_btn: i32 = 0;
    var out_ver: win32.BOOL = 0;
    const hr = TaskDialogIndirect(&cfg, &out_btn, null, &out_ver);
    if (com.failed(hr)) {
        // Fallback when comctl32 v6 manifest is absent
        const r = messageBox(.{
            .owner = opts.owner,
            .title = opts.title,
            .text = opts.instruction,
            .icon = opts.icon,
            .buttons = if (opts.buttons.len > 1) .yes_no else .ok,
        });
        return .{ .button_id = switch (r) {
            .yes, .ok => if (opts.buttons.len > 0) opts.buttons[0].id else IDOK,
            .no => if (opts.buttons.len > 1) opts.buttons[1].id else IDNO,
            .cancel => IDCANCEL,
        } };
    }
    return .{ .button_id = out_btn, .verified = out_ver != 0 };
}
