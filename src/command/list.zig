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
    if (items.len != 3) {
        try resp.writeSimpleError(
            writer,
            "ERR wrong number of arguments for 'rpush' command",
        );
        return;
    }

    const key = command.asBulkString(items[1]) orelse
        return try resp.writeSimpleError(writer, "ERR invalid value");
    const val = command.asBulkString(items[1]) orelse
        return try resp.writeSimpleError(writer, "ERR invalid value");

    const len = store.rpush(io, key, val) catch |err| switch (err) {
        error.WrongType => return resp.writeSimpleError(
            writer,
            "WRONGTYPE Operation against a key holding the wrong kind of value",
        ),
        else => return err,
    };

    try resp.writeInteger(writer, @intCast(len));
}
