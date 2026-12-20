const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

pub const Store = struct {
    allocator: Allocator,
    mutex: Io.Mutex = .init,
    map: std.StringHashMapUnmanaged(Entry) = .empty,

    const Entry = struct {
        value: []u8,
        expires_at_ms: ?i64 = null,
    };

    pub fn init(allocator: Allocator) Store {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Store) void {
        var it = self.map.iterator();
        while (it.next()) |kv| {
            self.allocator.free(kv.key_ptr.*);
            self.allocator.free(kv.value_ptr.value);
        }
        self.map.deinit(self.allocator);
    }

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
            self.allocator.free(gop.value_ptr.value);
        } else {
            errdefer self.map.removeByPtr(gop.key_ptr);
            gop.key_ptr.* = try self.allocator.dupe(u8, key);
        }

        gop.value_ptr.* = .{
            .value = val_copy,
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

        const entry = self.map.get(key) orelse return null;
        if (entry.expires_at_ms) |expires_at| {
            const now = Io.Timestamp.now(io, .real).toMilliseconds();

            if (now >= expires_at) {
                const kv = self.map.fetchRemove(key).?;
                self.allocator.free(kv.key);
                self.allocator.free(kv.value.value);
                return null;
            }
        }

        return try allocator.dupe(u8, entry.value);
    }
};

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
