const std = @import("std");
const Io = std.Io;

const Store = @import("../../store.zig").Store;

pub fn set(
    self: *Store,
    io: Io,
    key: []const u8,
    val: []const u8,
    ttl_ms: ?i64,
) !void {
    try self.mutex.lock(io);
    defer self.mutex.unlock(io);

    const val_copy = try self.allocator.dupe(u8, val);
    errdefer self.allocator.free(val_copy);

    const expires_at_ms: ?i64 = if (ttl_ms) |ttl|
        try std.math.add(i64, Io.Timestamp.now(io, .real).toMilliseconds(), ttl)
    else
        null;

    const gop = try self.map.getOrPut(self.allocator, key);
    if (gop.found_existing) {
        gop.value_ptr.value.deinit(self.allocator);
    } else {
        errdefer self.map.removeByPtr(gop.key_ptr);
        gop.key_ptr.* = try self.allocator.dupe(u8, key);
    }

    gop.value_ptr.* = .{
        .value = .{ .string = val_copy },
        .expires_at_ms = expires_at_ms,
    };
}
