//! Which entities are selected, and which of them is the *primary* — the one the inspector shows and
//! a gizmo is drawn on.
//!
//! An ordered set, so the order things were picked in survives: the primary is the last one picked,
//! and a selection pasted or duplicated keeps its order.

const std = @import("std");
const engine = @import("egg-9");

const EntityUuid = engine.asset.EntityUuid;

const Selection = @This();

items: std.AutoArrayHashMapUnmanaged(EntityUuid, void) = .empty,
primary: ?EntityUuid = null,

pub fn deinit(self: *Selection, allocator: std.mem.Allocator) void {
    self.items.deinit(allocator);
}

pub fn contains(self: *const Selection, uuid: EntityUuid) bool {
    return self.items.contains(uuid);
}

/// Whether an ancestor of `uuid` in `hierarchy` — its parent, its parent's parent, and so on — is
/// selected: what carries it along when the selection moves.
pub fn containsAncestorOf(self: *const Selection, comptime Scene: type, hierarchy: *const engine.scene.Hierarchy(Scene), uuid: EntityUuid) bool {
    var at = hierarchy.parent(uuid);
    while (at) |ancestor| : (at = hierarchy.parent(ancestor)) {
        if (self.contains(ancestor)) return true;
    }
    return false;
}

pub fn count(self: *const Selection) usize {
    return self.items.count();
}

pub fn uuids(self: *const Selection) []const EntityUuid {
    return self.items.keys();
}

pub fn clear(self: *Selection) void {
    self.items.clearRetainingCapacity();
    self.primary = null;
}

/// Exactly `uuid` — a plain click.
pub fn set(self: *Selection, allocator: std.mem.Allocator, uuid: EntityUuid) std.mem.Allocator.Error!void {
    self.clear();
    try self.add(allocator, uuid);
}

/// `uuid` as well, and now the primary — a shift-click in the viewport.
pub fn add(self: *Selection, allocator: std.mem.Allocator, uuid: EntityUuid) std.mem.Allocator.Error!void {
    try self.items.put(allocator, uuid, {});
    self.primary = uuid;
}

/// In if it was out, out if it was in — a ctrl- or cmd-click. Taking out the primary hands the role
/// to the most recently picked of what is left.
pub fn toggle(self: *Selection, allocator: std.mem.Allocator, uuid: EntityUuid) std.mem.Allocator.Error!void {
    if (self.items.orderedRemove(uuid)) {
        if (self.primary) |primary| if (primary.eql(uuid)) self.repickPrimary();
    } else try self.add(allocator, uuid);
}

/// A box's worth: these replace the selection, or join it when `additive`. The last of them becomes
/// the primary; an empty box clears a non-additive selection and leaves an additive one alone.
pub fn setMany(self: *Selection, allocator: std.mem.Allocator, picked: []const EntityUuid, additive: bool) std.mem.Allocator.Error!void {
    if (!additive) self.clear();
    for (picked) |uuid| try self.add(allocator, uuid);
}

/// Everything from the primary to `to` in `order` — a shift-click in a list — replacing the selection.
/// With no primary, or one not in `order`, just `to`.
pub fn selectRange(self: *Selection, allocator: std.mem.Allocator, order: []const EntityUuid, to: EntityUuid) std.mem.Allocator.Error!void {
    const anchor = self.primary orelse return self.set(allocator, to);
    const from_index = indexOf(order, anchor) orelse return self.set(allocator, to);
    const to_index = indexOf(order, to) orelse return;
    self.items.clearRetainingCapacity();
    const low = @min(from_index, to_index);
    const high = @max(from_index, to_index);
    for (order[low .. high + 1]) |uuid| try self.items.put(allocator, uuid, {});
    // The anchor stays the anchor, so the next shift-click extends from the same place.
    self.primary = anchor;
}

/// Drop what `scene` no longer has — after a delete, an undo, a revert.
pub fn prune(self: *Selection, comptime Scene: type, scene: *const Scene) void {
    var index: usize = 0;
    while (index < self.items.count()) {
        if (scene.contains(self.items.keys()[index])) {
            index += 1;
        } else self.items.orderedRemoveAt(index);
    }
    if (self.primary) |primary| if (!self.items.contains(primary)) self.repickPrimary();
}

fn repickPrimary(self: *Selection) void {
    const keys = self.items.keys();
    self.primary = if (keys.len > 0) keys[keys.len - 1] else null;
}

fn indexOf(order: []const EntityUuid, uuid: EntityUuid) ?usize {
    for (order, 0..) |candidate, index| if (candidate.eql(uuid)) return index;
    return null;
}

fn testUuid(n: u8) EntityUuid {
    return EntityUuid.fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

test "an entity whose parent, or its parent's parent, is selected has a selected ancestor" {
    const allocator = std.testing.allocator;
    var scene: engine.scene2d.Scene2D = .init(allocator);
    defer scene.deinit();
    try scene.put(testUuid(1), .{});
    try scene.put(testUuid(2), .{ .parent = testUuid(1) });
    try scene.put(testUuid(3), .{ .parent = testUuid(2) });
    try scene.put(testUuid(4), .{});
    var placed = try engine.scene.Hierarchy(engine.scene2d.Scene2D).build(allocator, &scene, .fail);
    defer placed.deinit();
    var selection: Selection = .{};
    defer selection.deinit(allocator);
    try selection.setMany(allocator, &.{ testUuid(1), testUuid(3), testUuid(4) }, false);
    try std.testing.expect(!selection.containsAncestorOf(engine.scene2d.Scene2D, &placed, testUuid(1)));
    // Its grandparent is selected.
    try std.testing.expect(selection.containsAncestorOf(engine.scene2d.Scene2D, &placed, testUuid(3)));
    try std.testing.expect(!selection.containsAncestorOf(engine.scene2d.Scene2D, &placed, testUuid(4)));
}

test "a toggle takes out what was in and hands the primary on" {
    const gpa = std.testing.allocator;
    var selection: Selection = .{};
    defer selection.deinit(gpa);
    try selection.set(gpa, testUuid(1));
    try selection.toggle(gpa, testUuid(2));
    try selection.toggle(gpa, testUuid(3));
    try std.testing.expect(selection.primary.?.eql(testUuid(3)));

    try selection.toggle(gpa, testUuid(3));
    try std.testing.expect(!selection.contains(testUuid(3)));
    try std.testing.expect(selection.primary.?.eql(testUuid(2)));
    try std.testing.expectEqual(@as(usize, 2), selection.count());
}

test "a box replaces the selection, or joins it when additive" {
    const gpa = std.testing.allocator;
    var selection: Selection = .{};
    defer selection.deinit(gpa);
    try selection.set(gpa, testUuid(1));
    try selection.setMany(gpa, &.{ testUuid(2), testUuid(3) }, false);
    try std.testing.expect(!selection.contains(testUuid(1)));
    try std.testing.expectEqual(@as(usize, 2), selection.count());

    try selection.setMany(gpa, &.{testUuid(4)}, true);
    try std.testing.expectEqual(@as(usize, 3), selection.count());
    try std.testing.expect(selection.primary.?.eql(testUuid(4)));

    // An empty additive box leaves things alone; an empty plain one clears.
    try selection.setMany(gpa, &.{}, true);
    try std.testing.expectEqual(@as(usize, 3), selection.count());
    try selection.setMany(gpa, &.{}, false);
    try std.testing.expectEqual(@as(usize, 0), selection.count());
}

test "a shift-click selects the range from the anchor, which stays the anchor" {
    const gpa = std.testing.allocator;
    var selection: Selection = .{};
    defer selection.deinit(gpa);
    const order = [_]EntityUuid{ testUuid(1), testUuid(2), testUuid(3), testUuid(4), testUuid(5) };
    try selection.set(gpa, testUuid(4));
    try selection.selectRange(gpa, &order, testUuid(2));
    try std.testing.expectEqual(@as(usize, 3), selection.count());
    for ([_]u8{ 2, 3, 4 }) |n| try std.testing.expect(selection.contains(testUuid(n)));
    // Extending again goes from the same anchor, not from where the last range ended.
    try selection.selectRange(gpa, &order, testUuid(5));
    try std.testing.expectEqual(@as(usize, 2), selection.count());
    try std.testing.expect(selection.contains(testUuid(4)) and selection.contains(testUuid(5)));
}

test "pruning drops what the scene lost and repicks the primary" {
    const gpa = std.testing.allocator;
    var selection: Selection = .{};
    defer selection.deinit(gpa);
    try selection.setMany(gpa, &.{ testUuid(1), testUuid(2), testUuid(3) }, false);
    var scene: engine.scene2d.Scene2D = .init(gpa);
    defer scene.deinit();
    try scene.put(testUuid(2), .{});
    selection.prune(engine.scene2d.Scene2D, &scene);
    try std.testing.expectEqual(@as(usize, 1), selection.count());
    try std.testing.expect(selection.primary.?.eql(testUuid(2)));
}
