const std = @import("std");
const Io = std.Io;
const Store = @import("store.zig").Store;
const Allocator = std.mem.Allocator;
const resp = @import("resp.zig");
const command = @import("command.zig");

pub const Redis = struct {
    io: Io,
    allocator: Allocator,
    store: Store,

    pub fn init(
        io: Io,
        allocator: Allocator,
    ) Redis {
        return .{
            .io = io,
            .allocator = allocator,
            .store = Store.init(allocator),
        };
    }

    pub fn deinit(
        self: *Redis,
    ) void {
        self.store.deinit();
    }

    pub fn serve(
        self: *Redis,
        host: []const u8,
        port: u16,
    ) !void {
        std.debug.print(
            "Listening in {s}:{d}\n",
            .{ host, port },
        );
        const address = try Io.net.IpAddress.parse(
            host,
            port,
        );
        var server = try address.listen(
            self.io,
            .{ .reuse_address = true },
        );
        defer server.deinit(self.io);

        var group: Io.Group = .init;
        defer group.cancel(self.io);

        while (true) {
            const connection = server.accept(self.io) catch |err|
                switch (err) {
                    error.Canceled => break,
                    else => return err,
                };

            group.concurrent(
                self.io,
                handleConnection,
                .{ self, connection },
            ) catch {
                connection.close(self.io);
                continue;
            };
        }
        try group.await(self.io);
    }

    fn handleConnection(
        self: *Redis,
        connection: Io.net.Stream,
    ) !void {
        self.service(connection) catch |err|
            switch (err) {
                error.Canceled => return,
                else => {},
            };
    }

    fn service(
        self: *Redis,
        connection: Io.net.Stream,
    ) !void {
        defer connection.close(self.io);

        var read_buf: [1024]u8 = undefined;
        var write_buf: [1024]u8 = undefined;
        var connection_reader = connection.reader(self.io, &read_buf);
        var connection_writer = connection.writer(self.io, &write_buf);

        const reader = &connection_reader.interface;
        const writer = &connection_writer.interface;

        while (true) {
            const value = resp.parse(self.allocator, reader) catch |err| switch (err) {
                error.EndOfStream => break,
                error.ReadFailed => return connection_reader.err.?,
                else => return err,
            };
            defer value.deinit(self.allocator);

            self.handleCommand(value, reader, writer) catch |err|
                switch (err) {
                    error.WriteFailed => return connection_writer.err.?,
                    else => return err,
                };

            writer.flush() catch return connection_writer.err.?;
        }
    }

    fn handleCommand(
        self: *Redis,
        value: resp.Value,
        reader: *Io.Reader,
        writer: *Io.Writer,
    ) !void {
        const items = switch (value) {
            .array => |maybe_items| maybe_items orelse return,
            else => return,
        };
        if (items.len == 0) return;

        const name = command.asBulkString(items[0]) orelse return;

        const cmd = command.parse(name) orelse
            return resp.writeSimpleError(writer, "ERR unknown command");

        switch (cmd) {
            .ping => try command.ping(items, writer),
            .echo => try command.echo(items, writer),
            .set => try command.set(self.io, writer, items, &self.store),
            .get => try command.get(self.io, self.allocator, writer, items, &self.store),
            .rpush => try command.rpush(self.io, writer, items, &self.store),
            .lpush => try command.lpush(self.io, writer, items, &self.store),
            .lrange => try command.lrange(self.io, writer, items, &self.store),
            .llen => try command.llen(self.io, writer, items, &self.store),
            .lpop => try command.lpop(self.io, writer, items, &self.store),
            .blpop => try self.blockingPop(reader, writer, items),
            .type => try command.keyType(self.io, items, writer, &self.store),
            .xadd => try command.xadd(self.io, writer, items, &self.store),
            .xrange => try command.xrange(self.io, writer, items, &self.store),
        }
    }

    fn blockingPop(
        self: *Redis,
        reader: *Io.Reader,
        writer: *Io.Writer,
        items: []const resp.Value,
    ) !void {
        // Detect EOF while blocked so a disconnected client won't take the next push.
        var wait: Store.PopWait = .{};
        var monitor = try self.io.concurrent(readAhead, .{ self, reader, &wait });
        defer monitor.cancel(self.io);
        try command.blpop(self.io, writer, items, &self.store, &wait);
    }

    fn readAhead(self: *Redis, reader: *Io.Reader, wait: *Store.PopWait) void {
        // Preserve pipelined requests for service(). Stop reading when the buffer fills.
        while (reader.bufferedLen() < reader.buffer.len) {
            reader.fillMore() catch {
                wait.disconnect(&self.store, self.io);
                return;
            };
        }
    }
};

test "BLPOP cancels its wait when the client disconnects" {
    var redis = Redis.init(std.testing.io, std.testing.allocator);
    defer redis.deinit();
    var buf: [64]u8 = undefined;
    var request: Io.Reader = .fixed("*3\r\n$5\r\nbLpOp\r\n$1\r\nq\r\n$1\r\n0\r\n");
    const value = try resp.parse(redis.allocator, &request);
    defer value.deinit(redis.allocator);

    var empty: [16]u8 = undefined;
    var client = std.testing.Reader.init(&empty, &.{});
    var writer: Io.Writer = .fixed(&buf);
    try std.testing.expectError(error.EndOfStream, redis.handleCommand(value, &client.interface, &writer));
    try std.testing.expect(redis.store.waiters.first == null);
    _ = try redis.store.rpush(redis.io, "q", &.{"next"});
    try std.testing.expectEqual(@as(usize, 1), try redis.store.llen(redis.io, "q"));
}
