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

    pub fn clone(self: StreamEntry, allocator: Allocator) !StreamEntry {
        return initCopy(
            allocator,
            self.id,
            self.fields,
        );
    }

    pub fn initCopy(
        allocator: Allocator,
        entry_id: id.StreamId,
        fields: []const Field,
    ) !StreamEntry {
        const copies = try allocator.alloc(Field, fields.len);
        var initialized: usize = 0;

        errdefer {
            for (copies[0..initialized]) |field| {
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
            initialized += 1;
        }

        return .{
            .id = entry_id,
            .fields = copies,
        };
    }

    pub fn deinit(self: *StreamEntry, allocator: Allocator) void {
        for (self.fields) |field| {
            allocator.free(field.name);
            allocator.free(field.value);
        }
        allocator.free(self.fields);
    }
};
