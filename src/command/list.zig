const std = @import("std");
const resp = @import("../resp.zig");
const Store = @import("../store.zig").Store;
const command = @import("../command.zig");

const Io = std.Io;

pub fn rpush(
    io: Io,
    writer: *Io.Writer,
    items: []const resp.Value,
    store: *Store,
) !void {
    if (items.len < 3) {
        try resp.writeSimpleError(
            writer,
            "ERR wrong number of arguments for 'rpush' command",
        );
        return;
    }

    const key = command.asBulkString(items[1]) orelse
        return try resp.writeSimpleError(writer, "ERR invalid key");
    const values = try store.allocator.alloc([]const u8, items.len - 2);
    defer store.allocator.free(values);

    for (items[2..], 0..) |item, i| {
        values[i] = command.asBulkString(item) orelse
            return resp.writeSimpleError(writer, "ERR invalid value");
    }

    const len = store.rpush(
        io,
        key,
        values,
    ) catch |err| switch (err) {
        error.WrongType => return resp.writeSimpleError(
            writer,
            "WRONGTYPE Operation against a key holding the wrong kind of value",
        ),
        else => return err,
    };

    try resp.writeInteger(writer, @intCast(len));
}

pub fn lrangeAlloc(
    io: Io,
    writer: *Io.Writer,
    items: []const resp.Value,
    store: *Store,
) !void {
    if (items.len != 4) {
        try resp.writeSimpleError(
            writer,
            "ERR wrong number of arguments for 'lrange' command",
        );
        return;
    }

    const key = command.asBulkString(items[1]) orelse
        return try resp.writeSimpleError(writer, "ERR invalid key");
    const start = command.asInt(items[2]) orelse
        return try resp.writeSimpleError(writer, "ERR invalid start");
    const stop = command.asInt(items[3]) orelse
        return try resp.writeSimpleError(writer, "ERR invalid stop");

    const values = store.lrangeAlloc(
        io,
        key,
        @intCast(start),
        @intCast(stop),
    ) catch |err| switch (err) {
        error.WrongType => return resp.writeSimpleError(
            writer,
            "WRONGTYPE Operation against a key holding the wrong kind of value",
        ),
        else => return err,
    };
    defer {
        for (values) |value| {
            store.allocator.free(value);
        }
        store.allocator.free(values);
    }

    try resp.writeBulkStringArray(writer, values);
}
