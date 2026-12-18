const std = @import("std");
const Redis = @import("redis.zig").Redis;

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const gpa = init.gpa;

    var redis = Redis.init(io, gpa);
    defer redis.deinit();

    try redis.serve("127.0.0.1", 6379);
}
