//! Persistent JSON settings store & multi-monitor-safe window placement persistence.
const std = @import("std");
const win32 = @import("../win32/win32.zig");
const app = @import("../app.zig");
const monitor = @import("../monitor.zig");
const fs = @import("fs.zig");

const Allocator = std.mem.Allocator;

pub const ConfigValue = union(enum) {
    boolean: bool,
    integer: i64,
    float: f64,
    string: []u8,
};

const GENERIC_READ: u32 = 0x80000000;
const GENERIC_WRITE: u32 = 0x40000000;
const FILE_SHARE_READ: u32 = 0x1;
const OPEN_EXISTING: u32 = 3;
const CREATE_ALWAYS: u32 = 2;
const FILE_ATTRIBUTE_NORMAL: u32 = 0x80;
const MOVEFILE_REPLACE_EXISTING: u32 = 0x1;
const INVALID_HANDLE: usize = std.math.maxInt(usize);

extern "kernel32" fn CreateFileW(name: [*:0]const u16, access: u32, share: u32, sa: ?*anyopaque, disp: u32, flags: u32, tmpl: ?win32.HANDLE) callconv(.winapi) usize;
extern "kernel32" fn ReadFile(h: win32.HANDLE, buf: [*]u8, len: u32, read: *u32, ov: ?*anyopaque) callconv(.winapi) win32.BOOL;
extern "kernel32" fn WriteFile(h: win32.HANDLE, buf: [*]const u8, len: u32, written: *u32, ov: ?*anyopaque) callconv(.winapi) win32.BOOL;
extern "kernel32" fn GetFileSizeEx(h: win32.HANDLE, size: *i64) callconv(.winapi) win32.BOOL;
extern "kernel32" fn CloseHandle(h: win32.HANDLE) callconv(.winapi) win32.BOOL;
extern "kernel32" fn MoveFileExW(existing: [*:0]const u16, new: [*:0]const u16, flags: u32) callconv(.winapi) win32.BOOL;

pub const ConfigStore = struct {
    allocator: Allocator,
    path: []u8,
    map: std.StringHashMap(ConfigValue),

    /// Opens or initializes a JSON config at `%APPDATA%\<app_name>\settings.json`.
    pub fn openApp(gpa: Allocator, app_name: []const u8) !ConfigStore {
        const dir = try fs.appDataDir(gpa, app_name);
        defer gpa.free(dir);
        const path = try std.fmt.allocPrint(gpa, "{s}\\settings.json", .{dir});
        errdefer gpa.free(path);
        return openPath(gpa, path);
    }

    pub fn openPath(gpa: Allocator, path_owned: []const u8) !ConfigStore {
        const p_copy = try gpa.dupe(u8, path_owned);
        var store: ConfigStore = .{
            .allocator = gpa,
            .path = p_copy,
            .map = std.StringHashMap(ConfigValue).init(gpa),
        };
        errdefer store.deinit();
        store.load();
        return store;
    }

    pub fn deinit(self: *ConfigStore) void {
        var it = self.map.iterator();
        while (it.next()) |kv| {
            self.allocator.free(kv.key_ptr.*);
            if (kv.value_ptr.* == .string) self.allocator.free(kv.value_ptr.string);
        }
        self.map.deinit();
        self.allocator.free(self.path);
    }

    pub fn setBool(self: *ConfigStore, key: []const u8, v: bool) !void {
        try self.putValue(key, .{ .boolean = v });
    }
    pub fn setInt(self: *ConfigStore, key: []const u8, v: i64) !void {
        try self.putValue(key, .{ .integer = v });
    }
    pub fn setFloat(self: *ConfigStore, key: []const u8, v: f64) !void {
        try self.putValue(key, .{ .float = v });
    }
    pub fn setString(self: *ConfigStore, key: []const u8, v: []const u8) !void {
        const copy = try self.allocator.dupe(u8, v);
        errdefer self.allocator.free(copy);
        try self.putValue(key, .{ .string = copy });
    }

    fn putValue(self: *ConfigStore, key: []const u8, val: ConfigValue) !void {
        if (self.map.getPtr(key)) |existing| {
            if (existing.* == .string) self.allocator.free(existing.string);
            existing.* = val;
            return;
        }
        const k_copy = try self.allocator.dupe(u8, key);
        errdefer self.allocator.free(k_copy);
        try self.map.put(k_copy, val);
    }

    pub fn getBool(self: *const ConfigStore, key: []const u8, default: bool) bool {
        if (self.map.get(key)) |v| if (v == .boolean) return v.boolean;
        return default;
    }

    pub fn getInt(self: *const ConfigStore, key: []const u8, default: i64) i64 {
        if (self.map.get(key)) |v| switch (v) {
            .integer => |i| return i,
            .float => |f| return @intFromFloat(f),
            else => {},
        };
        return default;
    }

    pub fn getFloat(self: *const ConfigStore, key: []const u8, default: f64) f64 {
        if (self.map.get(key)) |v| switch (v) {
            .float => |f| return f,
            .integer => |i| return @floatFromInt(i),
            else => {},
        };
        return default;
    }

    pub fn getString(self: *const ConfigStore, key: []const u8, default: []const u8) []const u8 {
        if (self.map.get(key)) |v| if (v == .string) return v.string;
        return default;
    }

    pub fn remove(self: *ConfigStore, key: []const u8) void {
        if (self.map.fetchRemove(key)) |kv| {
            self.allocator.free(kv.key);
            if (kv.value == .string) self.allocator.free(kv.value.string);
        }
    }

    pub fn saveWindowPlacement(self: *ConfigStore, prefix: []const u8, p: app.WindowPlacement) !void {
        var kbuf: [96]u8 = undefined;
        try self.setInt(try std.fmt.bufPrint(&kbuf, "{s}.x", .{prefix}), p.x);
        try self.setInt(try std.fmt.bufPrint(&kbuf, "{s}.y", .{prefix}), p.y);
        try self.setInt(try std.fmt.bufPrint(&kbuf, "{s}.w", .{prefix}), @intCast(p.width));
        try self.setInt(try std.fmt.bufPrint(&kbuf, "{s}.h", .{prefix}), @intCast(p.height));
        try self.setBool(try std.fmt.bufPrint(&kbuf, "{s}.max", .{prefix}), p.maximized);
    }

    pub fn loadWindowPlacement(self: *const ConfigStore, prefix: []const u8) ?app.WindowPlacement {
        var kbuf: [96]u8 = undefined;
        const x_k = std.fmt.bufPrint(&kbuf, "{s}.x", .{prefix}) catch return null;
        if (!self.map.contains(x_k)) return null;
        var p: app.WindowPlacement = .{
            .x = @intCast(self.getInt(x_k, 100)),
            .y = @intCast(self.getInt(std.fmt.bufPrint(&kbuf, "{s}.y", .{prefix}) catch return null, 100)),
            .width = @intCast(@max(self.getInt(std.fmt.bufPrint(&kbuf, "{s}.w", .{prefix}) catch return null, 1280), 320)),
            .height = @intCast(@max(self.getInt(std.fmt.bufPrint(&kbuf, "{s}.h", .{prefix}) catch return null, 800), 240)),
            .maximized = self.getBool(std.fmt.bufPrint(&kbuf, "{s}.max", .{prefix}) catch return null, false),
        };
        // Clamp onto nearest active monitor work area so unplugged monitors don't leave offscreen windows
        const mon = monitor.forPoint(p.x + @as(i32, @intCast(p.width / 2)), p.y + 20);
        const min_x: i32 = @intFromFloat(mon.work_area.min.x);
        const min_y: i32 = @intFromFloat(mon.work_area.min.y);
        const max_x: i32 = @intFromFloat(mon.work_area.max.x);
        const max_y: i32 = @intFromFloat(mon.work_area.max.y);
        if (p.x + @as(i32, @intCast(p.width)) < min_x + 80 or p.x > max_x - 80) p.x = min_x + 40;
        if (p.y < min_y or p.y > max_y - 80) p.y = min_y + 40;
        return p;
    }

    pub fn save(self: *const ConfigStore) !void {
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(self.allocator);

        try out.appendSlice(self.allocator, "{\n");
        var it = self.map.iterator();
        var first = true;
        while (it.next()) |kv| {
            if (!first) try out.appendSlice(self.allocator, ",\n");
            first = false;
            try out.appendSlice(self.allocator, "  ");
            try appendJsonStr(&out, self.allocator, kv.key_ptr.*);
            try out.appendSlice(self.allocator, ": ");
            switch (kv.value_ptr.*) {
                .boolean => |b| try out.appendSlice(self.allocator, if (b) "true" else "false"),
                .integer => |i| {
                    var b: [32]u8 = undefined;
                    try out.appendSlice(self.allocator, try std.fmt.bufPrint(&b, "{d}", .{i}));
                },
                .float => |f| {
                    var b: [64]u8 = undefined;
                    try out.appendSlice(self.allocator, try std.fmt.bufPrint(&b, "{d}", .{f}));
                },
                .string => |s| try appendJsonStr(&out, self.allocator, s),
            }
        }
        try out.appendSlice(self.allocator, "\n}\n");

        const tmp_path = try std.fmt.allocPrint(self.allocator, "{s}.tmp", .{self.path});
        defer self.allocator.free(tmp_path);
        const wtmp = try std.unicode.utf8ToUtf16LeAllocZ(self.allocator, tmp_path);
        defer self.allocator.free(wtmp);
        const wdst = try std.unicode.utf8ToUtf16LeAllocZ(self.allocator, self.path);
        defer self.allocator.free(wdst);

        const raw_h = CreateFileW(wtmp.ptr, GENERIC_WRITE, 0, null, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, null);
        if (raw_h == INVALID_HANDLE) return error.WriteFailed;
        const h: win32.HANDLE = @ptrFromInt(raw_h);
        var written: u32 = 0;
        const ok = WriteFile(h, out.items.ptr, @intCast(out.items.len), &written, null) != 0 and written == out.items.len;
        _ = CloseHandle(h);
        if (!ok) return error.WriteFailed;
        if (MoveFileExW(wtmp.ptr, wdst.ptr, MOVEFILE_REPLACE_EXISTING) == 0) return error.WriteFailed;
    }

    fn load(self: *ConfigStore) void {
        const wpath = std.unicode.utf8ToUtf16LeAllocZ(self.allocator, self.path) catch return;
        defer self.allocator.free(wpath);
        const raw_h = CreateFileW(wpath.ptr, GENERIC_READ, FILE_SHARE_READ, null, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, null);
        if (raw_h == INVALID_HANDLE) return;
        const h: win32.HANDLE = @ptrFromInt(raw_h);
        defer _ = CloseHandle(h);

        var fsize: i64 = 0;
        if (GetFileSizeEx(h, &fsize) == 0 or fsize <= 0 or fsize > 4 * 1024 * 1024) return;
        const data = self.allocator.alloc(u8, @intCast(fsize)) catch return;
        defer self.allocator.free(data);
        var rd: u32 = 0;
        if (ReadFile(h, data.ptr, @intCast(fsize), &rd, null) == 0) return;

        var parsed = std.json.parseFromSlice(std.json.Value, self.allocator, data[0..rd], .{}) catch return;
        defer parsed.deinit();
        if (parsed.value != .object) return;
        var it = parsed.value.object.iterator();
        while (it.next()) |kv| {
            switch (kv.value_ptr.*) {
                .bool => |b| self.setBool(kv.key_ptr.*, b) catch {},
                .integer => |i| self.setInt(kv.key_ptr.*, i) catch {},
                .float => |f| self.setFloat(kv.key_ptr.*, f) catch {},
                .string => |s| self.setString(kv.key_ptr.*, s) catch {},
                else => {},
            }
        }
    }
};

fn appendJsonStr(out: *std.ArrayList(u8), gpa: Allocator, s: []const u8) !void {
    try out.append(gpa, '"');
    for (s) |c| switch (c) {
        '"' => try out.appendSlice(gpa, "\\\""),
        '\\' => try out.appendSlice(gpa, "\\\\"),
        '\n' => try out.appendSlice(gpa, "\\n"),
        '\r' => try out.appendSlice(gpa, "\\r"),
        '\t' => try out.appendSlice(gpa, "\\t"),
        else => try out.append(gpa, c),
    };
    try out.append(gpa, '"');
}

test "ConfigStore save/load roundtrip" {
    const gpa = std.testing.allocator;
    const tmp = try fs.knownFolder(gpa, .temp);
    defer gpa.free(tmp);

    var seed: u64 = 0;
    _ = win32.QueryPerformanceCounter(@ptrCast(&seed));
    const path = try std.fmt.allocPrint(gpa, "{s}\\moonui_cfg_{x}.json", .{ tmp, seed });
    defer gpa.free(path);

    {
        var cfg = try ConfigStore.openPath(gpa, path);
        defer cfg.deinit();
        try cfg.setString("theme", "mica_dark");
        try cfg.setInt("font_size", 15);
        try cfg.setFloat("zoom", 1.25);
        try cfg.setBool("sidebar", true);
        try cfg.saveWindowPlacement("main", .{ .x = 120, .y = 80, .width = 1440, .height = 900, .maximized = true });
        try cfg.save();
    }
    {
        var cfg2 = try ConfigStore.openPath(gpa, path);
        defer cfg2.deinit();
        try std.testing.expectEqualStrings("mica_dark", cfg2.getString("theme", ""));
        try std.testing.expectEqual(@as(i64, 15), cfg2.getInt("font_size", 0));
        try std.testing.expectApproxEqAbs(@as(f64, 1.25), cfg2.getFloat("zoom", 0), 1e-6);
        try std.testing.expect(cfg2.getBool("sidebar", false));
        const wp = cfg2.loadWindowPlacement("main").?;
        try std.testing.expect(wp.maximized);
        try std.testing.expectEqual(@as(u32, 1440), wp.width);
    }

    const wpath = try std.unicode.utf8ToUtf16LeAllocZ(gpa, path);
    defer gpa.free(wpath);
    const DeleteFileW = struct {
        extern "kernel32" fn DeleteFileW(lpFileName: [*:0]const u16) callconv(.winapi) win32.BOOL;
    }.DeleteFileW;
    _ = DeleteFileW(wpath.ptr);
}
