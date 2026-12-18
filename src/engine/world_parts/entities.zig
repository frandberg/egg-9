//! What a live world keeps of its entities, whatever its kind: each one's tag, transform and parent and
//! the handles of what it is in the world's systems, found by its authored uuid, placed with everything
//! under it, removed with it, drawn offset from where it is, and drawn between steps. A world —
//! `World2D`, `World3D` — fills in what its own systems do with an entity's instance: placing it,
//! drawing it, removing it, and whether physics moves it.

const std = @import("std");
const asset = @import("asset");
const utils = @import("utils");
const Tag = @import("../scene/tag.zig").Tag;
const hierarchy = @import("../scene/hierarchy.zig");

const EntityUuid = asset.EntityUuid;

/// The entities of a world spawned from a `Scene`, each identified by a `SlotHandle(tag)` and holding an
/// `Instance` of the world's systems, which `systems` reach on the `World`.
pub fn Entities(
    comptime Scene: type,
    comptime tag: @EnumLiteral(),
    comptime World: type,
    comptime Instance: type,
    comptime systems: struct {
        /// Every instance moved, turned or scaled: its body to the entity's transform, the first, and
        /// its drawables to where it draws, the second — the transform with its draw offset composed
        /// after it.
        place: fn (*World, Instance, Scene.Type(.transform), Scene.Type(.transform)) void,
        /// Every drawable of an instance drawn at a transform, its body left where it is.
        draw: fn (*World, Instance, Scene.Type(.transform)) void,
        /// Whether an instance's body is moved by physics, which a parent's move leaves where it is.
        is_dynamic: fn (*const World, Instance) bool,
        /// An entity gone, named by its id: every instance taken out of its system.
        remove: fn (*World, utils.SlotHandle(tag), Instance) void,
    },
) type {
    return struct {
        entries: utils.SlotMap(tag, Entity),
        /// Each spawned entity's id by its authored uuid.
        uuids: std.AutoHashMapUnmanaged(EntityUuid, Id) = .empty,
        /// The entities whose drawables may not be where they are: each moved in the last step, or
        /// drawn between steps by the last frame. Room for every entity is kept from `spawn`, so
        /// placing never allocates.
        unsettled: std.ArrayList(Id) = .empty,
        /// Steps begun (`beginStep`), wrapping: which step an entity moved in.
        step: u32 = 0,

        const Self = @This();
        const Transform = Scene.Type(.transform);

        /// An entity's identity: a generational handle, so one removed misses rather than reaching
        /// whichever entity took its slot. What the bodies name in a contact.
        pub const Id = utils.SlotHandle(tag);

        pub const Entity = struct {
            /// The authored entity it was spawned from.
            uuid: ?EntityUuid,
            tag: ?Tag,
            /// Where it is — in the world, or in a 2D world's screen layer in points from its anchor:
            /// what every instance is placed by. Changed through the world's `place`, and by its step for
            /// a body physics moved.
            transform: Transform,
            /// Where it is relative to its parent — its transform's own, without one.
            local: Transform,
            /// Where what it draws itself is drawn, in its own frame: at `transform.compose(offset)`,
            /// its body and the entities under it placed by `transform` alone. `.identity` draws it
            /// where it is. Changed through the world's `setDrawOffset`.
            offset: Transform = .identity,
            parent: ?Id,
            instance: Instance,
            /// Where it was when the step it last moved in began: what a frame drawn between steps
            /// blends from.
            previous: Transform,
            /// Its offset when the step it last moved in began, blended from as `previous` is.
            previous_offset: Transform = .identity,
            /// The step it last moved in.
            moved_in: u32,
            /// Whether it is in `unsettled`.
            unsettled: bool = false,
            /// Its first child, and the next of its parent's: its children in uuid order.
            first_child: ?Id = null,
            next_sibling: ?Id = null,
        };

        /// How a frame drawn between steps shows a move: from where the step began, or at its end at
        /// once.
        pub const Arrival = enum { blended, at_once };

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{ .entries = .init(allocator) };
        }

        pub fn deinit(self: *Self, allocator: std.mem.Allocator) void {
            self.unsettled.deinit(allocator);
            self.uuids.deinit(allocator);
            self.entries.deinit();
        }

        /// Every entity of `scene` given an id, in uuid order, placed where `placed` puts it and linked to
        /// its parent, each with no instance yet: the world makes those (`get`).
        pub fn spawn(self: *Self, allocator: std.mem.Allocator, scene: *const Scene, placed: *const hierarchy.Hierarchy(Scene)) std.mem.Allocator.Error!void {
            // Every id first, so a parent later in uuid order is an id when its child is linked.
            for (scene.uuids()) |uuid| {
                const transform = placed.world(uuid);
                const id = try self.entries.create(.{ .uuid = uuid, .tag = null, .transform = transform, .local = transform, .parent = null, .instance = .{}, .previous = transform, .moved_in = self.step });
                try self.uuids.put(allocator, uuid, id);
            }
            // Backwards, each child put first among its parent's: its children end in uuid order.
            var index = scene.uuids().len;
            while (index > 0) {
                index -= 1;
                const uuid = scene.uuids()[index];
                const components = scene.entity(uuid).?;
                const id = self.uuids.get(uuid).?;
                const entity = self.entries.get(id).?;
                entity.tag = components.tag;
                entity.local = components.transform orelse entity.transform;
                const parent_uuid = components.parent orelse continue;
                const parent_id = self.uuids.get(parent_uuid).?;
                const parent = self.entries.get(parent_id).?;
                entity.parent = parent_id;
                entity.next_sibling = parent.first_child;
                parent.first_child = id;
            }
            try self.unsettled.ensureTotalCapacity(allocator, self.entries.count());
        }

        /// The entity `id` names, or `null` once it is removed.
        pub fn get(self: *const Self, id: Id) ?*Entity {
            return self.entries.get(id);
        }

        /// The entity spawned from the authored entity `uuid`, or `null` for one not spawned here, or
        /// removed since.
        pub fn findByUuid(self: *const Self, uuid: EntityUuid) ?Id {
            const id = self.uuids.get(uuid) orelse return null;
            return if (self.entries.get(id) != null) id else null;
        }

        /// A step begins: what moves in it is drawn between where it was and where it ends.
        pub fn beginStep(self: *Self) void {
            self.step +%= 1;
        }

        /// `id` moved, turned or scaled to `transform`, with everything under it, each keeping its place
        /// relative to its parent — except one whose body physics moves, which stays where it is, its
        /// place relative to its parent taken anew, and what is under it with it. Nothing for a removed
        /// entity.
        pub fn place(self: *Self, world: *World, id: Id, transform: Transform, arrival: Arrival) void {
            const entity = self.entries.get(id) orelse return;
            self.markMoving(id, entity, transform, entity.offset, arrival);
            entity.local = if (entity.parent) |parent| (self.entries.get(parent) orelse entity).transform.localize(transform) else transform;
            systems.place(world, entity.instance, transform, drawnAt(transform, entity.offset));
            self.placeChildren(world, entity, arrival);
        }

        /// What `id` itself draws drawn at `offset` in its own frame — at its transform composed with
        /// `offset` — its body and the entities under it left where they are. A frame drawn before the
        /// next step blends the offset from what it was when this step began, as `place` blends a
        /// transform. Nothing for a removed entity.
        pub fn setDrawOffset(self: *Self, world: *World, id: Id, offset: Transform) void {
            const entity = self.entries.get(id) orelse return;
            self.markMoving(id, entity, entity.transform, offset, .blended);
            systems.draw(world, entity.instance, drawnAt(entity.transform, offset));
        }

        /// Where an entity at `transform` draws at `offset`: at no offset `transform` itself, to the
        /// bit, where composing would round. A blend of two identities is one to the bit, so this holds
        /// between steps too.
        fn drawnAt(transform: Transform, offset: Transform) Transform {
            return if (std.meta.eql(offset, Transform.identity)) transform else transform.compose(offset);
        }

        /// `entity` moved to `transform` and drawn at `offset`: where it was and its offset kept as
        /// where its step began, the first time it moves in a step — or `transform` and `offset`
        /// themselves, arriving at once — and it listed to be drawn between steps.
        fn markMoving(self: *Self, id: Id, entity: *Entity, transform: Transform, offset: Transform, arrival: Arrival) void {
            if (entity.moved_in != self.step) {
                entity.previous = entity.transform;
                entity.previous_offset = entity.offset;
                entity.moved_in = self.step;
            }
            entity.transform = transform;
            entity.offset = offset;
            if (arrival == .at_once) {
                entity.previous = transform;
                entity.previous_offset = offset;
            }
            if (!entity.unsettled) {
                // Room for every entity was kept at `spawn`, and an entity is listed once.
                self.unsettled.appendAssumeCapacity(id);
                entity.unsettled = true;
            }
        }

        fn placeChildren(self: *Self, world: *World, parent: *const Entity, arrival: Arrival) void {
            var next = parent.first_child;
            while (next) |id| {
                const child = self.entries.get(id).?;
                next = child.next_sibling;
                // A dynamic body is moved by physics alone; its entity follows it, never its parent, or
                // a tipping crate under a moving platform would snap back to where the platform puts it.
                if (systems.is_dynamic(world, child.instance)) {
                    child.local = parent.transform.localize(child.transform);
                    continue;
                }
                self.markMoving(id, child, parent.transform.compose(child.local), child.offset, arrival);
                systems.place(world, child.instance, child.transform, drawnAt(child.transform, child.offset));
                self.placeChildren(world, child, arrival);
            }
        }

        /// `id` removed, with everything under it, and their instances from the systems. Whether
        /// anything was: `false` for an entity already gone.
        pub fn remove(self: *Self, world: *World, id: Id) bool {
            const entity = self.entries.take(id) catch return false;
            systems.remove(world, id, entity.instance);
            if (entity.uuid) |uuid| _ = self.uuids.remove(uuid);
            // Out of its parent's children, unless the parent is going too.
            if (entity.parent) |parent_id| if (self.entries.get(parent_id)) |parent| {
                if (parent.first_child.?.eql(id)) {
                    parent.first_child = entity.next_sibling;
                } else {
                    var before = self.entries.get(parent.first_child.?).?;
                    while (!before.next_sibling.?.eql(id)) before = self.entries.get(before.next_sibling.?).?;
                    before.next_sibling = entity.next_sibling;
                }
            };
            var next = entity.first_child;
            while (next) |child| {
                next = self.entries.get(child).?.next_sibling;
                _ = self.remove(world, child);
            }
            return true;
        }

        /// Each entity that moved in the last step drawn `step_fraction` of the way from where it was
        /// when the step began, its offset blended the same way; each drawn between steps before and
        /// still since, where it is. Only what moved is drawn again: a still entity's drawables are
        /// never touched.
        pub fn drawBetweenSteps(self: *Self, world: *World, step_fraction: f32) void {
            var kept: usize = 0;
            for (self.unsettled.items) |id| {
                // A removed entity's drawables went with it.
                const entity = self.entries.get(id) orelse continue;
                if (entity.moved_in == self.step) {
                    const offset: Transform = .lerp(entity.previous_offset, entity.offset, step_fraction);
                    systems.draw(world, entity.instance, drawnAt(.lerp(entity.previous, entity.transform, step_fraction), offset));
                    self.unsettled.items[kept] = id;
                    kept += 1;
                } else {
                    systems.draw(world, entity.instance, drawnAt(entity.transform, entity.offset));
                    entity.unsettled = false;
                }
            }
            self.unsettled.shrinkRetainingCapacity(kept);
        }
    };
}

/// A world of one system, which keeps where it was last told to put each entity's body and its
/// drawables: what `Entities` hands its world, read back.
const TestWorld = struct {
    bodies: [2]Transform2D = @splat(.identity),
    drawn: [2]Transform2D = @splat(.identity),

    const Transform2D = @import("math").Transform2D;
    const Scene2D = @import("../scene2d/scene2d.zig").Scene2D;
    const Instance = struct { index: usize = 0 };
    const TestEntities = Entities(Scene2D, .test_entity, TestWorld, Instance, .{
        .place = place,
        .draw = draw,
        .is_dynamic = isDynamic,
        .remove = remove,
    });

    fn place(self: *TestWorld, instance: Instance, transform: Transform2D, drawn: Transform2D) void {
        self.bodies[instance.index] = transform;
        self.drawn[instance.index] = drawn;
    }

    fn draw(self: *TestWorld, instance: Instance, drawn: Transform2D) void {
        self.drawn[instance.index] = drawn;
    }

    fn isDynamic(_: *const TestWorld, _: Instance) bool {
        return false;
    }

    fn remove(_: *TestWorld, _: utils.SlotHandle(.test_entity), _: Instance) void {}

    fn at(x: f32, y: f32) Transform2D {
        return .{ .position = .{ .x = x, .y = y, .z = 0 } };
    }

    /// A jumper at `jumper` with a shadow a unit below it, spawned into `entities`, each put where it
    /// is: the jumper's instance the first of `world`'s, the shadow's the second. The jumper's id.
    fn spawnJumper(world: *TestWorld, entities: *TestEntities, jumper: Transform2D) !TestEntities.Id {
        const hierarchy_of = hierarchy.Hierarchy(Scene2D);
        var scene: Scene2D = .init(std.testing.allocator);
        defer scene.deinit();
        const jumper_uuid: EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000001);
        const shadow_uuid: EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000002);
        try scene.put(jumper_uuid, .{ .transform = jumper });
        try scene.put(shadow_uuid, .{ .transform = at(0, -1), .parent = jumper_uuid });
        var placed = try hierarchy_of.build(std.testing.allocator, &scene, .fail);
        defer placed.deinit();
        try entities.spawn(std.testing.allocator, &scene, &placed);
        const id = entities.findByUuid(jumper_uuid).?;
        entities.get(entities.findByUuid(shadow_uuid).?).?.instance = .{ .index = 1 };
        entities.place(world, id, jumper, .at_once);
        return id;
    }
};

test "an offset draws the entity's own drawables at its transform composed with it, its body and what is under it by transforms alone" {
    const Transform2D = TestWorld.Transform2D;
    var world: TestWorld = .{};
    var entities: TestWorld.TestEntities = .init(std.testing.allocator);
    defer entities.deinit(std.testing.allocator);
    // Turned and stretched, so composing anything with it is no copy of it.
    const jumper: Transform2D = .{ .position = .{ .x = 2, .y = 0, .z = 3 }, .rotation = 0.3, .scale = .{ .x = 2, .y = 3 } };
    const id = try TestWorld.spawnJumper(&world, &entities, jumper);
    const shadow_drawn = world.drawn[1];

    const offset: Transform2D = .{ .position = .{ .x = 0, .y = 1, .z = 0 }, .rotation = 0.5, .scale = .{ .x = 1, .y = 0.5 } };
    entities.setDrawOffset(&world, id, offset);
    try std.testing.expectEqual(jumper.compose(offset), world.drawn[0]);
    try std.testing.expectEqual(jumper, world.bodies[0]);
    try std.testing.expectEqual(jumper, entities.get(id).?.transform);
    try std.testing.expectEqual(shadow_drawn, world.drawn[1]);

    // Moved with its offset on: its body where it is, its drawables offset from there, its shadow
    // placed by where it is alone.
    const moved: Transform2D = .{ .position = .{ .x = 5, .y = 0, .z = 3 }, .rotation = 0.3, .scale = .{ .x = 2, .y = 3 } };
    entities.place(&world, id, moved, .blended);
    try std.testing.expectEqual(moved, world.bodies[0]);
    try std.testing.expectEqual(moved.compose(offset), world.drawn[0]);
    try std.testing.expectEqual(moved.compose(TestWorld.at(0, -1)), world.bodies[1]);
    try std.testing.expectEqual(world.bodies[1], world.drawn[1]);

    // Set back: drawn exactly where it is, not where an identity composed puts it.
    entities.setDrawOffset(&world, id, .identity);
    try std.testing.expectEqual(moved, world.drawn[0]);
    // An entity removed is left alone.
    _ = entities.remove(&world, id);
    entities.setDrawOffset(&world, id, offset);
    try std.testing.expectEqual(moved, world.drawn[0]);
}

test "an offset changed in a step is drawn between steps from its value as the step began, and a teleport takes it at once" {
    var world: TestWorld = .{};
    var entities: TestWorld.TestEntities = .init(std.testing.allocator);
    defer entities.deinit(std.testing.allocator);
    const id = try TestWorld.spawnJumper(&world, &entities, TestWorld.at(2, 0));

    // Risen four in a step: half a step past it, halfway up; its shadow where it was.
    entities.beginStep();
    entities.setDrawOffset(&world, id, TestWorld.at(0, 4));
    entities.drawBetweenSteps(&world, 0.5);
    try std.testing.expectEqual(TestWorld.at(2, 2), world.drawn[0]);
    try std.testing.expectEqual(TestWorld.at(2, -1), world.drawn[1]);
    // Moved too in the same step: both blended, the offset in its frame.
    entities.place(&world, id, TestWorld.at(4, 0), .blended);
    entities.drawBetweenSteps(&world, 0.5);
    try std.testing.expectEqual(TestWorld.at(3, 2), world.drawn[0]);
    try std.testing.expectEqual(TestWorld.at(3, -1), world.drawn[1]);
    // A step that changes nothing: drawn where it is, whatever the fraction.
    entities.beginStep();
    entities.drawBetweenSteps(&world, 0.5);
    try std.testing.expectEqual(TestWorld.at(4, 4), world.drawn[0]);

    // Coming down to two in the next: from four, where it was as the step began.
    entities.beginStep();
    entities.setDrawOffset(&world, id, TestWorld.at(0, 2));
    entities.drawBetweenSteps(&world, 0.5);
    try std.testing.expectEqual(TestWorld.at(4, 3), world.drawn[0]);
    // Then teleported: drawn at its new offset at once, not between.
    entities.place(&world, id, TestWorld.at(10, 0), .at_once);
    entities.drawBetweenSteps(&world, 0.5);
    try std.testing.expectEqual(TestWorld.at(10, 2), world.drawn[0]);
    try std.testing.expectEqual(TestWorld.at(10, -1), world.drawn[1]);
}
