//! A scene staged: everything it draws and simulates, built once from it and kept — the common case
//! of turning a loaded scene into a running world, which every app would otherwise write the same way.
//! Opt-in, as `Renderer2D` is: an app that wants another shape builds its live world itself, from the
//! same pieces.
//!
//! **What it builds**: for each entity that draws or collides, an `Actor` — its sprite's quad, its
//! animation playing, its light, its body — whatever else it has; the scene's tiles, text and shapes,
//! which never move; its backdrops; a physics world of every `body` and `tilemap_collider`, its users
//! entity uuids and its gravity the scene's; and the view from its starting camera. **What it leaves
//! to the app**: what an entity means. Contacts name entity uuids, and the app moves, re-animates and
//! removes entities by uuid (`find`, `play`, `remove`), and moves the camera as it likes (`camera`,
//! with `bounds` to keep it inside).
//!
//! A frame: the app's own logic, `update` (the physics stepped, what it moved carried to what is
//! drawn, animations advanced), then `draw` and `Renderer2D.render` with `camera`.

const std = @import("std");
const math = @import("math");
const core = @import("core");
const asset = @import("asset");
const scenes = @import("scene.zig");
const Hierarchy = @import("hierarchy.zig").Hierarchy;
const AssetSet = @import("../assets/AssetSet.zig");
const Renderer2D = @import("../renderer2d/Renderer2D.zig");
const sprites = @import("../renderer2d/sprite/sprites.zig");
const tilemaps = @import("../renderer2d/tilemap/tilemaps.zig");
const texts = @import("../renderer2d/text/texts.zig");
const shapes = @import("../renderer2d/shape/shapes.zig");
const background = @import("../renderer2d/background.zig");
const physics = @import("../physics/physics.zig");
const cameras = @import("../camera/camera.zig");
const measureDrawnBounds = @import("bounds.zig").measureDrawnBounds;

const EntityUuid = asset.EntityUuid;
const Quad = Renderer2D.Quad;

const Stage = @This();

/// The physics world a stage simulates: its bodies' users are the entities they are.
pub const Physics = physics.World(EntityUuid);

/// One entity of the scene on the stage: what it draws and how it moves now.
pub const Actor = struct {
    /// Where it is in the world, kept with what moves it.
    position: math.Vec2f,
    /// Its sprite, as drawn now.
    quad: ?Quad = null,
    /// Its sprite's animation, if it plays one: its quad is the frame showing.
    animation: ?Animated = null,
    light: ?Renderer2D.PointLight = null,
    /// Its `body`'s, which physics moves.
    body: ?physics.BodyHandle = null,
};

/// A sprite's animation: its clock, the atlas its frames are in, and where they are drawn.
pub const Animated = struct {
    playback: sprites.Playback,
    atlas: asset.AtlasHandle,
    placement: sprites.Placement,
};

allocator: std.mem.Allocator,
/// The scene staged, every prefab instance made whole: what the app queries by tag or by prefab.
scene: scenes.Scene,
/// Where each entity of `scene` was placed when staged, and which is whose.
placed: Hierarchy,
/// Everything the scene's drawing loaded, given back by `deinit`.
owned: AssetSet,
actors: std.AutoArrayHashMapUnmanaged(EntityUuid, Actor) = .empty,
/// What never moves, built once: every tilemap's quads, every text's glyphs, every shape's quads.
fixed: std.ArrayList(Quad) = .empty,
/// The bodies each tilemap collider's solid cells became, by its entity.
map_bodies: std.AutoArrayHashMapUnmanaged(EntityUuid, []physics.BodyHandle) = .empty,
backdrops: std.ArrayList(Renderer2D.BackgroundLayer) = .empty,
world: Physics,
/// The view: the starting camera's (`Settings.camera`) — or, with none, a camera at the world's
/// origin — moved with its entity, and the app's to move further.
camera: cameras.Orthographic,
/// The entity the camera is, if it is one (`use`).
camera_entity: ?EntityUuid,
/// The box around everything the scene draws: what a camera keeping to the level keeps inside.
bounds: math.AABB2f,

/// The scene asset `handle`, loaded (`loadAsset`) and staged.
pub fn load(allocator: std.mem.Allocator, assets: core.Assets, handle: asset.SceneHandle) !Stage {
    const loaded = try scenes.loadAsset(allocator, assets, handle);
    return init(allocator, assets, loaded);
}

/// `staged`, a scene whose instances are whole, staged: it is the stage's from here, freed by
/// `deinit` — and on a failure. What it draws loads through `assets`; a sprite, tilemap, text or
/// backdrop that cannot fails the staging with its error, as `sprite.resolve` and the others do.
pub fn init(allocator: std.mem.Allocator, assets: core.Assets, staged: scenes.Scene) !Stage {
    var owned_scene = staged;
    errdefer owned_scene.deinit();
    var placed = try Hierarchy.build(allocator, &owned_scene, .fail);
    errdefer placed.deinit();
    var self: Stage = .{
        .allocator = allocator,
        .scene = owned_scene,
        .placed = placed,
        .owned = .init(allocator, assets),
        .world = .init(allocator),
        .camera = undefined,
        .camera_entity = null,
        .bounds = undefined,
    };
    errdefer {
        self.world.deinit();
        self.releaseBuilt();
        self.owned.deinit();
    }
    self.world.gravity = owned_scene.settings.gravity;
    try self.build();
    self.bounds = measureDrawnBounds(&self.scene, &self.placed, &self.owned);
    const default_camera: cameras.SceneCamera = .{};
    self.camera = default_camera.placeAt(.fromTransform2D(.identity));
    if (owned_scene.settings.camera) |entity| self.use(entity);
    return self;
}

pub fn deinit(self: *Stage) void {
    self.world.deinit();
    self.releaseBuilt();
    self.owned.deinit();
    self.placed.deinit();
    self.scene.deinit();
}

fn releaseBuilt(self: *Stage) void {
    for (self.map_bodies.values()) |handles| self.allocator.free(handles);
    self.map_bodies.deinit(self.allocator);
    self.actors.deinit(self.allocator);
    self.fixed.deinit(self.allocator);
    self.backdrops.deinit(self.allocator);
}

/// Every entity's actor and every fixed quad, in uuid order: a body added in that order, so a stage of
/// one scene is the same world every time.
fn build(self: *Stage) !void {
    const allocator = self.allocator;
    for (self.scene.uuids()) |uuid| {
        const entity = self.scene.entity(uuid).?;
        if (entity.transform == null) continue;
        const world = self.placed.world(uuid);
        var actor: Actor = .{ .position = world.xy() };
        var acts = false;
        if (entity.sprite) |sprite| {
            actor.quad = try sprites.resolve(&self.owned, sprite.ref, sprite.placeAt(world));
            if (entity.animation) |component| {
                // An animation its atlas lacks is logged by the lookup; the sprite then stands still.
                if (sprites.lookupAnimation(&self.owned, sprite.ref, component)) |playback| {
                    actor.animation = .{ .playback = playback, .atlas = sprite.ref.atlas, .placement = sprite.placeAt(world) };
                } else |err| if (err != error.UnknownAtlasAnimation) return err;
            }
            acts = true;
        }
        if (entity.light) |light| {
            actor.light = light.placeAt(world);
            acts = true;
        }
        if (entity.body) |desc| {
            actor.body = try self.world.addFromDesc(desc, actor.position, world.rotation, world.scale, uuid);
            acts = true;
        }
        // A camera moves with its entity, as a child of what moves.
        if (entity.camera != null) acts = true;
        if (acts) try self.actors.put(allocator, uuid, actor);

        if (entity.tilemap) |component| {
            const map = try self.owned.loadTilemap(component.map);
            const quads = try tilemaps.buildQuads(allocator, &self.owned, map, world.grid(map.cell_size));
            defer allocator.free(quads);
            try self.fixed.appendSlice(allocator, quads);
        }
        if (entity.text) |text| {
            const quads = try texts.buildQuads(allocator, &self.owned, text, world);
            defer allocator.free(quads);
            try self.fixed.appendSlice(allocator, quads);
        }
        if (entity.shape) |shape| {
            var buffer: [shapes.max_quads]Quad = undefined;
            try self.fixed.appendSlice(allocator, shapes.makeQuads(shape.placeAt(world), &buffer));
        }
    }
    // After every body, as a world built body by body adds them: the maps' merged cells.
    var colliders = self.scene.constQuery(&.{ .transform, .tilemap_collider });
    while (colliders.next()) |entity| {
        const collider = entity.tilemap_collider.*;
        const map = try self.owned.loadTilemap(collider.map);
        const handles = try physics.tilemap.addBodies(EntityUuid, allocator, &self.world, map, collider, self.placed.world(entity.uuid).grid(map.cell_size), entity.uuid);
        errdefer allocator.free(handles);
        try self.map_bodies.put(allocator, entity.uuid, handles);
    }
    for (self.scene.settings.backdrops.constSlice()) |backdrop| {
        try self.backdrops.append(allocator, try background.resolve(&self.owned, backdrop.texture, backdrop.placement));
    }
}

/// The view switched to the camera `entity` is — an entity of the scene with a `camera`, which the
/// view then moves with. Nothing happens for one without.
pub fn use(self: *Stage, entity: EntityUuid) void {
    const camera = self.scene.constGet(entity, .camera) orelse return;
    const actor = self.actors.get(entity) orelse return;
    var world = self.placed.world(entity);
    world.position.x = actor.position.x;
    world.position.y = actor.position.y;
    self.camera = camera.placeAt(world);
    self.camera_entity = entity;
}

/// One step: the physics stepped by `dt`, each body it moves carrying its entity's sprite, animation
/// and light — and its descendants', and the camera if it is one of them — then every animation
/// advanced and its frame drawn. The step's contacts, valid until the next `update`.
pub fn update(self: *Stage, dt: f32) ![]const Physics.Contact {
    const contacts = try self.world.step(dt);
    for (self.actors.keys(), self.actors.values()) |uuid, actor| {
        const body = self.world.get(actor.body orelse continue) orelse continue;
        if (body.kind == .static) continue;
        const moved: math.Vec2f = .{ .x = body.position.x - actor.position.x, .y = body.position.y - actor.position.y };
        if (moved.x == 0 and moved.y == 0) continue;
        self.shift(uuid, moved);
        for (self.placed.descendants(uuid)) |below| {
            const child = self.actors.getPtr(below) orelse continue;
            if (child.body != null) continue;
            self.shift(below, moved);
        }
    }
    for (self.actors.values()) |*actor| {
        const animated = if (actor.animation) |*animated| animated else continue;
        animated.playback.advance(dt);
        const atlas = self.owned.atlas(animated.atlas) orelse continue;
        const frame = animated.playback.findFrame(atlas) orelse continue;
        actor.quad = sprites.resolveFrame(atlas, frame.index, animated.placement) orelse continue;
    }
    return contacts;
}

/// `uuid`'s actor, and the camera if it is that entity, moved by `by`.
fn shift(self: *Stage, uuid: EntityUuid, by: math.Vec2f) void {
    const actor = self.actors.getPtr(uuid) orelse return;
    actor.position.x += by.x;
    actor.position.y += by.y;
    if (actor.quad) |*quad| {
        quad.transform.translation.x += by.x;
        quad.transform.translation.y += by.y;
    }
    if (actor.animation) |*animated| {
        animated.placement.position.x += by.x;
        animated.placement.position.y += by.y;
    }
    if (actor.light) |*light| {
        light.position.x += by.x;
        light.position.y += by.y;
    }
    if (self.camera_entity) |entity| if (entity.eql(uuid)) {
        var view = self.camera.transform();
        view.translation.x += by.x;
        view.translation.y += by.y;
        self.camera.setTransform(view);
    };
}

/// Everything the stage draws handed to `renderer`, and the scene's environment and clear colour set
/// on it: the backdrops, what never moves, and every actor's quad and light. Then the app's own, and
/// `renderer.render` with `camera`.
pub fn draw(self: *const Stage, renderer: *Renderer2D) !void {
    renderer.environment = self.scene.settings.environment;
    renderer.clear_color = self.scene.settings.clear_color;
    for (self.backdrops.items) |layer| try renderer.drawBackground(layer);
    for (self.fixed.items) |quad| try renderer.draw(quad);
    for (self.actors.values()) |actor| {
        if (actor.quad) |quad| try renderer.draw(quad);
        if (actor.light) |light| try renderer.drawLight(light);
    }
}

/// The actor `uuid` is on the stage, to change what it draws — its quad, its animation's placement —
/// or `null` for an entity that neither draws nor collides, or was removed.
pub fn find(self: *Stage, uuid: EntityUuid) ?*Actor {
    return self.actors.getPtr(uuid);
}

/// `uuid`'s sprite playing `animation` — an index in its atlas, as an `<atlas>_animations` constant
/// names it — from its start unless it already plays it; started on a sprite that played none.
/// Nothing for an entity with no sprite.
pub fn play(self: *Stage, uuid: EntityUuid, animation: u32) void {
    const actor = self.actors.getPtr(uuid) orelse return;
    if (actor.animation) |*animated| return animated.playback.play(animation);
    const sprite = self.scene.constGet(uuid, .sprite) orelse return;
    var placement = sprite.placeAt(self.placed.world(uuid));
    placement.position.x = actor.position.x;
    placement.position.y = actor.position.y;
    actor.animation = .{ .playback = .{ .animation = animation }, .atlas = sprite.ref.atlas, .placement = placement };
}

/// `uuid` off the stage, and everything placed under it: their sprites, lights and bodies. The scene
/// is unchanged.
pub fn remove(self: *Stage, uuid: EntityUuid) void {
    for (self.placed.descendants(uuid)) |below| self.removeOne(below);
    self.removeOne(uuid);
}

fn removeOne(self: *Stage, uuid: EntityUuid) void {
    // Ordered, so what is drawn stays in uuid order: the order equal-depth quads tie by.
    if (self.actors.fetchOrderedRemove(uuid)) |removed| {
        if (removed.value.body) |body| self.world.remove(body);
    }
    if (self.map_bodies.fetchOrderedRemove(uuid)) |removed| {
        for (removed.value) |body| self.world.remove(body);
        self.allocator.free(removed.value);
    }
}

fn testUuid(n: u8) EntityUuid {
    return .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

fn at(x: f32, y: f32) @import("../entities/entities.zig").Transform {
    return .{ .position = .{ .x = x, .y = y, .z = 0 } };
}

/// A crate that falls, a light placed under it, a lamp that is only a light, and two cameras, the
/// second under the crate — nothing a test without a device cannot stage: no sprite, map, text or
/// backdrop, so nothing is loaded.
fn stageTestScene() !Stage {
    var authored = scenes.Scene.init(std.testing.allocator);
    errdefer authored.deinit();
    try authored.put(testUuid(1), .{ .tag = try .fromText("crate"), .transform = at(0, 5), .body = .{ .collider = .{ .shape = .{ .box = .{ .half_extents = .{ .x = 0.5, .y = 0.5 } } } }, .kind = .dynamic } });
    try authored.put(testUuid(2), .{ .tag = try .fromText("glow"), .parent = testUuid(1), .transform = at(0, 1), .light = .{} });
    try authored.put(testUuid(3), .{ .tag = try .fromText("lamp"), .transform = at(3, 0), .light = .{} });
    try authored.put(testUuid(4), .{ .tag = try .fromText("view"), .transform = at(2, 2), .camera = .{ .projection = .{ .fixed_scale = 48 } } });
    try authored.put(testUuid(5), .{ .tag = try .fromText("chase"), .parent = testUuid(1), .transform = at(0, 0), .camera = .{} });
    authored.settings.camera = testUuid(4);
    authored.settings.gravity = .{ .x = 0, .y = -10 };
    var context: u8 = 0;
    return init(std.testing.allocator, .{ .ctx = &context, .vtab = undefined }, authored);
}

test "a light, a body and a camera are staged on entities with no sprite, the view the settings' camera" {
    var stage = try stageTestScene();
    defer stage.deinit();
    try std.testing.expect(stage.find(testUuid(3)).?.light != null);
    try std.testing.expect(stage.find(testUuid(1)).?.body != null);
    try std.testing.expectEqual(@as(f32, 2), stage.camera.transform().translation.x);
    try std.testing.expectEqual(@as(f32, 48), stage.camera.projection.fixed_scale);
    try std.testing.expectEqual(@as(f32, -10), stage.world.gravity.y);
}

test "a body the physics moves carries what is under it, a camera too, and is removed with it" {
    var stage = try stageTestScene();
    defer stage.deinit();
    stage.use(testUuid(5));
    const glow_before = stage.find(testUuid(2)).?.light.?.position;
    _ = try stage.update(0.1);
    const crate = stage.find(testUuid(1)).?;
    const fell = 5 - crate.position.y;
    try std.testing.expect(fell > 0);
    // The glow, a light with no body of its own, moved as its crate did.
    try std.testing.expectApproxEqAbs(glow_before.y - fell, stage.find(testUuid(2)).?.light.?.position.y, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 5) - fell, stage.camera.transform().translation.y, 1e-5);
    // The lamp, under nothing, stayed.
    try std.testing.expectEqual(@as(f32, 0), stage.find(testUuid(3)).?.light.?.position.y);

    stage.remove(testUuid(1));
    try std.testing.expectEqual(@as(?*Actor, null), stage.find(testUuid(1)));
    try std.testing.expectEqual(@as(?*Actor, null), stage.find(testUuid(2)));
    try std.testing.expectEqual(@as(u32, 0), stage.world.count());
}
