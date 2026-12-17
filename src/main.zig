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

    const connection = try server.accept(io);
    defer connection.close(io);

    var read_buf: [1024]u8 = undefined;
    var connection_reader = connection.reader(io, &read_buf);
    var connection_writer = connection.writer(io, &.{});

    while (true) {
        const received = connection_reader.interface.peekGreedy(1) catch |err| switch (err) {
            error.EndOfStream => break,
            error.ReadFailed => break,
        };
        connection_reader.interface.toss(received.len);
        try connection_writer.interface.writeAll("+PONG\r\n");
    }
}
