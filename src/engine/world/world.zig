//! The engine's live world, opt-in: a scene's entities spawned into the systems they draw and collide
//! in, and those systems — physics, sprites, animators, lights, texts, shapes, tilemaps — with what a
//! scene has one of applied to them: gravity, the backdrops, the environment, the starting camera.
//!
//! An entity is its tag, its transform and its parent, the handles of its instances in the systems
//! (`Instance`), and whatever the app keeps per entity (`Data`). **Its transform is the one value
//! every system places it by**: the systems hold copies, written by `place`. An app moves an entity
//! through the world — `place`, or `moveAndSlide` for a character — never through its body; what the
//! physics step moves is carried back to the entity by `update`.
//!
//! A frame is the app's own logic, `update`, then `render`. What one system does stays that system's,
//! reached as a field: physics queries and settings (`physics`), the camera (`camera`), an animator's
//! parameters (`animators.set`), a text's string (`texts.setString`).
//!
//! An app with a layout of its own uses the systems' stores directly and spawns into them itself.

const std = @import("std");
const math = @import("math");
const core = @import("core");
const asset = @import("asset");
const utils = @import("utils");
const scenes = @import("../scene/scenes.zig");
const AssetSet = @import("../assets/AssetSet.zig");
const Renderer2D = @import("../renderer2d/Renderer2D.zig");
const physics = @import("../physics/physics.zig");
const sprites = @import("../renderer2d/sprite/sprites.zig");
const lights = @import("../renderer2d/light/lights.zig");
const texts = @import("../renderer2d/text/texts.zig");
const shapes = @import("../renderer2d/shape/shapes.zig");
const tilemaps = @import("../renderer2d/tilemap/tilemaps.zig");
const screen = @import("../renderer2d/screen/screen.zig");
const background = @import("../renderer2d/background.zig");
const cameras = @import("../camera/camera.zig");

const EntityUuid = asset.EntityUuid;
const Scene = scenes.Scene;
const Hierarchy = scenes.Hierarchy;
const rendering = core.rendering;

/// A world whose entities each hold `Data` of the app's own beside what the engine needs of them.
pub fn World(comptime Data: type) type {
    return struct {
        const Self = @This();

        /// An entity's identity: a generational handle, so one removed misses rather than reaching
        /// whichever entity took its slot. What the bodies name in a contact.
        pub const Id = utils.SlotHandle(.entity);
        /// The physics simulation the world's bodies are in, each naming its entity.
        pub const Physics = physics.Simulation(Id);

        /// An authored entity as it is spawned, handed to the hook that gives it its `Data`.
        pub const Authored = struct {
            uuid: EntityUuid,
            /// Its components, every prefab instance made whole. An app reads its tag, prefab and
            /// parent here, and whatever else it gives a meaning to.
            components: Scene.Entity,
            /// Where its hierarchy places it: in the world, or in points from its anchor on the screen.
            transform: math.Transform2D,
            space: screen.Space,
        };

        /// What an entity is in the world's systems: a handle into each one it has an instance in, the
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
            /// Where it is — in the world, or in points from its anchor on the screen layer: what
            /// every instance is placed by. Changed through `place` or `moveAndSlide`; written here by
            /// `update` for a body the step moved.
            transform: math.Transform2D,
            /// Where it is relative to its parent — its transform's own, without one.
            local: math.Transform2D,
            parent: ?Id,
            instance: Instance,
            data: Data,
        };

        allocator: std.mem.Allocator,
        /// What the instances loaded, given back by `deinit`.
        assets: AssetSet,
        physics: Physics,
        sprites: sprites.SpriteSet,
        animators: sprites.AnimatorSet,
        lights: lights.LightSet,
        texts: texts.TextSet,
        shapes: shapes.ShapeSet,
        tilemaps: tilemaps.TilemapSet,
        tilemap_colliders: physics.tilemap.TilemapColliderSet,
        backdrops: std.ArrayList(Renderer2D.BackgroundLayer) = .empty,
        /// How the world is lit, and its light reaches the screen: the scene's, set on the renderer by
        /// `draw`.
        environment: lights.Environment,
        clear_color: math.Color,
        /// The view: the starting camera's (`Settings.camera`), or with none a camera at the world's
        /// origin — the app's to move (`camera.Follow`, `camera.PanZoom`).
        camera: cameras.Orthographic,
        /// The box around everything the world draws, as spawned, the screen layer left out: what a
        /// camera keeping to the level keeps inside.
        bounds: math.AABB2f,
        /// The last step's contacts (`update`), for the debug view: the simulation's memory, valid
        /// until the next step.
        contacts: []const Physics.Contact = &.{},
        entries: utils.SlotMap(.entity, Entity),
        /// The authored uuid of each spawned entity's, for the app to find the ones it names by the
        /// build's generated constants.
        uuids: std.AutoHashMapUnmanaged(EntityUuid, Id) = .empty,

        /// The scene asset `handle` loaded (`scene.load`) and spawned (`init`). Errors: the load's, and
        /// `init`'s.
        pub fn load(allocator: std.mem.Allocator, assets: core.Assets, handle: asset.SceneHandle, context: anytype, comptime hook: anytype) !Self {
            var scene = try scenes.load(allocator, assets, handle);
            defer scene.deinit();
            return init(allocator, assets, &scene, context, hook);
        }

        /// `scene`'s settings applied — gravity, the backdrops, the starting camera, the environment —
        /// and every entity of it spawned: its instances made in the systems, in uuid order, so a level
        /// is the same world every time, and kept here with its parent as an `Id`, its `Data` what
        /// `hook(context, authored)` returns: the app's meaning for it, a role by tag or prefab. With
        /// `void` data, `hook` is `null`. `scene` is read, not kept. Errors: a backdrop or an instance
        /// that cannot be made — a sprite, map or font that cannot be loaded through `assets`, a body
        /// the simulation refuses — a hook's error, and a parent naming nothing or a cycle.
        pub fn init(allocator: std.mem.Allocator, assets: core.Assets, scene: *const Scene, context: anytype, comptime hook: anytype) !Self {
            const settings = &scene.settings;
            var self: Self = .{
                .allocator = allocator,
                .assets = .init(allocator, assets),
                .physics = .init(allocator),
                .sprites = .init(allocator),
                .animators = .init(allocator),
                .lights = .init(allocator),
                .texts = .init(allocator),
                .shapes = .init(allocator),
                .tilemaps = .init(allocator),
                .tilemap_colliders = .init(allocator),
                .environment = settings.environment,
                .clear_color = settings.clear_color,
                .camera = undefined,
                .bounds = undefined,
                .entries = .init(allocator),
            };
            errdefer self.deinit();
            var placed = try Hierarchy.build(allocator, scene, .fail);
            defer placed.deinit();

            self.physics.gravity = settings.gravity;
            for (settings.backdrops.constSlice()) |backdrop| {
                try self.backdrops.append(allocator, try background.resolve(&self.assets, backdrop.texture, backdrop.placement));
            }
            const default_camera: cameras.SceneCamera = .{};
            self.camera = default_camera.placeAt(.identity);
            if (settings.camera) |entity| if (scene.constGet(entity, .camera)) |camera| {
                self.camera = camera.placeAt(placed.world(entity));
            };
            self.bounds = scenes.measureDrawnBounds(scene, &placed, &self.assets);

            // Every id first, so a parent later in uuid order is an id when its child is made.
            for (scene.uuids()) |uuid| {
                const id = try self.entries.create(undefined);
                try self.uuids.put(allocator, uuid, id);
                self.entries.get(id).?.* = .{ .uuid = uuid, .tag = null, .transform = placed.world(uuid), .local = .identity, .parent = null, .instance = .{}, .data = undefined };
            }
            for (scene.uuids()) |uuid| {
                const authored: Authored = .{
                    .uuid = uuid,
                    .components = scene.entity(uuid).?,
                    .transform = placed.world(uuid),
                    .space = scenes.findSpace(scene, &placed, uuid),
                };
                const id = self.uuids.get(uuid).?;
                const data: Data = if (@TypeOf(hook) == @TypeOf(null)) {} else try hook(context, authored);
                const parent = if (authored.components.parent) |of| self.uuids.get(of) else null;
                const local = if (authored.components.transform) |transform| transform else authored.transform;
                const entity = self.entries.get(id).?;
                entity.* = .{ .uuid = uuid, .tag = authored.components.tag, .transform = authored.transform, .local = local, .parent = parent, .instance = .{}, .data = data };
                entity.instance = try self.instantiate(authored, id);
            }
            return self;
        }

        /// The entities and every system freed, and what they loaded given back.
        pub fn deinit(self: *Self) void {
            self.uuids.deinit(self.allocator);
            self.entries.deinit();
            self.tilemap_colliders.deinit();
            self.tilemaps.deinit();
            self.shapes.deinit();
            self.texts.deinit();
            self.lights.deinit();
            self.animators.deinit();
            self.sprites.deinit();
            self.physics.deinit();
            self.backdrops.deinit(self.allocator);
            self.assets.deinit();
        }

        /// `authored` put in the systems, its bodies naming `id`: a sprite and its animator, a light, a
        /// text, a shape, a tilemap and its collider, a body — whichever it has. An animation whose
        /// first state its atlas lacks is logged, and the sprite stands still. On an error, what was
        /// made is removed again: a sprite, map or font that cannot be loaded, or a body `addFromDesc`
        /// refuses.
        fn instantiate(self: *Self, authored: Authored, id: Id) !Instance {
            var instance: Instance = .{};
            errdefer self.removeInstance(instance);
            const components = authored.components;
            const transform = authored.transform;
            if (components.sprite) |sprite| {
                instance.sprite = try self.sprites.add(&self.assets, sprite, transform, authored.space);
                if (components.animation) |animation| {
                    instance.animator = self.animators.add(&self.assets, sprite.ref, animation, instance.sprite.?) catch |err| switch (err) {
                        error.UnknownAtlasAnimation => null,
                        else => return err,
                    };
                }
            }
            if (components.light) |light| instance.light = try self.lights.add(light, transform);
            if (components.text) |text| instance.text = try self.texts.add(&self.assets, text, transform, authored.space);
            if (components.shape) |shape| instance.shape = try self.shapes.add(shape, transform, authored.space);
            if (components.tilemap) |tilemap| instance.tilemap = try self.tilemaps.add(&self.assets, tilemap, transform);
            if (components.body) |desc| instance.body = try self.physics.addFromDesc(desc, transform.xy(), transform.rotation, transform.scale, id);
            if (components.tilemap_collider) |collider| {
                const map = try self.assets.loadTilemap(collider.map);
                instance.tilemap_collider = try self.tilemap_colliders.add(Id, &self.physics, map, collider, .{ .placement = transform, .pitch = map.cell_size }, id);
            }
            return instance;
        }

        /// Every instance moved, turned or scaled to `transform` — its body moved and turned, never
        /// rescaled (`Simulation.setTransform`). A tilemap collider's bodies stay where they were made.
        fn placeInstance(self: *Self, instance: Instance, transform: math.Transform2D) !void {
            if (instance.body) |body| self.physics.setTransform(body, transform);
            if (instance.sprite) |sprite| self.sprites.setTransform(sprite, transform);
            if (instance.light) |light| self.lights.setTransform(light, transform);
            if (instance.text) |text| self.texts.setTransform(text, transform);
            if (instance.shape) |shape| self.shapes.setTransform(shape, transform);
            if (instance.tilemap) |tilemap| try self.tilemaps.setTransform(&self.assets, tilemap, transform);
        }

        fn removeInstance(self: *Self, instance: Instance) void {
            if (instance.body) |body| self.physics.remove(body);
            if (instance.animator) |animator| self.animators.remove(animator);
            if (instance.sprite) |sprite| self.sprites.remove(sprite);
            if (instance.light) |light| self.lights.remove(light);
            if (instance.text) |text| self.texts.remove(text);
            if (instance.shape) |shape| self.shapes.remove(shape);
            if (instance.tilemap) |tilemap| self.tilemaps.remove(tilemap);
            if (instance.tilemap_collider) |collider| self.tilemap_colliders.remove(Id, &self.physics, collider);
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
            try self.placeInstance(entity.instance, transform);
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
                try self.placeInstance(child.instance, child.transform);
                try self.placeChildren(entry.handle);
            }
        }

        /// `id`'s body slid by `velocity` for `dt` seconds (`Simulation.moveAndSlide`: where it can go,
        /// what blocks it, whether it landed), then the entity placed where its body went, with
        /// everything under it — so what it draws is there at once, and its transform is current for
        /// the rest of the frame. The body must be kinematic. Errors: `error.StaleEntityHandle` for an
        /// entity removed, `error.EntityWithoutBody`, and the slide's own.
        pub fn moveAndSlide(self: *Self, id: Id, velocity: math.Vec2f, dt: f32, options: Physics.SlideOptions) !Physics.Slide {
            const entity = self.entries.get(id) orelse return error.StaleEntityHandle;
            const handle = entity.instance.body orelse return error.EntityWithoutBody;
            const slide = try self.physics.moveAndSlide(handle, velocity, dt, options);
            const body = self.physics.get(handle).?;
            var moved = entity.transform;
            moved.position.x = body.position.x;
            moved.position.y = body.position.y;
            try self.place(id, moved);
            return slide;
        }

        /// One step of `dt` seconds: physics stepped, every animator moved on and its frame shown, then
        /// every entity whose body moved or turned placed where the body now is, with everything under
        /// it, so what it draws follows. The step's contacts, valid until the next `update`; each names
        /// two of these entities.
        pub fn update(self: *Self, dt: f32) ![]const Physics.Contact {
            self.contacts = try self.physics.step(dt);
            self.animators.update(&self.assets, &self.sprites, dt);
            try self.syncBodies();
            return self.contacts;
        }

        /// Every entity whose body is not where it is placed, placed there. Static bodies never move, and
        /// are skipped.
        fn syncBodies(self: *Self) !void {
            var it = self.entries.iterator();
            while (it.next()) |entry| {
                const entity = entry.value;
                const body = self.physics.get(entity.instance.body orelse continue) orelse continue;
                if (body.kind == .static) continue;
                if (body.position.x == entity.transform.position.x and body.position.y == entity.transform.position.y and body.rotation == entity.transform.rotation) continue;
                var moved = entity.transform;
                moved.position.x = body.position.x;
                moved.position.y = body.position.y;
                moved.rotation = body.rotation;
                try self.place(entry.handle, moved);
            }
        }

        /// `id` removed, with everything under it, their instances from the systems. Returns whether
        /// anything was: `false` for an entity already gone — a coin two contacts both name.
        pub fn remove(self: *Self, id: Id) bool {
            const entity = self.entries.take(id) catch return false;
            self.removeInstance(entity.instance);
            if (entity.uuid) |uuid| _ = self.uuids.remove(uuid);
            var it = self.entries.iterator();
            while (it.next()) |entry| {
                const of = entry.value.parent orelse continue;
                if (of.eql(id)) _ = self.remove(entry.handle);
            }
            return true;
        }

        /// The physics simulation drawn over the world for this frame — every collider, those touching
        /// in red, an arrow along each of the last step's contacts (`Simulation.debugDraw`) — through
        /// the renderer's lines.
        pub fn drawDebug(self: *const Self, renderer: *Renderer2D) !void {
            try self.physics.debugDraw(self.contacts, renderer.lines(.{}), .{});
        }

        /// Everything the world draws handed to `renderer`, and its environment and clear colour set on
        /// it — the backdrops, the tiles, the shapes, the texts, the sprites and the lights; what is on
        /// the screen layer, on `view`'s. The step under `render`, for an app composing a frame itself.
        pub fn draw(self: *const Self, renderer: *Renderer2D, view: screen.View) !void {
            renderer.environment = self.environment;
            renderer.clear_color = self.clear_color;
            for (self.backdrops.items) |layer| try renderer.drawBackground(layer);
            try self.tilemaps.draw(renderer);
            try self.shapes.draw(renderer, view);
            try self.texts.draw(&self.assets, renderer, view);
            try self.sprites.draw(&self.assets, renderer, view);
            try self.lights.draw(renderer);
        }

        /// The world drawn (`draw`) and rendered onto `canvas` through `camera`, with whatever the app
        /// drew into `renderer` this frame: the last world call of the frame.
        pub fn render(self: *const Self, frame: rendering.Frame, renderer: *Renderer2D, canvas: core.WindowSystem.Canvas) !void {
            try self.draw(renderer, .{ .size = try canvas.framebufferSize(), .content_scale = (try canvas.contentScale()).y });
            try renderer.render(frame, self.camera, try canvas.target());
        }
    };
}

fn testUuid(n: u8) EntityUuid {
    return .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

fn at(x: f32, y: f32) math.Transform2D {
    return .{ .position = .{ .x = x, .y = y, .z = 0 } };
}

const unit_box: physics.Collider = .{ .shape = .{ .box = .{ .half_extents = .{ .x = 0.5, .y = 0.5 } } } };

/// An `Assets` no test reaches: the scenes here have no sprite, map, text or backdrop, so nothing is
/// loaded.
var no_assets_context: u8 = 0;
const no_assets: core.Assets = .{ .ctx = &no_assets_context, .vtab = undefined };

const Role = enum { mover, scenery };

/// A kinematic box turning by itself with a light under it, a crate under that, and a light under the
/// crate; and a lamp on its own — spawned with a role each.
const TestWorld = struct {
    world: World(Role),

    fn init() !TestWorld {
        var authored: Scene = .init(std.testing.allocator);
        defer authored.deinit();
        const box: physics.BodyDesc = .{ .collider = unit_box, .kind = .kinematic, .angular_velocity = std.math.pi / 2.0 };
        try authored.put(testUuid(1), .{ .tag = try .fromText("spinner"), .transform = at(0, 0), .body = box });
        try authored.put(testUuid(2), .{ .tag = try .fromText("glow"), .parent = testUuid(1), .transform = at(1, 0), .light = .{} });
        var crate = box;
        crate.angular_velocity = 0;
        try authored.put(testUuid(3), .{ .tag = try .fromText("crate"), .parent = testUuid(1), .transform = at(0, 2), .body = crate });
        try authored.put(testUuid(4), .{ .tag = try .fromText("crate_glow"), .parent = testUuid(3), .transform = at(0, 1), .light = .{} });
        try authored.put(testUuid(5), .{ .tag = try .fromText("lamp"), .transform = at(5, 0), .light = .{} });
        // Before its parent in uuid order, so its parent's id must exist before the lamp is spawned.
        try authored.put(testUuid(0), .{ .tag = try .fromText("wick"), .parent = testUuid(5), .transform = at(0, 1), .light = .{} });
        return .{ .world = try .init(std.testing.allocator, no_assets, &authored, {}, struct {
            fn role(_: void, spawned: World(Role).Authored) !Role {
                return if (spawned.components.body != null) .mover else .scenery;
            }
        }.role) };
    }

    fn deinit(self: *TestWorld) void {
        self.world.deinit();
    }

    fn lightOf(self: *TestWorld, uuid: EntityUuid) math.Vec3f {
        const entity = self.world.get(self.world.findByUuid(uuid).?).?;
        return self.world.lights.get(entity.instance.light.?).?.transform.position;
    }
};

test "spawned entities keep their parents as ids, their data the hook's, and their bodies name them" {
    var test_world: TestWorld = try .init();
    defer test_world.deinit();
    const world = &test_world.world;
    const spinner = world.findByUuid(testUuid(1)).?;
    const glow = world.get(world.findByUuid(testUuid(2)).?).?;
    try std.testing.expect(glow.parent.?.eql(spinner));
    try std.testing.expectEqual(Role.scenery, glow.data);
    try std.testing.expectEqual(Role.mover, world.get(spinner).?.data);
    const body = world.physics.get(world.get(spinner).?.instance.body.?).?;
    try std.testing.expect(body.user.eql(spinner));
    // A parent later in uuid order is an id too, and its child is placed under it.
    const wick = world.get(world.findByUuid(testUuid(0)).?).?;
    try std.testing.expect(wick.parent.?.eql(world.findByUuid(testUuid(5)).?));
    try std.testing.expectEqual(@as(f32, 1), test_world.lightOf(testUuid(0)).y);
}

test "a turning body turns what is under it about it, and a child with a body of its own moves once" {
    var test_world: TestWorld = try .init();
    defer test_world.deinit();
    // A quarter turn in one second: the glow a unit to the right goes a unit up.
    for (0..60) |_| _ = try test_world.world.update(1.0 / 60.0);
    const glow = test_world.lightOf(testUuid(2));
    try std.testing.expectApproxEqAbs(@as(f32, 0), glow.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 1), glow.y, 1e-3);
    // The crate, two up, is carried round to two left, as a kinematic body placed by its parent; the
    // light a unit above it is under it, so a unit left of it: three left, not carried a second time.
    const crate_glow = test_world.lightOf(testUuid(4));
    try std.testing.expectApproxEqAbs(@as(f32, -3), crate_glow.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 0), crate_glow.y, 1e-3);
    // The lamp, under nothing, stays.
    try std.testing.expectEqual(@as(f32, 5), test_world.lightOf(testUuid(5)).x);
}

test "an entity removed takes what is under it, and a second removal is nothing" {
    var test_world: TestWorld = try .init();
    defer test_world.deinit();
    const world = &test_world.world;
    const spinner = world.findByUuid(testUuid(1)).?;
    try std.testing.expect(world.remove(spinner));
    try std.testing.expect(!world.remove(spinner));
    try std.testing.expectEqual(@as(?World(Role).Id, null), world.findByUuid(testUuid(4)));
    // The lamp and its wick are left.
    try std.testing.expectEqual(@as(u32, 2), world.entries.count());
    try std.testing.expectEqual(@as(u32, 0), world.physics.count());
}

/// A crate that falls, a light under it, a lamp, a turning saw and two cameras, with a starting camera
/// and a gravity of its own.
fn initSettledScene() !Scene {
    var authored: Scene = .init(std.testing.allocator);
    errdefer authored.deinit();
    try authored.put(testUuid(1), .{ .tag = try .fromText("crate"), .transform = at(0, 5), .body = .{ .collider = unit_box, .kind = .dynamic } });
    try authored.put(testUuid(2), .{ .tag = try .fromText("glow"), .parent = testUuid(1), .transform = at(0, 1), .light = .{} });
    try authored.put(testUuid(3), .{ .tag = try .fromText("lamp"), .transform = at(3, 0), .light = .{} });
    try authored.put(testUuid(4), .{ .tag = try .fromText("view"), .transform = at(2, 2), .camera = .{ .projection = .{ .fixed_scale = 48 } } });
    try authored.put(testUuid(5), .{ .tag = try .fromText("saw"), .transform = at(-4, 0), .body = .{ .collider = unit_box, .kind = .kinematic, .angular_velocity = 2 } });
    authored.settings.camera = testUuid(4);
    authored.settings.gravity = .{ .x = 0, .y = -10 };
    return authored;
}

test "a world takes its scene's settings, and spawns each entity where its hierarchy places it" {
    var scene = try initSettledScene();
    defer scene.deinit();
    var world: World(void) = try .init(std.testing.allocator, no_assets, &scene, {}, null);
    defer world.deinit();
    try std.testing.expectEqual(@as(f32, 2), world.camera.transform().position.x);
    try std.testing.expectEqual(@as(f32, 48), world.camera.projection.fixed_scale);
    try std.testing.expectEqual(@as(f32, -10), world.physics.gravity.y);
    try std.testing.expectEqual(@as(u32, 2), world.physics.count());
    // The glow, a unit above the crate, is spawned there.
    try std.testing.expectEqual(@as(f32, 6), world.lights.get(world.get(world.findByUuid(testUuid(2)).?).?.instance.light.?).?.transform.position.y);
}

test "a step moves the bodies and turns the turning ones, and their entities with them" {
    var scene = try initSettledScene();
    defer scene.deinit();
    var world: World(void) = try .init(std.testing.allocator, no_assets, &scene, {}, null);
    defer world.deinit();
    _ = try world.update(0.1);
    const crate = world.get(world.findByUuid(testUuid(1)).?).?;
    try std.testing.expect(world.physics.get(crate.instance.body.?).?.position.y < 5);
    try std.testing.expectEqual(world.physics.get(crate.instance.body.?).?.position.y, crate.transform.position.y);
    try std.testing.expectApproxEqAbs(@as(f32, 0.2), world.get(world.findByUuid(testUuid(5)).?).?.transform.rotation, 1e-5);
}

test "an entity slid is placed where its body went, with what is under it, before any step" {
    var scene: Scene = .init(std.testing.allocator);
    defer scene.deinit();
    try scene.put(testUuid(1), .{ .tag = try .fromText("runner"), .transform = at(0, 0), .body = .{ .collider = unit_box, .kind = .kinematic } });
    try scene.put(testUuid(2), .{ .tag = try .fromText("lamp"), .parent = testUuid(1), .transform = at(1, 0), .light = .{} });
    var world: World(void) = try .init(std.testing.allocator, no_assets, &scene, {}, null);
    defer world.deinit();
    const runner = world.findByUuid(testUuid(1)).?;
    const lamp = world.get(world.findByUuid(testUuid(2)).?).?;

    _ = try world.moveAndSlide(runner, .{ .x = 2, .y = 0 }, 1, .{});
    const entity = world.get(runner).?;
    try std.testing.expectApproxEqAbs(@as(f32, 2), entity.transform.position.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 3), world.lights.get(lamp.instance.light.?).?.transform.position.x, 1e-4);
    // Turned to face left from its transform, it stays where it slid to: the body is not put back.
    var faced = entity.transform;
    faced.scale.x = -1;
    try world.place(runner, faced);
    try std.testing.expectApproxEqAbs(@as(f32, 2), world.physics.get(entity.instance.body.?).?.position.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 1), world.lights.get(lamp.instance.light.?).?.transform.position.x, 1e-4);
    try std.testing.expectError(error.EntityWithoutBody, world.moveAndSlide(world.findByUuid(testUuid(2)).?, .{ .x = 1, .y = 0 }, 1, .{}));
}
