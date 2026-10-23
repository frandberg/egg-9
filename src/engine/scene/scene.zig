//! A scene running: its systems — physics, sprites, animators, lights, texts, shapes, tilemaps — and
//! what a scene has one of — its backdrops, its environment, its camera. Opt-in, as `Renderer2D` is.
//!
//! **The entities are the app's.** The scene keeps none and knows no shape of one: each system keeps
//! its own data, reached by a handle, as the physics world is by `BodyHandle`. Loading a scene
//! (`scene.load`) applies its settings; `spawned` hands over each authored entity in turn, and the app
//! puts what it wants of it in the systems — `sprites.add`, `lights.add`, `world.addFromDesc`, … — and
//! keeps the handles with its own entity, in whatever layout it likes. `Id` is what the app calls an
//! entity: the physics world's bodies name it, so a contact says which entities touched.
//! `scene.Entities` is an entity system that does all of this, opt-in.
//!
//! A frame: the app's own logic, `update` (physics stepped, animators moved on), what physics moved
//! carried to what the app's entities draw, what the app draws itself, then `render`.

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
const rendering = core.rendering;

/// A scene running for an app that calls its entities `Id` — a generational handle, an index, a
/// uuid: whatever its bodies should name in a contact.
pub fn Scene(comptime Id: type) type {
    return struct {
        const Self = @This();

        /// The physics world a scene simulates: its bodies' users are the app's entities.
        pub const Physics = physics.World(Id);

        /// A tilemap collider's bodies, kept together: one per merged rectangle of solid cells
        /// (`addTilemapCollider`).
        pub const MapColliderHandle = utils.SlotHandle(.map_collider);

        /// An authored entity, as `spawned` hands it over: what an app needs to make its own entity of
        /// it and put it in the scene's systems.
        pub const Authored = struct {
            uuid: EntityUuid,
            /// Its components, every prefab instance made whole. An app reads its tag, prefab and
            /// parent here, and whatever else it gives a meaning to.
            components: SceneData.Entity,
            /// Where its hierarchy places it: in the world, or in points from its anchor on the screen.
            transform: math.Transform2D,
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
            self.camera = default_camera.placeAt(.identity);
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

        /// A tilemap collider's solid cells added to the physics world as static bodies, each naming
        /// `id`, placed at `transform` and kept together: the map loaded into the scene's assets, its
        /// cells merged (`physics.tilemap.addBodies`). Errors: the map's load, a body refused.
        pub fn addTilemapCollider(self: *Self, collider: physics.tilemap.TilemapCollider, transform: math.Transform2D, id: Id) !MapColliderHandle {
            const map = try self.assets.loadTilemap(collider.map);
            const bodies = try physics.tilemap.addBodies(Id, self.allocator, &self.world, map, collider, .{ .placement = transform, .pitch = map.cell_size }, id);
            errdefer {
                for (bodies) |body| self.world.remove(body);
                self.allocator.free(bodies);
            }
            return self.map_colliders.create(bodies);
        }

        /// A tilemap collider's bodies removed from the physics world. A stale handle is ignored: this is
        /// a cleanup path.
        pub fn removeTilemapCollider(self: *Self, handle: MapColliderHandle) void {
            const bodies = self.map_colliders.take(handle) catch return;
            for (bodies) |body| self.world.remove(body);
            self.allocator.free(bodies);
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

fn at(x: f32, y: f32) math.Transform2D {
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

test "a scene's settings apply when it loads, and its entities are handed over, placed, in uuid order" {
    var scene = try initTestScene();
    defer scene.deinit();
    try std.testing.expectEqual(@as(f32, 2), scene.camera.transform().position.x);
    try std.testing.expectEqual(@as(f32, 48), scene.camera.projection.fixed_scale);
    try std.testing.expectEqual(@as(f32, -10), scene.world.gravity.y);
    // Nothing is in a system until the app puts it there.
    try std.testing.expectEqual(@as(u32, 0), scene.world.count());

    var spawned = scene.spawned();
    var count: u8 = 0;
    while (spawned.next()) |authored| : (count += 1) {
        try std.testing.expect(authored.uuid.eql(testUuid(count + 1)));
        try std.testing.expectEqual(screen.Space.world, authored.space);
    }
    try std.testing.expectEqual(@as(u8, 5), count);
    // The glow, under the crate, is handed over where its hierarchy places it.
    var again = scene.spawned();
    _ = again.next();
    try std.testing.expectEqual(@as(f32, 6), again.next().?.transform.position.y);
}

test "a step moves the bodies and turns the turning ones" {
    var scene = try initTestScene();
    defer scene.deinit();
    var bodies: [2]physics.BodyHandle = undefined;
    var count: usize = 0;
    var spawned = scene.spawned();
    while (spawned.next()) |authored| {
        const desc = authored.components.body orelse continue;
        bodies[count] = try scene.world.addFromDesc(desc, authored.transform.xy(), authored.transform.rotation, authored.transform.scale, 7);
        count += 1;
    }
    _ = try scene.update(0.1);
    try std.testing.expect(scene.world.get(bodies[0]).?.position.y < 5);
    try std.testing.expectApproxEqAbs(@as(f32, 0.2), scene.world.get(bodies[1]).?.rotation, 1e-5);
}
