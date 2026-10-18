//! Which window each presented surface shows — what lets the runtime keep a surface its window's size.
//!
//! The runtime creates every surface (`presentation.createSurface`, for an app's outputs), so it knows the
//! pairing; this is that knowledge kept. On a window's resize the runtime resizes each of its
//! surfaces before the app hears of it (`runtime.zig`).

const std = @import("std");
const core = @import("core");

const WindowHandle = core.WindowSystem.WindowHandle;
const SurfaceHandle = core.Gpu.SurfaceHandle;

const SurfacePairs = @This();

pub const Pair = struct { window: WindowHandle, surface: SurfaceHandle };

pairs: std.ArrayList(Pair) = .empty,

pub fn deinit(self: *SurfacePairs, allocator: std.mem.Allocator) void {
    self.pairs.deinit(allocator);
}

pub fn add(self: *SurfacePairs, allocator: std.mem.Allocator, window: WindowHandle, surface: SurfaceHandle) !void {
    try self.pairs.append(allocator, .{ .window = window, .surface = surface });
}

/// Forget `surface` — it was destroyed.
pub fn remove(self: *SurfacePairs, surface: SurfaceHandle) void {
    for (self.pairs.items, 0..) |pair, index| {
        if (pair.surface.eql(surface)) {
            _ = self.pairs.swapRemove(index);
            return;
        }
    }
}

/// The surfaces showing `window`.
pub fn of(self: *const SurfacePairs, window: WindowHandle) Iterator {
    return .{ .pairs = self.pairs.items, .window = window };
}

pub const Iterator = struct {
    pairs: []const Pair,
    window: WindowHandle,
    index: usize = 0,

    pub fn next(self: *Iterator) ?SurfaceHandle {
        while (self.index < self.pairs.len) {
            const pair = self.pairs[self.index];
            self.index += 1;
            if (pair.window.eql(self.window)) return pair.surface;
        }
        return null;
    }
};

test "a window's surfaces are found by its handle, and a destroyed one is forgotten" {
    const gpa = std.testing.allocator;
    var pairs: SurfacePairs = .{};
    defer pairs.deinit(gpa);
    const first = WindowHandle{ .value = 1 };
    const second = WindowHandle{ .value = 2 };
    try pairs.add(gpa, first, .{ .value = 10 });
    try pairs.add(gpa, second, .{ .value = 20 });
    try pairs.add(gpa, first, .{ .value = 30 });

    var found: [4]u32 = undefined;
    var count: usize = 0;
    var it = pairs.of(first);
    while (it.next()) |surface| : (count += 1) found[count] = surface.value;
    try std.testing.expectEqualSlices(u32, &.{ 10, 30 }, found[0..count]);

    pairs.remove(.{ .value = 10 });
    var after = pairs.of(first);
    try std.testing.expectEqual(@as(u32, 30), after.next().?.value);
    try std.testing.expectEqual(null, after.next());
    var other = pairs.of(second);
    try std.testing.expectEqual(@as(u32, 20), other.next().?.value);
}
