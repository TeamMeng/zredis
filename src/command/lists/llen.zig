const std = @import("std");
const Io = std.Io;

const resp = @import("../../resp.zig");
const Store = @import("../../store.zig").Store;
const command = @import("../../command.zig");

pub fn llen(
    io: Io,
    writer: *Io.Writer,
    items: []const resp.Value,
    store: *Store,
) !void {
    if (items.len != 2) {
        try resp.writeSimpleError(
            writer,
            "ERR wrong number of arguments for 'llen' command",
        );
        return;
    }

    const key = command.asBulkString(items[1]) orelse
        return try resp.writeSimpleError(writer, "ERR invalid key");

    const len = store.llen(io, key) catch |err| switch (err) {
        error.WrongType => return resp.writeSimpleError(
            writer,
            "WRONGTYPE Operation against a key holding the wrong kind of value",
        ),
        else => return err,
    };
    try resp.writeInteger(writer, @intCast(len));
}
