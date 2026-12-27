const std = @import("std");
const Io = std.Io;

const Store = @import("../../store.zig").Store;
const lists = @import("../lists.zig");

pub fn lpop(
    self: *Store,
    io: Io,
    key: []const u8,
    count: usize,
) !?[][]u8 {
    try self.mutex.lock(io);
    defer self.mutex.unlock(io);

    const entry = self.getLiveEntryLocked(io, key) orelse
        return null;

    if (entry.value != .list) return error.WrongType;

    const list = &entry.value.list;
    const n = @min(count, list.len);

    const values = try self.allocator.alloc([]u8, n);

    for (values) |*value| {
        value.* = list.popFront().?;
    }

    lists.removeIfEmptyLocked(self, key, list);

    return values;
}
