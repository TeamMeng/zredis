const std = @import("std");
const Io = std.Io;

pub fn writeArrayHeader(
    writer: *Io.Writer,
    len: usize,
) Io.Writer.Error!void {
    try writer.print("*{d}\r\n", .{len});
}

pub fn writeSimpleString(writer: *Io.Writer, s: []const u8) Io.Writer.Error!void {
    try writer.print("+{s}\r\n", .{s});
}

pub fn writeSimpleError(writer: *Io.Writer, msg: []const u8) Io.Writer.Error!void {
    try writer.print("-{s}\r\n", .{msg});
}

pub fn writeInteger(writer: *Io.Writer, n: i64) Io.Writer.Error!void {
    try writer.print(":{d}\r\n", .{n});
}

pub fn writeBulkString(writer: *Io.Writer, s: ?[]const u8) Io.Writer.Error!void {
    if (s) |data| {
        try writer.print("${d}\r\n{s}\r\n", .{ data.len, data });
    } else {
        try writer.writeAll("$-1\r\n");
    }
}

pub fn writeBulkStringArray(
    writer: *Io.Writer,
    values: []const []const u8,
) Io.Writer.Error!void {
    try writeArrayHeader(writer, values.len);

    for (values) |value| {
        try writeBulkString(writer, value);
    }
}

test "write RESP2 values" {
    var buf: [128]u8 = undefined;
    var writer: Io.Writer = .fixed(&buf);

    try writeSimpleString(&writer, "PONG");
    try writeSimpleError(&writer, "ERR bad");
    try writeInteger(&writer, 7);
    try writeBulkString(&writer, "hey");
    try writeBulkString(&writer, null);

    try std.testing.expectEqualStrings(
        "+PONG\r\n-ERR bad\r\n:7\r\n$3\r\nhey\r\n$-1\r\n",
        writer.buffered(),
    );
}
