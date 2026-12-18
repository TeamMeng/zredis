const std = @import("std");
const resp = @import("resp.zig");
const Store = @import("store.zig").Store;

const Io = std.Io;
const Allocator = std.mem.Allocator;

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const gpa = init.gpa;

    try Io.File.writeStreamingAll(
        Io.File.stderr(),
        io,
        "Logs from your program will appear here!\n",
    );

    const address = try Io.net.IpAddress.parse(
        "127.0.0.1",
        6379,
    );

    var server = try address.listen(
        io,
        .{
            .reuse_address = true,
        },
    );
    defer server.deinit(io);

    var store = Store.init(gpa);
    defer store.deinit();

    var group: Io.Group = .init;
    defer group.cancel(io);

    while (true) {
        const connection = server.accept(io) catch |err| switch (err) {
            error.Canceled => break,
            else => return err,
        };
        group.concurrent(
            io,
            handleConnection,
            .{ io, connection, &store, gpa },
        ) catch {
            connection.close(io);
            continue;
        };
    }
    try group.await(io);
}

fn handleConnection(io: std.Io, connection: std.Io.net.Stream, store: *Store, allocator: Allocator) Io.Cancelable!void {
    service(io, connection, store, allocator) catch |err| switch (err) {
        error.Canceled => return error.Canceled,
        else => {},
    };
}

fn service(io: std.Io, connection: std.Io.net.Stream, store: *Store, allocator: Allocator) !void {
    defer connection.close(io);

    var read_buf: [1024]u8 = undefined;
    var write_buf: [1024]u8 = undefined;
    var connection_reader = connection.reader(io, &read_buf);
    var connection_writer = connection.writer(io, &write_buf);

    const reader = &connection_reader.interface;
    const writer = &connection_writer.interface;

    while (true) {
        const value = resp.parse(allocator, reader) catch |err| switch (err) {
            error.EndOfStream => break,
            error.ReadFailed => return connection_reader.err.?,
            else => return err,
        };
        defer value.deinit(allocator);

        handleCommand(
            io,
            allocator,
            store,
            value,
            writer,
        ) catch |err| switch (err) {
            error.WriteFailed => return connection_writer.err.?,
            else => return err,
        };
        writer.flush() catch return connection_writer.err.?;
    }
}

fn handleCommand(
    io: Io,
    allocator: Allocator,
    store: *Store,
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
        try store.set(io, key, val);
        try resp.writeSimpleString(writer, "OK");
    } else if (std.ascii.eqlIgnoreCase(cmd, "GET")) {
        if (items.len != 2) {
            try resp.writeSimpleError(writer, "ERR wrong number of arguments for 'get' command");
            return;
        }
        const key = asBulkString(items[1]) orelse return try resp.writeSimpleError(writer, "ERR invalid key");
        const maybe_val = try store.getAlloc(io, allocator, key);
        defer if (maybe_val) |v| allocator.free(v);
        try resp.writeBulkString(writer, maybe_val);
    } else {
        try resp.writeSimpleError(writer, "ERR unknown command");
    }
}

fn asBulkString(v: resp.Value) ?[]const u8 {
    return switch (v) {
        .bulk_string => |s| s,
        else => null,
    };
}

test "handleCommand PING, ECHO, SET, GET" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    var store = Store.init(allocator);
    defer store.deinit();

    var reader: Io.Reader = .fixed(
        "*1\r\n$4\r\nping\r\n" ++
            "*2\r\n$4\r\nPING\r\n$5\r\nhello\r\n" ++
            "*2\r\n$4\r\nECHO\r\n$3\r\nhey\r\n" ++
            "*3\r\n$3\r\nSET\r\n$3\r\nfoo\r\n$3\r\nbar\r\n" ++
            "*2\r\n$3\r\nGET\r\n$3\r\nfoo\r\n" ++
            "*2\r\n$3\r\nGET\r\n$7\r\nmissing\r\n" ++
            "*1\r\n$3\r\nFOO\r\n",
    );
    var out_buf: [256]u8 = undefined;
    var writer: Io.Writer = .fixed(&out_buf);

    while (true) {
        const value = resp.parse(allocator, &reader) catch |err| switch (err) {
            error.EndOfStream => break,
            else => return err,
        };
        defer value.deinit(allocator);
        try handleCommand(io, allocator, &store, value, &writer);
    }

    try std.testing.expectEqualStrings(
        "+PONG\r\n$5\r\nhello\r\n$3\r\nhey\r\n+OK\r\n$3\r\nbar\r\n$-1\r\n-ERR unknown command\r\n",
        writer.buffered(),
    );
}
