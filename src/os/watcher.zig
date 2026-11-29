//! Background recursive directory watcher using Win32 ReadDirectoryChangesW
//! with overlapped I/O and automatic UI-loop wakeups.
const std = @import("std");
const win32 = @import("../win32/win32.zig");
const app = @import("../app.zig");

const Allocator = std.mem.Allocator;

pub const WatchKind = enum { added, removed, modified, renamed_old, renamed_new };

pub const WatchEvent = struct {
    kind: WatchKind,
    path: []u8,
};

const FILE_LIST_DIRECTORY: u32 = 0x0001;
const FILE_SHARE_READ: u32 = 0x0001;
const FILE_SHARE_WRITE: u32 = 0x0002;
const FILE_SHARE_DELETE: u32 = 0x0004;
const OPEN_EXISTING: u32 = 3;
const FILE_FLAG_BACKUP_SEMANTICS: u32 = 0x02000000;
const FILE_FLAG_OVERLAPPED: u32 = 0x40000000;
const FILE_NOTIFY_CHANGE_FILE_NAME: u32 = 0x0001;
const FILE_NOTIFY_CHANGE_DIR_NAME: u32 = 0x0002;
const FILE_NOTIFY_CHANGE_SIZE: u32 = 0x0008;
const FILE_NOTIFY_CHANGE_LAST_WRITE: u32 = 0x0010;
const WAIT_OBJECT_0: u32 = 0;
const INFINITE: u32 = 0xFFFFFFFF;
const INVALID_HANDLE: usize = std.math.maxInt(usize);

const OVERLAPPED = extern struct {
    Internal: usize = 0,
    InternalHigh: usize = 0,
    Offset: u32 = 0,
    OffsetHigh: u32 = 0,
    hEvent: ?win32.HANDLE = null,
};

const FILE_NOTIFY_INFORMATION = extern struct {
    NextEntryOffset: u32,
    Action: u32,
    FileNameLength: u32,
    // followed by UTF-16LE FileName[FileNameLength / 2]
};

extern "kernel32" fn CreateFileW(name: [*:0]const u16, access: u32, share: u32, sa: ?*anyopaque, disp: u32, flags: u32, tmpl: ?win32.HANDLE) callconv(.winapi) usize;
extern "kernel32" fn CloseHandle(h: win32.HANDLE) callconv(.winapi) win32.BOOL;
extern "kernel32" fn CreateEventW(sa: ?*anyopaque, manual_reset: win32.BOOL, initial: win32.BOOL, name: ?[*:0]const u16) callconv(.winapi) ?win32.HANDLE;
extern "kernel32" fn SetEvent(hEvent: win32.HANDLE) callconv(.winapi) win32.BOOL;
extern "kernel32" fn ResetEvent(hEvent: win32.HANDLE) callconv(.winapi) win32.BOOL;
extern "kernel32" fn WaitForMultipleObjects(nCount: u32, lpHandles: [*]const win32.HANDLE, bWaitAll: win32.BOOL, dwMilliseconds: u32) callconv(.winapi) u32;
extern "kernel32" fn CancelIoEx(hFile: win32.HANDLE, lpOverlapped: ?*OVERLAPPED) callconv(.winapi) win32.BOOL;
extern "kernel32" fn GetOverlappedResult(hFile: win32.HANDLE, lpOverlapped: *OVERLAPPED, lpNumberOfBytesTransferred: *u32, bWait: win32.BOOL) callconv(.winapi) win32.BOOL;
extern "kernel32" fn ReadDirectoryChangesW(
    hDirectory: win32.HANDLE,
    lpBuffer: *anyopaque,
    nBufferLength: u32,
    bWatchSubtree: win32.BOOL,
    dwNotifyFilter: u32,
    lpBytesReturned: ?*u32,
    lpOverlapped: ?*OVERLAPPED,
    lpCompletionRoutine: ?*const anyopaque,
) callconv(.winapi) win32.BOOL;

pub const FileWatcher = struct {
    allocator: Allocator,
    dir_handle: win32.HANDLE,
    stop_event: win32.HANDLE,
    io_event: win32.HANDLE,
    recursive: bool,
    thread: ?std.Thread = null,
    /// Signalled once the first directory read is pending.
    ready_event: win32.HANDLE,
    mutex: win32.SRWLOCK = .{},
    queue: std.ArrayList(WatchEvent) = .empty,

    pub fn start(gpa: Allocator, dir_path: []const u8, recursive: bool) !*FileWatcher {
        const wpath = try std.unicode.utf8ToUtf16LeAllocZ(gpa, dir_path);
        defer gpa.free(wpath);

        const raw_dir = CreateFileW(
            wpath.ptr,
            FILE_LIST_DIRECTORY,
            FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
            null,
            OPEN_EXISTING,
            FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OVERLAPPED,
            null,
        );
        if (raw_dir == INVALID_HANDLE) return error.OpenDirFailed;
        const dir_h: win32.HANDLE = @ptrFromInt(raw_dir);
        errdefer _ = CloseHandle(dir_h);

        const stop_ev = CreateEventW(null, 1, 0, null) orelse return error.EventCreateFailed;
        errdefer _ = CloseHandle(stop_ev);
        const io_ev = CreateEventW(null, 1, 0, null) orelse return error.EventCreateFailed;
        errdefer _ = CloseHandle(io_ev);

        const ready_ev = CreateEventW(null, 1, 0, null) orelse return error.EventCreateFailed;
        errdefer _ = CloseHandle(ready_ev);

        const self = try gpa.create(FileWatcher);
        errdefer gpa.destroy(self);

        self.* = .{
            .allocator = gpa,
            .dir_handle = dir_h,
            .stop_event = stop_ev,
            .io_event = io_ev,
            .recursive = recursive,
            .ready_event = ready_ev,
        };
        self.thread = try std.Thread.spawn(.{}, workerMain, .{self});
        // Changes made before the first read is issued are not reported, so do
        // not return until it is pending.
        const ready = [1]win32.HANDLE{ready_ev};
        _ = WaitForMultipleObjects(1, &ready, 0, INFINITE);
        return self;
    }

    pub fn stop(self: *FileWatcher) void {
        _ = SetEvent(self.stop_event);
        if (self.thread) |t| {
            t.join();
            self.thread = null;
        }
        _ = CloseHandle(self.io_event);
        _ = CloseHandle(self.stop_event);
        _ = CloseHandle(self.ready_event);
        _ = CloseHandle(self.dir_handle);

        self.mutex.lock();
        for (self.queue.items) |ev| self.allocator.free(ev.path);
        self.queue.deinit(self.allocator);
        self.mutex.unlock();

        self.allocator.destroy(self);
    }

    /// Drains pending watch events (caller frees returned slice via `freeEvents`).
    pub fn poll(self: *FileWatcher) []WatchEvent {
        self.mutex.lock();
        defer self.mutex.unlock();
        if (self.queue.items.len == 0) return &.{};
        return self.queue.toOwnedSlice(self.allocator) catch &.{};
    }

    pub fn freeEvents(self: *FileWatcher, events: []WatchEvent) void {
        if (events.len == 0) return;
        for (events) |ev| self.allocator.free(ev.path);
        self.allocator.free(events);
    }

    fn workerMain(self: *FileWatcher) void {
        var buf: [16384]u8 align(@alignOf(FILE_NOTIFY_INFORMATION)) = undefined;
        const handles = [2]win32.HANDLE{ self.stop_event, self.io_event };
        const filter = FILE_NOTIFY_CHANGE_FILE_NAME | FILE_NOTIFY_CHANGE_DIR_NAME | FILE_NOTIFY_CHANGE_SIZE | FILE_NOTIFY_CHANGE_LAST_WRITE;

        while (true) {
            _ = ResetEvent(self.io_event);
            var ov: OVERLAPPED = .{ .hEvent = self.io_event };
            const ok = ReadDirectoryChangesW(
                self.dir_handle,
                &buf,
                buf.len,
                if (self.recursive) 1 else 0,
                filter,
                null,
                &ov,
                null,
            );
            _ = SetEvent(self.ready_event);
            if (ok == 0) break;

            const wait = WaitForMultipleObjects(2, &handles, 0, INFINITE);
            var bytes: u32 = 0;
            if (wait != WAIT_OBJECT_0 + 1) {
                // Cancellation is asynchronous. Keep the buffer and OVERLAPPED
                // alive until Windows completes this request, even on shutdown.
                _ = CancelIoEx(self.dir_handle, &ov);
                _ = GetOverlappedResult(self.dir_handle, &ov, &bytes, 1);
                break;
            }
            if (GetOverlappedResult(self.dir_handle, &ov, &bytes, 0) == 0 or bytes == 0) continue;

            var offset: usize = 0;
            var pushed_any = false;
            while (offset < bytes) {
                const info: *const FILE_NOTIFY_INFORMATION = @ptrCast(@alignCast(&buf[offset]));
                const char_count = info.FileNameLength / 2;
                const name_ptr: [*]const u16 = @ptrCast(@alignCast(&buf[offset + @sizeOf(FILE_NOTIFY_INFORMATION)]));
                const kind: WatchKind = switch (info.Action) {
                    1 => .added,
                    2 => .removed,
                    3 => .modified,
                    4 => .renamed_old,
                    5 => .renamed_new,
                    else => .modified,
                };
                if (std.unicode.utf16LeToUtf8Alloc(self.allocator, name_ptr[0..char_count])) |u8path| {
                    self.mutex.lock();
                    self.queue.append(self.allocator, .{ .kind = kind, .path = u8path }) catch self.allocator.free(u8path);
                    self.mutex.unlock();
                    pushed_any = true;
                } else |_| {}

                if (info.NextEntryOffset == 0) break;
                offset += info.NextEntryOffset;
            }
            if (pushed_any) app.wake();
        }
    }
};

extern "kernel32" fn CreateDirectoryW(lpPathName: [*:0]const u16, lpSecurityAttributes: ?*anyopaque) callconv(.winapi) win32.BOOL;
extern "kernel32" fn RemoveDirectoryW(lpPathName: [*:0]const u16) callconv(.winapi) win32.BOOL;
extern "kernel32" fn DeleteFileW(lpFileName: [*:0]const u16) callconv(.winapi) win32.BOOL;
extern "kernel32" fn WriteFile(hFile: win32.HANDLE, lpBuffer: [*]const u8, nBytes: u32, written: *u32, ov: ?*anyopaque) callconv(.winapi) win32.BOOL;
extern "kernel32" fn Sleep(ms: u32) callconv(.winapi) void;

test "FileWatcher detects file creation" {
    const gpa = std.testing.allocator;
    const fs = @import("fs.zig");
    const tmp = try fs.knownFolder(gpa, .temp);
    defer gpa.free(tmp);

    var seed: u64 = 0;
    _ = win32.QueryPerformanceCounter(@ptrCast(&seed));
    const watch_dir = try std.fmt.allocPrint(gpa, "{s}\\moonui_watch_{x}", .{ tmp, seed });
    defer gpa.free(watch_dir);
    const wdir = try std.unicode.utf8ToUtf16LeAllocZ(gpa, watch_dir);
    defer gpa.free(wdir);
    _ = CreateDirectoryW(wdir.ptr, null);
    defer _ = RemoveDirectoryW(wdir.ptr);

    const w = try FileWatcher.start(gpa, watch_dir, false);
    defer w.stop();

    const file_path = try std.fmt.allocPrint(gpa, "{s}\\hello.txt", .{watch_dir});
    defer gpa.free(file_path);
    const wfile = try std.unicode.utf8ToUtf16LeAllocZ(gpa, file_path);
    defer gpa.free(wfile);

    const fh = CreateFileW(wfile.ptr, 0x40000000, 0, null, 2, 0x80, null);
    try std.testing.expect(fh != INVALID_HANDLE);
    var wr: u32 = 0;
    _ = WriteFile(@ptrFromInt(fh), "hi", 2, &wr, null);
    _ = CloseHandle(@ptrFromInt(fh));
    defer _ = DeleteFileW(wfile.ptr);

    var seen = false;
    var tries: usize = 0;
    while (tries < 20) : (tries += 1) {
        const evs = w.poll();
        if (evs.len > 0) {
            for (evs) |ev| {
                if (std.mem.eql(u8, ev.path, "hello.txt")) seen = true;
            }
            w.freeEvents(evs);
            if (seen) break;
        }
        Sleep(15);
    }
    try std.testing.expect(seen);
}
