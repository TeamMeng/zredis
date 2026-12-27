const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;

const Store = @import("../../store.zig").Store;
const List = @import("../value.zig").List;
const Value = @import("../value.zig").Value;
const lists = @import("../lists.zig");

const Side = enum {
    left,
    right,
};

pub fn rpush(
    self: *Store,
    io: Io,
    key: []const u8,
    val: []const []const u8,
) !usize {
    return push(self, io, key, val, .right);
}

pub fn lpush(
    self: *Store,
    io: Io,
    key: []const u8,
    val: []const []const u8,
) !usize {
    return push(self, io, key, val, .left);
}

fn push(
    self: *Store,
    io: Io,
    key: []const u8,
    val: []const []const u8,
    side: Side,
) !usize {
    try self.mutex.lock(io);
    defer self.mutex.unlock(io);

    const len = try pushLocked(self, io, key, val, side);
    if (self.waiters.first != null) serveWaitersLocked(self, io, key);
    return len;
}

fn pushLocked(
    self: *Store,
    io: Io,
    key: []const u8,
    val: []const []const u8,
    side: Side,
) !usize {
    if (self.getLiveEntryLocked(io, key)) |entry| {
        if (entry.value != .list) return error.WrongType;
        return pushCopies(self.allocator, &entry.value.list, val, side);
    }

    const key_copy = try self.allocator.dupe(u8, key);
    errdefer self.allocator.free(key_copy);

    var value: Value = .{ .list = .empty };
    errdefer value.deinit(self.allocator);

    const len = try pushCopies(self.allocator, &value.list, val, side);

    try self.map.putNoClobber(
        self.allocator,
        key_copy,
        .{ .value = value },
    );

    return len;
}

fn pushCopies(
    allocator: Allocator,
    list: *List,
    values: []const []const u8,
    side: Side,
) !usize {
    const old_len = list.len;

    try list.ensureUnusedCapacity(allocator, values.len);

    errdefer {
        while (list.len > old_len) {
            const item = switch (side) {
                .left => list.popFront().?,
                .right => list.popBack().?,
            };
            allocator.free(item);
        }
    }

    for (values) |value| {
        const copy = try allocator.dupe(u8, value);

        switch (side) {
            .left => list.pushFrontAssumeCapacity(copy),
            .right => list.pushBackAssumeCapacity(copy),
        }
    }

    return list.len;
}

fn serveWaitersLocked(
    self: *Store,
    io: Io,
    key: []const u8,
) void {
    const list = &self.map.getPtr(key).?.value.list;

    var node = self.waiters.first;

    while (node) |current| : (node = current.next) {
        if (list.len == 0) break;

        const waiter: *lists.Waiter = @alignCast(
            @fieldParentPtr("node", current),
        );

        if (waiter.result != null or waiter.wait.disconnected) continue;

        if (waiter.expires_at) |limit| {
            if (limit.untilNow(io).raw.nanoseconds >= 0) {
                continue;
            }
        }

        for (waiter.keys) |requested| {
            if (!std.mem.eql(u8, requested, key))
                continue;

            waiter.result = .{
                .key = requested,
                .value = list.popFront().?,
            };

            waiter.wait.condition.signal(io);

            break;
        }
    }

    lists.removeIfEmptyLocked(self, key, list);
}
