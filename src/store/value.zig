const std = @import("std");
pub const Stream = @import("stream.zig").Stream;
const Allocator = std.mem.Allocator;

pub const List = std.Deque([]u8);

pub const Value = union(enum) {
    string: []u8,
    list: List,
    stream: Stream,

    pub fn deinit(
        self: *Value,
        allocator: Allocator,
    ) void {
        switch (self.*) {
            .string => |s| allocator.free(s),
            .list => |*list| {
                while (list.popFront()) |item| {
                    allocator.free(item);
                }
                list.deinit(allocator);
            },
            .stream => |*stream| stream.deinit(allocator),
        }
    }
};
