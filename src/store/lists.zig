const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const Store = @import("../store.zig").Store;
const List = @import("value.zig").List;
const Value = @import("value.zig").Value;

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

    if (list.len == 0) {
        var kv = self.map.fetchRemove(key).?;
        self.allocator.free(kv.key);
        kv.value.value.deinit(self.allocator);
    }

    return values;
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
