const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const Store = @import("../store.zig").Store;
const List = @import("value.zig").List;
const Value = @import("value.zig").Value;

pub const PopResult = struct {
    key: []const u8,
    value: []u8,
};

const Waiter = struct {
    node: std.DoublyLinkedList.Node = .{},
    keys: []const []const u8,
    expires_at: ?Io.Clock.Timestamp,
    wait: *PopWait,
    result: ?PopResult = null,
};

// The connection can end before the request even enters the queue.
// Protect both the flag and the waiter's result with the store mutex.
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

    removeIfEmptyLocked(self, key, list);

    return values;
}

pub fn blpop(
    self: *Store,
    io: Io,
    keys: []const []const u8,
    timeout: Io.Timeout,
) !?PopResult {
    var wait: PopWait = .{};
    return blpopWithWait(self, io, keys, timeout, &wait);
}

pub fn blpopWithWait(
    self: *Store,
    io: Io,
    keys: []const []const u8,
    timeout: Io.Timeout,
    wait: *PopWait,
) !?PopResult {
    try self.mutex.lock(io);
    defer self.mutex.unlock(io);
    if (wait.disconnected) return error.EndOfStream;

    for (keys) |key| {
        const entry = self.getLiveEntryLocked(io, key) orelse
            continue;

        if (entry.value != .list) return error.WrongType;

        const list = &entry.value.list;

        const value = list.popFront() orelse continue;

        removeIfEmptyLocked(self, key, list);

        return .{
            .key = key,
            .value = value,
        };
    }

    const deadline = timeout.toDeadline(io);

    var waiter: Waiter = .{
        .keys = keys,
        .expires_at = deadline.toTimestamp(io),
        .wait = wait,
    };

    // Link once for all keys. Unlink before unlocking on every exit path.
    self.waiters.append(&waiter.node);
    defer self.waiters.remove(&waiter.node);

    while (waiter.result == null) {
        if (wait.disconnected) return error.EndOfStream;
        wait.condition.waitTimeout(
            io,
            &self.mutex,
            deadline,
        ) catch |err| switch (err) {
            error.Timeout => return waiter.result,
            error.Canceled => {
                if (waiter.result) |hit| {
                    self.allocator.free(hit.value);
                }

                return error.Canceled;
            },
        };
    }

    return waiter.result;
}

fn removeIfEmptyLocked(
    self: *Store,
    key: []const u8,
    list: *List,
) void {
    if (list.len != 0) return;

    var kv = self.map.fetchRemove(key).?;

    self.allocator.free(kv.key);
    kv.value.value.deinit(self.allocator);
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

        const waiter: *Waiter = @alignCast(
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

    removeIfEmptyLocked(self, key, list);
}
