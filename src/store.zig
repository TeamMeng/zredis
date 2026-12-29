const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const Value = @import("store/value.zig").Value;
const strings = @import("store/strings.zig");
const lists = @import("store/lists.zig");
const streams = @import("store/streams.zig");

pub const Store = struct {
    allocator: Allocator,
    mutex: Io.Mutex = .init,
    map: std.StringHashMapUnmanaged(Entry) = .empty,

    waiters: std.DoublyLinkedList = .{},

    const Entry = struct {
        value: Value,
        expires_at_ms: ?i64 = null,
    };

    pub fn init(allocator: Allocator) Store {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Store) void {
        var it = self.map.iterator();
        while (it.next()) |kv| {
            self.allocator.free(kv.key_ptr.*);
            kv.value_ptr.value.deinit(self.allocator);
        }
        self.map.deinit(self.allocator);
    }

    pub fn getLiveEntryLocked(
        self: *Store,
        io: Io,
        key: []const u8,
    ) ?*Entry {
        const entry = self.map.getPtr(key) orelse return null;
        const deadline = entry.expires_at_ms orelse return entry;

        if (Io.Timestamp.now(io, .real).toMilliseconds() < deadline) {
            return entry;
        }

        var kv = self.map.fetchRemove(key).?;
        self.allocator.free(kv.key);
        kv.value.value.deinit(self.allocator);

        return null;
    }

    pub fn keyType(
        self: *Store,
        io: Io,
        key: []const u8,
    ) !?std.meta.Tag(Value) {
        try self.mutex.lock(io);
        defer self.mutex.unlock(io);

        const entry = self.getLiveEntryLocked(io, key) orelse
            return null;

        return std.meta.activeTag(entry.value);
    }

    pub const set = strings.set;
    pub const getAlloc = strings.getAlloc;

    pub const rpush = lists.rpush;
    pub const lpush = lists.lpush;
    pub const llen = lists.llen;
    pub const lrangeAlloc = lists.lrangeAlloc;
    pub const lpop = lists.lpop;
    pub const blpop = lists.blpop;
    pub const PopWait = lists.PopWait;
    pub const blpopWithWait = lists.blpopWithWait;
    pub const xadd = streams.xadd;
    pub const xrangeAlloc = streams.xrangeAlloc;
};
