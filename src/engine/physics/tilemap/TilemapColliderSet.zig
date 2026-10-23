//! Tilemap colliders kept: each a map's merged solid cells as static bodies in a `World` (`addBodies`),
//! held together and reached by one handle the app keeps with its entity, so they go together.
//! Physics' store, as the renderer's sets are theirs; the bodies themselves are the world's.

const std = @import("std");
const math = @import("math");
const asset = @import("asset");
const utils = @import("utils");

const World = @import("../world.zig").World;
const BodyHandle = @import("../world.zig").BodyHandle;
const TilemapCollider = @import("TilemapCollider.zig");
const addBodies = @import("bodies.zig").addBodies;

const TilemapColliderSet = @This();

/// A tilemap collider's identity in a `TilemapColliderSet`.
pub const Handle = utils.SlotHandle(.tilemap_collider);

allocator: std.mem.Allocator,
entries: utils.SlotMap(.tilemap_collider, []BodyHandle),

pub fn init(allocator: std.mem.Allocator) TilemapColliderSet {
    return .{ .allocator = allocator, .entries = .init(allocator) };
}

/// Every collider's list given back; its bodies stay in the world, which frees its own.
pub fn deinit(self: *TilemapColliderSet) void {
    var it = self.entries.iterator();
    while (it.next()) |entry| self.allocator.free(entry.value.*);
    self.entries.deinit();
}

/// `collider`'s solid cells of `map`, laid out by `cells`, added to `world` as static bodies each
/// carrying `user`, and kept together. Errors as `addBodies`'; on one, nothing is left in the world.
pub fn add(self: *TilemapColliderSet, comptime User: type, world: *World(User), map: *const asset.Tilemap, collider: TilemapCollider, cells: math.Grid, user: User) !Handle {
    const bodies = try addBodies(User, self.allocator, world, map, collider, cells, user);
    errdefer {
        for (bodies) |body| world.remove(body);
        self.allocator.free(bodies);
    }
    return self.entries.create(bodies);
}

/// A collider's bodies removed from `world`. A stale handle is ignored: this is a cleanup path.
pub fn remove(self: *TilemapColliderSet, comptime User: type, world: *World(User), handle: Handle) void {
    const bodies = self.entries.take(handle) catch return;
    for (bodies) |body| world.remove(body);
    self.allocator.free(bodies);
}

/// The bodies a collider made, or `null` once it is removed.
pub fn get(self: *const TilemapColliderSet, handle: Handle) ?[]const BodyHandle {
    return (self.entries.get(handle) orelse return null).*;
}

/// How many colliders are kept.
pub fn count(self: *const TilemapColliderSet) u32 {
    return self.entries.count();
}

test "a collider's bodies go into the world together, and come out together" {
    const fixtures = @import("../fixtures.zig");
    var world = fixtures.TestWorld.init(std.testing.allocator);
    defer world.deinit();
    var set: TilemapColliderSet = .init(std.testing.allocator);
    defer set.deinit();
    // Two solid cells with a gap: two bodies.
    const map: asset.Tilemap = .{
        .atlas = "00000000-0000-4000-8000-0000000000a1",
        .width = 3,
        .height = 1,
        .palette = &.{.{ .sprite = "ground", .solid = true }},
        .cells = &.{ 1, 0, 1 },
    };
    const cells: math.Grid = .{ .placement = .identity, .pitch = 1 };
    const handle = try set.add(u32, &world, &map, .{ .map = .fromInt(0x00000000_0000_4000_8000_0000000000b1) }, cells, 9);
    try std.testing.expectEqual(@as(usize, 2), set.get(handle).?.len);
    try std.testing.expectEqual(@as(u32, 2), world.count());
    try std.testing.expectEqual(@as(u32, 9), world.get(set.get(handle).?[0]).?.user);
    set.remove(u32, &world, handle);
    try std.testing.expectEqual(@as(u32, 0), world.count());
    try std.testing.expectEqual(@as(?[]const BodyHandle, null), set.get(handle));
}
