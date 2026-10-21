//! An allocator over another that remembers every allocation it hands out until it is freed, so its
//! owner can say what is still allocated — how many allocations, how many bytes — and free all of it at
//! once (`deinit`). For memory lent to code whose life its owner ends: whatever that code forgot to free
//! is the owner's to report and reclaim, not the backing allocator's to keep.
//!
//! Safe to use from several threads; every call takes a lock. Each allocation costs an entry in a hash
//! map beside it, which suits a tool's session, not a game's hot path.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Alignment = std.mem.Alignment;

const TrackingAllocator = @This();

backing: Allocator,
/// For the lock: `std.Io.Mutex` waits through an `Io`.
io: std.Io,
mutex: std.Io.Mutex = .init,
/// Every allocation not yet freed, by address.
live: std.AutoHashMapUnmanaged(usize, Allocation) = .empty,
/// The bytes the live allocations hold.
bytes: usize = 0,

/// One allocation not yet freed.
pub const Allocation = struct {
    len: usize,
    alignment: Alignment,
    /// The address its allocating call returns to — where in the code it was made.
    return_address: usize,
};

pub fn init(backing: Allocator, io: std.Io) TrackingAllocator {
    return .{ .backing = backing, .io = io };
}

/// Free every allocation still live, and the bookkeeping. The memory handed out is gone after this,
/// whoever still points at it.
pub fn deinit(self: *TrackingAllocator) void {
    var entries = self.live.iterator();
    while (entries.next()) |entry| {
        const allocation = entry.value_ptr.*;
        const memory: [*]u8 = @ptrFromInt(entry.key_ptr.*);
        self.backing.rawFree(memory[0..allocation.len], allocation.alignment, @returnAddress());
    }
    self.live.deinit(self.backing);
    self.* = undefined;
}

pub fn allocator(self: *TrackingAllocator) Allocator {
    return .{ .ptr = self, .vtable = &vtable };
}

/// How many allocations are live, and how many bytes they hold.
pub fn count(self: *TrackingAllocator) struct { allocations: usize, bytes: usize } {
    self.mutex.lockUncancelable(self.io);
    defer self.mutex.unlock(self.io);
    return .{ .allocations = self.live.count(), .bytes = self.bytes };
}

const vtable: Allocator.VTable = .{
    .alloc = alloc,
    .resize = resize,
    .remap = remap,
    .free = free,
};

fn from(context: *anyopaque) *TrackingAllocator {
    return @ptrCast(@alignCast(context));
}

fn alloc(context: *anyopaque, len: usize, alignment: Alignment, return_address: usize) ?[*]u8 {
    const self = from(context);
    self.mutex.lockUncancelable(self.io);
    defer self.mutex.unlock(self.io);
    // Room for the entry first, so an allocation is never handed out untracked.
    self.live.ensureUnusedCapacity(self.backing, 1) catch return null;
    const memory = self.backing.rawAlloc(len, alignment, return_address) orelse return null;
    self.live.putAssumeCapacityNoClobber(@intFromPtr(memory), .{ .len = len, .alignment = alignment, .return_address = return_address });
    self.bytes += len;
    return memory;
}

fn resize(context: *anyopaque, memory: []u8, alignment: Alignment, new_len: usize, return_address: usize) bool {
    const self = from(context);
    self.mutex.lockUncancelable(self.io);
    defer self.mutex.unlock(self.io);
    if (!self.backing.rawResize(memory, alignment, new_len, return_address)) return false;
    self.record(memory.ptr, memory.ptr, memory.len, new_len);
    return true;
}

fn remap(context: *anyopaque, memory: []u8, alignment: Alignment, new_len: usize, return_address: usize) ?[*]u8 {
    const self = from(context);
    self.mutex.lockUncancelable(self.io);
    defer self.mutex.unlock(self.io);
    // A remap may move the allocation: room for its new entry first, as `alloc` makes.
    self.live.ensureUnusedCapacity(self.backing, 1) catch return null;
    const moved = self.backing.rawRemap(memory, alignment, new_len, return_address) orelse return null;
    self.record(memory.ptr, moved, memory.len, new_len);
    return moved;
}

fn free(context: *anyopaque, memory: []u8, alignment: Alignment, return_address: usize) void {
    const self = from(context);
    self.mutex.lockUncancelable(self.io);
    defer self.mutex.unlock(self.io);
    const removed = self.live.fetchRemove(@intFromPtr(memory.ptr)) orelse unreachable; // not ours
    self.bytes -= removed.value.len;
    self.backing.rawFree(memory, alignment, return_address);
}

/// An allocation at `old` of `old_len` bytes is now at `new` with `new_len`. Under the lock, with room
/// for one entry already made.
fn record(self: *TrackingAllocator, old: [*]u8, new: [*]u8, old_len: usize, new_len: usize) void {
    const entry = self.live.fetchRemove(@intFromPtr(old)) orelse unreachable; // not ours
    var allocation = entry.value;
    allocation.len = new_len;
    self.live.putAssumeCapacityNoClobber(@intFromPtr(new), allocation);
    self.bytes = self.bytes - old_len + new_len;
}

test "what is not freed is counted, and freed with the allocator" {
    var tracking: TrackingAllocator = .init(std.testing.allocator, std.testing.io);
    const a = tracking.allocator();
    const kept = try a.alloc(u8, 10);
    const freed = try a.alloc(u32, 4);
    a.free(freed);
    _ = try a.create(u64);
    const now = tracking.count();
    try std.testing.expectEqual(@as(usize, 2), now.allocations);
    try std.testing.expectEqual(@as(usize, 10 + 8), now.bytes);
    _ = kept;
    // The testing allocator fails the test for anything left: `deinit` must free both.
    tracking.deinit();
}

test "a grown or moved allocation is tracked at its new size and place" {
    var tracking: TrackingAllocator = .init(std.testing.allocator, std.testing.io);
    defer tracking.deinit();
    const a = tracking.allocator();
    var list: std.ArrayList(u8) = .empty;
    for (0..1000) |index| try list.append(a, @truncate(index));
    try std.testing.expectEqual(@as(usize, 1), tracking.count().allocations);
    try std.testing.expectEqual(list.capacity, tracking.count().bytes);
    list.deinit(a);
    try std.testing.expectEqual(@as(usize, 0), tracking.count().allocations);
    try std.testing.expectEqual(@as(usize, 0), tracking.count().bytes);
}
