const std = @import("std");
const resp = @import("resp.zig");
const strings = @import("command/set.zig");

pub const set = strings.set;
pub const get = strings.get;
pub const ping = @import("command/ping.zig").ping;
pub const echo = @import("command/echo.zig").echo;
pub const rpush = @import("command/list.zig").rpush;
pub const lpush = @import("command/list.zig").lpush;
pub const lrangeAlloc = @import("command/list.zig").lrangeAlloc;
pub const llen = @import("command/list.zig").llen;
pub const lpop = @import("command/list.zig").lpop;
pub const blpop = @import("command/list.zig").blpop;
pub const keyType = @import("command/type.zig").keyType;
pub const xadd = @import("command/streams.zig").xadd;

pub const Command = enum {
    ping,
    echo,
    set,
    get,
    rpush,
    lpush,
    lrange,
    llen,
    lpop,
    blpop,
    type,
    xadd,
};

const command_map = std.StaticStringMapWithEql(
    Command,
    std.ascii.eqlIgnoreCase,
).initEnum();

pub fn parse(name: []const u8) ?Command {
    return command_map.get(name);
}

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
