const std = @import("std");
const Io = std.Io;
const Store = @import("../store.zig").Store;
const List = @import("value.zig").List;

pub const rpush = @import("lists/push.zig").rpush;
pub const lpush = @import("lists/push.zig").lpush;
pub const lrangeAlloc = @import("lists/lrange.zig").lrangeAlloc;
pub const llen = @import("lists/llen.zig").llen;
pub const lpop = @import("lists/lpop.zig").lpop;
pub const blpop = @import("lists/blpop.zig").blpop;
pub const blpopWithWait = @import("lists/blpop.zig").blpopWithWait;

pub const PopResult = struct {
    key: []const u8,
    value: []u8,
};

pub const Waiter = struct {
    node: std.DoublyLinkedList.Node = .{},
    keys: []const []const u8,
    expires_at: ?Io.Clock.Timestamp,
    wait: *PopWait,
    result: ?PopResult = null,
};

pub const PopWait = struct {
    condition: Io.Condition = .init,
    disconnected: bool = false,

    pub fn disconnect(self: *PopWait, store: *Store, io: Io) void {
        store.mutex.lockUncancelable(io);
        defer store.mutex.unlock(io);
        self.disconnected = true;
        self.condition.signal(io);
    }
};

pub fn removeIfEmptyLocked(
    self: *Store,
    key: []const u8,
    list: *List,
) void {
    if (list.len != 0) return;

    var kv = self.map.fetchRemove(key).?;

    self.allocator.free(kv.key);
    kv.value.value.deinit(self.allocator);
}
