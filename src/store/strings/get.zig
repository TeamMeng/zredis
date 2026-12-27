const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;

const Store = @import("../../store.zig").Store;

pub fn getAlloc(
    self: *Store,
    io: Io,
    allocator: Allocator,
    key: []const u8,
) !?[]u8 {
    try self.mutex.lock(io);
    defer self.mutex.unlock(io);

    const entry = self.getLiveEntryLocked(io, key) orelse
        return null;

    return switch (entry.value) {
        .string => |s| try allocator.dupe(u8, s),
        .list => error.WrongType,
        .stream => error.WrongType,
    };
}
