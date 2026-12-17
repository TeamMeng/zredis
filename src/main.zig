const std = @import("std");
const Io = std.Io;

pub fn main(init: std.process.Init) !void {
    const io = init.io;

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

    var group: Io.Group = .init;
    defer group.cancel(io);

    while (true) {
        const connection = server.accept(io) catch |err| switch (err) {
            error.Canceled => break,
            else => return err,
        };
        group.concurrent(io, handleConnection, .{ io, connection }) catch {
            connection.close(io);
            continue;
        };
    }
    try group.await(io);
}

fn handleConnection(io: std.Io, connection: std.Io.net.Stream) Io.Cancelable!void {
    service(io, connection) catch |err| switch (err) {
        error.Canceled => return error.Canceled,
        else => {},
    };
}

fn service(io: std.Io, connection: std.Io.net.Stream) !void {
    defer connection.close(io);
    var read_buf: [1024]u8 = undefined;
    var connection_reader = connection.reader(io, &read_buf);
    var connection_writer = connection.writer(io, &.{});

    while (true) {
        const received = connection_reader.interface.peekGreedy(1) catch |err| switch (err) {
            error.EndOfStream => break,
            error.ReadFailed => return connection_reader.err.?,
        };
        connection_reader.interface.toss(received.len);
        connection_writer.interface.writeAll("+PONG\r\n") catch return connection_writer.err.?;
    }
}
