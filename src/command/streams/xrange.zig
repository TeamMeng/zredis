const std = @import("std");
const Io = std.Io;

const resp = @import("../../resp.zig");
const Store = @import("../../store.zig").Store;
const command = @import("../../command.zig");
const ids = @import("ids.zig");

pub fn xrange(
    io: Io,
    writer: *Io.Writer,
    items: []const resp.Value,
    store: *Store,
) !void {
    if (items.len < 4)
        return resp.writeSimpleError(writer, "ERR wrong number of arguments for 'xrange' command");
    if (items.len > 4)
        return resp.writeSimpleError(writer, "ERR syntax error");

    const key = command.asBulkString(items[1]) orelse
        return resp.writeSimpleError(writer, "ERR Invalid key");
    const invalid_id = "ERR Invalid stream ID specified as stream command arguments";
    const raw_start = command.asBulkString(items[2]) orelse
        return resp.writeSimpleError(writer, invalid_id);
    const raw_end = command.asBulkString(items[3]) orelse
        return resp.writeSimpleError(writer, invalid_id);
    const start = ids.parseBound(
        raw_start,
        ids.Side.start,
    ) catch return resp.writeSimpleError(writer, invalid_id);
    const end = ids.parseBound(
        raw_end,
        ids.Side.end,
    ) catch return resp.writeSimpleError(writer, invalid_id);

    const result = store.xrangeAlloc(io, key, start, end) catch |err|
        switch (err) {
            error.WrongType => return resp.writeSimpleError(
                writer,
                "WRONGTYPE Operation against a key holding the wrong kind of value",
            ),
            else => return err,
        };
    defer {
        for (result) |*item| item.deinit(store.allocator);
        store.allocator.free(result);
    }

    try resp.writeArrayHeader(writer, result.len);
    for (result) |item| {
        try resp.writeArrayHeader(writer, 2);
        var buf: [41]u8 = undefined;
        const id = try std.fmt.bufPrint(&buf, "{d}-{d}", .{ item.id.ms, item.id.seq });
        try resp.writeBulkString(writer, id);
        try resp.writeArrayHeader(writer, item.fields.len * 2);
        for (item.fields) |field| {
            try resp.writeBulkString(writer, field.name);
            try resp.writeBulkString(writer, field.value);
        }
    }
}
