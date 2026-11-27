//! Generic Undo/Redo history stack and text-editing snapshot stack with coalescing.
const std = @import("std");

const Allocator = std.mem.Allocator;

pub fn UndoStack(comptime T: type) type {
    return struct {
        allocator: Allocator,
        undo_list: std.ArrayList(T) = .empty,
        redo_list: std.ArrayList(T) = .empty,
        max_depth: usize = 256,

        const Self = @This();

        pub fn init(gpa: Allocator) Self {
            return .{ .allocator = gpa };
        }

        pub fn deinit(self: *Self) void {
            self.undo_list.deinit(self.allocator);
            self.redo_list.deinit(self.allocator);
        }

        pub fn clear(self: *Self) void {
            self.undo_list.clearRetainingCapacity();
            self.redo_list.clearRetainingCapacity();
        }

        pub fn push(self: *Self, entry: T) !void {
            self.redo_list.clearRetainingCapacity();
            if (self.undo_list.items.len >= self.max_depth) {
                _ = self.undo_list.orderedRemove(0);
            }
            try self.undo_list.append(self.allocator, entry);
        }

        pub fn canUndo(self: *const Self) bool {
            return self.undo_list.items.len > 0;
        }

        pub fn canRedo(self: *const Self) bool {
            return self.redo_list.items.len > 0;
        }

        pub fn undo(self: *Self) ?T {
            if (self.undo_list.items.len == 0) return null;
            return self.undo_list.pop().?;
        }

        pub fn pushRedo(self: *Self, entry: T) !void {
            try self.redo_list.append(self.allocator, entry);
        }

        pub fn redo(self: *Self) ?T {
            if (self.redo_list.items.len == 0) return null;
            return self.redo_list.pop().?;
        }
    };
}

pub const TextEditOp = struct {
    pos: usize,
    deleted: []u8,
    inserted: []u8,
    caret_before: usize,
    caret_after: usize,
    timestamp_ms: i64 = 0,
};

pub const TextUndoStack = struct {
    allocator: Allocator,
    undos: std.ArrayList(TextEditOp) = .empty,
    redos: std.ArrayList(TextEditOp) = .empty,
    max_depth: usize = 200,

    pub fn init(gpa: Allocator) TextUndoStack {
        return .{ .allocator = gpa };
    }

    pub fn deinit(self: *TextUndoStack) void {
        self.freeOps(&self.undos);
        self.freeOps(&self.redos);
    }

    fn freeOp(self: *TextUndoStack, op: *const TextEditOp) void {
        if (op.deleted.len > 0) self.allocator.free(op.deleted);
        if (op.inserted.len > 0) self.allocator.free(op.inserted);
    }

    fn freeOps(self: *TextUndoStack, list: *std.ArrayList(TextEditOp)) void {
        for (list.items) |*op| self.freeOp(op);
        list.deinit(self.allocator);
    }

    pub fn clear(self: *TextUndoStack) void {
        for (self.undos.items) |*op| self.freeOp(op);
        for (self.redos.items) |*op| self.freeOp(op);
        self.undos.clearRetainingCapacity();
        self.redos.clearRetainingCapacity();
    }

    pub fn record(self: *TextUndoStack, pos: usize, deleted: []const u8, inserted: []const u8, caret_before: usize, caret_after: usize, now_ms: i64) !void {
        for (self.redos.items) |*op| self.freeOp(op);
        self.redos.clearRetainingCapacity();

        // Coalesce consecutive single-char typing within 600ms
        if (self.undos.items.len > 0 and deleted.len == 0 and inserted.len == 1 and inserted[0] != '\n') {
            const top = &self.undos.items[self.undos.items.len - 1];
            if (top.deleted.len == 0 and top.pos + top.inserted.len == pos and (now_ms - top.timestamp_ms) <= 600 and top.inserted.len < 64) {
                const merged = try self.allocator.alloc(u8, top.inserted.len + 1);
                @memcpy(merged[0..top.inserted.len], top.inserted);
                merged[top.inserted.len] = inserted[0];
                self.allocator.free(top.inserted);
                top.inserted = merged;
                top.caret_after = caret_after;
                top.timestamp_ms = now_ms;
                return;
            }
        }

        const del_copy: []u8 = if (deleted.len > 0) try self.allocator.dupe(u8, deleted) else &.{};
        errdefer if (del_copy.len > 0) self.allocator.free(del_copy);
        const ins_copy: []u8 = if (inserted.len > 0) try self.allocator.dupe(u8, inserted) else &.{};
        errdefer if (ins_copy.len > 0) self.allocator.free(ins_copy);

        if (self.undos.items.len >= self.max_depth) {
            var oldest = self.undos.orderedRemove(0);
            self.freeOp(&oldest);
        }
        try self.undos.append(self.allocator, .{
            .pos = pos,
            .deleted = del_copy,
            .inserted = ins_copy,
            .caret_before = caret_before,
            .caret_after = caret_after,
            .timestamp_ms = now_ms,
        });
    }

    pub fn canUndo(self: *const TextUndoStack) bool {
        return self.undos.items.len > 0;
    }

    pub fn canRedo(self: *const TextUndoStack) bool {
        return self.redos.items.len > 0;
    }

    pub fn popUndo(self: *TextUndoStack) ?TextEditOp {
        if (self.undos.items.len == 0) return null;
        return self.undos.pop().?;
    }

    pub fn pushRedo(self: *TextUndoStack, op: TextEditOp) !void {
        try self.redos.append(self.allocator, op);
    }

    pub fn popRedo(self: *TextUndoStack) ?TextEditOp {
        if (self.redos.items.len == 0) return null;
        return self.redos.pop().?;
    }

    pub fn pushUndo(self: *TextUndoStack, op: TextEditOp) !void {
        try self.undos.append(self.allocator, op);
    }
};

test "TextUndoStack coalescing and undo/redo" {
    const gpa = std.testing.allocator;
    var u = TextUndoStack.init(gpa);
    defer u.deinit();

    try u.record(0, "", "a", 0, 1, 100);
    try u.record(1, "", "b", 1, 2, 200);
    try u.record(2, "", "c", 2, 3, 300);
    try std.testing.expectEqual(@as(usize, 1), u.undos.items.len);
    const op = u.popUndo().?;
    try std.testing.expectEqualStrings("abc", op.inserted);
    try u.pushRedo(op);
    try std.testing.expect(u.canRedo());
}
