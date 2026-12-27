const std = @import("std");
const Io = std.Io;

const resp = @import("../../resp.zig");
const Store = @import("../../store.zig").Store;
const command = @import("../../command.zig");

pub fn lrange(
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
        start,
        stop,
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
