const std = @import("std");
const Io = std.Io;

const StreamId = @import("id.zig").StreamId;
const StreamEntry = @import("entry.zig").StreamEntry;

const Store = @import("../../store.zig").Store;

pub fn xrangeAlloc(
    self: *Store,
    io: Io,
    key: []const u8,
    start: StreamId,
    end: StreamId,
) ![]StreamEntry {
    try self.mutex.lock(io);
    defer self.mutex.unlock(io);

    const entry = self.getLiveEntryLocked(io, key) orelse return &.{};
    if (entry.value != .stream) return error.WrongType;

    const selected = rangeLocked(entry.value.stream.entries.items, start, end);
    const result = try self.allocator.alloc(StreamEntry, selected.len);
    var copied: usize = 0;
    errdefer {
        for (result[0..copied]) |*item| item.deinit(self.allocator);
        self.allocator.free(result);
    }

    for (selected, result) |src, *dst| {
        dst.* = try src.clone(self.allocator);
        copied += 1;
    }
    return result;
}

fn compareId(
    target: StreamId,
    entry: StreamEntry,
) std.math.Order {
    if (target.greaterThan(entry.id)) return .gt;
    if (entry.id.greaterThan(target)) return .lt;

    return .eq;
}

fn rangeLocked(
    items: []const StreamEntry,
    start: StreamId,
    end: StreamId,
) []const StreamEntry {
    const lo = std.sort.lowerBound(
        StreamEntry,
        items,
        start,
        compareId,
    );

    const tail = items[lo..];

    const len = std.sort.upperBound(
        StreamEntry,
        tail,
        end,
        compareId,
    );

    return tail[0..len];
}
