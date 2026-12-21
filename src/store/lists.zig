const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const Store = @import("../store.zig").Store;
const List = @import("value.zig").List;
const Value = @import("value.zig").Value;

pub fn rpush(
    self: *Store,
    io: Io,
    key: []const u8,
    val: []const u8,
) !void {
    try self.mutex.lock(io);
    defer self.mutex.unlock(io);

    if (self.getLiveEntryLocked(io, key)) |entry| {
        if (entry.value != .list) return error.WrongType;
        return appendCopy(self.allocator, &entry.value.list, val);
    }

    const key_copy = try self.allocator.dupe(u8, key);
    errdefer self.allocator.free(key_copy);

    var value: Value = .{ .list = .empty };
    errdefer value.deinit(self.allocator);

    try appendCopy(self.allocator, &value.list, val);

    try self.map.putNoClobber(
        self.allocator,
        key_copy,
        .{ .value = value },
    );
}

pub fn llen(
    self: *Store,
    io: Io,
    key: []const u8,
) !usize {
    try self.mutex.lock(io);
    defer self.mutex.unlock(io);

    const entry = self.getLiveEntryLocked(io, key) orelse
        return 0;

    return switch (entry.value) {
        .list => |list| list.len,
        else => error.WrongType,
    };
}

fn appendCopy(
    allocator: Allocator,
    list: *List,
    val: []const u8,
) !void {
    const copy = try allocator.dupe(u8, val);
    errdefer allocator.free(copy);

    try list.pushBack(allocator, copy);
}
