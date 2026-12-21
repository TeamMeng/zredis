const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const resp = @import("../resp.zig");
const command = @import("../command.zig");
const Store = @import("../store.zig").Store;

pub fn set(
    io: Io,
    writer: *Io.Writer,
    items: []const resp.Value,
    store: *Store,
) !void {
    if (items.len < 3) {
        try resp.writeSimpleError(
            writer,
            "ERR wrong number of arguments for 'set' command",
        );
        return;
    }

    if (items.len != 3 and items.len != 5) {
        return try resp.writeSimpleError(writer, "ERR syntax error");
    }

    const key = command.asBulkString(items[1]) orelse
        return try resp.writeSimpleError(writer, "ERR invalid key");
    const val = command.asBulkString(items[2]) orelse
        return try resp.writeSimpleError(writer, "ERR invalid value");
    var ttl_ms: ?i64 = null;

    if (items.len == 5) {
        const ttl = command.asInt(items[4]) orelse
            return try resp.writeSimpleError(
                writer,
                "ERR value is not an integer or out of range",
            );

        if (ttl <= 0) {
            return resp.writeSimpleError(
                writer,
                "ERR invalid expire time in 'set' command",
            );
        }

        const option = command.asBulkString(items[3]) orelse return try resp.writeSimpleError(writer, "ERR syntax error");
        ttl_ms = if (std.ascii.eqlIgnoreCase(option, "EX"))
            std.math.mul(i64, ttl, 1000) catch
                return try resp.writeSimpleError(
                    writer,
                    "ERR invalid expire time in 'set' command",
                )
        else if (std.ascii.eqlIgnoreCase(option, "PX"))
            ttl
        else
            return try resp.writeSimpleError(writer, "ERR syntax error");
    }

    store.set(io, key, val, ttl_ms) catch |err|
        switch (err) {
            error.Overflow => return resp.writeSimpleError(
                writer,
                "ERR invalid expire time in 'set' command",
            ),
            else => return err,
        };
    try resp.writeSimpleString(writer, "OK");
}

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
