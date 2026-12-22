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

            self.handleCommand(value, writer) catch |err|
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
            .lrange => try command.lrangeAlloc(self.io, writer, items, &self.store),
            .llen => try command.llen(self.io, writer, items, &self.store),
            .lpop => try command.lpop(self.io, writer, items, &self.store),
        }
    }
};
