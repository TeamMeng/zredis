const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;

const Store = @import("../../store.zig").Store;
const Stream = @import("stream.zig").Stream;
const ids = @import("id.zig");
const entries = @import("entry.zig");
const Value = @import("../value.zig").Value;

pub fn xadd(
    self: *Store,
    io: Io,
    key: []const u8,
    input: ids.StreamIdInput,
    fields: []const entries.Field,
) !ids.StreamId {
    if (input == .explicit and
        input.explicit.ms == 0 and
        input.explicit.seq == 0)
    {
        return error.ZeroStreamId;
    }

    try self.mutex.lock(io);
    defer self.mutex.unlock(io);

    if (self.getLiveEntryLocked(io, key)) |entry| {
        if (entry.value != .stream) return error.WrongType;

        const stream = &entry.value.stream;

        const id = try ids.resolveId(
            io,
            stream,
            input,
        );

        return appendEntry(
            self.allocator,
            &entry.value.stream,
            id,
            fields,
        );
    }

    const keyCopy = try self.allocator.dupe(u8, key);
    errdefer self.allocator.free(keyCopy);

    var value: Value = .{ .stream = .{} };
    errdefer value.deinit(self.allocator);

    const id = try ids.resolveId(
        io,
        &value.stream,
        input,
    );

    const streamId = try appendEntry(
        self.allocator,
        &value.stream,
        id,
        fields,
    );

    try self.map.putNoClobber(
        self.allocator,
        keyCopy,
        .{ .value = value },
    );

    return streamId;
}

fn appendEntry(
    allocator: Allocator,
    stream: *Stream,
    id: ids.StreamId,
    fields: []const entries.Field,
) !ids.StreamId {
    if (id.ms == 0 and id.seq == 0)
        return error.ZeroStreamId;

    if (!id.greaterThan(stream.last_id))
        return error.StreamIdNotGreater;

    const copies = try allocator.alloc(entries.Field, fields.len);
    var initalized: usize = 0;

    errdefer {
        for (copies[0..initalized]) |field| {
            allocator.free(field.name);
            allocator.free(field.value);
        }
        allocator.free(copies);
    }

    for (fields, copies) |src, *dst| {
        const name = try allocator.dupe(u8, src.name);
        errdefer allocator.free(name);

        const value = try allocator.dupe(u8, src.value);

        dst.* = .{
            .name = name,
            .value = value,
        };
        initalized += 1;
    }

    try stream.entries.append(allocator, .{
        .id = id,
        .fields = copies,
    });

    stream.last_id = id;

    return id;
}
