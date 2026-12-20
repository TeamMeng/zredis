const std = @import("std");
const resp = @import("resp.zig");
const strings = @import("command/set.zig");

pub const set = strings.set;
pub const get = strings.get;
pub const ping = @import("command/ping.zig").ping;
pub const echo = @import("command/echo.zig").echo;

pub fn asBulkString(v: resp.Value) ?[]const u8 {
    return switch (v) {
        .bulk_string => |s| s,
        else => null,
    };
}

pub fn asInt(v: resp.Value) ?i64 {
    const s = asBulkString(v) orelse return null;
    return std.fmt.parseInt(i64, s, 10) catch null;
}
