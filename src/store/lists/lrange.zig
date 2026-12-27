const std = @import("std");
const Io = std.Io;

const Store = @import("../../store.zig").Store;

pub fn lrangeAlloc(
    self: *Store,
    io: Io,
    key: []const u8,
    start: i64,
    stop: i64,
) ![][]u8 {
    try self.mutex.lock(io);
    defer self.mutex.unlock(io);

    const entry = self.getLiveEntryLocked(io, key) orelse
        return &.{};

    if (entry.value != .list) return error.WrongType;

    const list = &entry.value.list;
    const len: i64 = @intCast(list.len);

    const first = if (start < 0)
        @max(0, len + start)
    else
        start;

    const last = if (stop < 0)
        len + stop
    else
        @min(stop, len - 1);

    if (first > last) return &.{};

    const begin: usize = @intCast(first);
    const end: usize = @intCast(last + 1);

    const result = try self.allocator.alloc([]u8, end - begin);

    var copied: usize = 0;
    errdefer {
        for (result[0..copied]) |s| self.allocator.free(s);
        self.allocator.free(result);
    }

    for (result, begin..end) |*dest, i| {
        dest.* = try self.allocator.dupe(u8, list.at(i));
        copied += 1;
    }

    return result;
}
