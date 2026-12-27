const std = @import("std");
const resp = @import("../resp.zig");
const command = @import("../command.zig");
const Store = @import("../store.zig").Store;
const streams = @import("../store/streams.zig");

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

    const input = parse(id) catch
        return resp.writeSimpleError(
            writer,
            "ERR Invalid stream ID specified as stream command argument",
        );

    const count = (items.len - 3) / 2;

    const fields = try store.allocator.alloc(streams.Field, count);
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

    const result = store.xadd(
        io,
        key,
        input,
        fields,
    ) catch |err| switch (err) {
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
        error.StreamIdExhausted => return resp.writeSimpleError(
            writer,
            "ERR The stream has exhausted the last possible ID, unable to add more items",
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

pub fn parse(raw: []const u8) !streams.StreamIdInput {
    if (std.mem.eql(u8, raw, "*"))
        return .auto;

    var iter = std.mem.splitScalar(u8, raw, '-');

    const ms = try parseNumber(iter.first());
    const seq = iter.next() orelse "0";

    if (iter.next() != null)
        return error.InvalidStreamId;

    if (std.mem.eql(u8, seq, "*"))
        return .{ .auto_seq = ms };

    return .{
        .explicit = .{
            .ms = ms,
            .seq = try parseNumber(seq),
        },
    };
}

fn parseNumber(raw: []const u8) !u64 {
    const digits = if (raw.len != 0 and raw[0] == '+')
        raw[1..]
    else
        raw;

    if (digits.len == 0)
        return error.InvalidStreamId;

    for (digits) |c| {
        if (!std.ascii.isDigit(c))
            return error.InvalidStreamId;
    }

    return std.fmt.parseUnsigned(u64, digits, 10) catch
        return error.InvalidStreamId;
}
