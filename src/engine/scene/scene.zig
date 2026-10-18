//! Scenes, as a game uses them: entities holding the engine's components and nothing else
//! (`Components`), each named entity's name its tag. A game loads a `Scene`, queries it and builds its
//! live world from it; an editor edits it.
//!
//! **What a scene holds is this; how it is stored and saved is `engine.entities`** —
//! `entities.Store(Components)`, generic so its rules are tested on component sets of their own, and
//! below the systems. This is the one set the engine fixes on top of it. It was `engine.scene`, a
//! name that did not say what it was; the storage was `engine.scene`, which this took.

const std = @import("std");
const asset = @import("asset");
const entities = @import("../entities/entities.zig");

pub const Components = @import("Components.zig");
/// A scene of the engine's components: what a scene asset holds.
pub const Scene = entities.Store(Components);
/// One whole entity, every component optional.
pub const Entity = Scene.Entity;

comptime {
    // The build reads entities' names from scene files under `asset.scene.name_component`, without
    // the engine; this is the component it must be.
    const key = asset.scene.name_component;
    if (!@hasField(Components, key) or @FieldType(Components, key) != entities.Name) {
        @compileError("the build reads an entity's name under \"" ++ key ++ "\" (`asset.scene.name_component`), so that must be the `entities.Name` component");
    }
}

/// What is wrong with a scene's names, by entity.
pub const NameProblem = union(enum) {
    /// An entity whose name is empty: there is no constant to make of it.
    empty: asset.EntityUuid,
    /// Two entities sharing a name, in uuid order.
    duplicate: [2]asset.EntityUuid,
};

/// The first thing wrong with `authored`'s names — `asset.scene.nameProblem`'s rule, applied to a
/// scene in memory — or `null` when every name is one entity's and none is empty. What a tool checks
/// before writing a scene the build would refuse.
pub fn nameProblem(allocator: std.mem.Allocator, authored: *const Scene) !?NameProblem {
    var names: std.ArrayList([]const u8) = .empty;
    defer names.deinit(allocator);
    var uuids: std.ArrayList(asset.EntityUuid) = .empty;
    defer uuids.deinit(allocator);
    var named = authored.constQuery(&.{.name});
    while (named.next()) |entity| {
        try names.append(allocator, entity.name.text());
        try uuids.append(allocator, entity.uuid);
    }
    return switch (asset.scene.nameProblem(names.items) orelse return null) {
        .empty => |index| .{ .empty = uuids.items[index] },
        .duplicate => |pair| .{ .duplicate = .{ uuids.items[pair.first], uuids.items[pair.second] } },
    };
}

fn testUuid(n: u8) asset.EntityUuid {
    return .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

test "a name two entities share is found, naming both, and so is an empty one" {
    var authored: Scene = .init(std.testing.allocator);
    defer authored.deinit();
    try authored.put(testUuid(1), .{ .name = try .fromText("coin") });
    try authored.put(testUuid(2), .{ .name = try .fromText("saw") });
    try authored.put(testUuid(3), .{});
    try std.testing.expectEqual(@as(?NameProblem, null), try nameProblem(std.testing.allocator, &authored));

    try authored.put(testUuid(4), .{ .name = try .fromText("coin") });
    const duplicate = (try nameProblem(std.testing.allocator, &authored)) orelse return error.TestExpectedProblem;
    try std.testing.expect(duplicate.duplicate[0].eql(testUuid(1)));
    try std.testing.expect(duplicate.duplicate[1].eql(testUuid(4)));

    authored.get(testUuid(4), .name).?.* = try .fromText("");
    const empty = (try nameProblem(std.testing.allocator, &authored)) orelse return error.TestExpectedProblem;
    try std.testing.expect(empty.empty.eql(testUuid(4)));
}
