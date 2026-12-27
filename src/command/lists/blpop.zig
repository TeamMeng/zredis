const std = @import("std");
const Io = std.Io;

const resp = @import("../../resp.zig");
const Store = @import("../../store.zig").Store;
const command = @import("../../command.zig");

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
