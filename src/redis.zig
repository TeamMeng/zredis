const std = @import("std");
const Io = std.Io;
const Store = @import("store.zig").Store;
const Allocator = std.mem.Allocator;
const resp = @import("resp.zig");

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

    fn asBulkString(v: resp.Value) ?[]const u8 {
        return switch (v) {
            .bulk_string => |s| s,
            else => null,
        };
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

        const cmd = asBulkString(items[0]) orelse return;

        if (std.ascii.eqlIgnoreCase(cmd, "PING")) {
            if (items.len == 1) {
                try resp.writeSimpleString(writer, "PONG");
            } else if (items.len == 2 and items[1] == .bulk_string) {
                try resp.writeBulkString(writer, items[1].bulk_string);
            } else {
                try resp.writeSimpleError(writer, "ERR wrong number of arguments for 'ping' command");
            }
        } else if (std.ascii.eqlIgnoreCase(cmd, "ECHO")) {
            if (items.len != 2 or items[1] != .bulk_string) {
                try resp.writeSimpleError(writer, "ERR wrong number of arguments for 'echo' command");
            } else {
                try resp.writeBulkString(writer, items[1].bulk_string);
            }
        } else if (std.ascii.eqlIgnoreCase(cmd, "SET")) {
            if (items.len != 3) {
                try resp.writeSimpleError(writer, "ERR wrong number of arguments for 'set' command");
                return;
            }
            const key = asBulkString(items[1]) orelse return try resp.writeSimpleError(writer, "ERR invalid key");
            const val = asBulkString(items[2]) orelse return try resp.writeSimpleError(writer, "ERR invalid value");
            try self.store.set(self.io, key, val);
            try resp.writeSimpleString(writer, "OK");
        } else if (std.ascii.eqlIgnoreCase(cmd, "GET")) {
            if (items.len != 2) {
                try resp.writeSimpleError(writer, "ERR wrong number of arguments for 'get' command");
                return;
            }
            const key = asBulkString(items[1]) orelse return try resp.writeSimpleError(writer, "ERR invalid key");
            const maybe_val = try self.store.getAlloc(self.io, self.allocator, key);
            defer if (maybe_val) |v| self.allocator.free(v);
            try resp.writeBulkString(writer, maybe_val);
        } else {
            try resp.writeSimpleError(writer, "ERR unknown command");
        }
    }
};
