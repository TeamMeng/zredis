const std = @import("std");
const Allocator = std.mem.Allocator;

pub const List = std.Deque([]u8);

pub const Value = union(enum) {
    string: []u8,
    list: List,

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
        }
    }
};
