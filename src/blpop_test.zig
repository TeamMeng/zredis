const std = @import("std");
const Store = @import("store.zig").Store;
const resp = @import("resp.zig");
const command = @import("command.zig");
const io = std.testing.io;
const allocator = std.testing.allocator;

fn expectReply(store: *Store, args: []const []const u8, expected: []const u8) !void {
    var items: [8]resp.Value = undefined;
    for (args, 0..) |arg, i| items[i] = .{ .bulk_string = arg };
    var buf: [256]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buf);
    var wait: Store.PopWait = .{};
    try command.blpop(io, &writer, items[0..args.len], store, &wait);
    try std.testing.expectEqualStrings(expected, writer.buffered());
}

test "BLPOP chooses the first nonempty key, even with zero timeout" {
    var store = Store.init(allocator);
    defer store.deinit();
    _ = try store.rpush(io, "b", &.{"second"});
    _ = try store.rpush(io, "a", &.{"first"});
    try expectReply(&store, &.{ "BLPOP", "missing", "a", "b", "0" }, "*2\r\n$1\r\na\r\n$5\r\nfirst\r\n");
    try std.testing.expect(!store.map.contains("a"));
    try std.testing.expectEqual(@as(usize, 1), try store.llen(io, "b"));
}

test "BLPOP and LPOP only remove the key after the final element" {
    var store = Store.init(allocator);
    defer store.deinit();
    _ = try store.rpush(io, "q", &.{ "a", "b", "c" });
    try expectReply(&store, &.{ "BLPOP", "q", "0" }, "*2\r\n$1\r\nq\r\n$1\r\na\r\n");
    try std.testing.expectEqual(@as(usize, 2), try store.llen(io, "q"));

    const values = (try store.lpop(io, "q", 1)).?;
    defer {
        for (values) |value| allocator.free(value);
        allocator.free(values);
    }
    try std.testing.expectEqualStrings("b", values[0]);
    try std.testing.expectEqual(@as(usize, 1), try store.llen(io, "q"));
    try expectReply(&store, &.{ "BLPOP", "q", "0" }, "*2\r\n$1\r\nq\r\n$1\r\nc\r\n");
    try std.testing.expect(!store.map.contains("q"));
}

test "BLPOP timeout unregisters the waiter and preserves later pushes" {
    var store = Store.init(allocator);
    defer store.deinit();
    try expectReply(&store, &.{ "BLPOP", "k", "0.01" }, "*-1\r\n");
    try std.testing.expect(store.waiters.first == null);
    _ = try store.rpush(io, "k", &.{""});
    try expectReply(&store, &.{ "BLPOP", "k", "0" }, "*2\r\n$1\r\nk\r\n$0\r\n\r\n");
}

test "BLPOP rejects invalid arguments before waiting" {
    var store = Store.init(allocator);
    defer store.deinit();
    try expectReply(&store, &.{ "BLPOP", "k" }, "-ERR wrong number of arguments for 'blpop' command\r\n");
    try expectReply(&store, &.{ "BLPOP", "k", "-1" }, "-ERR timeout is negative\r\n");
    for ([_][]const u8{ "abc", "nan", "1_0" }) |bad| {
        try expectReply(&store, &.{ "BLPOP", "k", bad }, "-ERR timeout is not a float or out of range\r\n");
    }
    try expectReply(&store, &.{ "BLPOP", "k", "inf" }, "-ERR timeout is out of range\r\n");
    try expectReply(&store, &.{ "BLPOP", "k", "1e30" }, "-ERR timeout is out of range\r\n");
    try store.set(io, "s", "text", null);
    try expectReply(&store, &.{ "BLPOP", "s", "0" }, "-WRONGTYPE Operation against a key holding the wrong kind of value\r\n");
}

// Observe registration under the lock instead of guessing the order from delays.
fn waitForQueue(store: *Store, n: usize) !void {
    for (0..2000) |_| {
        try store.mutex.lock(io);
        const ready = store.waiters.len() == n;
        store.mutex.unlock(io);
        if (ready) return;
        try io.sleep(.fromMilliseconds(1), .awake);
    }
    return error.WaiterDidNotRegister;
}

test "BLPOP serves matching clients in FIFO order after a complete LPUSH" {
    var store = Store.init(allocator);
    defer store.deinit();
    const timeout: std.Io.Timeout = .{ .duration = .{ .clock = .awake, .raw = .fromMilliseconds(5000) } };
    var other = try io.concurrent(Store.blpop, .{ &store, io, &.{"other"}, timeout });
    defer _ = other.cancel(io) catch null;
    try waitForQueue(&store, 1);
    var a = try io.concurrent(Store.blpop, .{ &store, io, &.{ "x", "foo" }, timeout });
    defer _ = a.cancel(io) catch null;
    try waitForQueue(&store, 2);
    var b = try io.concurrent(Store.blpop, .{ &store, io, &.{"foo"}, timeout });
    defer _ = b.cancel(io) catch null;
    try waitForQueue(&store, 3);

    try std.testing.expectEqual(@as(usize, 3), try store.lpush(io, "foo", &.{ "one", "two", "three" }));
    const first = (try a.await(io)) orelse return error.UnexpectedTimeout;
    defer allocator.free(first.value);
    const second = (try b.await(io)) orelse return error.UnexpectedTimeout;
    defer allocator.free(second.value);
    try std.testing.expectEqualStrings("foo", first.key);
    try std.testing.expectEqualStrings("three", first.value);
    try std.testing.expectEqualStrings("two", second.value);
    try std.testing.expectEqual(@as(usize, 1), try store.llen(io, "foo"));
    _ = try store.rpush(io, "other", &.{"ok"});
    const last = (try other.await(io)) orelse return error.UnexpectedTimeout;
    defer allocator.free(last.value);
    try std.testing.expectEqualStrings("ok", last.value);
    try std.testing.expect(!store.map.contains("other"));
    try std.testing.expect(store.waiters.first == null);
}

test "canceling an indefinite BLPOP unlinks its node" {
    var store = Store.init(allocator);
    defer store.deinit();
    var f = try io.concurrent(Store.blpop, .{ &store, io, &.{"foo"}, .none });
    defer _ = f.cancel(io) catch null;
    try waitForQueue(&store, 1);
    try std.testing.expectError(error.Canceled, f.cancel(io));
    try std.testing.expect(store.waiters.first == null);
    _ = try store.rpush(io, "foo", &.{"still here"});
    try std.testing.expectEqual(@as(usize, 1), try store.llen(io, "foo"));
}
