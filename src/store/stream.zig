const std = @import("std");
const Value = @import("value.zig").Value;
const Io = std.Io;
const Allocator = std.mem.Allocator;
const Store = @import("../store.zig").Store;

pub const StreamId = struct {
    ms: u64,
    seq: u64,

    pub fn greaterThan(self: StreamId, other: StreamId) bool {
        return self.ms > other.ms or
            (self.ms == other.ms and self.seq > other.seq);
    }
};

pub const Field = struct {
    name: []const u8,
    value: []const u8,
};

pub const StreamEntry = struct {
    id: StreamId,
    fields: []Field,

    pub fn deinit(self: *StreamEntry, allocator: Allocator) void {
        for (self.fields) |field| {
            allocator.free(field.name);
            allocator.free(field.value);
        }
        allocator.free(self.fields);
    }
};

pub const Stream = struct {
    entries: std.ArrayList(StreamEntry) = .empty,

    last_id: StreamId = .{
        .ms = 0,
        .seq = 0,
    },

    pub fn deinit(self: *Stream, allocator: Allocator) void {
        for (self.entries.items) |*entry| {
            entry.deinit(allocator);
        }
        self.entries.deinit(allocator);
    }
};

pub fn xadd(
    self: *Store,
    io: Io,
    key: []const u8,
    id: StreamId,
    fields: []const Field,
) !StreamId {
    try self.mutex.lock(io);
    defer self.mutex.unlock(io);

    if (self.getLiveEntryLocked(io, key)) |entry| {
        if (entry.value != .stream) return error.WrongType;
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
    id: StreamId,
    fields: []const Field,
) !StreamId {
    if (id.ms == 0 and id.seq == 0)
        return error.ZeroStreamId;

    if (!id.greaterThan(stream.last_id))
        return error.StreamIdNotGreater;

    const copies = try allocator.alloc(Field, fields.len);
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
