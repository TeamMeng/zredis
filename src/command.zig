const std = @import("std");
const resp = @import("resp.zig");

const strings = @import("command/strings.zig");
const connection = @import("command/connection.zig");
const lists = @import("command/lists.zig");
const types = @import("command/types.zig");
const streams = @import("command/streams.zig");

pub const set = strings.set;
pub const get = strings.get;

pub const echo = connection.echo;
pub const ping = connection.ping;

pub const rpush = lists.rpush;
pub const lpush = lists.lpush;
pub const lrange = lists.lrange;
pub const llen = lists.llen;
pub const lpop = lists.lpop;
pub const blpop = lists.blpop;

pub const keyType = types.keyType;

pub const xadd = streams.xadd;
pub const xrange = streams.xrange;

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
    xrange,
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
