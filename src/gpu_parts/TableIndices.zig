//! The elements of a global table — a bindless array of textures or samplers — handed out and back:
//! single ones for textures and samplers, contiguous runs for offscreen targets (one element per frame slot, so the recorder can add the slot to a base).
//!
//! Freed elements go back on a list of free runs, kept sorted and coalesced, and allocation is
//! first-fit over that list before the high-water mark advances — so a window dragged through many
//! sizes, destroying and recreating its scene images each time, reuses the same elements rather than
//! walking off the end of the table.

const std = @import("std");

const TableIndices = @This();

capacity: u32,
/// Elements at or above this have never been handed out.
next: u32 = 0,
/// Runs below `next` that are free, sorted by start, never adjacent (adjacent ones are merged).
free: std.ArrayListUnmanaged(Run) = .empty,

pub const Run = struct { start: u32, len: u32 };

pub fn init(capacity: u32) TableIndices {
    return .{ .capacity = capacity };
}

pub fn deinit(self: *TableIndices, allocator: std.mem.Allocator) void {
    self.free.deinit(allocator);
}

/// The first `count` consecutive free elements. `error.TableFull` when there are none.
pub fn take(self: *TableIndices, count: u32) error{TableFull}!u32 {
    for (self.free.items, 0..) |*run, i| {
        if (run.len < count) continue;
        const start = run.start;
        if (run.len == count) {
            _ = self.free.orderedRemove(i);
        } else {
            run.start += count;
            run.len -= count;
        }
        return start;
    }
    if (self.next + count > self.capacity) return error.TableFull;
    const start = self.next;
    self.next += count;
    return start;
}

/// Hand back what `take` gave. Reserves before it changes anything, so a failure leaves the
/// allocator as it was — the caller still owns the run and may try again.
pub fn give(self: *TableIndices, allocator: std.mem.Allocator, start: u32, count: u32) std.mem.Allocator.Error!void {
    // At the top: shrink the high-water mark instead of recording a run, and absorb any free run
    // that now touches it.
    if (start + count == self.next) {
        self.next = start;
        while (self.free.items.len > 0) {
            const last = self.free.items[self.free.items.len - 1];
            if (last.start + last.len != self.next) break;
            self.next = last.start;
            _ = self.free.pop();
        }
        return;
    }
    try self.free.ensureUnusedCapacity(allocator, 1);
    var at: usize = 0;
    while (at < self.free.items.len and self.free.items[at].start < start) at += 1;
    // Merge with the run before and/or after when they touch.
    const merges_before = at > 0 and self.free.items[at - 1].start + self.free.items[at - 1].len == start;
    const merges_after = at < self.free.items.len and start + count == self.free.items[at].start;
    if (merges_before and merges_after) {
        self.free.items[at - 1].len += count + self.free.items[at].len;
        _ = self.free.orderedRemove(at);
    } else if (merges_before) {
        self.free.items[at - 1].len += count;
    } else if (merges_after) {
        self.free.items[at].start = start;
        self.free.items[at].len += count;
    } else {
        self.free.insertAssumeCapacity(at, .{ .start = start, .len = count });
    }
}

test "indices are reused after being given back, and runs coalesce" {
    const allocator = std.testing.allocator;
    var indices = TableIndices.init(8);
    defer indices.deinit(allocator);

    try std.testing.expectEqual(@as(u32, 0), try indices.take(1));
    try std.testing.expectEqual(@as(u32, 1), try indices.take(3));
    try std.testing.expectEqual(@as(u32, 4), try indices.take(1));
    // A run of three in the middle comes back; a single one fits in it and is placed at its start.
    try indices.give(allocator, 1, 3);
    try std.testing.expectEqual(@as(u32, 1), try indices.take(1));
    // Two left there (2, 3); a run of three does not fit, so it goes to the top, filling it.
    try std.testing.expectEqual(@as(u32, 5), try indices.take(3));
    // Singles still fit in the hole, first fit, and then nothing does.
    try std.testing.expectEqual(@as(u32, 2), try indices.take(1));
    try std.testing.expectEqual(@as(u32, 3), try indices.take(1));
    try std.testing.expectError(error.TableFull, indices.take(1));
}

test "freed runs merge with their neighbors and with the top" {
    const allocator = std.testing.allocator;
    var indices = TableIndices.init(12);
    defer indices.deinit(allocator);
    for (0..4) |i| try std.testing.expectEqual(@as(u32, @intCast(i * 3)), try indices.take(3));
    try indices.give(allocator, 3, 3);
    try indices.give(allocator, 6, 3);
    // 3..8 is one run now: a run of six fits there.
    try std.testing.expectEqual(@as(u32, 3), try indices.take(6));
    try indices.give(allocator, 9, 3);
    try indices.give(allocator, 3, 6);
    // Everything above 3 is free and has been folded back into the high-water mark.
    try std.testing.expectEqual(@as(u32, 3), indices.next);
    try std.testing.expectEqual(@as(usize, 0), indices.free.items.len);
}
