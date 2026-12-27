const std = @import("std");
const Allocator = std.mem.Allocator;

const id = @import("id.zig");

pub const Field = struct {
    name: []const u8,
    value: []const u8,
};

pub const StreamEntry = struct {
    id: id.StreamId,
    fields: []Field,

    pub fn deinit(self: *StreamEntry, allocator: Allocator) void {
        for (self.fields) |field| {
            allocator.free(field.name);
            allocator.free(field.value);
        }
        allocator.free(self.fields);
    }
};
