const std = @import("std");
const Io = std.Io;

const resp = @import("../../resp.zig");
const Store = @import("../../store.zig").Store;
const command = @import("../../command.zig");

pub fn lpop(
    io: Io,
    writer: *Io.Writer,
    items: []const resp.Value,
    store: *Store,
) !void {
    if (items.len != 2 and items.len != 3) {
        try resp.writeSimpleError(
            writer,
            "ERR wrong number of arguments for 'lpop' command",
        );
        return;
    }

    const key = command.asBulkString(items[1]) orelse
        return try resp.writeSimpleError(writer, "ERR invalid key");

    const has_count = items.len == 3;

    const count: usize = if (has_count) blk: {
        const n = command.asInt(items[2]) orelse
            return resp.writeSimpleError(
                writer,
                "ERR value is out of range, must be positive",
            );
        break :blk std.math.cast(usize, n) orelse
            return resp.writeSimpleError(
                writer,
                "ERR value is out of range, must be positive",
            );
    } else 1;

    const result = store.lpop(io, key, count) catch |err| switch (err) {
        error.WrongType => return resp.writeSimpleError(
            writer,
            "WRONGTYPE Operation against a key holding the wrong kind of value",
        ),
        else => return err,
    };

    const values = result orelse {
        if (has_count) return writer.writeAll("*-1\r\n");
        return resp.writeBulkString(writer, null);
    };

    defer {
        for (values) |value| {
            store.allocator.free(value);
        }
        store.allocator.free(values);
    }

    if (has_count) {
        return resp.writeBulkStringArray(writer, values);
    }

    try resp.writeBulkString(writer, values[0]);
}
