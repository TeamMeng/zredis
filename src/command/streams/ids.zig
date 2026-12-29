const std = @import("std");
const streams = @import("../../store/streams.zig");

const StreamId = streams.StreamId;
const StreamIdInput = streams.StreamIdInput;

pub const Side = enum {
    start,
    end,
};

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

pub fn parseNumber(raw: []const u8) !u64 {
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

pub fn parseBound(
    raw: []const u8,
    side: Side,
) !StreamId {
    const max = std.math.maxInt(u64);

    if (std.mem.eql(u8, raw, "-"))
        return .{
            .ms = 0,
            .seq = 0,
        };

    if (std.mem.eql(u8, raw, "+"))
        return .{
            .ms = max,
            .seq = max,
        };

    var iter = std.mem.splitScalar(u8, raw, '-');

    const ms = try parseNumber(iter.first());

    const seq: u64 = if (iter.next()) |s|
        try parseNumber(s)
    else switch (side) {
        .start => 0,
        .end => max,
    };

    if (iter.next() != null)
        return error.InvalidStreamId;

    return .{
        .ms = ms,
        .seq = seq,
    };
}
