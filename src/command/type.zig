const std = @import("std");
const resp = @import("../resp.zig");
const Store = @import("../store.zig").Store;
const command = @import("../command.zig");

const Io = std.Io;

pub fn keyType(
    io: Io,
    items: []const resp.Value,
    writer: *Io.Writer,
    store: *Store,
) !void {
    if (items.len != 2) {
        try resp.writeSimpleError(writer, "ERR wrong number of arguments for 'echo' command");
        return;
    }

    const key = command.asBulkString(items[1]) orelse
        return try resp.writeSimpleError(writer, "ERR invalid key");

    const kind = try store.keyType(io, key);

    try resp.writeSimpleString(
        writer,
        if (kind) |tag| @tagName(tag) else "none",
    );
}
