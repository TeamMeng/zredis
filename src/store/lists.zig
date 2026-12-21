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
) !usize {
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

    const len = try appendCopy(self.allocator, &value.list, val);

    try self.map.putNoClobber(
        self.allocator,
        key_copy,
        .{ .value = value },
    );

    return len;
}

fn appendCopy(
    allocator: Allocator,
    list: *List,
    val: []const u8,
) !usize {
    const copy = try allocator.dupe(u8, val);
    errdefer allocator.free(copy);

    try list.pushBack(allocator, copy);

    return list.len;
}
