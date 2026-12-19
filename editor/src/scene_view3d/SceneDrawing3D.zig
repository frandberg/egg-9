//! A 3D scene drawn as authored, for the edit view: each mesh and each light drawn for the frame
//! through the view's renderer (`Renderer3D.drawMesh`, `drawLight`), each where its hierarchy places it.
//! Nothing is kept of what was drawn: the scene is the single source of truth, redrawn every frame, so
//! an edit is on screen the frame it is made. A mesh that cannot be drawn — not built yet, its file
//! broken, a detail texture missing — is kept refused until its entity's Mesh changes or the assets
//! reload (`forgetBuilt`), so its failure is said once rather than every frame. Each body's collider is
//! outlined the same way, through the renderer's lines (`drawColliders`), a collision mesh that cannot
//! be loaded refused once too.
//!
//! **Nothing is waited for.** A mesh — with its detail map's textures — or a collision mesh is started
//! loading the first frame it is named and drawn from the frame its load is done (`isLoaded`): a scene
//! of large meshes opens at once and fills in, rather than holding the frame — and the window — until
//! every one is loaded.

const std = @import("std");
const engine = @import("egg-9");
const overlays = @import("overlays.zig");

const math = engine.math;
const Renderer3D = engine.renderer3d.Renderer3D;
const Scene3D = engine.scene3d.Scene3D;
const Hierarchy = engine.scene.Hierarchy(Scene3D);
const EntityUuid = engine.asset.EntityUuid;

const SceneDrawing3D = @This();

allocator: std.mem.Allocator,
/// Each entity whose mesh could not be drawn, with its Mesh as it was and why.
refused: std.AutoArrayHashMapUnmanaged(EntityUuid, Refused) = .empty,
/// Each entity whose collider's collision mesh could not be loaded, with the one it named.
refused_shapes: std.AutoArrayHashMapUnmanaged(EntityUuid, engine.asset.CollisionMeshHandle) = .empty,
/// Scratch for `draw`: what a mesh draws with. Kept for its capacity.
handles: std.ArrayList(engine.asset.Handle) = .empty,
/// Scratch for `drawColliders`, kept for its capacity.
segments: std.ArrayList(engine.physics3d.Placed.Segment) = .empty,
lines: std.ArrayList(Renderer3D.Line) = .empty,

const Refused = struct { mesh: engine.renderer3d.mesh.Mesh, failure: Renderer3D.DrawMeshError };

/// How `drawColliders` outlines: a color for a collider and one for a selected entity's, and how many
/// of the target's pixels wide.
pub const ColliderStyle = struct {
    color: math.Color,
    selected: math.Color,
    width: f32,
};

/// A 3D scene as drawn: its entities, each where its hierarchy places it in the world.
pub const Drawn = struct {
    scene: *const Scene3D,
    hierarchy: *const Hierarchy,
};

pub fn init(allocator: std.mem.Allocator) SceneDrawing3D {
    return .{ .allocator = allocator };
}

pub fn deinit(self: *SceneDrawing3D) void {
    self.lines.deinit(self.allocator);
    self.segments.deinit(self.allocator);
    self.handles.deinit(self.allocator);
    self.refused_shapes.deinit(self.allocator);
    self.refused.deinit(self.allocator);
}

/// Every mesh of `of` drawn for the frame, loaded through `assets`, and — `lit` — every light: the
/// scene as its game draws it. A second sun is not drawn: the renderer shades by one, and a save
/// refuses the scene and says why.
pub fn draw(self: *SceneDrawing3D, of: Drawn, assets: *engine.AssetSet, renderer: *Renderer3D, lit: bool) std.mem.Allocator.Error!void {
    // A refusal goes once its entity is gone or its Mesh changes: another mesh, another detail map.
    var index = self.refused.count();
    while (index > 0) {
        index -= 1;
        const uuid = self.refused.keys()[index];
        const mesh = of.scene.constGet(uuid, .mesh);
        if (mesh == null or !std.meta.eql(mesh.?.*, self.refused.values()[index].mesh)) self.refused.swapRemoveAt(index);
    }
    var meshes = of.scene.constQuery(&.{.mesh});
    while (meshes.next()) |item| {
        if (self.refused.contains(item.uuid)) continue;
        // Its mesh and its detail map's textures, each started the first frame it is named.
        self.handles.clearRetainingCapacity();
        try item.mesh.listAssets(self.allocator, &self.handles);
        var loaded = true;
        const failure: ?Renderer3D.DrawMeshError = for (self.handles.items) |handle| {
            const ready = isLoaded(assets, handle) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => |e| break e,
            };
            loaded = loaded and ready;
        } else null;
        if (failure) |err| {
            try self.refused.put(self.allocator, item.uuid, .{ .mesh = item.mesh.*, .failure = err });
            continue;
        }
        // Drawn once all of it is loaded, its wait then none.
        if (!loaded) continue;
        renderer.drawMesh(assets, item.mesh.*, of.hierarchy.world(item.uuid).mat4()) catch |err| switch (err) {
            error.OutOfMemory => |e| return e,
            else => try self.refused.put(self.allocator, item.uuid, .{ .mesh = item.mesh.*, .failure = err }),
        };
    }
    if (!lit) return;
    var lights = of.scene.constQuery(&.{.light});
    while (lights.next()) |item| renderer.drawLight(item.light.*, of.hierarchy.world(item.uuid).mat4()) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        error.DirectionalLightRepeated => {},
    };
}

/// Every body's collider outlined for the frame through `renderer`'s lines, where the game's body would
/// be (`physics3d.BodyDesc.placeAt`, `Placed.outline`) — each entity in `selected` in its own color —
/// hidden behind what the scene draws nearer. A mesh shape's collision mesh is loaded through `assets`;
/// one that cannot be is refused once, until its entity names another or the assets reload.
pub fn drawColliders(self: *SceneDrawing3D, of: Drawn, assets: *engine.AssetSet, renderer: *Renderer3D, selected: []const EntityUuid, style: ColliderStyle) std.mem.Allocator.Error!void {
    var index = self.refused_shapes.count();
    while (index > 0) {
        index -= 1;
        const uuid = self.refused_shapes.keys()[index];
        const named: ?engine.asset.CollisionMeshHandle = if (of.scene.constGet(uuid, .body)) |body| switch (body.collider.shape) {
            .mesh => |mesh| mesh.mesh,
            else => null,
        } else null;
        if (named == null or !named.?.eql(self.refused_shapes.values()[index])) self.refused_shapes.swapRemoveAt(index);
    }
    self.lines.clearRetainingCapacity();
    var bodies = of.scene.constQuery(&.{.body});
    while (bodies.next()) |item| {
        const mesh: ?engine.Assets.CollisionMesh = switch (item.body.collider.shape) {
            .mesh => |shape| loaded: {
                if (self.refused_shapes.contains(item.uuid)) continue;
                // Outlined once it is loaded, its wait then none.
                const loaded = isLoaded(assets, .{ .collision_mesh = shape.mesh }) catch |err| switch (err) {
                    error.OutOfMemory => |e| return e,
                    else => {
                        try self.refused_shapes.put(self.allocator, item.uuid, shape.mesh);
                        continue;
                    },
                };
                if (!loaded) continue;
                break :loaded assets.loadCollisionMesh(shape.mesh) catch |err| switch (err) {
                    error.OutOfMemory => |e| return e,
                    else => {
                        try self.refused_shapes.put(self.allocator, item.uuid, shape.mesh);
                        continue;
                    },
                };
            },
            else => null,
        };
        self.segments.clearRetainingCapacity();
        try item.body.placeAt(of.hierarchy.world(item.uuid), mesh).outline(self.allocator, &self.segments, 24);
        const color = for (selected) |uuid| {
            if (uuid.eql(item.uuid)) break style.selected;
        } else style.color;
        try self.lines.ensureUnusedCapacity(self.allocator, self.segments.items.len);
        for (self.segments.items) |segment| self.lines.appendAssumeCapacity(.{ .from = segment[0], .to = segment[1], .color = color });
    }
    try renderer.drawLines(self.lines.items, style.width);
}

/// Whether `handle` has finished loading through `assets`, its load started if this is the first frame
/// that asks — never waiting. A load that failed is its error.
fn isLoaded(assets: *engine.AssetSet, handle: engine.asset.Handle) engine.Assets.Error!bool {
    try assets.start(handle);
    return try assets.assets.status(handle) == .ready;
}

/// Why `uuid`'s mesh draws nothing, if it does not.
pub fn findFailure(self: *const SceneDrawing3D, uuid: EntityUuid) ?Renderer3D.DrawMeshError {
    return if (self.refused.get(uuid)) |refused| refused.failure else null;
}

/// Every refusal forgotten — the assets reloaded — so each mesh is tried again.
pub fn forgetBuilt(self: *SceneDrawing3D) void {
    self.refused.clearRetainingCapacity();
    self.refused_shapes.clearRetainingCapacity();
}

/// The corners of what `uuid` draws, where it is drawn: its mesh's bounds placed as the mesh is, in
/// `overlays.placeBox`'s order; a box half a unit across round its position for an entity with no mesh
/// drawn — a light, a camera, an empty — so it can be framed and seen too.
pub fn measureCorners(of: Drawn, assets: *const engine.AssetSet, uuid: EntityUuid) [8]math.Vec3f {
    const world = of.hierarchy.world(uuid);
    if (of.scene.constGet(uuid, .mesh)) |mesh| if (assets.mesh(mesh.mesh)) |loaded| {
        const bounds = loaded.layout.bounds;
        return overlays.placeBox(.{
            .min = .{ .x = bounds.min[0], .y = bounds.min[1], .z = bounds.min[2] },
            .max = .{ .x = bounds.max[0], .y = bounds.max[1], .z = bounds.max[2] },
        }, world.mat4());
    };
    const p = world.position;
    return overlays.placeBox(.{
        .min = .{ .x = p.x - 0.25, .y = p.y - 0.25, .z = p.z - 0.25 },
        .max = .{ .x = p.x + 0.25, .y = p.y + 0.25, .z = p.z + 0.25 },
    }, math.Matrix.identity(4, f32));
}

/// Where a source is heard from and how far: its entity's position in the world, as a world plays it,
/// and its spatial distances, in world units however its entity is scaled or turned.
pub const SourceReach = struct {
    center: math.Vec3f,
    /// Within this, heard at its whole volume.
    min_distance: f32,
    /// Past this, heard no quieter.
    max_distance: f32,

    /// The most circles `traceCircles` gives.
    pub const max_circles = 6;

    /// The circles the view outlines it by, written into `out` and returned: each distance's ring
    /// level round its center — a reach seen across a level — and, `whole`, its sphere's two upright
    /// great circles as well.
    pub fn traceCircles(self: SourceReach, whole: bool, out: *[max_circles][overlays.circle_sides]math.Vec3f) [][overlays.circle_sides]math.Vec3f {
        const x: math.Vec3f = .{ .x = 1, .y = 0, .z = 0 };
        const y: math.Vec3f = .{ .x = 0, .y = 1, .z = 0 };
        const z: math.Vec3f = .{ .x = 0, .y = 0, .z = 1 };
        var count: usize = 0;
        for ([2]f32{ self.min_distance, self.max_distance }) |radius| {
            out[count] = overlays.traceCircle(self.center, radius, x, z);
            count += 1;
            if (!whole) continue;
            out[count] = overlays.traceCircle(self.center, radius, x, y);
            out[count + 1] = overlays.traceCircle(self.center, radius, y, z);
            count += 2;
        }
        return out[0..count];
    }
};

/// The reach of an entity's source (`SourceReach`), `null` for an entity with none.
pub fn findSourceReach(of: Drawn, uuid: EntityUuid) ?SourceReach {
    const source = of.scene.constGet(uuid, .source) orelse return null;
    return .{
        .center = of.hierarchy.world(uuid).position,
        .min_distance = source.spatial.min_distance,
        .max_distance = source.spatial.max_distance,
    };
}

/// The box in the world round `corners`.
pub fn boxAround(corners: []const math.Vec3f) math.AABB3f {
    var box = math.AABB3f.empty;
    for (corners) |corner| box = box.extend(corner);
    return box;
}

test "a source is heard across its reach where its entity is, its rings level round it, and its whole spheres while selected" {
    var scene = Scene3D.init(std.testing.allocator);
    defer scene.deinit();
    const hum: engine.asset.SoundHandle = .fromInt(0x00000000_0000_4000_8000_0000000000c1);
    const parent: EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000001);
    const speaker: EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000002);
    // At (2, 3, -1) by a parent turned and stretched: its reach is in world units all the same.
    try scene.put(parent, .{ .transform = .{ .position = .{ .x = 2, .y = 3, .z = -1 }, .rotation = .fromAxisAngle(.{ .x = 1, .y = 0, .z = 0 }, 1), .scale = .{ .x = 4, .y = 4, .z = 4 } } });
    try scene.put(speaker, .{ .parent = parent, .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } }, .source = .{ .sound = hum, .spatial = .{ .min_distance = 1.5, .max_distance = 12 } } });
    var hierarchy = try Hierarchy.build(std.testing.allocator, &scene, .fail);
    defer hierarchy.deinit();
    const of: Drawn = .{ .scene = &scene, .hierarchy = &hierarchy };
    try std.testing.expectEqual(@as(?SourceReach, null), findSourceReach(of, parent));
    const reach = findSourceReach(of, speaker).?;
    const center: math.Vec3f = .{ .x = 2, .y = 3, .z = -1 };
    try std.testing.expectEqual(center, reach.center);

    var circles: [SourceReach.max_circles][overlays.circle_sides]math.Vec3f = undefined;
    const rings = reach.traceCircles(false, &circles);
    try std.testing.expectEqual(@as(usize, 2), rings.len);
    for (rings, [2]f32{ 1.5, 12 }) |ring, radius| for (ring) |point| {
        try std.testing.expectApproxEqAbs(radius, math.Vector.length(math.Vector.sub(point, center)), 1e-4);
        try std.testing.expectApproxEqAbs(center.y, point.y, 1e-4);
    };
    const spheres = reach.traceCircles(true, &circles);
    try std.testing.expectEqual(@as(usize, 6), spheres.len);
    var highest: f32 = -std.math.inf(f32);
    for (spheres[3..]) |circle| for (circle) |point| {
        try std.testing.expectApproxEqAbs(@as(f32, 12), math.Vector.length(math.Vector.sub(point, center)), 1e-4);
        highest = @max(highest, point.y);
    };
    // Its top is on them: the sphere, not two rings.
    try std.testing.expectApproxEqAbs(center.y + 12, highest, 1e-4);
}

test "the box round a set of corners holds each, and touches the extremes" {
    const box = boxAround(&.{ .{ .x = 1, .y = -2, .z = 3 }, .{ .x = -4, .y = 5, .z = 0 }, .{ .x = 2, .y = 0, .z = -1 } });
    try std.testing.expectEqual(math.Vec3f{ .x = -4, .y = -2, .z = -1 }, box.min);
    try std.testing.expectEqual(math.Vec3f{ .x = 2, .y = 5, .z = 3 }, box.max);
}
