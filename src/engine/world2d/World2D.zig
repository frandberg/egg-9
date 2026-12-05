//! The engine's live world, opt-in: a scene's entities, the systems they move in — physics and the
//! animators — and their drawables in a renderer it borrows, with what a scene has one of applied:
//! gravity, the starting camera, the environment, the clear color and the backdrops.
//!
//! An entity is its tag, its transform and its parent, and a handle into each system it is in
//! (`Instance`). **Its transform is the one value every system places it by**: each holds what it
//! needs of it, written by `place`. An app moves an entity through the world — `place`, or
//! `moveAndSlide` for a character — never through its body; what the physics step moves is carried
//! back to the entity, and on to its drawables, by `update`. What an entity means is the app's: it
//! finds the ones it names (`findByUuid`) and keeps what it knows of them itself.
//!
//! **The world carries every result between its systems**; no system calls another. A step is
//! `update`, which begins it, then the app's own logic; a frame is the steps it owes, then `render`.
//!
//! **A frame is drawn between steps**: `render` draws each entity that moved in the last step, and the
//! camera, `step_fraction` of the way from where it was when the step began to where it is
//! (`math.Transform2D.lerp`), so motion is smooth on a display faster than the step. An entity put
//! somewhere new — a respawn — is placed by `teleport`, which is drawn there at once. What one system does stays that system's, reached as a
//! field: physics queries and settings (`physics`), the camera (`camera`), an animator's parameters
//! (`animators.setBool`), and for anything drawn, the renderer (`renderer.setString`, `renderer.lines`).
//!
//! **The renderer is borrowed, not owned**: a renderer can draw several worlds, each its own group.
//! It must outlive the world and stay where it is while the world keeps a pointer to it. An app with
//! a layout of its own uses the systems directly and needs no world.

const std = @import("std");
const math = @import("math");
const core = @import("core");
const asset = @import("asset");
const utils = @import("utils");
const scenes = @import("../scene2d/scene2d.zig");
const Tag = @import("../scene/tag.zig").Tag;
const AssetSet = @import("../assets/AssetSet.zig");
const Renderer2D = @import("../renderer2d/Renderer2D.zig");
const physics2d = @import("../physics2d/physics2d.zig");
const BodyHandle = physics2d.BodyHandle;
const TilemapColliderSet = physics2d.tilemap.TilemapColliderSet;
const animations = @import("../animation/animations.zig");
const Sprite = @import("../renderer2d/sprite/Sprite.zig");
const screen = @import("../renderer2d/screen/screen.zig");
const background = @import("../renderer2d/background.zig");
const cameras = @import("../camera/cameras.zig");

const EntityUuid = asset.EntityUuid;
const Scene2D = scenes.Scene2D;
const Hierarchy = @import("../scene/hierarchy.zig").Hierarchy(Scene2D);
const rendering = core.rendering;

const World2D = @This();

const log = std.log.scoped(.engine);

/// An entity's identity: a generational handle, so one removed misses rather than reaching whichever
/// entity took its slot. What the bodies name in a contact.
pub const Id = utils.SlotHandle(.entity_2d);
/// The physics simulation the world's bodies are in, each naming its entity.
pub const Physics = physics2d.Simulation(Id);

/// What an entity is in the world's systems: a handle into each one it has an instance in, the rest
/// `null`.
pub const Instance = struct {
    body: ?BodyHandle = null,
    sprite: ?Renderer2D.SpriteHandle = null,
    animator: ?animations.AnimatorSet.Handle = null,
    light: ?Renderer2D.LightHandle = null,
    text: ?Renderer2D.TextHandle = null,
    shape: ?Renderer2D.ShapeHandle = null,
    tilemap: ?Renderer2D.TilemapHandle = null,
    tilemap_collider: ?TilemapColliderSet.Handle = null,
};

pub const Entity = struct {
    /// The authored entity it was spawned from; `null` for one the app made itself.
    uuid: ?EntityUuid,
    tag: ?Tag,
    /// Where it is — in the world, or in points from its anchor on the screen layer: what every
    /// instance is placed by. Changed through `place` or `moveAndSlide`; written here by `update` for
    /// a body the step moved.
    transform: math.Transform2D,
    /// Where it is relative to its parent — its transform's own, without one.
    local: math.Transform2D,
    parent: ?Id,
    instance: Instance,
    /// Where it was when the step it last moved in began: what a frame drawn between steps blends from.
    previous: math.Transform2D,
    /// The step it last moved in (`World2D.step`).
    moved_in: u32,
    /// Whether it is in `World2D.unsettled`.
    unsettled: bool = false,
};

allocator: std.mem.Allocator,
/// What the instances loaded, held while they are drawn and given back by `deinit`.
assets: AssetSet,
/// Draws the world's group. Borrowed: see the file's header.
renderer: *Renderer2D,
/// The world's drawables in `renderer`, and how they look.
group: Renderer2D.Group,
physics: Physics,
animators: animations.AnimatorSet,
tilemap_colliders: TilemapColliderSet,
/// The view: the starting camera's (`Settings.camera`), or with none an orthographic camera at the
/// world's origin — the app's to move (an orthographic one through `camera.Follow2D`, `camera.PanZoom2D`),
/// after `update` in its step.
camera: cameras.Camera,
/// The camera as the last step began: what a frame drawn between steps blends from.
previous_camera: cameras.Camera,
/// Steps begun, counted by `update`, wrapping: which step an entity moved in.
step: u32 = 0,
/// The entities whose drawables may not be where they are: each moved in the last step, or drawn
/// between steps by the last frame. Room for every entity is kept from `init`, so placing never
/// allocates.
unsettled: std.ArrayList(Id) = .empty,
/// The box around everything the world draws, as spawned, the screen layer left out: what a camera
/// keeping to the level keeps inside.
bounds: math.AABB2f,
/// The last step's contacts (`update`), each naming two of these entities: the simulation's memory,
/// valid until the next step.
contacts: []const Physics.Contact = &.{},
entries: utils.SlotMap(.entity_2d, Entity),
/// The authored uuid of each spawned entity's, for the app to find the ones it names by the build's
/// generated constants.
uuids: std.AutoHashMapUnmanaged(EntityUuid, Id) = .empty,

/// What `init` fails with: placing the scene's entities, loading what they draw, are animated by and
/// collide as, and each system's refusal of what it is given.
pub const InitError = Hierarchy.BuildError || Renderer2D.GroupError || Renderer2D.AddSpriteError || Renderer2D.AddTextError || Renderer2D.AddTilemapError || Physics.AddError || scenes.AnimatorLoadError;
/// What `update` fails with: out of memory.
pub const UpdateError = std.mem.Allocator.Error;
/// What `moveAndSlide` fails with: the simulation's refusals, an entity removed, and one with no body.
pub const SlideError = Physics.SlideError || error{ EntityHandleStale, EntityWithoutBody };
/// What `load` fails with: loading and checking the scene (`scene2d.LoadError`), and making its world.
pub const LoadError = scenes.LoadError || InitError;
/// What `render` fails with: the canvas's target, and drawing.
pub const RenderError = core.WindowSystem.Canvas.Error || Renderer2D.RenderError;

/// The scene asset `handle` loaded (`scene2d.load`) and spawned (`init`), drawn by `renderer`.
pub fn load(allocator: std.mem.Allocator, assets: core.Assets, renderer: *Renderer2D, handle: asset.SceneHandle) LoadError!World2D {
    var scene = try scenes.load(allocator, assets, handle);
    defer scene.deinit();
    return init(allocator, assets, renderer, &scene);
}

/// `scene`'s settings applied — gravity, the starting camera, and its environment, clear color and
/// backdrops on a group of its own in `renderer` — and every entity of it spawned: its instances made
/// in the systems, in uuid order, so a level is the same world every time, and kept here with its
/// parent as an `Id`. `scene` is read, not kept; `renderer` is borrowed (the file's header). Errors:
/// a backdrop or an instance that cannot be made — a sprite, map or font that cannot be loaded
/// through `assets`, a body the simulation refuses — and a parent naming nothing or a cycle.
pub fn init(allocator: std.mem.Allocator, assets: core.Assets, renderer: *Renderer2D, scene: *const Scene2D) InitError!World2D {
    const settings = &scene.settings;
    const group = try renderer.createGroup();
    var self: World2D = .{
        .allocator = allocator,
        .assets = .init(allocator, assets),
        .renderer = renderer,
        .group = group,
        .physics = .init(allocator),
        .animators = .init(allocator),
        .tilemap_colliders = .init(allocator),
        .camera = undefined,
        .previous_camera = undefined,
        .bounds = undefined,
        .entries = .init(allocator),
    };
    errdefer self.deinit();
    var placed = try Hierarchy.build(allocator, scene, .fail);
    defer placed.deinit();

    self.physics.gravity = settings.gravity;
    renderer.setEnvironment(group, settings.environment);
    renderer.setClearColor(group, settings.clear_color);
    for (settings.backdrops.constSlice()) |backdrop| {
        try renderer.addBackdrop(group, try background.resolve(&self.assets, backdrop.texture, backdrop.placement));
    }
    const default_camera: cameras.SceneCamera = .{};
    self.camera = default_camera.placeAt(.identity);
    if (settings.camera) |entity| if (scene.constGet(entity, .camera)) |camera| {
        self.camera = camera.placeAt(.fromTransform2D(placed.world(entity)));
    };
    self.previous_camera = self.camera;
    self.bounds = try scenes.measureDrawnBounds(scene, &placed, &self.assets);

    // Every id first, so a parent later in uuid order is an id when its child is made.
    for (scene.uuids()) |uuid| {
        const id = try self.entries.create(undefined);
        try self.uuids.put(allocator, uuid, id);
        const transform = placed.world(uuid);
        self.entries.get(id).?.* = .{ .uuid = uuid, .tag = null, .transform = transform, .local = .identity, .parent = null, .instance = .{}, .previous = transform, .moved_in = 0 };
    }
    for (scene.uuids()) |uuid| {
        const components = scene.entity(uuid).?;
        const transform = placed.world(uuid);
        const id = self.uuids.get(uuid).?;
        const entity = self.entries.get(id).?;
        entity.* = .{
            .uuid = uuid,
            .tag = components.tag,
            .transform = transform,
            .local = components.transform orelse transform,
            .parent = if (components.parent) |of| self.uuids.get(of) else null,
            .instance = .{},
            .previous = transform,
            .moved_in = 0,
        };
        entity.instance = try self.instantiate(components, transform, scenes.findSpace(scene, &placed, uuid), id);
    }
    try self.unsettled.ensureTotalCapacity(allocator, self.entries.count());
    return self;
}

/// The entities and every system freed, the world's drawables taken out of its renderer, and what
/// they loaded given back — the drawables first, so none outlives what it draws.
pub fn deinit(self: *World2D) void {
    self.renderer.destroyGroup(self.group);
    self.unsettled.deinit(self.allocator);
    self.uuids.deinit(self.allocator);
    self.entries.deinit();
    self.tilemap_colliders.deinit();
    self.animators.deinit();
    self.physics.deinit();
    self.assets.deinit();
}

/// An authored entity's instances made in the systems, its bodies naming `id`: a sprite and its
/// animator, a light, a text, a shape, a tilemap and its collider, a body — whichever it has. An
/// animation whose first state its atlas lacks, or on a sprite that is a whole texture, is logged, and
/// the sprite stands still. On an error,
/// what was made is removed again: a sprite, map or font that cannot be loaded, or a body
/// `addFromDesc` refuses.
fn instantiate(self: *World2D, components: Scene2D.Entity, transform: math.Transform2D, space: screen.Space, id: Id) !Instance {
    var instance: Instance = .{};
    errdefer self.removeInstance(instance);
    const placement = transform.mat4();
    const renderer = self.renderer;
    if (components.sprite) |sprite| {
        instance.sprite = try renderer.addSprite(self.group, &self.assets, sprite, placement, space);
        if (components.animation) |animation| {
            instance.animator = self.addAnimator(sprite, animation, instance.sprite.?) catch |err| switch (err) {
                error.AtlasAnimationUnknown => null,
                error.AnimatedTextureSprite => animated: {
                    log.warn("{s}: an animator plays an atlas's frames, and its sprite is a whole texture; it stands still", .{if (components.tag) |tag| tag.text() else "an entity"});
                    break :animated null;
                },
                else => |e| return e,
            };
        }
    }
    if (components.light) |light| instance.light = try renderer.addLight(self.group, light, placement);
    if (components.text) |text| instance.text = try renderer.addText(self.group, &self.assets, text, placement, space);
    if (components.shape) |shape| instance.shape = try renderer.addShape(self.group, shape, placement, space);
    if (components.tilemap) |tilemap| instance.tilemap = try renderer.addTilemap(self.group, &self.assets, tilemap, placement);
    if (components.body) |desc| instance.body = try self.physics.addFromDesc(desc, transform.xy(), transform.rotation, transform.scale, id);
    if (components.tilemap_collider) |collider| {
        const map = try self.assets.loadTilemap(collider.map);
        instance.tilemap_collider = try self.tilemap_colliders.add(Id, &self.physics, map, collider, .{ .placement = transform, .pitch = map.cell_size }, id);
    }
    return instance;
}

/// The animator `animation` names, run on `sprite` — its states' clips found in the atlas the sprite is
/// drawn from, loaded and held by the world's assets. Errors: `error.AnimatedTextureSprite` for a
/// sprite that is a whole texture, which has no frames to play; the animator's load, and
/// `AnimatorSet.add`'s.
fn addAnimator(self: *World2D, sprite: Sprite, animation: animations.Animation, drawn: Renderer2D.SpriteHandle) !animations.AnimatorSet.Handle {
    const ref = switch (sprite.source) {
        .atlas_sprite => |ref| ref,
        .texture => return error.AnimatedTextureSprite,
    };
    const animator = try scenes.loadAnimator(self.allocator, self.assets.assets, animation.animator);
    const atlas = try self.assets.loadAtlas(ref.atlas);
    return self.animators.add(atlas, &animator, animation.animator, animation.playing, drawn);
}

/// Every instance moved, turned or scaled to `transform` — its body moved and turned, never rescaled
/// (`Simulation.setTransform`), its drawables by its matrix. A tilemap collider's bodies stay where
/// they were made.
fn placeInstance(self: *World2D, instance: Instance, transform: math.Transform2D) void {
    if (instance.body) |body| self.physics.setTransform(body, transform);
    self.drawInstanceAt(instance, transform);
}

/// Every drawable of `instance` drawn at `transform`.
fn drawInstanceAt(self: *World2D, instance: Instance, transform: math.Transform2D) void {
    const placement = transform.mat4();
    if (instance.sprite) |sprite| self.renderer.setTransform(.{ .sprite = sprite }, placement);
    if (instance.light) |light| self.renderer.setTransform(.{ .light = light }, placement);
    if (instance.text) |text| self.renderer.setTransform(.{ .text = text }, placement);
    if (instance.shape) |shape| self.renderer.setTransform(.{ .shape = shape }, placement);
    if (instance.tilemap) |tilemap| self.renderer.setTransform(.{ .tilemap = tilemap }, placement);
}

/// Whether `instance` has a body physics moves.
fn isDynamic(self: *const World2D, instance: Instance) bool {
    const body = self.physics.constGet(instance.body orelse return false) orelse return false;
    return body.kind == .dynamic;
}

fn removeInstance(self: *World2D, instance: Instance) void {
    if (instance.body) |body| self.physics.remove(body);
    if (instance.animator) |animator| self.animators.remove(animator);
    if (instance.sprite) |sprite| self.renderer.remove(.{ .sprite = sprite });
    if (instance.light) |light| self.renderer.remove(.{ .light = light });
    if (instance.text) |text| self.renderer.remove(.{ .text = text });
    if (instance.shape) |shape| self.renderer.remove(.{ .shape = shape });
    if (instance.tilemap) |tilemap| self.renderer.remove(.{ .tilemap = tilemap });
    if (instance.tilemap_collider) |collider| self.tilemap_colliders.remove(Id, &self.physics, collider);
}

/// The entity `id` names, or `null` once it is removed. A read: an entity is moved through `place`.
pub fn get(self: *const World2D, id: Id) ?*const Entity {
    return self.entries.get(id);
}

/// The entity spawned from the authored entity `uuid` — an `asset_names.<scene>_entities` constant —
/// or `null` for one not spawned here, or removed since.
pub fn findByUuid(self: *const World2D, uuid: EntityUuid) ?Id {
    const id = self.uuids.get(uuid) orelse return null;
    return if (self.entries.get(id) != null) id else null;
}

/// `id` moved, turned or scaled to `transform`, with everything under it, each keeping its place
/// relative to its parent; every one's instances follow — except an entity under it with a dynamic
/// body, which is physics' to move: it stays where it is, its place relative to `id` taken anew, and
/// what is under it with it. A frame drawn before the next step draws each between where it was when
/// this step began and where it is now. Nothing for a removed entity.
pub fn place(self: *World2D, id: Id, transform: math.Transform2D) void {
    self.placeTree(id, transform, .blended);
}

/// `id` put at `transform` as `place` puts it, and drawn there from the next frame, with what moved
/// under it, never between where it was and there: a respawn, a level's start, a door's other side.
pub fn teleport(self: *World2D, id: Id, transform: math.Transform2D) void {
    self.placeTree(id, transform, .at_once);
}

/// How a frame drawn between steps shows a move: from where the step began, or at its end at once.
const Arrival = enum { blended, at_once };

fn placeTree(self: *World2D, id: Id, transform: math.Transform2D, arrival: Arrival) void {
    const entity = self.entries.get(id) orelse return;
    self.markMoving(id, entity, transform, arrival);
    entity.local = if (entity.parent) |parent| (self.entries.get(parent) orelse entity).transform.localize(transform) else transform;
    self.placeInstance(entity.instance, transform);
    self.placeChildren(id, arrival);
}

/// `entity` moved to `transform`: where it was kept as where its step began, the first time it moves
/// in a step — or `transform` itself, arriving at once — and it listed to be drawn between steps.
fn markMoving(self: *World2D, id: Id, entity: *Entity, transform: math.Transform2D, arrival: Arrival) void {
    if (entity.moved_in != self.step) {
        entity.previous = entity.transform;
        entity.moved_in = self.step;
    }
    entity.transform = transform;
    if (arrival == .at_once) entity.previous = transform;
    if (!entity.unsettled) {
        // Room for every entity was kept at `init`, and an entity is listed once.
        self.unsettled.appendAssumeCapacity(id);
        entity.unsettled = true;
    }
}

fn placeChildren(self: *World2D, parent: Id, arrival: Arrival) void {
    const placed = (self.entries.get(parent) orelse return).transform;
    var it = self.entries.iterator();
    while (it.next()) |entry| {
        const child = entry.value;
        const of = child.parent orelse continue;
        if (!of.eql(parent)) continue;
        // A dynamic body is moved by physics alone; its entity follows it (`syncBodies`), never its
        // parent, or a tipping crate under a moving platform would snap back to where the platform
        // puts it.
        if (self.isDynamic(child.instance)) {
            child.local = placed.localize(child.transform);
            continue;
        }
        self.markMoving(entry.handle, child, placed.compose(child.local), arrival);
        self.placeInstance(child.instance, child.transform);
        self.placeChildren(entry.handle, arrival);
    }
}

/// `id`'s body slid by `velocity` for `dt` seconds (`Simulation.moveAndSlide`: where it can go, what
/// blocks it, whether it landed), then the entity placed where its body went, with everything under
/// it — so what it draws is there at once, and its transform is current for the rest of the frame.
/// The body must be kinematic. Errors: `error.EntityHandleStale` for an entity removed,
/// `error.EntityWithoutBody`, and the slide's own.
pub fn moveAndSlide(self: *World2D, id: Id, velocity: math.Vec2f, dt: f32, options: Physics.SlideOptions) SlideError!Physics.Slide {
    const entity = self.entries.get(id) orelse return error.EntityHandleStale;
    const handle = entity.instance.body orelse return error.EntityWithoutBody;
    const slide = try self.physics.moveAndSlide(handle, velocity, dt, options);
    const body = self.physics.get(handle).?;
    var moved = entity.transform;
    moved.position.x = body.position.x;
    moved.position.y = body.position.y;
    self.place(id, moved);
    return slide;
}

/// One step of `dt` seconds, which this begins — the first call of an app's step, before what the step
/// places and the camera's move, so a frame drawn between steps draws them from where they were:
/// physics stepped, every entity whose body moved or turned placed where the body now is, with
/// everything under it, so what it draws follows; then every animator moved on, each frame it now
/// shows handed to the renderer. The step's contacts are `contacts`.
pub fn update(self: *World2D, dt: f32) UpdateError!void {
    self.step +%= 1;
    self.previous_camera = self.camera;
    self.contacts = try self.physics.step(dt);
    self.syncBodies();
    for (try self.animators.update(dt)) |change| self.renderer.setFrame(change.sprite, change.frame);
}

/// Every entity whose body is not where it is placed, placed there. Static bodies never move, and are
/// skipped.
fn syncBodies(self: *World2D) void {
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
        self.place(entry.handle, moved);
    }
}

/// `id` removed, with everything under it, their instances from the systems. Returns whether anything
/// was: `false` for an entity already gone — a coin two contacts both name.
pub fn remove(self: *World2D, id: Id) bool {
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

/// The world's physics drawn for this frame through its renderer's lines, at `lines`' width and depth
/// (`physics2d.Simulation.drawDebug`): every collider outlined, those touching in the last step again,
/// and an arrow along each touching contact's normal.
pub fn drawDebug(self: *World2D, style: physics2d.DebugStyle, lines: Renderer2D.Lines.Style) std.mem.Allocator.Error!void {
    var drawer: LinesDrawer = .{ .lines = self.renderer.lines(lines) };
    try self.physics.drawDebug(self.contacts, drawer.drawer(), style);
}

/// The renderer's lines as physics' `DebugDrawer`: the world, which knows both, fills the interface
/// physics declares.
const LinesDrawer = struct {
    lines: Renderer2D.Lines,

    fn drawer(self: *LinesDrawer) physics2d.DebugDrawer {
        return .{ .ctx = self, .vtab = &.{ .drawPolyline = drawPolyline, .drawArrow = drawArrow } };
    }

    fn drawPolyline(ctx: *anyopaque, points: []const math.Vec2f, closed: bool, color: math.Color) physics2d.DebugDrawer.Error!void {
        const self: *LinesDrawer = @ptrCast(@alignCast(ctx));
        try self.lines.drawPolyline(points, closed, color);
    }

    fn drawArrow(ctx: *anyopaque, from: math.Vec2f, to: math.Vec2f, color: math.Color) physics2d.DebugDrawer.Error!void {
        const self: *LinesDrawer = @ptrCast(@alignCast(ctx));
        try self.lines.drawArrow(from, to, color);
    }
};

/// The world rendered onto `canvas` — its group, and whatever was drawn into the renderer for this
/// frame — `step_fraction` of a step past the last (`onRender`'s): each entity that moved in the last
/// step drawn that far from where it was when the step began to where it is, and through the camera
/// blended the same way (`cameras.Camera.lerp`). The last world call of the frame.
pub fn render(self: *World2D, frame: rendering.Frame, canvas: core.WindowSystem.Canvas, step_fraction: f32) RenderError!void {
    self.drawBetweenSteps(step_fraction);
    const camera = cameras.Camera.lerp(self.previous_camera, self.camera, step_fraction);
    try self.renderer.render(frame, self.group, camera, try canvas.target(), (try canvas.contentScale()).y);
}

/// Each entity that moved in the last step drawn `step_fraction` of the way from where it was when the
/// step began; each drawn between steps before and still since, where it is. Only what moved is
/// drawn again: a still entity's drawables are never touched.
fn drawBetweenSteps(self: *World2D, step_fraction: f32) void {
    var kept: usize = 0;
    for (self.unsettled.items) |id| {
        // A removed entity's drawables went with it.
        const entity = self.entries.get(id) orelse continue;
        if (entity.moved_in == self.step) {
            self.drawInstanceAt(entity.instance, .lerp(entity.previous, entity.transform, step_fraction));
            self.unsettled.items[kept] = id;
            kept += 1;
        } else {
            self.drawInstanceAt(entity.instance, entity.transform);
            entity.unsettled = false;
        }
    }
    self.unsettled.shrinkRetainingCapacity(kept);
}
