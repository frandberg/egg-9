//! The engine's entity system, opt-in: a scene loaded and its entities spawned into its systems, each
//! entity its tag and transform, its parent, the handles of its instances in the scene's systems
//! (`Instance`), and whatever the app keeps per entity (`Data`). It owns the scene it spawns
//! (`scene`), and everything an entity is, and every operation on one, is here: the scene knows no
//! shape of an entity. An app with a layout of its own walks `Scene.spawned` and adds what it wants to
//! the scene's systems itself, keeping the handles its way; this is that, written once, plus what
//! every app does with its entities after: moving one with what is under it, removing one with what is
//! under it, and stepping the scene with what the physics moved carried to everything else an entity
//! draws.
//!
//! What one system does stays that system's, reached through `scene`: rendering
//! (`scene.render`), the debug view, the camera, an animator's parameters (`scene.animators.set`), a
//! text's string, physics queries. A frame is the app's own logic, `update`, then `scene.render`.

const std = @import("std");
const math = @import("math");
const core = @import("core");
const asset = @import("asset");
const utils = @import("utils");
const scenes = @import("../scene/scenes.zig");
const physics = @import("../physics/physics.zig");
const sprites = @import("../renderer2d/sprite/sprites.zig");
const lights = @import("../renderer2d/light/lights.zig");
const texts = @import("../renderer2d/text/texts.zig");
const shapes = @import("../renderer2d/shape/shapes.zig");
const tilemaps = @import("../renderer2d/tilemap/tilemaps.zig");

const EntityUuid = asset.EntityUuid;

/// A scene's live entities, each holding `Data` of the app's own beside what the engine needs of it.
pub fn Entities(comptime Data: type) type {
    return struct {
        const Self = @This();

        /// An entity's identity: a generational handle, so one removed misses rather than reaching
        /// whichever entity took its slot. What the scene's bodies name in a contact.
        pub const Id = utils.SlotHandle(.entity);
        /// The scene these entities are spawned into.
        pub const Scene = scenes.Scene(Id);

        /// What an entity is in the scene's systems: a handle into each one it has an instance in, the
        /// rest `null`.
        pub const Instance = struct {
            body: ?physics.BodyHandle = null,
            sprite: ?sprites.SpriteSet.Handle = null,
            animator: ?sprites.AnimatorSet.Handle = null,
            light: ?lights.LightSet.Handle = null,
            text: ?texts.TextSet.Handle = null,
            shape: ?shapes.ShapeSet.Handle = null,
            tilemap: ?tilemaps.TilemapSet.Handle = null,
            tilemap_collider: ?physics.tilemap.TilemapColliderSet.Handle = null,
        };

        pub const Entity = struct {
            /// The authored entity it was spawned from; `null` for one the app made itself.
            uuid: ?EntityUuid,
            tag: ?scenes.Tag,
            /// Where it is: in the world, or in points from its anchor on the screen layer.
            transform: math.Transform2D,
            /// Where it is relative to its parent — its transform's own, without one.
            local: math.Transform2D,
            parent: ?Id,
            instance: Instance,
            data: Data,
        };

        allocator: std.mem.Allocator,
        /// The scene they are spawned into: its systems, its settings, its camera — where an app
        /// reaches what one system does.
        scene: Scene,
        entries: utils.SlotMap(.entity, Entity),
        /// The authored uuid of each spawned entity's, for the app to find the ones it names by the
        /// build's generated constants.
        uuids: std.AutoHashMapUnmanaged(EntityUuid, Id) = .empty,

        /// The scene asset `handle` loaded (`scene.load`) and spawned (`init`). Errors: the load's, and
        /// `init`'s.
        pub fn load(allocator: std.mem.Allocator, assets: core.Assets, handle: asset.SceneHandle, context: anytype, comptime hook: anytype) !Self {
            return init(allocator, try scenes.load(Id, allocator, assets, handle), context, hook);
        }

        /// Every entity of `scene` spawned — its instances made in the scene's systems, in uuid order —
        /// and kept here with its parent as an `Id`, its `Data` what `hook(context, authored)` returns:
        /// the app's meaning for it, a role by tag or prefab. With `void` data, `hook` is `null`. The
        /// scene is these entities' from here, freed by `deinit` — and on a failure: a hook's error, or
        /// an instance that cannot be made (`instantiate`).
        pub fn init(allocator: std.mem.Allocator, scene: Scene, context: anytype, comptime hook: anytype) !Self {
            var self: Self = .{ .allocator = allocator, .scene = scene, .entries = .init(allocator) };
            errdefer self.deinit();
            // Every id first, so a parent later in uuid order is an id when its child is made.
            var reserving = self.scene.spawned();
            while (reserving.next()) |authored| {
                const id = try self.entries.create(undefined);
                try self.uuids.put(allocator, authored.uuid, id);
                self.entries.get(id).?.* = .{ .uuid = authored.uuid, .tag = null, .transform = authored.transform, .local = .identity, .parent = null, .instance = .{}, .data = undefined };
            }
            var spawned = self.scene.spawned();
            while (spawned.next()) |authored| {
                const id = self.uuids.get(authored.uuid).?;
                const data: Data = if (@TypeOf(hook) == @TypeOf(null)) {} else try hook(context, authored);
                const parent = if (authored.components.parent) |uuid| self.uuids.get(uuid) else null;
                const local = if (authored.components.transform) |transform| transform else authored.transform;
                const entity = self.entries.get(id).?;
                entity.* = .{ .uuid = authored.uuid, .tag = authored.components.tag, .transform = authored.transform, .local = local, .parent = parent, .instance = .{}, .data = data };
                entity.instance = try instantiate(&self.scene, authored, id);
            }
            return self;
        }

        /// The entities and their scene freed, every instance with its system.
        pub fn deinit(self: *Self) void {
            self.uuids.deinit(self.allocator);
            self.entries.deinit();
            self.scene.deinit();
        }

        /// `authored` put in `scene`'s systems, its bodies naming `id`: a sprite and its animator, a
        /// light, a text, a shape, a tilemap and its collider, a body — whichever it has. An animation
        /// whose first state its atlas lacks is logged, and the sprite stands still. On an error, what
        /// was made is removed again: a sprite, map or font that cannot be loaded, or a body
        /// `addFromDesc` refuses.
        fn instantiate(scene: *Scene, authored: Scene.Authored, id: Id) !Instance {
            var instance: Instance = .{};
            errdefer removeInstance(scene, instance);
            const components = authored.components;
            const transform = authored.transform;
            if (components.sprite) |sprite| {
                instance.sprite = try scene.sprites.add(&scene.assets, sprite, transform, authored.space);
                if (components.animation) |animation| {
                    instance.animator = scene.animators.add(&scene.assets, sprite.ref, animation, instance.sprite.?) catch |err| switch (err) {
                        error.UnknownAtlasAnimation => null,
                        else => return err,
                    };
                }
            }
            if (components.light) |light| instance.light = try scene.lights.add(light, transform);
            if (components.text) |text| instance.text = try scene.texts.add(&scene.assets, text, transform, authored.space);
            if (components.shape) |shape| instance.shape = try scene.shapes.add(shape, transform, authored.space);
            if (components.tilemap) |tilemap| instance.tilemap = try scene.tilemaps.add(&scene.assets, tilemap, transform);
            if (components.body) |desc| instance.body = try scene.world.addFromDesc(desc, transform.xy(), transform.rotation, transform.scale, id);
            if (components.tilemap_collider) |collider| {
                const map = try scene.assets.loadTilemap(collider.map);
                instance.tilemap_collider = try scene.tilemap_colliders.add(Id, &scene.world, map, collider, .{ .placement = transform, .pitch = map.cell_size }, id);
            }
            return instance;
        }

        /// Every instance moved, turned or scaled to `transform` — its body moved and turned, never
        /// rescaled (`World.setTransform`). A tilemap collider's bodies stay where they were made.
        fn placeInstance(scene: *Scene, instance: Instance, transform: math.Transform2D) !void {
            if (instance.body) |body| scene.world.setTransform(body, transform);
            if (instance.sprite) |sprite| scene.sprites.setTransform(sprite, transform);
            if (instance.light) |light| scene.lights.setTransform(light, transform);
            if (instance.text) |text| scene.texts.setTransform(text, transform);
            if (instance.shape) |shape| scene.shapes.setTransform(shape, transform);
            if (instance.tilemap) |tilemap| try scene.tilemaps.setTransform(&scene.assets, tilemap, transform);
        }

        fn removeInstance(scene: *Scene, instance: Instance) void {
            if (instance.body) |body| scene.world.remove(body);
            if (instance.animator) |animator| scene.animators.remove(animator);
            if (instance.sprite) |sprite| scene.sprites.remove(sprite);
            if (instance.light) |light| scene.lights.remove(light);
            if (instance.text) |text| scene.texts.remove(text);
            if (instance.shape) |shape| scene.shapes.remove(shape);
            if (instance.tilemap) |tilemap| scene.tilemaps.remove(tilemap);
            if (instance.tilemap_collider) |collider| scene.tilemap_colliders.remove(Id, &scene.world, collider);
        }

        /// The entity `id` names, or `null` once it is removed.
        pub fn get(self: *const Self, id: Id) ?*Entity {
            return self.entries.get(id);
        }

        /// The entity spawned from the authored entity `uuid` — an `asset_names.<scene>_entities`
        /// constant — or `null` for one not spawned here, or removed since.
        pub fn findByUuid(self: *const Self, uuid: EntityUuid) ?Id {
            const id = self.uuids.get(uuid) orelse return null;
            return if (self.entries.get(id) != null) id else null;
        }

        /// `id` moved, turned or scaled to `transform`, with everything under it, each keeping its
        /// place relative to its parent; every one's instances follow. Errors: a tilemap's tiles built
        /// again where it now is.
        pub fn place(self: *Self, id: Id, transform: math.Transform2D) !void {
            const entity = self.entries.get(id) orelse return;
            entity.transform = transform;
            entity.local = if (entity.parent) |parent| (self.entries.get(parent) orelse entity).transform.localize(transform) else transform;
            try placeInstance(&self.scene, entity.instance, transform);
            try self.placeChildren(id);
        }

        fn placeChildren(self: *Self, parent: Id) !void {
            const placed = (self.entries.get(parent) orelse return).transform;
            var it = self.entries.iterator();
            while (it.next()) |entry| {
                const child = entry.value;
                const of = child.parent orelse continue;
                if (!of.eql(parent)) continue;
                child.transform = placed.compose(child.local);
                try placeInstance(&self.scene, child.instance, child.transform);
                try self.placeChildren(entry.handle);
            }
        }

        /// One step of `dt` seconds: the scene stepped (`Scene.update` — physics, then the animators),
        /// then every entity whose body moved or turned placed where the body now is, with everything
        /// under it, so what it draws follows — a body the app moved itself since the last step too.
        /// The step's contacts, valid until the next `update`; each names two of these entities.
        pub fn update(self: *Self, dt: f32) ![]const Scene.Physics.Contact {
            const contacts = try self.scene.update(dt);
            try self.syncBodies();
            return contacts;
        }

        /// Every entity whose body is not where it is placed, placed there. Static bodies never move, and
        /// are skipped.
        fn syncBodies(self: *Self) !void {
            var it = self.entries.iterator();
            while (it.next()) |entry| {
                const entity = entry.value;
                const body = self.scene.world.get(entity.instance.body orelse continue) orelse continue;
                if (body.kind == .static) continue;
                if (body.position.x == entity.transform.position.x and body.position.y == entity.transform.position.y and body.rotation == entity.transform.rotation) continue;
                var moved = entity.transform;
                moved.position.x = body.position.x;
                moved.position.y = body.position.y;
                moved.rotation = body.rotation;
                try self.place(entry.handle, moved);
            }
        }

        /// `id` removed, with everything under it, their instances from the scene. Returns whether
        /// anything was: `false` for an entity already gone — a coin two contacts both name.
        pub fn remove(self: *Self, id: Id) bool {
            const entity = self.entries.take(id) catch return false;
            removeInstance(&self.scene, entity.instance);
            if (entity.uuid) |uuid| _ = self.uuids.remove(uuid);
            var it = self.entries.iterator();
            while (it.next()) |entry| {
                const of = entry.value.parent orelse continue;
                if (of.eql(id)) _ = self.remove(entry.handle);
            }
            return true;
        }
    };
}

fn testUuid(n: u8) EntityUuid {
    return .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

fn at(x: f32, y: f32) math.Transform2D {
    return .{ .position = .{ .x = x, .y = y, .z = 0 } };
}

const Role = enum { mover, scenery };

/// A kinematic box turning by itself with a light under it, a crate under that, and a light under the
/// crate; and a lamp on its own — spawned with a role each.
const TestWorld = struct {
    entities: Entities(Role),

    fn init() !TestWorld {
        var authored: scenes.SceneData = .init(std.testing.allocator);
        errdefer authored.deinit();
        const box: @import("../physics/physics.zig").BodyDesc = .{ .collider = .{ .shape = .{ .box = .{ .half_extents = .{ .x = 0.5, .y = 0.5 } } } }, .kind = .kinematic, .angular_velocity = std.math.pi / 2.0 };
        try authored.put(testUuid(1), .{ .tag = try .fromText("spinner"), .transform = at(0, 0), .body = box });
        try authored.put(testUuid(2), .{ .tag = try .fromText("glow"), .parent = testUuid(1), .transform = at(1, 0), .light = .{} });
        var crate = box;
        crate.angular_velocity = 0;
        try authored.put(testUuid(3), .{ .tag = try .fromText("crate"), .parent = testUuid(1), .transform = at(0, 2), .body = crate });
        try authored.put(testUuid(4), .{ .tag = try .fromText("crate_glow"), .parent = testUuid(3), .transform = at(0, 1), .light = .{} });
        try authored.put(testUuid(5), .{ .tag = try .fromText("lamp"), .transform = at(5, 0), .light = .{} });
        // Before its parent in uuid order, so its parent's id must exist before the lamp is spawned.
        try authored.put(testUuid(0), .{ .tag = try .fromText("wick"), .parent = testUuid(5), .transform = at(0, 1), .light = .{} });
        var context: u8 = 0;
        const scene: Entities(Role).Scene = try .init(std.testing.allocator, .{ .ctx = &context, .vtab = undefined }, authored);
        return .{ .entities = try .init(std.testing.allocator, scene, {}, struct {
            fn role(_: void, spawned: Entities(Role).Scene.Authored) !Role {
                return if (spawned.components.body != null) .mover else .scenery;
            }
        }.role) };
    }

    fn deinit(self: *TestWorld) void {
        self.entities.deinit();
    }

    fn lightOf(self: *TestWorld, uuid: EntityUuid) math.Vec3f {
        const entity = self.entities.get(self.entities.findByUuid(uuid).?).?;
        return self.entities.scene.lights.get(entity.instance.light.?).?.transform.position;
    }
};

test "spawned entities keep their parents as ids, their data the hook's, and their bodies name them" {
    var world: TestWorld = try .init();
    defer world.deinit();
    const spinner = world.entities.findByUuid(testUuid(1)).?;
    const glow = world.entities.get(world.entities.findByUuid(testUuid(2)).?).?;
    try std.testing.expect(glow.parent.?.eql(spinner));
    try std.testing.expectEqual(Role.scenery, glow.data);
    try std.testing.expectEqual(Role.mover, world.entities.get(spinner).?.data);
    const body = world.entities.scene.world.get(world.entities.get(spinner).?.instance.body.?).?;
    try std.testing.expect(body.user.eql(spinner));
    // A parent later in uuid order is an id too, and its child is placed under it.
    const wick = world.entities.get(world.entities.findByUuid(testUuid(0)).?).?;
    try std.testing.expect(wick.parent.?.eql(world.entities.findByUuid(testUuid(5)).?));
    try std.testing.expectEqual(@as(f32, 1), world.lightOf(testUuid(0)).y);
}

test "a turning body turns what is under it about it, and a child with a body of its own moves once" {
    var world: TestWorld = try .init();
    defer world.deinit();
    // A quarter turn in one second: the glow a unit to the right goes a unit up.
    for (0..60) |_| _ = try world.entities.update(1.0 / 60.0);
    const glow = world.lightOf(testUuid(2));
    try std.testing.expectApproxEqAbs(@as(f32, 0), glow.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 1), glow.y, 1e-3);
    // The crate, two up, is carried round to two left, as a kinematic body placed by its parent; the
    // light a unit above it is under it, so a unit left of it: three left, not carried a second time.
    const crate_glow = world.lightOf(testUuid(4));
    try std.testing.expectApproxEqAbs(@as(f32, -3), crate_glow.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 0), crate_glow.y, 1e-3);
    // The lamp, under nothing, stays.
    try std.testing.expectEqual(@as(f32, 5), world.lightOf(testUuid(5)).x);
}

test "an entity removed takes what is under it, and a second removal is nothing" {
    var world: TestWorld = try .init();
    defer world.deinit();
    const spinner = world.entities.findByUuid(testUuid(1)).?;
    try std.testing.expect(world.entities.remove(spinner));
    try std.testing.expect(!world.entities.remove(spinner));
    try std.testing.expectEqual(@as(?Entities(Role).Id, null), world.entities.findByUuid(testUuid(4)));
    // The lamp and its wick are left.
    try std.testing.expectEqual(@as(u32, 2), world.entities.entries.count());
    try std.testing.expectEqual(@as(u32, 0), world.entities.scene.world.count());
}
