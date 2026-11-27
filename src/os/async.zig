//! UI-safe background WorkerPool, thread-safe Channel(T), and UiDispatcher
//! that automatically wakes the Win32 message loop when background work finishes.
const std = @import("std");
const win32 = @import("../win32/win32.zig");
const app = @import("../app.zig");

const Allocator = std.mem.Allocator;

pub fn Channel(comptime T: type) type {
    return struct {
        allocator: Allocator,
        mutex: win32.SRWLOCK = .{},
        items: std.ArrayList(T) = .empty,

        const Self = @This();

        pub fn init(gpa: Allocator) Self {
            return .{ .allocator = gpa };
        }

        pub fn deinit(self: *Self) void {
            self.mutex.lock();
            self.items.deinit(self.allocator);
            self.mutex.unlock();
        }

        pub fn send(self: *Self, item: T) !void {
            self.mutex.lock();
            defer self.mutex.unlock();
            try self.items.append(self.allocator, item);
            app.wake();
        }

        pub fn tryRecv(self: *Self) ?T {
            self.mutex.lock();
            defer self.mutex.unlock();
            if (self.items.items.len == 0) return null;
            return self.items.orderedRemove(0);
        }

        pub fn drain(self: *Self, out: *std.ArrayList(T), gpa: Allocator) !usize {
            self.mutex.lock();
            defer self.mutex.unlock();
            const n = self.items.items.len;
            if (n == 0) return 0;
            try out.appendSlice(gpa, self.items.items);
            self.items.clearRetainingCapacity();
            return n;
        }
    };
}

pub const Task = struct {
    func: *const fn (?*anyopaque) void,
    ctx: ?*anyopaque = null,
};

pub const WorkerPool = struct {
    allocator: Allocator,
    threads: []std.Thread,
    mutex: win32.SRWLOCK = .{},
    cond: win32.CONDITION_VARIABLE = .{},
    queue: std.ArrayList(Task) = .empty,
    stopping: bool = false,

    pub fn init(gpa: Allocator, thread_count: usize) !*WorkerPool {
        const count = @max(thread_count, 1);
        const self = try gpa.create(WorkerPool);
        errdefer gpa.destroy(self);

        const threads = try gpa.alloc(std.Thread, count);
        errdefer gpa.free(threads);

        self.* = .{
            .allocator = gpa,
            .threads = threads,
        };

        var spawned: usize = 0;
        errdefer {
            self.mutex.lock();
            self.stopping = true;
            self.cond.broadcast();
            self.mutex.unlock();
            for (threads[0..spawned]) |t| t.join();
        }
        for (0..count) |i| {
            threads[i] = try std.Thread.spawn(.{}, workerLoop, .{self});
            spawned += 1;
        }
        return self;
    }

    pub fn deinit(self: *WorkerPool) void {
        self.mutex.lock();
        self.stopping = true;
        self.cond.broadcast();
        self.mutex.unlock();

        for (self.threads) |t| t.join();
        self.allocator.free(self.threads);
        self.queue.deinit(self.allocator);
        self.allocator.destroy(self);
    }

    pub fn submit(self: *WorkerPool, func: *const fn (?*anyopaque) void, ctx: ?*anyopaque) !void {
        self.mutex.lock();
        defer self.mutex.unlock();
        if (self.stopping) return error.PoolStopping;
        try self.queue.append(self.allocator, .{ .func = func, .ctx = ctx });
        self.cond.signal();
    }

    fn workerLoop(self: *WorkerPool) void {
        while (true) {
            var task: Task = undefined;
            {
                self.mutex.lock();
                defer self.mutex.unlock();
                while (self.queue.items.len == 0 and !self.stopping) {
                    self.cond.wait(&self.mutex);
                }
                if (self.stopping and self.queue.items.len == 0) return;
                task = self.queue.orderedRemove(0);
            }
            task.func(task.ctx);
        }
    }
};

/// Global UI-thread task queue drained automatically before rendering frames.
pub const UiDispatcher = struct {
    var mutex: win32.SRWLOCK = .{};
    var tasks: std.ArrayList(Task) = .empty;
    var hooked: bool = false;

    pub fn post(func: *const fn (?*anyopaque) void, ctx: ?*anyopaque) void {
        mutex.lock();
        defer mutex.unlock();
        if (!hooked) {
            hooked = true;
            app.setGlobalFrameHook(drain);
        }
        tasks.append(std.heap.page_allocator, .{ .func = func, .ctx = ctx }) catch return;
        app.wake();
    }

    pub fn drain() void {
        var local: [64]Task = undefined;
        while (true) {
            var count: usize = 0;
            {
                mutex.lock();
                defer mutex.unlock();
                count = @min(tasks.items.len, local.len);
                if (count > 0) {
                    @memcpy(local[0..count], tasks.items[0..count]);
                    std.mem.copyForwards(Task, tasks.items[0 .. tasks.items.len - count], tasks.items[count..]);
                    tasks.items.len -= count;
                }
            }
            if (count == 0) break;
            for (local[0..count]) |t| t.func(t.ctx);
        }
    }
};

test "WorkerPool executes tasks & Channel delivers results" {
    const gpa = std.testing.allocator;
    var ch = Channel(u32).init(gpa);
    defer ch.deinit();

    const pool = try WorkerPool.init(gpa, 2);
    defer pool.deinit();

    const Ctx = struct { ch: *Channel(u32), val: u32 };
    var c1: Ctx = .{ .ch = &ch, .val = 10 };
    var c2: Ctx = .{ .ch = &ch, .val = 32 };

    const work = struct {
        fn run(raw: ?*anyopaque) void {
            const c: *Ctx = @ptrCast(@alignCast(raw.?));
            c.ch.send(c.val) catch {};
        }
    }.run;

    try pool.submit(work, &c1);
    try pool.submit(work, &c2);

    var sum: u32 = 0;
    var got: usize = 0;
    var spins: usize = 0;
    while (got < 2 and spins < 100) : (spins += 1) {
        if (ch.tryRecv()) |v| {
            sum += v;
            got += 1;
        } else {
            const Sleep = struct {
                extern "kernel32" fn Sleep(ms: u32) callconv(.winapi) void;
            }.Sleep;
            Sleep(5);
        }
    }
    try std.testing.expectEqual(@as(usize, 2), got);
    try std.testing.expectEqual(@as(u32, 42), sum);
}
