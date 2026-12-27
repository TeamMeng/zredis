const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;

const resp = @import("../../resp.zig");
const Store = @import("../../store.zig").Store;
const command = @import("../../command.zig");

pub fn get(
    io: Io,
    allocator: Allocator,
    writer: *Io.Writer,
    items: []const resp.Value,
    store: *Store,
) !void {
    if (items.len != 2) {
        try resp.writeSimpleError(writer, "ERR wrong number of arguments for 'get' command");
        return;
    }
    const key = command.asBulkString(items[1]) orelse return try resp.writeSimpleError(writer, "ERR invalid key");
    const maybe_val = store.getAlloc(io, allocator, key) catch |err|
        switch (err) {
            error.WrongType => return resp.writeSimpleError(writer, "WRONGTYPE Operation against a key holding the wrong kind of value"),
            else => return err,
        };
    defer if (maybe_val) |v| allocator.free(v);
    try resp.writeBulkString(writer, maybe_val);
}
