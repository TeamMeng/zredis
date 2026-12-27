const std = @import("std");
const Io = std.Io;

const Store = @import("../../store.zig").Store;
const lists = @import("../lists.zig");

pub fn blpop(
    self: *Store,
    io: Io,
    keys: []const []const u8,
    timeout: Io.Timeout,
) !?lists.PopResult {
    var wait: lists.PopWait = .{};
    return blpopWithWait(self, io, keys, timeout, &wait);
}

pub fn blpopWithWait(
    self: *Store,
    io: Io,
    keys: []const []const u8,
    timeout: Io.Timeout,
    wait: *lists.PopWait,
) !?lists.PopResult {
    try self.mutex.lock(io);
    defer self.mutex.unlock(io);
    if (wait.disconnected) return error.EndOfStream;

    for (keys) |key| {
        const entry = self.getLiveEntryLocked(io, key) orelse
            continue;

        if (entry.value != .list) return error.WrongType;

        const list = &entry.value.list;

        const value = list.popFront() orelse continue;

        lists.removeIfEmptyLocked(self, key, list);

        return .{
            .key = key,
            .value = value,
        };
    }

    const deadline = timeout.toDeadline(io);

    var waiter: lists.Waiter = .{
        .keys = keys,
        .expires_at = deadline.toTimestamp(io),
        .wait = wait,
    };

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
