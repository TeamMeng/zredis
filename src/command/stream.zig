const std = @import("std");
const resp = @import("../resp.zig");
const command = @import("../command.zig");
const Store = @import("../store.zig").Store;
const Stream = @import("../store/stream.zig");

const Io = std.Io;

pub fn xadd(
    io: Io,
    writer: *Io.Writer,
    items: []const resp.Value,
    store: *Store,
) !void {
    if (items.len < 5 or (items.len - 3) % 2 != 0)
        return resp.writeSimpleError(writer, "ERR wrong number of arguments for 'xadd' command");

    const key = command.asBulkString(items[1]) orelse
        return try resp.writeSimpleError(writer, "ERR invalid key");

    const id = command.asBulkString(items[2]) orelse
        return try resp.writeSimpleError(writer, "ERR invalid id");

    const streamId = parse(id) catch
        return resp.writeSimpleError(
            writer,
            "ERR Invalid stream ID specified as stream command argument",
        );

    const count = (items.len - 3) / 2;

    const fields = try store.allocator.alloc(Stream.Field, count);
    defer store.allocator.free(fields);

    for (fields, 0..) |*field, i| {
        const index = 3 + i * 2;
        field.* = .{
            .name = command.asBulkString(items[index]) orelse
                return try resp.writeSimpleError(writer, "ERR invalid fields"),
            .value = command.asBulkString(items[index + 1]) orelse
                return try resp.writeSimpleError(writer, "ERR invalid value"),
        };
    }

    const result = store.xadd(io, key, streamId, fields) catch |err| switch (err) {
        error.WrongType => return resp.writeSimpleError(
            writer,
            "WRONGTYPE Operation against a key holding the wrong kind of value",
        ),
        error.ZeroStreamId => return resp.writeSimpleError(
            writer,
            "ERR The ID specified in XADD must be greater than 0-0",
        ),
        error.StreamIdNotGreater => return resp.writeSimpleError(
            writer,
            "ERR The ID specified in XADD is equal or smaller than the target stream top item",
        ),
        else => return err,
    };

    var buf: [41]u8 = undefined;

    const reply = try std.fmt.bufPrint(
        &buf,
        "{d}-{d}",
        .{ result.ms, result.seq },
    );

    try resp.writeBulkString(writer, reply);
}

pub fn parse(raw: []const u8) !Stream.StreamId {
    var iter = std.mem.splitScalar(u8, raw, '-');

    const ms = iter.first();
    const seq = iter.next() orelse return error.InvalidStreamId;

    if (iter.next() != null)
        return error.InvalidStreamId;

    if (ms.len == 0 or seq.len == 0)
        return error.InvalidStreamId;

    return .{
        .ms = std.fmt.parseUnsigned(u64, ms, 10) catch
            return error.InvalidStreamId,
        .seq = std.fmt.parseUnsigned(u64, seq, 10) catch
            return error.InvalidStreamId,
    };
}
