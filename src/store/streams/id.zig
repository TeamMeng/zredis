const std = @import("std");
const Io = std.Io;

const Stream = @import("stream.zig").Stream;

pub const StreamId = struct {
    ms: u64,
    seq: u64,

    pub fn greaterThan(self: StreamId, other: StreamId) bool {
        return self.ms > other.ms or
            (self.ms == other.ms and self.seq > other.seq);
    }
};

pub const StreamIdInput = union(enum) {
    explicit: StreamId,
    auto_seq: u64,
    auto: void,
};

pub fn resolveId(
    io: Io,
    stream: *const Stream,
    input: StreamIdInput,
) !StreamId {
    const last = stream.last_id;
    const max = std.math.maxInt(u64);

    if (last.ms == max and last.seq == max)
        return error.StreamIdExhausted;

    switch (input) {
        .explicit => |id| return id,

        .auto_seq => |ms| return nextId(stream, ms),

        .auto => {
            const now = Io.Timestamp.now(io, .real)
                .toMilliseconds();

            const ms: u64 = @intCast(@max(now, 0));

            if (ms <= last.ms and last.seq == max) {
                return .{
                    .ms = last.ms + 1,
                    .seq = 0,
                };
            }

            return nextId(stream, @max(ms, last.ms));
        },
    }
}

fn nextId(self: *const Stream, ms: u64) !StreamId {
    if (ms < self.last_id.ms)
        return error.StreamIdNotGreater;

    const seq = if (ms == self.last_id.ms)
        std.math.add(u64, self.last_id.seq, 1) catch
            return error.StreamIdNotGreater
    else
        0;

    return .{
        .ms = ms,
        .seq = seq,
    };
}
