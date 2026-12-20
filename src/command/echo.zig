const std = @import("std");
const Io = std.Io;
const resp = @import("../resp.zig");

pub fn echo(
    items: []const resp.Value,
    writer: *Io.Writer,
) !void {
    if (items.len != 2 or items[1] != .bulk_string) {
        try resp.writeSimpleError(writer, "ERR wrong number of arguments for 'echo' command");
    } else {
        try resp.writeBulkString(writer, items[1].bulk_string);
    }
}
