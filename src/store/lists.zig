const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const Store = @import("../store.zig").Store;
const List = @import("value.zig").List;
const Value = @import("value.zig").Value;

pub fn rpush(
    self: *Store,
    io: Io,
    key: []const u8,
    val: []const []const u8,
) !usize {
    try self.mutex.lock(io);
    defer self.mutex.unlock(io);

    if (self.getLiveEntryLocked(io, key)) |entry| {
        if (entry.value != .list) return error.WrongType;
        return appendCopy(self.allocator, &entry.value.list, val);
    }

    const key_copy = try self.allocator.dupe(u8, key);
    errdefer self.allocator.free(key_copy);

    var value: Value = .{ .list = .empty };
    errdefer value.deinit(self.allocator);

    const len = try appendCopy(self.allocator, &value.list, val);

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
    start: usize,
    stop: usize,
) ![][]u8 {
    try self.mutex.lock(io);
    defer self.mutex.unlock(io);

    const entry = self.getLiveEntryLocked(io, key) orelse
        return &.{};

    if (entry.value != .list) return error.WrongTpye;

    const list = &entry.value.list;

    if (start >= list.len or start > stop)
        return &.{};

    const end = @min(stop, list.len - 1) + 1;

    const result = try self.allocator.alloc([]u8, end - start);

    var copied: usize = 0;
    errdefer {
        for (result[0..copied]) |s| self.allocator.free(s);
        self.allocator.free(result);
    }

    for (result, start..end) |*dest, i| {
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

fn appendCopy(
    allocator: Allocator,
    list: *List,
    values: []const []const u8,
) !usize {
    const old_len = list.len;

    try list.ensureUnusedCapacity(allocator, values.len);

    errdefer {
        while (list.len > old_len) {
            allocator.free(list.popBack().?);
        }
    }

    for (values) |value| {
        const copy = try allocator.dupe(u8, value);
        list.pushBackAssumeCapacity(copy);
    }

    return list.len;
}
