const std = @import("std");
const Allocator = std.mem.Allocator;

const entries = @import("entry.zig");
const ids = @import("id.zig");

pub const Stream = struct {
    entries: std.ArrayList(entries.StreamEntry) = .empty,

    last_id: ids.StreamId = .{
        .ms = 0,
        .seq = 0,
    },

    pub fn deinit(self: *Stream, allocator: Allocator) void {
        for (self.entries.items) |*item| {
            item.deinit(allocator);
        }
        self.entries.deinit(allocator);
    }
};
