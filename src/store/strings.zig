const std = @import("std");
const Store = @import("../store.zig").Store;

pub const set = @import("strings/set.zig").set;
pub const getAlloc = @import("strings/get.zig").getAlloc;

test "Store set and getAlloc" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    var store = Store.init(allocator);
    defer store.deinit();

    try std.testing.expect(try store.getAlloc(io, allocator, "missing") == null);

    try store.set(io, "foo", "bar", null);
    {
        const val = (try store.getAlloc(io, allocator, "foo")).?;
        defer allocator.free(val);
        try std.testing.expectEqualStrings("bar", val);
    }

    {
        const val = (try store.getAlloc(io, allocator, "foo")).?;
        defer allocator.free(val);
        try std.testing.expectEqualStrings("bar", val);
    }

    try store.set(io, "foo", "baz", null);
    {
        const val = (try store.getAlloc(io, allocator, "foo")).?;
        defer allocator.free(val);
        try std.testing.expectEqualStrings("baz", val);
    }
}
