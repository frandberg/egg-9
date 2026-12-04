//! The engine's live 3D world, opt-in: a 3D scene's entities, the physics simulation their bodies move
//! in, and their drawables in a renderer it borrows, with what the scene has one of applied — the
//! starting camera, the environment, the clear color and gravity.
//!
//! An entity is its tag, its transform and its parent, and a handle into each drawable and body it has
//! (`Instance`). **Its transform is the one value its drawables and its body are placed by**, written by
//! `place`, which carries everything under it along. What an entity means is the app's: it finds the
//! ones it names (`findByUuid`) and keeps what it knows of them itself. A frame is the app's own logic,
//! `update` — physics' step, each body that moved carried back to its entity — then `render`.
//!
//! **The renderer is borrowed, not owned**: one renderer draws several worlds, each its own group. It
//! must outlive the world and stay where it is while the world keeps a pointer to it.

const std = @import("std");
const math = @import("math");
const core = @import("core");
const asset = @import("asset");
const utils = @import("utils");
const scenes = @import("../scene3d/scene3d.zig");
const Tag = @import("../scene/tag.zig").Tag;
const AssetSet = @import("../assets/AssetSet.zig");
const Renderer3D = @import("../renderer3d/Renderer3D.zig");
const cameras = @import("../camera/cameras.zig");
const physics3d = @import("../physics3d/physics3d.zig");

const EntityUuid = asset.EntityUuid;
const Scene3D = scenes.Scene3D;
const Hierarchy = @import("../scene/hierarchy.zig").Hierarchy(Scene3D);
const rendering = core.rendering;
const Vector = math.Vector;

const World3D = @This();

/// An entity's identity in the world.
pub const Id = utils.SlotHandle(.entity_3d);

/// The world's simulation, its bodies' users the entities.
pub const Physics = physics3d.Simulation(Id);

/// What an entity is in the renderer and in physics: a handle to each drawable and body it has, the
/// rest `null`.
pub const Instance = struct {
    mesh: ?Renderer3D.MeshHandle = null,
    light: ?Renderer3D.LightHandle = null,
    body: ?physics3d.BodyHandle = null,
};

pub const Entity = struct {
    /// The authored entity it was spawned from.
    uuid: ?EntityUuid,
    tag: ?Tag,
    /// Where it is in the world: what its drawables are placed by. Changed through `place`.
    transform: math.Transform3D,
    /// Where it is relative to its parent — its transform's own, without one.
    local: math.Transform3D,
    parent: ?Id,
    instance: Instance,
};

allocator: std.mem.Allocator,
/// What its drawables loaded, given back with the world.
assets: AssetSet,
renderer: *Renderer3D,
/// Its drawables and how they look, in the borrowed renderer.
group: Renderer3D.Group,
/// What it is seen through: its scene's starting camera, else a default one at the origin. The app's
/// to move (`camera.Fly3D`, or its own).
camera: cameras.Camera,
entries: utils.SlotMap(.entity_3d, Entity),
/// Its bodies, each user its entity. Game code asks it directly — `castRay`, `castShape` — and moves a
/// body through the world (`place`, `moveAndSlide`), never itself.
physics: Physics,
/// The last step's contacts, valid until the next `update`.
contacts: []const Physics.Contact = &.{},
/// Each spawned entity's id by its authored uuid.
uuids: std.AutoHashMapUnmanaged(EntityUuid, Id) = .empty,

/// What `init` fails with: a parent naming nothing or a cycle, a drawable that cannot be made — a mesh
/// that cannot be loaded, a second sun — a body that cannot be — its collision mesh not loaded, a body
/// its simulation refuses — and out of memory.
pub const InitError = Hierarchy.BuildError || Renderer3D.AddMeshError || Renderer3D.AddLightError || core.Assets.Error || Physics.AddError;
/// What `update` fails with: out of memory.
pub const UpdateError = std.mem.Allocator.Error;
/// What `moveAndSlide` fails with: the simulation's refusals, an entity removed, and one with no body.
pub const SlideError = Physics.SlideError || error{ EntityHandleStale, EntityWithoutBody };
/// What `load` fails with: loading and checking the scene, and making its world.
pub const LoadError = scenes.LoadError || InitError;
/// What `render` fails with: the canvas's target, and drawing.
pub const RenderError = core.WindowSystem.Canvas.Error || Renderer3D.RenderError;

/// The 3D scene asset `handle` loaded (`scene3d.load`) and its world made (`init`). A 2D scene's file
/// is `error.SceneOfAnotherKind`.
pub fn load(allocator: std.mem.Allocator, assets: core.Assets, renderer: *Renderer3D, handle: asset.SceneHandle) LoadError!World3D {
    var scene = try scenes.load(allocator, assets, handle);
    defer scene.deinit();
    return init(allocator, assets, renderer, &scene);
}

/// `scene`'s settings applied — the starting camera, and its environment and clear color on a group
/// of its own in `renderer` — and every entity of it spawned: its drawables made, in uuid order, each
/// placed where its hierarchy puts it, and kept here with its parent as an `Id`. `scene` is read, not
/// kept; `renderer` is borrowed (the file's header).
pub fn init(allocator: std.mem.Allocator, assets: core.Assets, renderer: *Renderer3D, scene: *const Scene3D) InitError!World3D {
    const settings = &scene.settings;
    const group = try renderer.createGroup();
    var self: World3D = .{
        .allocator = allocator,
        .assets = .init(allocator, assets),
        .renderer = renderer,
        .group = group,
        .camera = undefined,
        .entries = .init(allocator),
        .physics = .init(allocator),
    };
    errdefer self.deinit();
    self.physics.gravity = settings.gravity;
    var placed = try Hierarchy.build(allocator, scene, .fail);
    defer placed.deinit();

    renderer.setEnvironment(group, settings.environment);
    renderer.setClearColor(group, settings.clear_color);
    const default_camera: cameras.SceneCamera = .{ .projection = .{ .perspective = .{ .fov_y = std.math.pi / 3.0 } } };
    self.camera = default_camera.placeAt(.identity);
    if (settings.camera) |entity| if (scene.constGet(entity, .camera)) |camera| {
        self.camera = camera.placeAt(placed.world(entity));
    };

    // Every id first, so a parent later in uuid order is an id when its child is made.
    for (scene.uuids()) |uuid| {
        const id = try self.entries.create(undefined);
        try self.uuids.put(allocator, uuid, id);
        self.entries.get(id).?.* = .{ .uuid = uuid, .tag = null, .transform = placed.world(uuid), .local = .identity, .parent = null, .instance = .{} };
    }
    for (scene.uuids()) |uuid| {
        const components = scene.entity(uuid).?;
        const transform = placed.world(uuid);
        const entity = self.entries.get(self.uuids.get(uuid).?).?;
        entity.* = .{
            .uuid = uuid,
            .tag = components.tag,
            .transform = transform,
            .local = components.transform orelse transform,
            .parent = if (components.parent) |of| self.uuids.get(of) else null,
            .instance = .{},
        };
        entity.instance = try self.instantiate(components, transform, self.uuids.get(uuid).?);
    }
    return self;
}

/// The entities freed, the world's drawables taken out of its renderer, its bodies with its simulation,
/// and what they loaded given back — the drawables and bodies first, so none outlives what it uses.
pub fn deinit(self: *World3D) void {
    self.renderer.destroyGroup(self.group);
    self.physics.deinit();
    self.uuids.deinit(self.allocator);
    self.entries.deinit();
    self.assets.deinit();
}

/// An authored entity's drawables and body made: a mesh, a light and a body, whichever it has, the body
/// at its world placement with its collision mesh loaded. On an error, what was made is removed again.
fn instantiate(self: *World3D, components: Scene3D.Entity, transform: math.Transform3D, id: Id) !Instance {
    var instance: Instance = .{};
    errdefer self.removeInstance(instance);
    const placement = transform.mat4();
    if (components.mesh) |mesh| instance.mesh = try self.renderer.addMesh(self.group, &self.assets, mesh, placement);
    if (components.light) |light| instance.light = try self.renderer.addLight(self.group, light, placement);
    if (components.body) |desc| {
        const mesh = switch (desc.collider.shape) {
            .mesh => |shape| try self.assets.loadCollisionMesh(shape.mesh),
            else => null,
        };
        instance.body = try self.physics.addFromDesc(desc, transform, id, mesh);
    }
    return instance;
}

fn placeInstance(self: *World3D, instance: Instance, transform: math.Transform3D) void {
    const placement = transform.mat4();
    if (instance.mesh) |mesh| self.renderer.setTransform(.{ .mesh = mesh }, placement);
    if (instance.light) |light| self.renderer.setTransform(.{ .light = light }, placement);
    if (instance.body) |body| self.physics.setTransform(body, transform);
}

fn removeInstance(self: *World3D, instance: Instance) void {
    if (instance.mesh) |mesh| self.renderer.remove(.{ .mesh = mesh });
    if (instance.light) |light| self.renderer.remove(.{ .light = light });
    if (instance.body) |body| self.physics.remove(body);
}

/// Whether the entity's body is moved by physics, which a parent's move must leave where it is.
fn isDynamic(self: *const World3D, instance: Instance) bool {
    const body = self.physics.constGet(instance.body orelse return false) orelse return false;
    return body.kind == .dynamic;
}

/// The entity `id` names, or `null` once it is removed. A read: an entity is moved through `place`.
pub fn get(self: *const World3D, id: Id) ?*const Entity {
    return self.entries.get(id);
}

/// The entity spawned from the authored entity `uuid` — an `asset_names.<scene>_entities` constant —
/// or `null` for one not spawned here, or removed since.
pub fn findByUuid(self: *const World3D, uuid: EntityUuid) ?Id {
    const id = self.uuids.get(uuid) orelse return null;
    return if (self.entries.get(id) != null) id else null;
}

/// `id` moved, turned or scaled to `transform`, in the world, with everything under it, each keeping
/// its place relative to its parent; every one's drawables follow. Nothing for a removed entity.
pub fn place(self: *World3D, id: Id, transform: math.Transform3D) void {
    const entity = self.entries.get(id) orelse return;
    entity.transform = transform;
    entity.local = if (entity.parent) |parent| (self.entries.get(parent) orelse entity).transform.localize(transform) else transform;
    self.placeInstance(entity.instance, transform);
    self.placeChildren(id);
}

fn placeChildren(self: *World3D, parent: Id) void {
    const placed = (self.entries.get(parent) orelse return).transform;
    var it = self.entries.iterator();
    while (it.next()) |entry| {
        const child = entry.value;
        const of = child.parent orelse continue;
        if (!of.eql(parent)) continue;
        // A dynamic body is physics' from when it is made: its parent moving leaves it where it is,
        // only its place relative to the parent changing.
        if (self.isDynamic(child.instance)) {
            child.local = placed.localize(child.transform);
            continue;
        }
        child.transform = placed.compose(child.local);
        self.placeInstance(child.instance, child.transform);
        self.placeChildren(entry.handle);
    }
}

/// `id` removed, with everything under it, their drawables from the renderer. Returns whether anything
/// was: `false` for an entity already gone.
pub fn remove(self: *World3D, id: Id) bool {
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

/// One step of `dt` seconds: physics stepped (`physics3d.Simulation.step`), and each body it moved carried
/// back to its entity, which carries what is under it — its drawables, its children. The step's contacts
/// are `contacts` until the next.
pub fn update(self: *World3D, dt: f32) UpdateError!void {
    self.contacts = try self.physics.step(dt);
    self.syncBodies();
}

/// Each entity whose body moved or turned put where its body is, keeping its scale.
fn syncBodies(self: *World3D) void {
    var it = self.entries.iterator();
    while (it.next()) |entry| {
        const handle = entry.value.instance.body orelse continue;
        const body = self.physics.get(handle) orelse continue;
        if (body.kind == .static) continue;
        const now = entry.value.transform;
        if (Vector.eql(now.position, body.position) and std.meta.eql(now.rotation, body.rotation)) continue;
        self.place(entry.handle, .{ .position = body.position, .rotation = body.rotation, .scale = now.scale });
    }
}

/// The entity `id`'s kinematic body slid by `velocity` for `dt` (`physics3d.Simulation.moveAndSlide`), and
/// the entity put where it went at once, so the rest of the frame sees it there. An app moves an entity
/// through the world, never its body.
pub fn moveAndSlide(self: *World3D, id: Id, velocity: math.Vec3f, dt: f32, options: Physics.SlideOptions) SlideError!Physics.Slide {
    const entity = self.entries.get(id) orelse return error.EntityHandleStale;
    const handle = entity.instance.body orelse return error.EntityWithoutBody;
    const slide = try self.physics.moveAndSlide(handle, velocity, dt, options);
    const body = self.physics.get(handle).?;
    self.place(id, .{ .position = body.position, .rotation = body.rotation, .scale = entity.transform.scale });
    return slide;
}

/// The world's physics drawn for this frame through its renderer's lines, `width` pixels wide
/// (`physics3d.Simulation.drawDebug`): every collider outlined, those touching in the last step again,
/// and each touching point's normal.
pub fn drawDebug(self: *World3D, style: physics3d.DebugStyle, width: f32) std.mem.Allocator.Error!void {
    var lines: LinesDrawer = .{ .renderer = self.renderer, .width = width };
    try self.physics.drawDebug(self.contacts, lines.drawer(), style);
}

/// The renderer's lines as physics' `DebugDrawer`: the world, which knows both, fills the interface
/// physics declares.
const LinesDrawer = struct {
    renderer: *Renderer3D,
    width: f32,

    fn drawer(self: *LinesDrawer) physics3d.DebugDrawer {
        return .{ .ctx = self, .vtab = &.{ .drawSegments = drawSegments } };
    }

    fn drawSegments(ctx: *anyopaque, segments: []const physics3d.DebugDrawer.Segment, color: math.Color) physics3d.DebugDrawer.Error!void {
        const self: *LinesDrawer = @ptrCast(@alignCast(ctx));
        var chunk: [64]Renderer3D.Line = undefined;
        var at: usize = 0;
        while (at < segments.len) {
            const count = @min(chunk.len, segments.len - at);
            for (chunk[0..count], segments[at..][0..count]) |*line, segment| line.* = .{ .from = segment[0], .to = segment[1], .color = color };
            try self.renderer.drawLines(chunk[0..count], self.width);
            at += count;
        }
    }
};

/// The world rendered onto `canvas` through `camera`: the last world call of the frame.
pub fn render(self: *const World3D, frame: rendering.Frame, canvas: core.WindowSystem.Canvas) RenderError!void {
    try self.renderer.render(frame, self.group, self.camera, try canvas.target());
}
