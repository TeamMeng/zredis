const std = @import("std");
const Io = std.Io;

const Store = @import("../../store.zig").Store;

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
