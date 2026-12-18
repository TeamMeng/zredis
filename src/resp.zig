const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;

pub const Value = union(enum) {
    simple_string: []const u8,
    simple_error: []const u8,
    integer: i64,
    bulk_string: ?[]const u8,
    array: ?[]Value,

    pub fn deinit(self: Value, allocator: Allocator) void {
        switch (self) {
            .simple_string, .simple_error => |s| allocator.free(s),
            .bulk_string => |maybe_s| if (maybe_s) |s| allocator.free(s),
            .array => |maybe_items| if (maybe_items) |items| {
                for (items) |item| item.deinit(allocator);
                allocator.free(items);
            },
            .integer => {},
        }
    }
};

pub const ParseError = error{
    InvalidPrefix,
    InvalidFormat,
    InvalidLength,
} || Io.Reader.DelimiterError || Allocator.Error || std.fmt.ParseIntError;

pub fn parse(allocator: Allocator, reader: *Io.Reader) ParseError!Value {
    const prefix = try reader.takeByte();
    return switch (prefix) {
        '+' => .{
            .simple_string = try allocator.dupe(
                u8,
                try readLine(reader),
            ),
        },
        '-' => .{
            .simple_error = try allocator.dupe(
                u8,
                try readLine(reader),
            ),
        },
        ':' => .{
            .integer = try std.fmt.parseInt(i64, try readLine(reader), 10),
        },
        '$' => try parseBulkString(allocator, reader),
        '*' => try parseArray(allocator, reader),
        else => error.InvalidPrefix,
    };
}

fn readLine(reader: *Io.Reader) ParseError![]const u8 {
    const line = try reader.takeDelimiterInclusive('\n');
    if (line.len < 2 or line[line.len - 2] != '\r') {
        return error.InvalidFormat;
    }
    return line[0 .. line.len - 2];
}

fn parse_len_or_count(reader: *Io.Reader) ParseError!?usize {
    const count_str = try readLine(reader);
    const count = try std.fmt.parseInt(i64, count_str, 10);
    if (count == -1) return null;
    if (count < 0) return error.InvalidLength;

    return @intCast(count);
}

fn parseBulkString(allocator: Allocator, reader: *Io.Reader) ParseError!Value {
    const len = (try parse_len_or_count(reader)) orelse return .{
        .bulk_string = null,
    };

    const data = try reader.readAllocAll(allocator, len);
    errdefer allocator.free(data);

    const crlf = try reader.takeArray(2);
    if (!std.mem.eql(u8, crlf, "\r\n")) return error.InvalidFormat;

    return .{ .bulk_string = data };
}

fn parseArray(allocator: Allocator, reader: *Io.Reader) ParseError!Value {
    const len = (try parse_len_or_count(reader)) orelse return .{
        .array = null,
    };
    const items = try allocator.alloc(Value, len);

    var parsed: usize = 0;
    errdefer {
        for (items[0..parsed]) |item| {
            item.deinit(allocator);
        }
        allocator.free(items);
    }

    while (parsed < items.len) : (parsed += 1) {
        items[parsed] = try parse(allocator, reader);
    }

    return .{ .array = items };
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

test "parse RESP2 values" {
    const allocator = std.testing.allocator;

    // PING command
    {
        var reader: Io.Reader = .fixed("*1\r\n$4\r\nping\r\n");
        const value = try parse(allocator, &reader);
        defer value.deinit(allocator);
        try std.testing.expectEqual(@as(usize, 1), value.array.?.len);
        try std.testing.expectEqualStrings("ping", value.array.?[0].bulk_string.?);
    }

    // ECHO command
    {
        var reader: Io.Reader = .fixed("*2\r\n$4\r\nECHO\r\n$3\r\nhey\r\n");
        const value = try parse(allocator, &reader);
        defer value.deinit(allocator);
        try std.testing.expectEqual(@as(usize, 2), value.array.?.len);
        try std.testing.expectEqualStrings("ECHO", value.array.?[0].bulk_string.?);
        try std.testing.expectEqualStrings("hey", value.array.?[1].bulk_string.?);
    }

    // Simple string, simple error, integer, empty/null bulk string, null array
    {
        var reader: Io.Reader = .fixed("+OK\r\n-ERR fail\r\n:-42\r\n$0\r\n\r\n$-1\r\n*-1\r\n");

        const v1 = try parse(allocator, &reader);
        defer v1.deinit(allocator);
        try std.testing.expectEqualStrings("OK", v1.simple_string);

        const v2 = try parse(allocator, &reader);
        defer v2.deinit(allocator);
        try std.testing.expectEqualStrings("ERR fail", v2.simple_error);

        const v3 = try parse(allocator, &reader);
        defer v3.deinit(allocator);
        try std.testing.expectEqual(@as(i64, -42), v3.integer);

        const v4 = try parse(allocator, &reader);
        defer v4.deinit(allocator);
        try std.testing.expectEqualStrings("", v4.bulk_string.?);

        const v5 = try parse(allocator, &reader);
        defer v5.deinit(allocator);
        try std.testing.expect(v5.bulk_string == null);

        const v6 = try parse(allocator, &reader);
        defer v6.deinit(allocator);
        try std.testing.expect(v6.array == null);
    }

    // Invalid inputs
    {
        var bad_prefix: Io.Reader = .fixed("!abc\r\n");
        try std.testing.expectError(error.InvalidPrefix, parse(allocator, &bad_prefix));

        var bad_line: Io.Reader = .fixed("+OK\n");
        try std.testing.expectError(error.InvalidFormat, parse(allocator, &bad_line));

        var bad_len: Io.Reader = .fixed("$-2\r\n");
        try std.testing.expectError(error.InvalidLength, parse(allocator, &bad_len));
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
