pub const Redis = @import("redis.zig").Redis;

test {
    _ = @import("store.zig");
    _ = @import("resp.zig");
}
