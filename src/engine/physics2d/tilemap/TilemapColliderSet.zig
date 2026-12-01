//! Tilemap colliders kept: each a map's merged solid cells as static bodies in a `Simulation` (`addBodies`),
//! held together and reached by one handle the app keeps with its entity, so they go together.
//! Physics' store, as the renderer's sets are theirs; the bodies themselves are the simulation's.

const std = @import("std");
const math = @import("math");
const asset = @import("asset");
const utils = @import("utils");

const Simulation = @import("../simulation.zig").Simulation;
const BodyHandle = @import("../simulation.zig").BodyHandle;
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

/// `collider`'s solid cells of `map`, laid out by `cells`, added to `simulation` as static bodies each
/// carrying `user`, and kept together. Errors as `addBodies`'; on one, nothing is left in the world.
pub fn add(self: *TilemapColliderSet, comptime User: type, simulation: *Simulation(User), map: *const asset.Tilemap, collider: TilemapCollider, cells: math.Grid, user: User) std.mem.Allocator.Error!Handle {
    const bodies = try addBodies(User, self.allocator, simulation, map, collider, cells, user);
    errdefer {
        for (bodies) |body| simulation.remove(body);
        self.allocator.free(bodies);
    }
    return self.entries.create(bodies);
}

/// A collider's bodies removed from `simulation`. A stale handle is ignored: this is a cleanup path.
pub fn remove(self: *TilemapColliderSet, comptime User: type, simulation: *Simulation(User), handle: Handle) void {
    const bodies = self.entries.take(handle) catch return;
    for (bodies) |body| simulation.remove(body);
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

test "a collider's bodies go into the simulation together, and come out together" {
    const fixtures = @import("../fixtures.zig");
    var simulation = fixtures.TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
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
    const handle = try set.add(u32, &simulation, &map, .{ .map = .fromInt(0x00000000_0000_4000_8000_0000000000b1) }, cells, 9);
    try std.testing.expectEqual(@as(usize, 2), set.get(handle).?.len);
    try std.testing.expectEqual(@as(u32, 2), simulation.count());
    try std.testing.expectEqual(@as(u32, 9), simulation.get(set.get(handle).?[0]).?.user);
    set.remove(u32, &simulation, handle);
    try std.testing.expectEqual(@as(u32, 0), simulation.count());
    try std.testing.expectEqual(@as(?[]const BodyHandle, null), set.get(handle));
}
