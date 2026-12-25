const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const Store = @import("../store.zig").Store;
const Value = @import("value.zig").Value;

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

test "Store set and getAlloc" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    var store = Store.init(allocator);
    defer store.deinit();

    try std.testing.expect(try store.getAlloc(io, allocator, "missing") == null);

    try store.set(io, "foo", "bar", null);
    {
        const val = (try store.getAlloc(io, allocator, "foo")).?;
        defer allocator.free(val);
        try std.testing.expectEqualStrings("bar", val);
    }

    {
        const val = (try store.getAlloc(io, allocator, "foo")).?;
        defer allocator.free(val);
        try std.testing.expectEqualStrings("bar", val);
    }

    try store.set(io, "foo", "baz", null);
    {
        const val = (try store.getAlloc(io, allocator, "foo")).?;
        defer allocator.free(val);
        try std.testing.expectEqualStrings("baz", val);
    }
}
