//! A scene running: its systems — physics, sprites, animators, lights, texts, shapes, tilemaps — and
//! what a scene has one of — its backdrops, its environment, its camera. Opt-in, as `Renderer2D` is.
//!
//! **The entities are the app's.** The scene keeps none: each system keeps its own data, reached by a
//! handle, as the physics world is by `BodyHandle`. Loading a scene (`scene.load`) applies its
//! settings; spawning puts its entities in the systems — `spawned` hands over each authored entity in
//! turn, `instantiate` makes its instances and returns their handles (`Instance`), and the app keeps
//! them with its own entity, in whatever layout it likes. `Id` is what the app calls an entity: the
//! physics world's bodies name it, so a contact says which entities touched. `scene.Entities` is a
//! ready store that does all of this for an app that wants one.
//!
//! A frame: the app's own logic, `update` (physics stepped, animators moved on), the moved bodies'
//! placements carried to their entities' other instances (`place`), what the app draws itself, then
//! `render`.

const std = @import("std");
const math = @import("math");
const core = @import("core");
const asset = @import("asset");
const utils = @import("utils");
const scenes = @import("scenes.zig");
const Hierarchy = @import("hierarchy.zig").Hierarchy;
const findSpace = @import("space.zig").findSpace;
const measureDrawnBounds = @import("bounds.zig").measureDrawnBounds;
const AssetSet = @import("../assets/AssetSet.zig");
const Renderer2D = @import("../renderer2d/Renderer2D.zig");
const sprites = @import("../renderer2d/sprite/sprites.zig");
const tilemaps = @import("../renderer2d/tilemap/tilemaps.zig");
const texts = @import("../renderer2d/text/texts.zig");
const shapes = @import("../renderer2d/shape/shapes.zig");
const lights = @import("../renderer2d/light/lights.zig");
const screen = @import("../renderer2d/screen/screen.zig");
const background = @import("../renderer2d/background.zig");
const physics = @import("../physics/physics.zig");
const cameras = @import("../camera/camera.zig");
const entities = @import("../entities/entities.zig");

const EntityUuid = asset.EntityUuid;
const SceneData = scenes.SceneData;
const WorldTransform = entities.WorldTransform;
const rendering = core.rendering;

/// A scene running for an app that calls its entities `Id` — a generational handle, an index, a
/// uuid: whatever its bodies should name in a contact.
pub fn Scene(comptime Id: type) type {
    return struct {
        const Self = @This();

        /// The physics world a scene simulates: its bodies' users are the app's entities.
        pub const Physics = physics.World(Id);

        /// A tilemap collider's bodies, kept together: one per merged rectangle of solid cells.
        pub const MapColliderHandle = utils.SlotHandle(.map_collider);

        /// What an entity is in the scene's systems: a handle into each one it has an instance in, the
        /// rest `null`. A plain value the app keeps with its entity.
        pub const Instance = struct {
            body: ?physics.BodyHandle = null,
            sprite: ?sprites.SpriteSet.Handle = null,
            animator: ?sprites.AnimatorSet.Handle = null,
            light: ?lights.LightSet.Handle = null,
            text: ?texts.TextSet.Handle = null,
            shape: ?shapes.ShapeSet.Handle = null,
            tilemap: ?tilemaps.TilemapSet.Handle = null,
            map_collider: ?MapColliderHandle = null,
        };

        /// An authored entity, as `spawned` hands it over: what an app needs to make its own entity of
        /// it, and to `instantiate` it.
        pub const Authored = struct {
            uuid: EntityUuid,
            /// Its components, every prefab instance made whole. An app reads its tag, prefab and
            /// parent here, and whatever else it gives a meaning to.
            components: SceneData.Entity,
            /// Where its hierarchy places it: in the world, or in points from its anchor on the screen.
            transform: WorldTransform,
            space: screen.Space,
        };

        allocator: std.mem.Allocator,
        /// What the scene's instances loaded, given back by `deinit`.
        assets: AssetSet,
        /// The scene's data, every prefab instance made whole: what an app queries by tag or prefab.
        data: SceneData,
        /// Where each entity of `data` is placed, and which is whose.
        placed: Hierarchy,
        world: Physics,
        sprites: sprites.SpriteSet,
        animators: sprites.AnimatorSet,
        lights: lights.LightSet,
        texts: texts.TextSet,
        shapes: shapes.ShapeSet,
        tilemaps: tilemaps.TilemapSet,
        map_colliders: utils.SlotMap(.map_collider, []physics.BodyHandle),
        backdrops: std.ArrayList(Renderer2D.BackgroundLayer) = .empty,
        /// The view: the starting camera's (`Settings.camera`), or with none a camera at the world's
        /// origin — the app's to move (`camera.Follow`, `camera.PanZoom`).
        camera: cameras.Orthographic,
        /// The box around everything the scene draws in the world: what a camera keeping to the level
        /// keeps inside.
        bounds: math.AABB2f,
        /// The last step's contacts (`update`), for the debug view: the world's memory, valid until
        /// the next step.
        contacts: []const Physics.Contact = &.{},

        /// `data`, a scene's data whose instances are whole, with its settings applied — gravity, the
        /// backdrops, the starting camera — and its systems empty until it is spawned. It is the
        /// scene's from here, freed by `deinit` — and on a failure. A backdrop that cannot be loaded
        /// through `assets` fails it with its error.
        pub fn init(allocator: std.mem.Allocator, assets: core.Assets, data: SceneData) !Self {
            var owned_data = data;
            errdefer owned_data.deinit();
            var placed = try Hierarchy.build(allocator, &owned_data, .fail);
            errdefer placed.deinit();
            var self: Self = .{
                .allocator = allocator,
                .assets = .init(allocator, assets),
                .data = owned_data,
                .placed = placed,
                .world = .init(allocator),
                .sprites = .init(allocator),
                .animators = .init(allocator),
                .lights = .init(allocator),
                .texts = .init(allocator),
                .shapes = .init(allocator),
                .tilemaps = .init(allocator),
                .map_colliders = .init(allocator),
                .camera = undefined,
                .bounds = undefined,
            };
            errdefer self.deinitSystems();
            const settings = &self.data.settings;
            self.world.gravity = settings.gravity;
            for (settings.backdrops.constSlice()) |backdrop| {
                try self.backdrops.append(allocator, try background.resolve(&self.assets, backdrop.texture, backdrop.placement));
            }
            const default_camera: cameras.SceneCamera = .{};
            self.camera = default_camera.placeAt(.fromTransform2D(.identity));
            if (settings.camera) |entity| if (self.data.constGet(entity, .camera)) |camera| {
                self.camera = camera.placeAt(self.placed.world(entity));
            };
            self.bounds = measureDrawnBounds(&self.data, &self.placed, &self.assets);
            return self;
        }

        pub fn deinit(self: *Self) void {
            self.deinitSystems();
            self.placed.deinit();
            self.data.deinit();
        }

        fn deinitSystems(self: *Self) void {
            var colliders = self.map_colliders.iterator();
            while (colliders.next()) |entry| self.allocator.free(entry.value.*);
            self.map_colliders.deinit();
            self.tilemaps.deinit();
            self.shapes.deinit();
            self.texts.deinit();
            self.lights.deinit();
            self.animators.deinit();
            self.sprites.deinit();
            self.world.deinit();
            self.backdrops.deinit(self.allocator);
            self.assets.deinit();
        }

        /// Every authored entity of the scene, in uuid order — the order to instantiate them in, so a
        /// level is the same world every time it is spawned.
        pub fn spawned(self: *const Self) Spawned {
            return .{ .scene = self };
        }

        pub const Spawned = struct {
            scene: *const Self,
            index: usize = 0,

            pub fn next(self: *Spawned) ?Authored {
                const uuids = self.scene.data.uuids();
                if (self.index == uuids.len) return null;
                const uuid = uuids[self.index];
                self.index += 1;
                return .{
                    .uuid = uuid,
                    .components = self.scene.data.entity(uuid).?,
                    .transform = self.scene.placed.world(uuid),
                    .space = findSpace(&self.scene.data, &self.scene.placed, uuid),
                };
            }
        };

        /// `authored` put in the scene's systems, its body naming `id`: a sprite and its animator, a
        /// light, a text, a shape, a tilemap and its collider, a body — whichever it has. An animation
        /// whose first state its atlas lacks is logged, and the sprite stands still. On an error, what
        /// was made is removed again: a sprite, map or font that cannot be loaded, a tilemap that cannot
        /// be read, or a body `addFromDesc` refuses.
        pub fn instantiate(self: *Self, authored: Authored, id: Id) !Instance {
            var instance: Instance = .{};
            errdefer self.remove(instance);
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
            if (components.body) |desc| {
                instance.body = try self.world.addFromDesc(desc, transform.xy(), transform.rotation, transform.scale, id);
            }
            if (components.tilemap_collider) |collider| {
                const map = try self.assets.loadTilemap(collider.map);
                const bodies = try physics.tilemap.addBodies(Id, self.allocator, &self.world, map, collider, transform.grid(map.cell_size), id);
                errdefer {
                    for (bodies) |body| self.world.remove(body);
                    self.allocator.free(bodies);
                }
                instance.map_collider = try self.map_colliders.create(bodies);
            }
            return instance;
        }

        /// Every instance of an entity moved, turned or scaled to `transform` — its body moved and
        /// turned, never rescaled (`World.setTransform`). A tilemap collider's bodies stay where they
        /// were made. Errors: a tilemap's tiles built again where it now is.
        pub fn place(self: *Self, instance: Instance, transform: WorldTransform) !void {
            if (instance.body) |body| self.world.setTransform(body, transform.transform2D());
            if (instance.sprite) |sprite| self.sprites.setTransform(sprite, transform);
            if (instance.light) |light| self.lights.setTransform(light, transform);
            if (instance.text) |text| self.texts.setTransform(text, transform);
            if (instance.shape) |shape| self.shapes.setTransform(shape, transform);
            if (instance.tilemap) |tilemap| try self.tilemaps.setTransform(&self.assets, tilemap, transform);
        }

        /// Every instance of an entity removed from the scene's systems.
        pub fn remove(self: *Self, instance: Instance) void {
            if (instance.body) |body| self.world.remove(body);
            if (instance.animator) |animator| self.animators.remove(animator);
            if (instance.sprite) |sprite| self.sprites.remove(sprite);
            if (instance.light) |light| self.lights.remove(light);
            if (instance.text) |text| self.texts.remove(text);
            if (instance.shape) |shape| self.shapes.remove(shape);
            if (instance.tilemap) |tilemap| self.tilemaps.remove(tilemap);
            if (instance.map_collider) |collider| {
                const bodies = self.map_colliders.take(collider) catch return;
                for (bodies) |body| self.world.remove(body);
                self.allocator.free(bodies);
            }
        }

        /// One step: physics stepped by `dt`, then every animator moved on and its frame shown. The
        /// step's contacts, valid until the next `update`; each names two of the app's entities.
        pub fn update(self: *Self, dt: f32) ![]const Physics.Contact {
            self.contacts = try self.world.step(dt);
            self.animators.update(&self.assets, &self.sprites, dt);
            return self.contacts;
        }

        /// The physics world drawn over the scene for this frame — every collider, those touching in
        /// red, an arrow along each of the last step's contacts (`physics.World.debugDraw`) — through
        /// the renderer's lines.
        pub fn drawDebug(self: *const Self, renderer: *Renderer2D) !void {
            try self.world.debugDraw(self.contacts, renderer.lines(.{}), .{});
        }

        /// Everything the scene draws handed to `renderer`, and its environment and clear colour set on
        /// it — the backdrops, the tiles, the shapes, the texts, the sprites and the lights; what is on
        /// the screen layer, on `view`'s. The step under `render`, for an app composing a frame itself.
        pub fn draw(self: *const Self, renderer: *Renderer2D, view: screen.View) !void {
            renderer.environment = self.data.settings.environment;
            renderer.clear_color = self.data.settings.clear_color;
            for (self.backdrops.items) |layer| try renderer.drawBackground(layer);
            try self.tilemaps.draw(renderer);
            try self.shapes.draw(renderer, view);
            try self.texts.draw(&self.assets, renderer, view);
            try self.sprites.draw(&self.assets, renderer, view);
            try self.lights.draw(renderer);
        }

        /// The scene drawn (`draw`) and rendered onto `canvas` through `camera`, with whatever the app
        /// drew into `renderer` this frame: the last scene call of the frame.
        pub fn render(self: *const Self, frame: rendering.Frame, renderer: *Renderer2D, canvas: core.WindowSystem.Canvas) !void {
            try self.draw(renderer, .{ .size = try canvas.framebufferSize(), .content_scale = (try canvas.contentScale()).y });
            try renderer.render(frame, self.camera, try canvas.target());
        }
    };
}

fn testUuid(n: u8) EntityUuid {
    return .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

fn at(x: f32, y: f32) entities.Transform {
    return .{ .position = .{ .x = x, .y = y, .z = 0 } };
}

/// A crate that falls, a light under it, a lamp, a turning saw and two cameras — nothing a test without
/// a device cannot spawn: no sprite, map, text or backdrop, so nothing is loaded.
fn initTestScene() !Scene(u32) {
    var authored: SceneData = .init(std.testing.allocator);
    errdefer authored.deinit();
    try authored.put(testUuid(1), .{ .tag = try .fromText("crate"), .transform = at(0, 5), .body = .{ .collider = .{ .shape = .{ .box = .{ .half_extents = .{ .x = 0.5, .y = 0.5 } } } }, .kind = .dynamic } });
    try authored.put(testUuid(2), .{ .tag = try .fromText("glow"), .parent = testUuid(1), .transform = at(0, 1), .light = .{} });
    try authored.put(testUuid(3), .{ .tag = try .fromText("lamp"), .transform = at(3, 0), .light = .{} });
    try authored.put(testUuid(4), .{ .tag = try .fromText("view"), .transform = at(2, 2), .camera = .{ .projection = .{ .fixed_scale = 48 } } });
    try authored.put(testUuid(5), .{ .tag = try .fromText("saw"), .transform = at(-4, 0), .body = .{ .collider = .{ .shape = .{ .box = .{ .half_extents = .{ .x = 0.5, .y = 0.5 } } } }, .kind = .kinematic, .angular_velocity = 2 } });
    authored.settings.camera = testUuid(4);
    authored.settings.gravity = .{ .x = 0, .y = -10 };
    var context: u8 = 0;
    return Scene(u32).init(std.testing.allocator, .{ .ctx = &context, .vtab = undefined }, authored);
}

test "a scene's settings apply when it loads, and its entities are in its systems only once spawned" {
    var scene = try initTestScene();
    defer scene.deinit();
    try std.testing.expectEqual(@as(f32, 2), scene.camera.transform().translation.x);
    try std.testing.expectEqual(@as(f32, 48), scene.camera.projection.fixed_scale);
    try std.testing.expectEqual(@as(f32, -10), scene.world.gravity.y);
    try std.testing.expectEqual(@as(u32, 0), scene.world.count());

    var instances: [5]Scene(u32).Instance = undefined;
    var spawned = scene.spawned();
    var count: u32 = 0;
    while (spawned.next()) |authored| : (count += 1) instances[count] = try scene.instantiate(authored, count + 10);
    try std.testing.expectEqual(@as(u32, 5), count);
    // The crate's body names the id it was instantiated with; the glow is a light, the camera nothing.
    try std.testing.expectEqual(@as(u32, 10), scene.world.get(instances[0].body.?).?.user);
    try std.testing.expect(instances[1].light != null and instances[1].body == null);
    try std.testing.expectEqual(Scene(u32).Instance{}, instances[3]);
    // The glow, under the crate, starts where its hierarchy places it.
    try std.testing.expectEqual(@as(f32, 6), scene.lights.get(instances[1].light.?).?.transform.position.y);

    scene.remove(instances[0]);
    try std.testing.expectEqual(@as(u32, 1), scene.world.count());
}

test "a step moves the bodies and turns the turning ones, and an entity placed moves every instance" {
    var scene = try initTestScene();
    defer scene.deinit();
    var instances: [5]Scene(u32).Instance = undefined;
    var spawned = scene.spawned();
    var count: u32 = 0;
    while (spawned.next()) |authored| : (count += 1) instances[count] = try scene.instantiate(authored, count);
    _ = try scene.update(0.1);
    try std.testing.expect(scene.world.get(instances[0].body.?).?.position.y < 5);
    try std.testing.expectApproxEqAbs(@as(f32, 0.2), scene.world.get(instances[4].body.?).?.rotation, 1e-5);

    const moved: WorldTransform = .{ .position = .{ .x = 7, .y = 1, .z = 0 }, .rotation = 0.5, .scale = .{ .x = 1, .y = 1 } };
    try scene.place(instances[1], moved);
    try std.testing.expectEqual(moved, scene.lights.get(instances[1].light.?).?.transform);
}
