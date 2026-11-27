//! Windows Shell & File System utilities: KnownFolders, Explorer reveal,
//! Recycle Bin deletion, file association registration, and Win32 directory listing.
const std = @import("std");
const com = @import("../win32/com.zig");
const win32 = @import("../win32/win32.zig");
const shell = @import("../shell.zig");

const Allocator = std.mem.Allocator;
const GUID = com.GUID;
const HRESULT = com.HRESULT;

pub const KnownFolder = enum {
    desktop,
    documents,
    downloads,
    pictures,
    music,
    videos,
    roaming_app_data,
    local_app_data,
    program_data,
    user_profile,
    temp,

    fn guid(self: KnownFolder) GUID {
        return switch (self) {
            .desktop => GUID.init(0xB4BFCC3A, 0xDB2C, 0x424C, .{ 0xB0, 0x29, 0x7F, 0xE9, 0x9A, 0x87, 0xC6, 0x41 }),
            .documents => GUID.init(0xFDD39AD0, 0x238F, 0x46AF, .{ 0xAD, 0xB4, 0x6C, 0x85, 0x48, 0x03, 0x69, 0xC7 }),
            .downloads => GUID.init(0x374DE290, 0x123F, 0x4565, .{ 0x91, 0x64, 0x39, 0xC4, 0x92, 0x5E, 0x46, 0x7B }),
            .pictures => GUID.init(0x33E28130, 0x4E1E, 0x4676, .{ 0x83, 0x5A, 0x98, 0x39, 0x5C, 0x3B, 0xC3, 0xBB }),
            .music => GUID.init(0x4BD8D571, 0x6D19, 0x48D3, .{ 0xBE, 0x97, 0x42, 0x22, 0x20, 0x08, 0x0E, 0x43 }),
            .videos => GUID.init(0x18989B1D, 0x99B5, 0x455B, .{ 0x84, 0x1C, 0xAB, 0x7C, 0x74, 0xE4, 0xDD, 0xFC }),
            .roaming_app_data => GUID.init(0x3EB685DB, 0x65F9, 0x4CF6, .{ 0xA0, 0x3A, 0xE3, 0xEF, 0x65, 0x72, 0x9F, 0x3D }),
            .local_app_data => GUID.init(0xF1B32785, 0x6FBA, 0x4FCF, .{ 0x9D, 0x55, 0x7B, 0x8E, 0x7F, 0x15, 0x70, 0x91 }),
            .program_data => GUID.init(0x62AB5D82, 0xFDC1, 0x4DC3, .{ 0xA9, 0xDD, 0x07, 0x0D, 0x1D, 0x49, 0x5D, 0x97 }),
            .user_profile => GUID.init(0x5E6C858F, 0x0E22, 0x4760, .{ 0x9A, 0xFE, 0xEA, 0x33, 0x17, 0xB6, 0x71, 0x73 }),
            .temp => unreachable,
        };
    }
};

extern "shell32" fn SHGetKnownFolderPath(rfid: *const GUID, dwFlags: u32, hToken: ?win32.HANDLE, ppszPath: *?[*:0]u16) callconv(.winapi) HRESULT;
extern "shell32" fn ILCreateFromPathW(pszPath: [*:0]const u16) callconv(.winapi) ?*anyopaque;
extern "shell32" fn ILFree(pidl: ?*anyopaque) callconv(.winapi) void;
extern "shell32" fn SHOpenFolderAndSelectItems(pidlFolder: *anyopaque, cidl: u32, apidl: ?[*]const *anyopaque, dwFlags: u32) callconv(.winapi) HRESULT;
extern "shell32" fn SHFileOperationW(lpFileOp: *SHFILEOPSTRUCTW) callconv(.winapi) i32;
extern "ole32" fn CoTaskMemFree(pv: ?*anyopaque) callconv(.winapi) void;
extern "kernel32" fn GetTempPathW(nBufferLength: u32, lpBuffer: [*]u16) callconv(.winapi) u32;
extern "kernel32" fn CreateDirectoryW(lpPathName: [*:0]const u16, lpSecurityAttributes: ?*anyopaque) callconv(.winapi) win32.BOOL;
extern "kernel32" fn GetModuleFileNameW(hModule: ?win32.HMODULE, lpFilename: [*]u16, nSize: u32) callconv(.winapi) u32;

const FO_DELETE: u32 = 0x0003;
const FOF_SILENT: u16 = 0x0004;
const FOF_NOCONFIRMATION: u16 = 0x0010;
const FOF_ALLOWUNDO: u16 = 0x0040;
const FOF_NOERRORUI: u16 = 0x0400;

const SHFILEOPSTRUCTW = extern struct {
    hwnd: ?win32.HWND = null,
    wFunc: u32,
    pFrom: [*:0]const u16,
    pTo: ?[*:0]const u16 = null,
    fFlags: u16,
    fAnyOperationsAborted: win32.BOOL = 0,
    hNameMappings: ?*anyopaque = null,
    lpszProgressTitle: ?[*:0]const u16 = null,
};

pub fn knownFolder(gpa: Allocator, folder: KnownFolder) ![]u8 {
    if (folder == .temp) {
        var buf: [512]u16 = undefined;
        const n = GetTempPathW(buf.len, &buf);
        if (n == 0 or n >= buf.len) return error.PathNotFound;
        var out_n = n;
        if (out_n > 1 and (buf[out_n - 1] == '\\' or buf[out_n - 1] == '/')) out_n -= 1;
        return try std.unicode.utf16LeToUtf8Alloc(gpa, buf[0..out_n]);
    }
    const id = folder.guid();
    var wptr: ?[*:0]u16 = null;
    if (com.failed(SHGetKnownFolderPath(&id, 0, null, &wptr)) or wptr == null) {
        return error.PathNotFound;
    }
    defer CoTaskMemFree(wptr);
    return try std.unicode.utf16LeToUtf8Alloc(gpa, std.mem.span(wptr.?));
}

/// Ensures `%APPDATA%\<app_name>` exists and returns its UTF-8 path (caller frees).
pub fn appDataDir(gpa: Allocator, app_name: []const u8) ![]u8 {
    const base = try knownFolder(gpa, .roaming_app_data);
    defer gpa.free(base);
    const full = try std.fmt.allocPrint(gpa, "{s}\\{s}", .{ base, app_name });
    errdefer gpa.free(full);
    ensureDir(gpa, full);
    return full;
}

pub fn ensureDir(gpa: Allocator, dir_path: []const u8) void {
    const w = std.unicode.utf8ToUtf16LeAllocZ(gpa, dir_path) catch return;
    defer gpa.free(w);
    _ = CreateDirectoryW(w.ptr, null);
}

/// Opens Explorer and highlights `path`.
pub fn revealInExplorer(path: []const u8) bool {
    var wbuf: [1024]u16 = undefined;
    const wpath = win32.utf8ToUtf16Z(&wbuf, path);
    const pidl = ILCreateFromPathW(wpath.ptr) orelse return false;
    defer ILFree(pidl);
    return com.succeeded(SHOpenFolderAndSelectItems(pidl, 0, null, 0));
}

pub fn shellVerb(verb: []const u8, path: []const u8, params: ?[]const u8) bool {
    var vbuf: [32]u16 = undefined;
    var pbuf: [1024]u16 = undefined;
    var parbuf: [1024]u16 = undefined;
    const wv = win32.utf8ToUtf16Z(&vbuf, verb);
    const wp = win32.utf8ToUtf16Z(&pbuf, path);
    const wpar: ?[*:0]const u16 = if (params) |pr| win32.utf8ToUtf16Z(&parbuf, pr).ptr else null;
    return win32.ShellExecuteW(null, wv.ptr, wp.ptr, wpar, null, win32.SW_SHOWNORMAL) > 32;
}

pub fn openPath(path: []const u8) bool {
    return shellVerb("open", path, null);
}

pub fn openFolder(path: []const u8) bool {
    return shellVerb("explore", path, null);
}

/// Sends a file or folder to the Windows Recycle Bin.
pub fn moveToRecycleBin(path: []const u8) bool {
    var wbuf: [1026]u16 = @splat(0);
    const n = std.unicode.utf8ToUtf16Le(wbuf[0 .. wbuf.len - 2], path) catch return false;
    wbuf[n] = 0;
    wbuf[n + 1] = 0; // Double-NUL required by SHFileOperationW
    var op: SHFILEOPSTRUCTW = .{
        .wFunc = FO_DELETE,
        .pFrom = @ptrCast(&wbuf),
        .fFlags = FOF_ALLOWUNDO | FOF_NOCONFIRMATION | FOF_SILENT | FOF_NOERRORUI,
    };
    return SHFileOperationW(&op) == 0 and op.fAnyOperationsAborted == 0;
}

/// Registers a per-user file extension association (e.g. ".moon", "MoonUI.Doc", "MoonUI Document").
pub fn registerFileAssociation(ext: []const u8, prog_id: []const u8, description: []const u8) bool {
    var exe_w: [1024]u16 = undefined;
    const n = GetModuleFileNameW(null, &exe_w, exe_w.len);
    if (n == 0 or n >= exe_w.len) return false;
    var exe: [3072]u8 = undefined;
    const exe_len = std.unicode.utf16LeToUtf8(&exe, exe_w[0..n]) catch return false;

    var ext_key_buf: [128]u8 = undefined;
    const ext_key = std.fmt.bufPrint(&ext_key_buf, "Software\\Classes\\{s}", .{ext}) catch return false;
    var prog_key_buf: [192]u8 = undefined;
    const prog_key = std.fmt.bufPrint(&prog_key_buf, "Software\\Classes\\{s}", .{prog_id}) catch return false;
    var cmd_key_buf: [256]u8 = undefined;
    const cmd_key = std.fmt.bufPrint(&cmd_key_buf, "{s}\\shell\\open\\command", .{prog_key}) catch return false;
    var cmd_buf: [3200]u8 = undefined;
    const cmd = std.fmt.bufPrint(&cmd_buf, "\"{s}\" \"%1\"", .{exe[0..exe_len]}) catch return false;

    return shell.setUserString(ext_key, "", prog_id) and
        shell.setUserString(prog_key, "", description) and
        shell.setUserString(cmd_key, "", cmd);
}

// ---- Win32 Directory Listing ----

pub const DirEntry = struct {
    name: []u8,
    is_dir: bool,
    size: u64,
};

const FILETIME = extern struct { dwLowDateTime: u32, dwHighDateTime: u32 };
const WIN32_FIND_DATAW = extern struct {
    dwFileAttributes: u32,
    ftCreationTime: FILETIME,
    ftLastAccessTime: FILETIME,
    ftLastWriteTime: FILETIME,
    nFileSizeHigh: u32,
    nFileSizeLow: u32,
    dwReserved0: u32,
    dwReserved1: u32,
    cFileName: [260]u16,
    cAlternateFileName: [14]u16,
};
const FILE_ATTRIBUTE_DIRECTORY: u32 = 0x10;
const INVALID_HANDLE: usize = std.math.maxInt(usize);

extern "kernel32" fn FindFirstFileW(lpFileName: [*:0]const u16, lpFindFileData: *WIN32_FIND_DATAW) callconv(.winapi) usize;
extern "kernel32" fn FindNextFileW(hFindFile: usize, lpFindFileData: *WIN32_FIND_DATAW) callconv(.winapi) win32.BOOL;
extern "kernel32" fn FindClose(hFindFile: usize) callconv(.winapi) win32.BOOL;

/// Lists files and subdirectories of `dir_path`, sorted folders-first alphabetically.
/// Caller frees with `freeDirEntries`.
pub fn listDir(gpa: Allocator, dir_path: []const u8) ![]DirEntry {
    const pattern = try std.fmt.allocPrint(gpa, "{s}\\*", .{dir_path});
    defer gpa.free(pattern);
    const wpat = try std.unicode.utf8ToUtf16LeAllocZ(gpa, pattern);
    defer gpa.free(wpat);

    var fd: WIN32_FIND_DATAW = undefined;
    const h = FindFirstFileW(wpat.ptr, &fd);
    if (h == INVALID_HANDLE) return try gpa.alloc(DirEntry, 0);
    defer _ = FindClose(h);

    var list: std.ArrayList(DirEntry) = .empty;
    errdefer {
        for (list.items) |e| gpa.free(e.name);
        list.deinit(gpa);
    }

    while (true) {
        var len: usize = 0;
        while (len < fd.cFileName.len and fd.cFileName[len] != 0) : (len += 1) {}
        const name_utf8 = try std.unicode.utf16LeToUtf8Alloc(gpa, fd.cFileName[0..len]);
        if (std.mem.eql(u8, name_utf8, ".") or std.mem.eql(u8, name_utf8, "..")) {
            gpa.free(name_utf8);
        } else {
            const is_dir = (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0;
            const sz = (@as(u64, fd.nFileSizeHigh) << 32) | fd.nFileSizeLow;
            try list.append(gpa, .{ .name = name_utf8, .is_dir = is_dir, .size = sz });
        }
        if (FindNextFileW(h, &fd) == 0) break;
    }

    const slice = try list.toOwnedSlice(gpa);
    std.mem.sort(DirEntry, slice, {}, struct {
        fn lessThan(_: void, a: DirEntry, b: DirEntry) bool {
            if (a.is_dir != b.is_dir) return a.is_dir;
            return std.ascii.lessThanIgnoreCase(a.name, b.name);
        }
    }.lessThan);
    return slice;
}

pub fn freeDirEntries(gpa: Allocator, entries: []DirEntry) void {
    for (entries) |e| gpa.free(e.name);
    gpa.free(entries);
}

test "knownFolder temp & desktop" {
    const gpa = std.testing.allocator;
    const tmp = try knownFolder(gpa, .temp);
    defer gpa.free(tmp);
    try std.testing.expect(tmp.len > 0);
    const entries = try listDir(gpa, tmp);
    defer freeDirEntries(gpa, entries);
}
