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
const Hierarchy = engine.scene.Hierarchy(engine.scene2d.Scene2D);
const EntityUuid = engine.asset.EntityUuid;

/// `uuids` with every descendant of each: what a copy carries and a delete takes. Each once, in the
/// order met. Caller owns it.
pub fn collectWithDescendants(allocator: std.mem.Allocator, scene: *const Scene2D, uuids: []const EntityUuid) Hierarchy.BuildError![]EntityUuid {
    var placed = try Hierarchy.build(allocator, scene, .as_root);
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
pub fn reparent(allocator: std.mem.Allocator, scene: *Scene2D, uuids: []const EntityUuid, parent: ?EntityUuid) (Hierarchy.BuildError || engine.scene.storage.ReplaceError)!usize {
    var placed = try Hierarchy.build(allocator, scene, .as_root);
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
            transform.* = .{ .position = local.position, .rotation = local.rotation, .scale = local.scale };
        }
        if (parent) |above| try scene.set(uuid, .parent, above) else _ = scene.remove(uuid, .parent);
        moved += 1;
    }
    return moved;
}

/// Pasted copies, settled into `scene`: a copy whose parent the scene does not hold — the fragment
/// came from another scene — becomes a root; then each copy whose parent was not copied with it is
/// moved `offset` in the world, its children following it, so a paste is seen beside its original
/// rather than hidden on top.
pub fn settleCopies(allocator: std.mem.Allocator, scene: *Scene2D, copies: []const EntityUuid, offset: math.Vec2f) Hierarchy.BuildError!void {
    for (copies) |uuid| if (scene.get(uuid, .parent)) |parent| {
        if (!scene.contains(parent.*)) _ = scene.remove(uuid, .parent);
    };
    var placed = try Hierarchy.build(allocator, scene, .as_root);
    defer placed.deinit();
    for (copies) |uuid| {
        // An override entry's transform is its entity's, relative to where its prefab hangs it: no
        // place of its own to move.
        if (scene.isOverrideEntry(uuid)) continue;
        const parent = placed.parent(uuid);
        if (parent) |above| if (isAmong(copies, above)) continue;
        const transform = scene.get(uuid, .transform) orelse continue;
        const world = placed.world(uuid);
        const shifted = math.Vec2f{ .x = world.position.x + offset.x, .y = world.position.y + offset.y };
        const local = if (parent) |above| placed.world(above).applyInverse(shifted) else shifted;
        transform.position.x = local.x;
        transform.position.y = local.y;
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
    var placed = try Hierarchy.build(std.testing.allocator, scene, .fail);
    defer placed.deinit();
    const world = placed.world(uuid);
    try std.testing.expectApproxEqAbs(x, world.position.x, 1e-4);
    try std.testing.expectApproxEqAbs(y, world.position.y, 1e-4);
}

test "a child is collected with its parent, and its own children with it" {
    var scene: Scene2D = .init(std.testing.allocator);
    defer scene.deinit();
    try testFamily(&scene);
    const all = try collectWithDescendants(std.testing.allocator, &scene, &.{ testUuid(4), testUuid(1) });
    defer std.testing.allocator.free(all);
    try std.testing.expectEqual(@as(usize, 4), all.len);
    // A child selected beside its parent is collected once.
    const once = try collectWithDescendants(std.testing.allocator, &scene, &.{ testUuid(2), testUuid(1) });
    defer std.testing.allocator.free(once);
    try std.testing.expectEqual(@as(usize, 3), once.len);
}

test "a reparented entity stays where it is in the world, and its children with it" {
    var scene: Scene2D = .init(std.testing.allocator);
    defer scene.deinit();
    try testFamily(&scene);
    try expectWorld(&scene, testUuid(2), 10, 2);
    // To the top: its transform becomes its world placement.
    try std.testing.expectEqual(@as(usize, 1), try reparent(std.testing.allocator, &scene, &.{testUuid(2)}, null));
    try std.testing.expect(!scene.has(testUuid(2), .parent));
    try expectWorld(&scene, testUuid(2), 10, 2);
    try expectWorld(&scene, testUuid(3), 8, 2);
    // Under the root at (-5, 0): 15 to its right, its child still 2 to the left of it.
    try std.testing.expectEqual(@as(usize, 1), try reparent(std.testing.allocator, &scene, &.{testUuid(2)}, testUuid(4)));
    try std.testing.expectApproxEqAbs(@as(f32, 15), scene.get(testUuid(2), .transform).?.position.x, 1e-4);
    try expectWorld(&scene, testUuid(2), 10, 2);
    try expectWorld(&scene, testUuid(3), 8, 2);
}

test "a parent under its own child is refused, and an entity moves with a selected ancestor" {
    var scene: Scene2D = .init(std.testing.allocator);
    defer scene.deinit();
    try testFamily(&scene);
    try std.testing.expectError(error.ParentCycle, reparent(std.testing.allocator, &scene, &.{testUuid(1)}, testUuid(3)));
    try std.testing.expectError(error.ParentCycle, reparent(std.testing.allocator, &scene, &.{testUuid(1)}, testUuid(1)));
    try std.testing.expect(!scene.has(testUuid(1), .parent));
    // 2 goes under 4; 3, below 2, keeps 2 as its parent.
    try std.testing.expectEqual(@as(usize, 1), try reparent(std.testing.allocator, &scene, &.{ testUuid(3), testUuid(2) }, testUuid(4)));
    try std.testing.expect(scene.get(testUuid(3), .parent).?.eql(testUuid(2)));
}

test "a copy is offset in the world unless its parent was copied too, and a parent the scene lacks is dropped" {
    var scene: Scene2D = .init(std.testing.allocator);
    defer scene.deinit();
    try testFamily(&scene);
    // Copies of 2 and 3 as `insertCopies` leaves them: 12's parent the original 1, 13's the copy 12.
    try scene.put(testUuid(12), .{ .parent = testUuid(1), .transform = .{ .position = .{ .x = 1, .y = 0, .z = 0 } } });
    try scene.put(testUuid(13), .{ .parent = testUuid(12), .transform = .{ .position = .{ .x = 0, .y = 1, .z = 0 } } });
    // And a copy from another scene, whose parent is not here.
    try scene.put(testUuid(14), .{ .parent = testUuid(99), .transform = .{ .position = .{ .x = 7, .y = 7, .z = 0 } } });
    try settleCopies(std.testing.allocator, &scene, &.{ testUuid(12), testUuid(13), testUuid(14) }, .{ .x = 0.5, .y = -0.5 });
    // 12 moves half right and half down in the world, though its parent is turned; 13 follows it.
    try expectWorld(&scene, testUuid(12), 10.5, 1.5);
    try expectWorld(&scene, testUuid(13), 8.5, 1.5);
    try std.testing.expect(!scene.has(testUuid(14), .parent));
    try expectWorld(&scene, testUuid(14), 7.5, 6.5);
}
