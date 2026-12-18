//! What a live world keeps of its entities, whatever its kind: each one's tag, transform and parent and
//! the handles of what it is in the world's systems, found by its authored uuid, placed with everything
//! under it, removed with it, and drawn between steps. A world — `World2D`, `World3D` — fills in what
//! its own systems do with an entity's instance: placing it, drawing it, removing it, and whether
//! physics moves it.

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
        /// Every instance moved, turned or scaled to a transform: its body too.
        place: fn (*World, Instance, Scene.Type(.transform)) void,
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
            parent: ?Id,
            instance: Instance,
            /// Where it was when the step it last moved in began: what a frame drawn between steps
            /// blends from.
            previous: Transform,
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
            self.markMoving(id, entity, transform, arrival);
            entity.local = if (entity.parent) |parent| (self.entries.get(parent) orelse entity).transform.localize(transform) else transform;
            systems.place(world, entity.instance, transform);
            self.placeChildren(world, entity, arrival);
        }

        /// `entity` moved to `transform`: where it was kept as where its step began, the first time it
        /// moves in a step — or `transform` itself, arriving at once — and it listed to be drawn between
        /// steps.
        fn markMoving(self: *Self, id: Id, entity: *Entity, transform: Transform, arrival: Arrival) void {
            if (entity.moved_in != self.step) {
                entity.previous = entity.transform;
                entity.moved_in = self.step;
            }
            entity.transform = transform;
            if (arrival == .at_once) entity.previous = transform;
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
                self.markMoving(id, child, parent.transform.compose(child.local), arrival);
                systems.place(world, child.instance, child.transform);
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
        /// when the step began; each drawn between steps before and still since, where it is. Only what
        /// moved is drawn again: a still entity's drawables are never touched.
        pub fn drawBetweenSteps(self: *Self, world: *World, step_fraction: f32) void {
            var kept: usize = 0;
            for (self.unsettled.items) |id| {
                // A removed entity's drawables went with it.
                const entity = self.entries.get(id) orelse continue;
                if (entity.moved_in == self.step) {
                    systems.draw(world, entity.instance, .lerp(entity.previous, entity.transform, step_fraction));
                    self.unsettled.items[kept] = id;
                    kept += 1;
                } else {
                    systems.draw(world, entity.instance, entity.transform);
                    entity.unsettled = false;
                }
            }
            self.unsettled.shrinkRetainingCapacity(kept);
        }
    };
}
