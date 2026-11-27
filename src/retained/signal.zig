//! Reactive Signal(T) and subscription primitives for the retained UI layer.
const std = @import("std");
const app = @import("../app.zig");

const Allocator = std.mem.Allocator;

pub const DirtyFlag = struct {
    dirty: bool = true,

    pub fn mark(self: *DirtyFlag) void {
        self.dirty = true;
        app.wake();
    }

    pub fn consume(self: *DirtyFlag) bool {
        const was = self.dirty;
        self.dirty = false;
        return was;
    }
};

pub const Subscriber = struct {
    ctx: ?*anyopaque,
    on_change: *const fn (?*anyopaque) void,
};

pub fn Signal(comptime T: type) type {
    return struct {
        value: T,
        version: u64 = 1,
        subs: std.ArrayList(Subscriber) = .empty,

        const Self = @This();

        pub fn init(initial: T) Self {
            return .{ .value = initial };
        }

        pub fn deinit(self: *Self, gpa: Allocator) void {
            self.subs.deinit(gpa);
        }

        pub fn get(self: *const Self) T {
            return self.value;
        }

        pub fn set(self: *Self, next: T) void {
            if (eql(self.value, next)) return;
            self.value = next;
            self.notify();
        }

        pub fn setForce(self: *Self, next: T) void {
            self.value = next;
            self.notify();
        }

        pub fn update(self: *Self, ctx: anytype, comptime updater: fn (@TypeOf(ctx), *T) void) void {
            const before = self.value;
            updater(ctx, &self.value);
            if (!eql(before, self.value)) {
                self.notify();
            }
        }

        pub fn subscribe(self: *Self, gpa: Allocator, sub: Subscriber) !void {
            for (self.subs.items) |existing| {
                if (existing.ctx == sub.ctx and existing.on_change == sub.on_change) return;
            }
            try self.subs.append(gpa, sub);
        }

        pub fn unsubscribe(self: *Self, ctx: ?*anyopaque) void {
            var i: usize = self.subs.items.len;
            while (i > 0) {
                i -= 1;
                if (self.subs.items[i].ctx == ctx) {
                    _ = self.subs.orderedRemove(i);
                }
            }
        }

        pub fn notify(self: *Self) void {
            self.version +%= 1;
            for (self.subs.items) |s| {
                s.on_change(s.ctx);
            }
            app.wake();
        }

        fn eql(a: T, b: T) bool {
            const info = @typeInfo(T);
            return switch (info) {
                .pointer => |p| if (p.size == .slice) std.mem.eql(p.child, a, b) else a == b,
                else => std.meta.eql(a, b),
            };
        }
    };
}

test "Signal notifies subscribers only on value change" {
    const gpa = std.testing.allocator;
    var sig = Signal(i32).init(10);
    defer sig.deinit(gpa);

    var calls: u32 = 0;
    const cb = struct {
        fn on(raw: ?*anyopaque) void {
            const p: *u32 = @ptrCast(@alignCast(raw.?));
            p.* += 1;
        }
    }.on;
    try sig.subscribe(gpa, .{ .ctx = &calls, .on_change = cb });

    sig.set(10);
    try std.testing.expectEqual(@as(u32, 0), calls);
    try std.testing.expectEqual(@as(u64, 1), sig.version);

    sig.set(25);
    try std.testing.expectEqual(@as(u32, 1), calls);
    try std.testing.expectEqual(@as(i32, 25), sig.get());
    try std.testing.expectEqual(@as(u64, 2), sig.version);
}
