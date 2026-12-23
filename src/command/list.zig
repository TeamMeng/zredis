const std = @import("std");
const resp = @import("../resp.zig");
const Store = @import("../store.zig").Store;
const command = @import("../command.zig");

const Io = std.Io;

const PushCommand = enum {
    lpush,
    rpush,
};

pub fn rpush(
    io: Io,
    writer: *Io.Writer,
    items: []const resp.Value,
    store: *Store,
) !void {
    return push(io, writer, items, store, .rpush);
}

pub fn lpush(
    io: Io,
    writer: *Io.Writer,
    items: []const resp.Value,
    store: *Store,
) !void {
    return push(io, writer, items, store, .lpush);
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

pub fn blpop(
    io: Io,
    writer: *Io.Writer,
    items: []const resp.Value,
    store: *Store,
    wait: *Store.PopWait,
) !void {
    if (items.len < 3) {
        return resp.writeSimpleError(writer, "ERR wrong number of arguments for 'blpop' command");
    }

    const raw = command.asBulkString(items[items.len - 1]) orelse
        return resp.writeSimpleError(writer, "ERR timeout is not a float or out of range");
    const seconds = std.fmt.parseFloat(f64, raw) catch
        return resp.writeSimpleError(writer, "ERR timeout is not a float or out of range");
    if (std.math.isNan(seconds) or std.mem.findScalar(u8, raw, '_') != null)
        return resp.writeSimpleError(writer, "ERR timeout is not a float or out of range");
    if (seconds < 0) return resp.writeSimpleError(writer, "ERR timeout is negative");

    const ms = @ceil(seconds * 1000);
    if (!std.math.isFinite(ms) or ms >= 0x1p63) return resp.writeSimpleError(writer, "ERR timeout is out of range");
    const timeout: Io.Timeout = if (seconds == 0) .none else .{
        .duration = .{ .clock = .awake, .raw = .fromMilliseconds(@intFromFloat(ms)) },
    };

    const keys = try store.allocator.alloc([]const u8, items.len - 2);
    defer store.allocator.free(keys);
    for (items[1 .. items.len - 1], keys) |item, *key| {
        key.* = command.asBulkString(item) orelse
            return resp.writeSimpleError(writer, "ERR invalid key");
    }

    const result = store.blpopWithWait(io, keys, timeout, wait) catch |err| switch (err) {
        error.WrongType => return resp.writeSimpleError(
            writer,
            "WRONGTYPE Operation against a key holding the wrong kind of value",
        ),
        else => return err,
    };
    const hit = result orelse return writer.writeAll("*-1\r\n");
    defer store.allocator.free(hit.value);
    try resp.writeBulkStringArray(writer, &.{ hit.key, hit.value });
}

fn push(
    io: Io,
    writer: *Io.Writer,
    items: []const resp.Value,
    store: *Store,
    comptime cmd: PushCommand,
) !void {
    if (items.len < 3) {
        try resp.writeSimpleError(
            writer,
            "ERR wrong number of arguments for '" ++
                @tagName(cmd) ++ "' command",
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

    const len = (switch (cmd) {
        .lpush => store.lpush(io, key, values),
        .rpush => store.rpush(io, key, values),
    } catch |err| switch (err) {
        error.WrongType => return resp.writeSimpleError(
            writer,
            "WRONGTYPE Operation against a key holding the wrong kind of value",
        ),
        else => return err,
    });

    try resp.writeInteger(writer, @intCast(len));
}
