//! Parents as the editor edits them: a child goes where its parent goes — copied, duplicated and
//! deleted with it — and moving an entity to another parent keeps it where it is on screen.
//!
//! The scene holds each child's one `parent` uuid, and where each entity is in the world is the
//! engine's `scene.Hierarchy`, built afresh here from the scene being edited: these run once per
//! action, never per frame, so nothing they read can be a frame old.

const std = @import("std");
const engine = @import("egg-9");

const math = engine.math;
const Scene2D = engine.scene2d.Scene2D;
const EntityUuid = engine.asset.EntityUuid;

/// `uuids` with every descendant of each: what a copy carries and a delete takes. Each once, in the
/// order met. Caller owns it.
pub fn collectWithDescendants(comptime Scene: type, allocator: std.mem.Allocator, scene: *const Scene, uuids: []const EntityUuid) engine.scene.Hierarchy(Scene).BuildError![]EntityUuid {
    var placed = try engine.scene.Hierarchy(Scene).build(allocator, scene, .as_root);
    defer placed.deinit();
    var all: std.AutoArrayHashMapUnmanaged(EntityUuid, void) = .empty;
    defer all.deinit(allocator);
    for (uuids) |uuid| {
        try all.put(allocator, uuid, {});
        for (placed.descendants(uuid)) |descendant| try all.put(allocator, descendant, {});
    }
    return allocator.dupe(EntityUuid, all.keys());
}

/// Make `parent` the parent of each of `uuids` — `null`, the world — keeping each where it is in the
/// world: its transform rewritten relative to its new parent. One whose ancestor is among `uuids`
/// keeps its own parent and moves with that ancestor; one already under `parent` is left as it is.
/// Returns how many moved.
///
/// A parent that is one of `uuids`, or below one, would close a cycle: `error.ParentCycle`, and
/// nothing changes.
pub fn reparent(comptime Scene: type, allocator: std.mem.Allocator, scene: *Scene, uuids: []const EntityUuid, parent: ?EntityUuid) (engine.scene.Hierarchy(Scene).BuildError || engine.scene.storage.ReplaceError)!usize {
    var placed = try engine.scene.Hierarchy(Scene).build(allocator, scene, .as_root);
    defer placed.deinit();
    if (parent) |above| for (uuids) |uuid| {
        if (uuid.eql(above) or placed.isAncestor(uuid, above)) return error.ParentCycle;
    };
    var moved: usize = 0;
    each: for (uuids) |uuid| {
        for (uuids) |other| if (placed.isAncestor(other, uuid)) continue :each;
        const current = placed.parent(uuid);
        if (current == null and parent == null) continue;
        if (current != null and parent != null and current.?.eql(parent.?)) continue;
        if (scene.get(uuid, .transform)) |transform| {
            const world = placed.world(uuid);
            const local = if (parent) |above| placed.world(above).localize(world) else world;
            transform.* = local;
        }
        if (parent) |above| try scene.set(uuid, .parent, above) else _ = scene.remove(uuid, .parent);
        moved += 1;
    }
    return moved;
}

/// Pasted copies, settled into `scene`: a copy whose parent the scene does not hold — the fragment
/// came from another scene — becomes a root; then each copy whose parent was not copied with it is
/// moved `offset` in the world, its children following it, so a paste is seen beside its original
/// rather than hidden on top. Only the coordinates of its own transform the offset moves are written,
/// so the others keep their exact values — a 2D copy's depth, given an offset of none in z.
pub fn settleCopies(comptime Scene: type, allocator: std.mem.Allocator, scene: *Scene, copies: []const EntityUuid, offset: math.Vec3f) engine.scene.Hierarchy(Scene).BuildError!void {
    for (copies) |uuid| if (scene.get(uuid, .parent)) |parent| {
        if (!scene.contains(parent.*)) _ = scene.remove(uuid, .parent);
    };
    var placed = try engine.scene.Hierarchy(Scene).build(allocator, scene, .as_root);
    defer placed.deinit();
    for (copies) |uuid| {
        // An override entry's transform is its entity's, relative to where its prefab hangs it: no
        // place of its own to move.
        if (scene.isOverrideEntry(uuid)) continue;
        const parent = placed.parent(uuid);
        if (parent) |above| if (isAmong(copies, above)) continue;
        const transform = scene.get(uuid, .transform) orelse continue;
        const world = placed.world(uuid);
        var shifted = world;
        shifted.position = math.Vector.add(world.position, offset);
        // Both taken back into the parent's frame the same way, so a coordinate the offset does not
        // reach comes out the same in both and is left as it was.
        const unmoved = if (parent) |above| placed.world(above).localize(world) else world;
        const moved = if (parent) |above| placed.world(above).localize(shifted) else shifted;
        inline for (.{ "x", "y", "z" }) |axis| {
            if (@field(moved.position, axis) != @field(unmoved.position, axis)) @field(transform.position, axis) = @field(moved.position, axis);
        }
    }
}

fn isAmong(uuids: []const EntityUuid, uuid: EntityUuid) bool {
    for (uuids) |other| if (other.eql(uuid)) return true;
    return false;
}

fn testUuid(n: u8) EntityUuid {
    return .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

/// A parent at (10, 0) turned a quarter and twice the size, a child 1 along its x — at (10, 2) — and
/// that child's own child; and a root at (-5, 0).
fn testFamily(scene: *Scene2D) !void {
    try scene.put(testUuid(1), .{ .transform = .{ .position = .{ .x = 10, .y = 0, .z = 0.5 }, .rotation = std.math.pi / 2.0, .scale = .{ .x = 2, .y = 2 } } });
    try scene.put(testUuid(2), .{ .parent = testUuid(1), .transform = .{ .position = .{ .x = 1, .y = 0, .z = 0 } } });
    try scene.put(testUuid(3), .{ .parent = testUuid(2), .transform = .{ .position = .{ .x = 0, .y = 1, .z = 0 } } });
    try scene.put(testUuid(4), .{ .transform = .{ .position = .{ .x = -5, .y = 0, .z = 0 } } });
}

fn expectWorld(scene: *const Scene2D, uuid: EntityUuid, x: f32, y: f32) !void {
    var placed = try engine.scene.Hierarchy(Scene2D).build(std.testing.allocator, scene, .fail);
    defer placed.deinit();
    const world = placed.world(uuid);
    try std.testing.expectApproxEqAbs(x, world.position.x, 1e-4);
    try std.testing.expectApproxEqAbs(y, world.position.y, 1e-4);
}

test "a child is collected with its parent, and its own children with it" {
    var scene: Scene2D = .init(std.testing.allocator);
    defer scene.deinit();
    try testFamily(&scene);
    const all = try collectWithDescendants(Scene2D, std.testing.allocator, &scene, &.{ testUuid(4), testUuid(1) });
    defer std.testing.allocator.free(all);
    try std.testing.expectEqual(@as(usize, 4), all.len);
    // A child selected beside its parent is collected once.
    const once = try collectWithDescendants(Scene2D, std.testing.allocator, &scene, &.{ testUuid(2), testUuid(1) });
    defer std.testing.allocator.free(once);
    try std.testing.expectEqual(@as(usize, 3), once.len);
}

test "a reparented entity stays where it is in the world, and its children with it" {
    var scene: Scene2D = .init(std.testing.allocator);
    defer scene.deinit();
    try testFamily(&scene);
    try expectWorld(&scene, testUuid(2), 10, 2);
    // To the top: its transform becomes its world placement.
    try std.testing.expectEqual(@as(usize, 1), try reparent(Scene2D, std.testing.allocator, &scene, &.{testUuid(2)}, null));
    try std.testing.expect(!scene.has(testUuid(2), .parent));
    try expectWorld(&scene, testUuid(2), 10, 2);
    try expectWorld(&scene, testUuid(3), 8, 2);
    // Under the root at (-5, 0): 15 to its right, its child still 2 to the left of it.
    try std.testing.expectEqual(@as(usize, 1), try reparent(Scene2D, std.testing.allocator, &scene, &.{testUuid(2)}, testUuid(4)));
    try std.testing.expectApproxEqAbs(@as(f32, 15), scene.get(testUuid(2), .transform).?.position.x, 1e-4);
    try expectWorld(&scene, testUuid(2), 10, 2);
    try expectWorld(&scene, testUuid(3), 8, 2);
}

test "a parent under its own child is refused, and an entity moves with a selected ancestor" {
    var scene: Scene2D = .init(std.testing.allocator);
    defer scene.deinit();
    try testFamily(&scene);
    try std.testing.expectError(error.ParentCycle, reparent(Scene2D, std.testing.allocator, &scene, &.{testUuid(1)}, testUuid(3)));
    try std.testing.expectError(error.ParentCycle, reparent(Scene2D, std.testing.allocator, &scene, &.{testUuid(1)}, testUuid(1)));
    try std.testing.expect(!scene.has(testUuid(1), .parent));
    // 2 goes under 4; 3, below 2, keeps 2 as its parent.
    try std.testing.expectEqual(@as(usize, 1), try reparent(Scene2D, std.testing.allocator, &scene, &.{ testUuid(3), testUuid(2) }, testUuid(4)));
    try std.testing.expect(scene.get(testUuid(3), .parent).?.eql(testUuid(2)));
}

test "a copy is offset in the world unless its parent was copied too, and a parent the scene lacks is dropped" {
    var scene: Scene2D = .init(std.testing.allocator);
    defer scene.deinit();
    try testFamily(&scene);
    // Copies of 2 and 3 as `insertCopies` leaves them: 12's parent the original 1, 13's the copy 12.
    try scene.put(testUuid(12), .{ .parent = testUuid(1), .transform = .{ .position = .{ .x = 1, .y = 0, .z = 0.1 } } });
    try scene.put(testUuid(13), .{ .parent = testUuid(12), .transform = .{ .position = .{ .x = 0, .y = 1, .z = 0 } } });
    // And a copy from another scene, whose parent is not here.
    try scene.put(testUuid(14), .{ .parent = testUuid(99), .transform = .{ .position = .{ .x = 7, .y = 7, .z = 0 } } });
    try settleCopies(Scene2D, std.testing.allocator, &scene, &.{ testUuid(12), testUuid(13), testUuid(14) }, .{ .x = 0.5, .y = -0.5, .z = 0 });
    // 12 moves half right and half down in the world, though its parent is turned; 13 follows it.
    try expectWorld(&scene, testUuid(12), 10.5, 1.5);
    try expectWorld(&scene, testUuid(13), 8.5, 1.5);
    // Its depth is its own still, exactly: a depth taken into the world and back rounds — 0.5 + 0.1 −
    // 0.5 is not 0.1 in floats — and the offset moves none.
    try std.testing.expectEqual(@as(f32, 0.1), scene.constGet(testUuid(12), .transform).?.position.z);
    try std.testing.expect(!scene.has(testUuid(14), .parent));
    try expectWorld(&scene, testUuid(14), 7.5, 6.5);
}

test "in a 3D scene a reparent keeps an entity where it is, and a copy is offset in all three axes" {
    const Scene3D = engine.scene3d.Scene3D;
    const allocator = std.testing.allocator;
    var scene = Scene3D.init(allocator);
    defer scene.deinit();
    // A parent turned a quarter about +y and twice the size: its child 1 along its x is at (1, 2, 1).
    try scene.put(testUuid(1), .{ .transform = .{ .position = .{ .x = 1, .y = 2, .z = 3 }, .rotation = .fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, std.math.pi / 2.0), .scale = .{ .x = 2, .y = 2, .z = 2 } } });
    try scene.put(testUuid(2), .{ .parent = testUuid(1), .transform = .{ .position = .{ .x = 1, .y = 0, .z = 0 } } });
    try scene.put(testUuid(3), .{ .transform = .{ .position = .{ .x = -4, .y = 0, .z = 0 } } });
    const World = engine.scene.Hierarchy(Scene3D);
    var placed = try World.build(allocator, &scene, .fail);
    const world_before = placed.world(testUuid(2));
    placed.deinit();
    try std.testing.expectApproxEqAbs(@as(f32, 1), world_before.position.z, 1e-5);

    try std.testing.expectEqual(1, try reparent(Scene3D, allocator, &scene, &.{testUuid(2)}, testUuid(3)));
    placed = try World.build(allocator, &scene, .fail);
    const world_after = placed.world(testUuid(2));
    placed.deinit();
    inline for (.{ "x", "y", "z" }) |axis| try std.testing.expectApproxEqAbs(@field(world_before.position, axis), @field(world_after.position, axis), 1e-4);
    const turned_before = world_before.rotation.rotate(.{ .x = 1, .y = 0, .z = 0 });
    const turned_after = world_after.rotation.rotate(.{ .x = 1, .y = 0, .z = 0 });
    inline for (.{ "x", "y", "z" }) |axis| try std.testing.expectApproxEqAbs(@field(turned_before, axis), @field(turned_after, axis), 1e-4);

    // The copy of the root moves by the offset in the world; its y, which the offset leaves, exactly.
    const y_before = scene.constGet(testUuid(3), .transform).?.position.y;
    try settleCopies(Scene3D, allocator, &scene, &.{testUuid(3)}, .{ .x = 0.5, .y = 0, .z = -0.5 });
    const moved = scene.constGet(testUuid(3), .transform).?.position;
    try std.testing.expectEqual(math.Vec3f{ .x = -3.5, .y = y_before, .z = -0.5 }, moved);

    // Under a parent turned about a slant, an offset up the world moves every coordinate of the copy's
    // own transform: it lands where its original is, half a unit higher.
    try scene.put(testUuid(5), .{ .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = math.Quat.fromEuler(.{ .x = 0.3, .y = 0.5, .z = 0.2 }), .scale = .{ .x = 1.7, .y = 1.7, .z = 1.7 } } });
    try scene.put(testUuid(6), .{ .parent = testUuid(5), .transform = .{ .position = .{ .x = 1, .y = 0.3, .z = 0 } } });
    placed = try World.build(allocator, &scene, .fail);
    const copy_before = placed.world(testUuid(6)).position;
    placed.deinit();
    try settleCopies(Scene3D, allocator, &scene, &.{testUuid(6)}, .{ .x = 0, .y = 0.5, .z = 0 });
    placed = try World.build(allocator, &scene, .fail);
    const copy_after = placed.world(testUuid(6)).position;
    placed.deinit();
    try std.testing.expectApproxEqAbs(copy_before.x, copy_after.x, 1e-5);
    try std.testing.expectApproxEqAbs(copy_before.y + 0.5, copy_after.y, 1e-5);
    try std.testing.expectApproxEqAbs(copy_before.z, copy_after.z, 1e-5);
}
