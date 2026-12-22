//! A rig as it runs: its bones by index, each with its parent's and its rest pose, its slots and its
//! parts by index — resolved once from the rig file (`asset.Rig`), a copy of which it owns, so it runs
//! on whatever happens to the asset after: a reload replaces the asset, not a skeleton made from it.
//!
//! **Bones are placed in the rig's own space** — its pixels, +y up, its root bones under no parent —
//! and the rig is placed in the world as a whole (`placement`): so what a bone inherits of its parent
//! (`asset.Rig.Inherit`) is said within the rig, and a cape that stays upright stays so as its entity
//! turns with it.
//!
//! **A mesh part is its sprite as triangles whose vertices move apart** (`Mesh`): each vertex placed in
//! the part's own frame — the sprite's pixels from its center, +y up, where a quad's corners are — moved
//! by a clip's offsets there (`Pose.deforms`), then by its bones: the slot's bone and the part's
//! placement, as a quad, or each bone it is weighted to, by how far that bone has moved from its rest
//! (`Skin`) — linear blend skinning (`placeMesh`).
//!
//! **A constraint moves bones toward where another says** (`Constraint`), resolved here by index in the
//! rig's order — the order they are applied in (`constraints.zig`) — with the mixes a pose starts from.
//!
//! **A mask is what a clip layer limited to it may set** (`Mask`): the bones it holds, and from them the
//! slots on those bones and the groups with a slot among them, each a flag by index.

const std = @import("std");
const asset = @import("asset");
const math = @import("math");
const owned = @import("owned.zig");

const Skeleton = @This();

/// A bone's transform relative to its parent: the rig file's fields, in its units — pixels and degrees.
pub const Local = struct {
    x: f32 = 0,
    y: f32 = 0,
    rotation: f32 = 0,
    scale_x: f32 = 1,
    scale_y: f32 = 1,
    shear_x: f32 = 0,
    shear_y: f32 = 0,

    /// Its matrix: the x axis turned by `rotation + shear_x` and stretched by `scale_x`, the y axis
    /// turned by `rotation + 90 + shear_y` and stretched by `scale_y`, moved to (`x`, `y`).
    pub fn mat4(self: Local) math.Mat4f {
        const x_turn = std.math.degreesToRadians(self.rotation + self.shear_x);
        const y_turn = std.math.degreesToRadians(self.rotation + 90 + self.shear_y);
        return .{
            .{ @cos(x_turn) * self.scale_x, @sin(x_turn) * self.scale_x, 0, 0 },
            .{ @cos(y_turn) * self.scale_y, @sin(y_turn) * self.scale_y, 0, 0 },
            .{ 0, 0, 1, 0 },
            .{ self.x, self.y, 0, 1 },
        };
    }
};

pub const Bone = struct {
    /// Earlier in `bones`; none at a tree's root.
    parent: ?u16,
    rest: Local,
    inherit: asset.Rig.Inherit,
};

pub const Slot = struct {
    bone: u16,
    /// What it shows at rest.
    attachment: ?u16,
    color: math.Color,
    /// The group it is drawn in as one silhouette, and as which of its slots; none for a slot drawn by
    /// itself.
    group: ?GroupSlot = null,
};

/// A slot's place in its group (`asset.Rig.Group`): the group and the slot's index among the group's
/// slots, both in the rig file's order, and the bones its fades are measured from.
pub const GroupSlot = struct {
    group: u8,
    member: u8,
    /// The bone its tone fades in from (`asset.Rig.GroupSlot.tone_gradient`), if it fades.
    tone_bone: ?u16 = null,
    /// The bone its inner edge fades near (`asset.Rig.GroupSlot.edge_fade`), if it fades.
    edge_bone: ?u16 = null,
};

pub const Attachment = struct {
    /// The part's frame on its bone: a sprite's center, or a shape's head, at its place, turned and
    /// scaled — a sprite's quad a unit square centered on the origin, its size in pixels the sprite's,
    /// which whoever draws it knows. A weighted mesh's is relative to its skin's bone at rest instead
    /// (`Skin.rest`).
    placement: Local,
    /// What it is drawn as.
    source: Source,
    /// Its points, each in the part's own frame.
    points: []const asset.Rig.Point,
    /// The sprite drawn as a mesh, in place of its quad; none for a quad or a shape.
    mesh: ?Mesh = null,

    /// What a part is drawn as: a sprite of an atlas by name, or a shape in one color laid along its
    /// frame's x axis (`asset.Rig.Shape`), which `asset.Rig.Shape.validate` accepts.
    pub const Source = union(enum) {
        sprite: Sprite,
        shape: asset.Rig.Shape,
    };

    pub const Sprite = struct {
        atlas: asset.AtlasHandle,
        /// The sprite's name in `atlas`.
        name: []const u8,
    };
};

/// A part's sprite as triangles.
pub const Mesh = struct {
    /// Each vertex in the part's own frame: the sprite's pixels from its center, +y up — the frame its
    /// quad's corners are at half its size in, and its points are in.
    vertices: []const math.Vec2f,
    /// Each vertex's place on the sprite's image, in its pixels from the untrimmed sprite's top-left,
    /// y down: where a renderer samples it.
    uvs: []const [2]f32,
    /// Three indices into the vertices each, facing either way.
    triangles: []const [3]u16,
    /// The bones moving it; none follows the bone of the slot showing it, placed by its attachment's
    /// placement, as a quad.
    skin: ?Skin = null,
};

/// A weighted mesh's bones.
pub const Skin = struct {
    /// The bone it is laid out on: what its attachment's placement is relative to at rest, and what its
    /// points are placed by.
    bone: u16,
    /// The part's frame at rest, in the rig's space: its bone's rest matrix times its placement.
    rest: math.Mat4f,
    /// Per vertex, the bones it follows and how much, summing to 1; the ones it does not use at weight 0.
    influences: []const [max_influences]Influence,
};

pub const max_influences = asset.Rig.max_weights;

/// A bone a vertex follows, and how much.
pub const Influence = struct {
    bone: u16 = 0,
    weight: f32 = 0,
};

/// How much of what a constraint says is applied, at the rig's rest (`Constraint.mixes`) and as a pose
/// holds it (`Pose.mixes`): a transform constraint reads `rotate`, `translate`, `scale` and `shear`, an
/// ik constraint `mix` and `bend`. Each mix from 0 (none of it) to 1 (all of it).
pub const Mixes = struct {
    rotate: f32 = 0,
    translate: f32 = 0,
    scale: f32 = 0,
    shear: f32 = 0,
    mix: f32 = 1,
    bend: asset.Rig.Constraint.Bend = .positive,
};

/// A constraint of the rig by index (`asset.Rig.Constraint`).
pub const Constraint = struct {
    /// Its mixes at rest, the rig file's.
    mixes: Mixes,
    /// The first bone it moves: once it has moved them, every bone from it on is placed again, which
    /// reaches everything under what it moves, since a bone's parent comes before it.
    first_moved: u16,
    kind: Kind,

    pub const Kind = union(enum) {
        transform: Transform,
        ik: Ik,
    };

    /// A bone eased toward another's transform (`asset.Rig.Constraint.Transform`).
    pub const Transform = struct {
        bone: u16,
        target: u16,
        space: asset.Rig.Constraint.Space,
        offset: asset.Rig.Constraint.Offset,
    };

    /// One bone turned toward a target, or a parent and its direct child bent to reach it
    /// (`asset.Rig.Constraint.Ik`).
    pub const Ik = struct {
        /// The chain's first bone: the one bone, or the parent.
        parent: u16,
        /// A two-bone chain's second, a direct child of `parent`.
        child: ?u16,
        /// The bone it reaches for; none reaches only a target the game sets.
        target: ?u16,
        stretch: bool,
        compress: bool,
        /// In the rig's pixels.
        softness: f32,
    };
};

/// A mask of the rig (`asset.Rig.Mask`) as flags by index: what a clip layer limited to it may set.
pub const Mask = struct {
    /// The bones it holds — named by it, or under one it names with `children` — by bone index: the
    /// bones whose channels it sets, and the constraints moving them from their first.
    bones: []const bool,
    /// By slot index, the slots on its bones: their attachments, colors, deforms, looks and places in
    /// the draw order.
    slots: []const bool,
    /// By group index, the groups with a slot of its: their light.
    groups: []const bool,
};

/// What everything here is in, the rig's copy included.
arena: std.heap.ArenaAllocator,
/// The rig file, its own copy.
rig: asset.Rig,
bones: []Bone,
slots: []Slot,
attachments: []Attachment,
/// In the rig's order, the order they are applied in.
constraints: []Constraint,
/// World units a pixel of the rig is: what its placement is scaled by.
scale: f32,
/// Each bone's matrix in the rig's space at rest, and its inverse: what a weighted mesh's vertices are
/// moved from. A bone with no inverse — scaled to nothing at rest — has the identity, and no mesh is
/// weighted to it (`error.RigMeshBoneDegenerate`).
rest_worlds: []math.Mat4f,
rest_inverses: []math.Mat4f,
/// Where each attachment's offsets start among a pose's (`Pose.deforms`), as many as its mesh has
/// vertices — none for a quad.
deform_starts: []u32,
/// How many offsets a pose holds: every mesh's vertices.
deform_count: u32,
/// The most vertices any of its meshes has.
max_mesh_vertices: u32,
/// The rig's masks, in its order.
masks: []Mask,

/// What `init` fails with beside out of memory: a mesh vertex outside its sprite, and a mesh weighted
/// to a bone, or laid out on one, scaled to nothing at rest, which no vertex could be moved from.
/// Neither names the rig, which the caller logs.
pub const InitError = std.mem.Allocator.Error || error{ RigMeshVertexOutOfBounds, RigMeshBoneDegenerate };

/// What of a rig made no skeleton, for whoever reports it with the rig's name: the attachment whose mesh
/// failed, and the vertex outside its sprite or the bone weighted at no scale at rest. Its names are the
/// file's, valid while it is.
pub const Problem = struct {
    attachment: []const u8 = "",
    vertex: ?usize = null,
    bone: []const u8 = "",
};

/// The rig's bones, slots and parts by index. An attachment's atlas is checked a uuid by the file's own
/// validation; it is read here. `sprite_sizes` is the untrimmed size in pixels of each attachment's
/// sprite, in the rig's attachment order: what a mesh's vertices are placed by — a quad's is read and
/// ignored. A mesh's vertex outside its sprite is `error.RigMeshVertexOutOfBounds`; a weighted mesh on a
/// bone with no inverse at rest, `error.RigMeshBoneDegenerate`.
pub fn init(allocator: std.mem.Allocator, file: *const asset.Rig, sprite_sizes: []const [2]f32, problem: ?*Problem) InitError!Skeleton {
    std.debug.assert(sprite_sizes.len == file.attachments.len);
    var arena_state: std.heap.ArenaAllocator = .init(allocator);
    errdefer arena_state.deinit();
    const arena = arena_state.allocator();
    const rig = try owned.copy(arena, asset.Rig, file.*);
    const bones = try arena.alloc(Bone, rig.bones.len);
    for (rig.bones, bones) |bone, *made| made.* = .{
        .parent = if (bone.parent) |parent| @intCast(rig.findBone(parent).?) else null,
        .rest = .{ .x = bone.x, .y = bone.y, .rotation = bone.rotation, .scale_x = bone.scale_x, .scale_y = bone.scale_y, .shear_x = bone.shear_x, .shear_y = bone.shear_y },
        .inherit = bone.inherit,
    };
    var skeleton: Skeleton = .{
        .arena = undefined,
        .rig = rig,
        .bones = bones,
        .slots = &.{},
        .attachments = &.{},
        .constraints = try arena.alloc(Constraint, rig.constraints.len),
        .scale = 1 / rig.pixels_per_unit,
        .rest_worlds = try arena.alloc(math.Mat4f, bones.len),
        .rest_inverses = try arena.alloc(math.Mat4f, bones.len),
        .deform_starts = try arena.alloc(u32, rig.attachments.len),
        .deform_count = 0,
        .max_mesh_vertices = 0,
        .masks = try arena.alloc(Mask, rig.masks.len),
    };
    const rests = try arena.alloc(Local, bones.len);
    for (rests, bones) |*rest, bone| rest.* = bone.rest;
    skeleton.computeWorlds(rests, skeleton.rest_worlds);
    for (skeleton.rest_worlds, skeleton.rest_inverses) |world, *inverse| inverse.* = invertAffine(world) orelse math.Matrix.identity(4, f32);
    const slots = try arena.alloc(Slot, rig.slots.len);
    for (rig.slots, slots) |slot, *made| made.* = .{
        .bone = @intCast(rig.findBone(slot.bone).?),
        .attachment = if (slot.attachment) |name| @intCast(rig.findAttachment(name).?) else null,
        .color = .{ .r = slot.color[0], .g = slot.color[1], .b = slot.color[2], .a = slot.color[3] },
    };
    // `asset.Rig.validate` refuses a slot in two groups, more than `max_groups` groups and
    // `max_group_slots` slots a group — each index a byte — and a fade's bone the rig lacks.
    std.debug.assert(rig.groups.len <= asset.Rig.max_groups);
    for (rig.groups, 0..) |group, group_index| for (group.slots, 0..) |member, member_index| {
        slots[rig.findSlot(member.slot).?].group = .{
            .group = @intCast(group_index),
            .member = @intCast(member_index),
            .tone_bone = if (member.tone_gradient) |gradient| @intCast(rig.findBone(gradient.bone).?) else null,
            .edge_bone = if (member.edge_fade) |fade| @intCast(rig.findBone(fade.bone).?) else null,
        };
    };
    skeleton.slots = slots;
    const attachments = try arena.alloc(Attachment, rig.attachments.len);
    for (rig.attachments, attachments, sprite_sizes, skeleton.deform_starts, file.attachments) |attachment, *made, size, *deform_start, named| {
        made.* = .{
            .placement = .{ .x = attachment.x, .y = attachment.y, .rotation = attachment.rotation, .scale_x = attachment.scale_x, .scale_y = attachment.scale_y },
            // `asset.Rig.validate` checked that a part is a shape or a sprite, and its atlas a uuid.
            .source = if (attachment.shape) |shape| .{ .shape = shape } else .{ .sprite = .{
                .atlas = asset.AtlasHandle.parse(attachment.atlas.?) catch unreachable,
                .name = attachment.sprite.?,
            } },
            .points = attachment.points,
        };
        deform_start.* = skeleton.deform_count;
        if (attachment.mesh) |mesh| {
            var found: Problem = .{ .attachment = named.name };
            const resolved = skeleton.resolveMesh(arena, mesh, made.placement, size, file, &found) catch |err| {
                if (problem) |out| out.* = found;
                return err;
            };
            made.mesh = resolved;
            const count: u32 = @intCast(resolved.vertices.len);
            skeleton.deform_count += count;
            skeleton.max_mesh_vertices = @max(skeleton.max_mesh_vertices, count);
        }
    }
    skeleton.attachments = attachments;
    for (rig.constraints, skeleton.constraints) |constraint, *made| made.* = switch (constraint.kind()) {
        .transform => transform: {
            const given = constraint.transform.?;
            const bone: u16 = @intCast(rig.findBone(given.bone).?);
            break :transform .{
                .mixes = .{ .rotate = given.rotate, .translate = given.translate, .scale = given.scale, .shear = given.shear },
                .first_moved = bone,
                .kind = .{ .transform = .{ .bone = bone, .target = @intCast(rig.findBone(given.target).?), .space = given.space, .offset = given.offset } },
            };
        },
        .ik => ik: {
            const given = constraint.ik.?;
            const parent: u16 = @intCast(rig.findBone(given.bones[0]).?);
            break :ik .{
                .mixes = .{ .mix = given.mix, .bend = given.bend },
                .first_moved = parent,
                .kind = .{ .ik = .{
                    .parent = parent,
                    .child = if (given.bones.len == 2) @intCast(rig.findBone(given.bones[1]).?) else null,
                    .target = if (given.target) |target| @intCast(rig.findBone(target).?) else null,
                    .stretch = given.stretch,
                    .compress = given.compress,
                    .softness = given.softness,
                } },
            };
        },
    };
    for (rig.masks, skeleton.masks) |mask, *made| {
        const held = try arena.alloc(bool, bones.len);
        for (held, 0..) |*bone, index| bone.* = rig.isInMask(mask, index);
        const slots_held = try arena.alloc(bool, slots.len);
        for (slots_held, slots) |*slot, made_slot| slot.* = held[made_slot.bone];
        const groups_held = try arena.alloc(bool, rig.groups.len);
        @memset(groups_held, false);
        for (slots_held, slots) |slot_held, made_slot| if (slot_held) if (made_slot.group) |group| {
            groups_held[group.group] = true;
        };
        made.* = .{ .bones = held, .slots = slots_held, .groups = groups_held };
    }
    skeleton.arena = arena_state;
    return skeleton;
}

/// `mesh` placed on a sprite of `size` pixels: its vertices in the part's frame, its triangles, and its
/// skin, its weights worked out at rest when it names a skin. The rig's own validation checked what it
/// names.
/// What fails is said in `problem`, by `file`'s names.
fn resolveMesh(self: *const Skeleton, arena: std.mem.Allocator, mesh: asset.Rig.Mesh, placement: Local, size: [2]f32, file: *const asset.Rig, problem: *Problem) InitError!Mesh {
    const count = mesh.vertexCount();
    const uvs = try arena.alloc([2]f32, count);
    var triangles: [][3]u16 = undefined;
    if (mesh.grid) |grid| {
        const columns: usize = grid.columns;
        const rows: usize = grid.rows;
        for (0..rows + 1) |row| for (0..columns + 1) |column| {
            uvs[row * (columns + 1) + column] = .{
                size[0] * @as(f32, @floatFromInt(column)) / @as(f32, @floatFromInt(columns)),
                size[1] * @as(f32, @floatFromInt(row)) / @as(f32, @floatFromInt(rows)),
            };
        };
        triangles = try arena.alloc([3]u16, columns * rows * 2);
        for (0..rows) |row| for (0..columns) |column| {
            const top_left: u16 = @intCast(row * (columns + 1) + column);
            const bottom_left: u16 = @intCast(top_left + columns + 1);
            const cell = (row * columns + column) * 2;
            triangles[cell] = .{ top_left, bottom_left, top_left + 1 };
            triangles[cell + 1] = .{ top_left + 1, bottom_left, bottom_left + 1 };
        };
    } else {
        for (mesh.vertices.?, uvs, 0..) |vertex, *uv, index| {
            if (vertex[0] < 0 or vertex[0] > size[0] or vertex[1] < 0 or vertex[1] > size[1]) {
                problem.vertex = index;
                return error.RigMeshVertexOutOfBounds;
            }
            uv.* = vertex;
        }
        triangles = try arena.alloc([3]u16, mesh.triangles.?.len);
        for (mesh.triangles.?, triangles) |triangle, *made| made.* = .{ @intCast(triangle[0]), @intCast(triangle[1]), @intCast(triangle[2]) };
    }
    const vertices = try arena.alloc(math.Vec2f, count);
    for (uvs, vertices) |uv, *vertex| vertex.* = .{ .x = uv[0] - size[0] / 2, .y = size[1] / 2 - uv[1] };
    if (!mesh.isWeighted()) return .{ .vertices = vertices, .uvs = uvs, .triangles = triangles };

    const bone: u16 = @intCast(self.rig.findBone(mesh.bone.?).?);
    if (invertAffine(self.rest_worlds[bone]) == null) {
        problem.bone = file.bones[bone].name;
        return error.RigMeshBoneDegenerate;
    }
    const rest = math.Matrix.mulMat(self.rest_worlds[bone], placement.mat4());
    const influences = try arena.alloc([max_influences]Influence, count);
    if (mesh.weights) |weights| {
        for (weights, influences) |given, *vertex| {
            vertex.* = @splat(.{});
            for (given, vertex[0..given.len]) |weight, *influence| influence.* = .{ .bone = @intCast(self.rig.findBone(weight.bone).?), .weight = weight.weight };
            // Rescaled to sum to 1 exactly, as a skin's are: validation lets a sum stray by its tolerance,
            // and a blend of weights not summing to 1 moves the vertex toward the rig's origin.
            var sum: f32 = 0;
            for (vertex) |influence| sum += influence.weight;
            for (vertex) |*influence| influence.weight /= sum;
        }
    } else {
        const bones = try arena.alloc(u16, mesh.skin.?.bones.len);
        for (mesh.skin.?.bones, bones) |name, *index| index.* = @intCast(self.rig.findBone(name).?);
        for (vertices, influences) |vertex, *weighted| weighted.* = self.weighByDistance(bones, placePoint(rest, vertex));
    }
    for (influences) |vertex| for (vertex) |influence| {
        if (influence.weight > 0 and invertAffine(self.rest_worlds[influence.bone]) == null) {
            problem.bone = file.bones[influence.bone].name;
            return error.RigMeshBoneDegenerate;
        }
    };
    return .{ .vertices = vertices, .uvs = uvs, .triangles = triangles, .skin = .{ .bone = bone, .rest = rest, .influences = influences } };
}

/// A point of the rig at rest weighted to each of `bones` by the inverse square of its distance from
/// the bone's segment, the `max_influences` nearest kept and scaled to sum to 1. On a bone, that bone's
/// alone — shared evenly by every bone it is on.
fn weighByDistance(self: *const Skeleton, bones: []const u16, point: math.Vec2f) [max_influences]Influence {
    var kept: [max_influences]Influence = @splat(.{});
    var on_bone: usize = 0;
    for (bones) |bone| {
        const world = self.rest_worlds[bone];
        const start = placePoint(world, .{ .x = 0, .y = 0 });
        const end = placePoint(world, .{ .x = self.rig.bones[bone].length, .y = 0 });
        const distance_squared = measureSegmentDistanceSquared(point, start, end);
        // On the bone: it, and any other it is on, take the vertex whole.
        if (distance_squared <= on_bone_distance_squared) {
            if (on_bone == 0) kept = @splat(.{});
            if (on_bone < max_influences) kept[on_bone] = .{ .bone = bone, .weight = 1 };
            on_bone += 1;
            continue;
        }
        if (on_bone > 0) continue;
        // In among the nearest: in place of the farthest kept, which has the least weight.
        const weight = 1 / distance_squared;
        var least: usize = 0;
        for (kept, 0..) |influence, index| if (influence.weight < kept[least].weight) {
            least = index;
        };
        if (weight > kept[least].weight) kept[least] = .{ .bone = bone, .weight = weight };
    }
    var sum: f32 = 0;
    for (kept) |influence| sum += influence.weight;
    for (&kept) |*influence| influence.weight /= sum;
    return kept;
}

/// How near, in squared pixels, a vertex is on a bone.
const on_bone_distance_squared = 1e-8;

fn measureSegmentDistanceSquared(point: math.Vec2f, start: math.Vec2f, end: math.Vec2f) f32 {
    const along: math.Vec2f = .{ .x = end.x - start.x, .y = end.y - start.y };
    const to_point: math.Vec2f = .{ .x = point.x - start.x, .y = point.y - start.y };
    const length_squared = along.x * along.x + along.y * along.y;
    const fraction = if (length_squared == 0) 0 else std.math.clamp((to_point.x * along.x + to_point.y * along.y) / length_squared, 0, 1);
    const x = to_point.x - along.x * fraction;
    const y = to_point.y - along.y * fraction;
    return x * x + y * y;
}

/// A 2D point through an affine matrix's x and y.
pub fn placePoint(matrix: math.Mat4f, point: math.Vec2f) math.Vec2f {
    return .{
        .x = matrix[0][0] * point.x + matrix[1][0] * point.y + matrix[3][0],
        .y = matrix[0][1] * point.x + matrix[1][1] * point.y + matrix[3][1],
    };
}

/// The inverse of a 2D affine matrix — its x and y axes and its move — or `null` when its axes span
/// no area.
pub fn invertAffine(matrix: math.Mat4f) ?math.Mat4f {
    const a = matrix[0][0];
    const b = matrix[0][1];
    const c = matrix[1][0];
    const d = matrix[1][1];
    const determinant = a * d - b * c;
    if (determinant == 0 or !std.math.isFinite(1 / determinant)) return null;
    const x_axis: [2]f32 = .{ d / determinant, -b / determinant };
    const y_axis: [2]f32 = .{ -c / determinant, a / determinant };
    const move = matrix[3];
    return .{
        .{ x_axis[0], x_axis[1], 0, 0 },
        .{ y_axis[0], y_axis[1], 0, 0 },
        .{ 0, 0, 1, 0 },
        .{ -(x_axis[0] * move[0] + y_axis[0] * move[1]), -(x_axis[1] * move[0] + y_axis[1] * move[1]), 0, 1 },
    };
}

/// Each bone's move from its rest — `worlds`, as posed, times its rest's inverse — taken on through
/// `frame` (the rig's space into the frame wanted), into `skinning`, one per bone: what a weighted
/// mesh's vertices are moved by (`placeMesh`).
pub fn computeSkinning(self: Skeleton, worlds: []const math.Mat4f, frame: math.Mat4f, skinning: []math.Mat4f) void {
    std.debug.assert(worlds.len == self.bones.len and skinning.len == self.bones.len);
    for (worlds, self.rest_inverses, skinning) |world, inverse, *skin| skin.* = math.Matrix.mulMat(frame, math.Matrix.mulMat(world, inverse));
}

/// `mesh`'s vertices, each moved by its offset in the part's frame — `offsets` one per vertex, or none
/// for no offsets — then placed into `out`, one per vertex: through `placed`, the part's frame into the
/// one wanted, for a mesh no bones weight; through its skin's rest and each of its bones' `skinning`
/// (`computeSkinning`), blended by its weights, for one they do.
pub fn placeMesh(mesh: Mesh, placed: math.Mat4f, skinning: []const math.Mat4f, offsets: []const math.Vec2f, out: []math.Vec2f) void {
    std.debug.assert(out.len == mesh.vertices.len and (offsets.len == 0 or offsets.len == mesh.vertices.len));
    for (mesh.vertices, out, 0..) |vertex, *made, index| {
        const moved: math.Vec2f = if (offsets.len == 0) vertex else .{ .x = vertex.x + offsets[index].x, .y = vertex.y + offsets[index].y };
        const skin = mesh.skin orelse {
            made.* = placePoint(placed, moved);
            continue;
        };
        const at_rest = placePoint(skin.rest, moved);
        made.* = .{ .x = 0, .y = 0 };
        for (skin.influences[index]) |influence| {
            if (influence.weight == 0) continue;
            const by_bone = placePoint(skinning[influence.bone], at_rest);
            made.x += by_bone.x * influence.weight;
            made.y += by_bone.y * influence.weight;
        }
    }
}

pub fn deinit(self: *Skeleton) void {
    self.arena.deinit();
}

/// Each bone's matrix in the rig's space from `locals`, one per bone, into `worlds`: its parent's
/// composed with its own, by what it inherits — in bone order, which puts every parent first.
pub fn computeWorlds(self: Skeleton, locals: []const Local, worlds: []math.Mat4f) void {
    self.computeWorldsFrom(locals, worlds, 0);
}

/// `computeWorlds` for the bones from `first` on, the ones before it left as `worlds` holds them: what
/// places a bone again, and everything under it, once it has moved.
pub fn computeWorldsFrom(self: Skeleton, locals: []const Local, worlds: []math.Mat4f, first: usize) void {
    std.debug.assert(locals.len == self.bones.len and worlds.len == self.bones.len);
    for (self.bones[first..], locals[first..], worlds[first..]) |bone, local, *world| {
        const own = local.mat4();
        const parent = if (bone.parent) |index| worlds[index] else {
            world.* = own;
            continue;
        };
        world.* = composeInherited(parent, own, bone.inherit);
    }
}

/// `own` under `parent`, taking of `parent` what `inherit` says. Its position is always placed by the
/// whole of its parent.
pub fn composeInherited(parent: math.Mat4f, own: math.Mat4f, inherit: asset.Rig.Inherit) math.Mat4f {
    const whole = math.Matrix.mulMat(parent, own);
    if (inherit == .normal) return whole;
    var linear: math.Mat4f = math.Matrix.identity(4, f32);
    switch (inherit) {
        .normal => unreachable,
        .no_scale => {
            linear[0] = normalize(parent[0]);
            linear[1] = normalize(parent[1]);
        },
        .no_rotation => {
            linear[0] = .{ length(parent[0]), 0, 0, 0 };
            linear[1] = .{ 0, length(parent[1]), 0, 0 };
        },
        .translation_only => {},
    }
    var result = math.Matrix.mulMat(linear, own);
    result[3] = whole[3];
    return result;
}

fn length(column: @Vector(4, f32)) f32 {
    return @sqrt(column[0] * column[0] + column[1] * column[1]);
}

fn normalize(column: @Vector(4, f32)) @Vector(4, f32) {
    const size = length(column);
    if (size == 0) return column;
    return .{ column[0] / size, column[1] / size, 0, 0 };
}

/// A rig for tests: a root, an arm 10 pixels out from it, and a hand at the arm's end, with a slot on
/// the hand showing a sword whose tip is a point; and a rig of meshes.
pub const testing = struct {
    pub const atlas = "00000000-0000-4000-8000-000000000001";
    pub const rig_json =
        \\{"format": "egg9.rig", "version": 1, "pixels_per_unit": 10,
        \\ "bones": [{"name": "root"}, {"name": "arm", "parent": "root", "x": 10}, {"name": "hand", "parent": "arm", "x": 5}],
        \\ "slots": [{"name": "body", "bone": "root"}, {"name": "item", "bone": "hand", "attachment": "sword"}],
        \\ "attachments": [{"name": "sword", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "sword", "x": 2, "points": [{"name": "tip", "x": 4}]},
        \\                 {"name": "axe", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "axe"}]}
    ;
    /// The sword's and the axe's sprites: quads, whose sizes are read and ignored.
    pub const sizes = [_][2]f32{ .{ 8, 4 }, .{ 8, 4 } };

    /// Two bones ten pixels long, one along the other ten above it, and three meshes: one whose
    /// vertices are weighted by how near each bone is, one weighted by hand, and a grid that follows
    /// its slot's bone, the first with a point. The first two are the same three vertices of a 20-pixel sprite, which at rest
    /// sit 5 along the root and 0, 5 and 2 above it — on the root, half way between the bones, and
    /// nearer the root.
    pub const mesh_rig_json =
        \\{"format": "egg9.rig", "version": 2, "pixels_per_unit": 10,
        \\ "bones": [{"name": "root", "length": 10}, {"name": "top", "parent": "root", "y": 10, "length": 10}],
        \\ "slots": [{"name": "body", "bone": "root", "attachment": "skinned"}, {"name": "cloth", "bone": "top", "attachment": "grid"}],
        \\ "attachments": [
        \\  {"name": "skinned", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "skinned", "points": [{"name": "tip", "x": 4}],
        \\   "mesh": {"vertices": [[15, 10], [15, 5], [15, 8]], "triangles": [[0, 1, 2]], "bone": "root", "skin": {"bones": ["root", "top"]}}},
        \\  {"name": "weighted", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "weighted",
        \\   "mesh": {"vertices": [[15, 10], [15, 5], [15, 8]], "triangles": [[0, 1, 2]], "bone": "root",
        \\            "weights": [[{"bone": "root", "weight": 1}], [{"bone": "root", "weight": 0.5}, {"bone": "top", "weight": 0.5}], [{"bone": "top", "weight": 1}]]}},
        \\  {"name": "grid", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "grid", "x": 1,
        \\   "mesh": {"grid": {"columns": 2, "rows": 1}}}]}
    ;
    pub const mesh_sizes = [_][2]f32{ .{ 20, 20 }, .{ 20, 20 }, .{ 8, 4 } };

    /// A figure of shapes: an upper arm 30 pixels long on the root, a forearm at its end, its slot drawn
    /// first; a tapering capsule overlapping both joints, an egg for the forearm, and a sword beside them.
    pub const shape_rig_json =
        \\{"format": "egg9.rig", "version": 8, "pixels_per_unit": 10,
        \\ "bones": [{"name": "root"}, {"name": "upper", "parent": "root", "rotation": -90, "length": 30},
        \\           {"name": "fore", "parent": "upper", "x": 30, "length": 20}],
        \\ "slots": [{"name": "fore", "bone": "fore", "attachment": "egg"}, {"name": "upper", "bone": "upper", "attachment": "limb"}],
        \\ "attachments": [{"name": "limb", "shape": {"length": 30, "widths": [10, 8], "overlaps": [4, 1], "color": "#8b5a37"}, "points": [{"name": "elbow", "x": 30}]},
        \\                 {"name": "egg", "shape": {"kind": "ellipse", "length": 20, "widths": [8, 6]}, "y": 1},
        \\                 {"name": "sword", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "sword"}]}
    ;
    /// The sword's sprite: a quad, its size read and ignored.
    pub const shape_sizes = [_][2]f32{ .{ 0, 0 }, .{ 0, 0 }, .{ 8, 4 } };

    /// A rig of one bone and three slots, `limb` and `body` in a group lit from 90°: `limb` toned 0.5,
    /// drawing no inner edge, with an edge fade and a shadow; `body` as the group's defaults.
    pub const group_rig_json =
        \\{"format": "egg9.rig", "version": 5, "bones": [{"name": "root"}],
        \\ "slots": [{"name": "head", "bone": "root"}, {"name": "body", "bone": "root"}, {"name": "limb", "bone": "root"}],
        \\ "groups": [{"name": "figure", "light": 90, "inner_edge": {"width": 1},
        \\             "slots": [{"slot": "limb", "tone": 0.5, "edge": false, "edge_fade": {"bone": "root", "far": 2}, "shadow": {"offset": 1}}, {"slot": "body"}]}]}
    ;

    /// A figure for clip layers: a torso on the root with an arm on it, and two legs on the root; four
    /// slots drawn weapon (on the arm, empty at rest), back leg, torso, front leg, first behind, the torso
    /// and the back leg in a group; a sword and an axe, quads of `sizes`; masks of the legs and of the
    /// torso with everything under it.
    pub const layer_rig_json =
        \\{"format": "egg9.rig", "version": 7, "pixels_per_unit": 10,
        \\ "bones": [{"name": "root"}, {"name": "torso", "parent": "root", "y": 10, "length": 10}, {"name": "arm", "parent": "torso", "x": 10},
        \\           {"name": "leg_back", "parent": "root"}, {"name": "leg_front", "parent": "root"}],
        \\ "slots": [{"name": "weapon", "bone": "arm"}, {"name": "back", "bone": "leg_back"}, {"name": "body", "bone": "torso"}, {"name": "front", "bone": "leg_front"}],
        \\ "attachments": [{"name": "sword", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "sword"},
        \\                 {"name": "axe", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "axe"}],
        \\ "groups": [{"name": "figure", "slots": [{"slot": "body"}, {"slot": "back"}]}],
        \\ "masks": [{"name": "legs", "bones": [{"bone": "leg_back"}, {"bone": "leg_front"}]},
        \\           {"name": "upper", "bones": [{"bone": "torso", "children": true}]}]}
    ;

    /// A chain of two bones ten pixels long along x from the origin — `upper`, then `lower` at its end —
    /// with a hand at the chain's end, a goal at (10, 10), and a cap at the origin; an ik constraint
    /// reaching the chain for the goal, then a world-space transform constraint easing the cap toward the
    /// lower bone, at no mix. No parts.
    pub const constraint_rig_json =
        \\{"format": "egg9.rig", "version": 3, "pixels_per_unit": 10,
        \\ "bones": [{"name": "root"}, {"name": "upper", "parent": "root", "length": 10}, {"name": "lower", "parent": "upper", "x": 10, "length": 10},
        \\           {"name": "hand", "parent": "lower", "x": 10}, {"name": "goal", "parent": "root", "x": 10, "y": 10}, {"name": "cap", "parent": "root"}],
        \\ "constraints": [{"name": "reach", "ik": {"bones": ["upper", "lower"], "target": "goal"}},
        \\                 {"name": "follow", "transform": {"bone": "cap", "target": "lower", "space": "world", "offset": {"rotation": 5}}}]}
    ;
};

fn expectPoint(expected: [2]f32, matrix: math.Mat4f, local: [2]f32) !void {
    const point = math.Matrix.mulVecAffine(matrix, math.Vec3f{ .x = local[0], .y = local[1], .z = 0 });
    try std.testing.expectApproxEqAbs(expected[0], point.x, 1e-4);
    try std.testing.expectApproxEqAbs(expected[1], point.y, 1e-4);
}

test "a bone is placed by its parent, in bone order, turned and moved as its parent is" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try asset.Rig.parse(arena.allocator(), testing.rig_json);
    var skeleton = try init(std.testing.allocator, &rig, &testing.sizes, null);
    defer skeleton.deinit();
    try std.testing.expectEqual(@as(?u16, 1), skeleton.bones[2].parent);
    try std.testing.expectEqual(@as(?u16, 0), skeleton.slots[1].attachment);
    try std.testing.expectEqual(@as(f32, 0.1), skeleton.scale);

    var locals: [3]Local = .{ skeleton.bones[0].rest, skeleton.bones[1].rest, skeleton.bones[2].rest };
    var worlds: [3]math.Mat4f = undefined;
    skeleton.computeWorlds(&locals, &worlds);
    try expectPoint(.{ 15, 0 }, worlds[2], .{ 0, 0 });

    // The root turned a quarter: the arm and the hand swing up with it, in a line.
    locals[0].rotation = 90;
    skeleton.computeWorlds(&locals, &worlds);
    try expectPoint(.{ 0, 10 }, worlds[1], .{ 0, 0 });
    try expectPoint(.{ 0, 15 }, worlds[2], .{ 0, 0 });
    // The arm turned back a quarter: the hand points right again, from the arm's place.
    locals[1].rotation = -90;
    skeleton.computeWorlds(&locals, &worlds);
    try expectPoint(.{ 5, 10 }, worlds[2], .{ 0, 0 });
}

test "a shape part is resolved as its shape on its placement, with no atlas, no mesh and no offsets" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try asset.Rig.parse(arena.allocator(), testing.shape_rig_json);
    var skeleton = try init(std.testing.allocator, &rig, &testing.shape_sizes, null);
    defer skeleton.deinit();
    const limb = skeleton.attachments[0];
    try std.testing.expectEqual([2]f32{ 4, 1 }, limb.source.shape.overlaps);
    try std.testing.expectEqualStrings("#8b5a37", limb.source.shape.color);
    try std.testing.expectEqual(@as(?Mesh, null), limb.mesh);
    try std.testing.expectEqual(@as(f32, 1), skeleton.attachments[1].placement.y);
    try std.testing.expectEqual(asset.Rig.ShapeKind.ellipse, skeleton.attachments[1].source.shape.kind);
    try std.testing.expectEqualStrings("sword", skeleton.attachments[2].source.sprite.name);
    try std.testing.expectEqual(@as(u32, 0), skeleton.deform_count);
}

test "a bone's scale and shear stretch and skew it, along and across itself" {
    // Scaled twice along, a point one pixel along the bone is two out; across, untouched.
    const stretched = (Local{ .scale_x = 2 }).mat4();
    try expectPoint(.{ 2, 0 }, stretched, .{ 1, 0 });
    try expectPoint(.{ 0, 1 }, stretched, .{ 0, 1 });
    // Turned a quarter and scaled along, the stretch follows the bone: up the screen.
    try expectPoint(.{ 0, 3 }, (Local{ .rotation = 90, .scale_x = 3 }).mat4(), .{ 1, 0 });
    // A shear of the y axis by 45° leans what is across the bone over, its x axis left alone.
    const sheared = (Local{ .shear_y = -45 }).mat4();
    try expectPoint(.{ 1, 0 }, sheared, .{ 1, 0 });
    try expectPoint(.{ std.math.sqrt1_2, std.math.sqrt1_2 }, sheared, .{ 0, 1 });
}

test "what a bone inherits: no scale keeps its own size, no rotation stays upright, translation only both" {
    const parent = (Local{ .rotation = 90, .scale_x = 2, .scale_y = 2 }).mat4();
    const own = (Local{ .x = 1 }).mat4();
    // Placed by the whole parent whatever it inherits: one pixel along the parent's turned, stretched x.
    for (std.enums.values(asset.Rig.Inherit)) |inherit| try expectPoint(.{ 0, 2 }, composeInherited(parent, own, inherit), .{ 0, 0 });
    // Normal: the child's x axis points up, two long.
    try expectPoint(.{ 0, 4 }, composeInherited(parent, own, .normal), .{ 1, 0 });
    // No scale: up, but one long.
    try expectPoint(.{ 0, 3 }, composeInherited(parent, own, .no_scale), .{ 1, 0 });
    // No rotation: right, two long.
    try expectPoint(.{ 2, 2 }, composeInherited(parent, own, .no_rotation), .{ 1, 0 });
    // Translation only: right, one long.
    try expectPoint(.{ 1, 2 }, composeInherited(parent, own, .translation_only), .{ 1, 0 });
}

fn expectVec(expected: [2]f32, actual: math.Vec2f) !void {
    try std.testing.expectApproxEqAbs(expected[0], actual.x, 1e-4);
    try std.testing.expectApproxEqAbs(expected[1], actual.y, 1e-4);
}

test "a grid covers its sprite row by row from the top-left, centered and +y up, each cell two triangles" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try asset.Rig.parse(arena.allocator(), testing.mesh_rig_json);
    var skeleton = try init(std.testing.allocator, &rig, &testing.mesh_sizes, null);
    defer skeleton.deinit();
    const grid = skeleton.attachments[2].mesh.?;
    // Two columns and a row of an 8 by 4 sprite: three vertices across, at 0, 4 and 8 pixels, on its top
    // and bottom edges — 4 either side of its center and 2 above and below it.
    try std.testing.expectEqualSlices([2]f32, &.{ .{ 0, 0 }, .{ 4, 0 }, .{ 8, 0 }, .{ 0, 4 }, .{ 4, 4 }, .{ 8, 4 } }, grid.uvs);
    const expected = [_][2]f32{ .{ -4, 2 }, .{ 0, 2 }, .{ 4, 2 }, .{ -4, -2 }, .{ 0, -2 }, .{ 4, -2 } };
    for (expected, grid.vertices) |want, vertex| try expectVec(want, vertex);
    try std.testing.expectEqualSlices([3]u16, &.{ .{ 0, 3, 1 }, .{ 1, 3, 4 }, .{ 1, 4, 2 }, .{ 2, 4, 5 } }, grid.triangles);
    try std.testing.expectEqual(@as(?Skin, null), grid.skin);
    // Each mesh's offsets in a pose after the last's; the grid has six.
    try std.testing.expectEqualSlices(u32, &.{ 0, 3, 6 }, skeleton.deform_starts);
    try std.testing.expectEqual(@as(u32, 12), skeleton.deform_count);
    try std.testing.expectEqual(@as(u32, 6), skeleton.max_mesh_vertices);
}

test "a mesh's vertices are placed from its sprite's center, +y up, and one outside its sprite is refused" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const json =
        \\{"format": "egg9.rig", "version": 2, "bones": [{"name": "root"}],
        \\ "attachments": [{"name": "flag", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "flag",
        \\   "mesh": {"vertices": [[0, 0], [10, 6], [5, 3]], "triangles": [[0, 1, 2]]}}]}
    ;
    const rig = try asset.Rig.parse(arena.allocator(), json);
    var skeleton = try init(std.testing.allocator, &rig, &.{.{ 10, 6 }}, null);
    defer skeleton.deinit();
    const flag = skeleton.attachments[0].mesh.?;
    // A 10 by 6 sprite: its top-left 5 left of its center and 3 up, its bottom-right the other way.
    try expectVec(.{ -5, 3 }, flag.vertices[0]);
    try expectVec(.{ 5, -3 }, flag.vertices[1]);
    try expectVec(.{ 0, 0 }, flag.vertices[2]);
    try std.testing.expectEqual([2]f32{ 10, 6 }, flag.uvs[1]);
    // On a sprite a pixel narrower, the vertex at 10 is past its right edge.
    var problem: Problem = .{};
    try std.testing.expectError(error.RigMeshVertexOutOfBounds, init(std.testing.allocator, &rig, &.{.{ 9, 6 }}, &problem));
    try std.testing.expectEqualStrings("flag", problem.attachment);
    try std.testing.expectEqual(@as(?usize, 1), problem.vertex);
}

test "a skin weighs each vertex by how near each bone is at rest: on a bone that bone's, half way half each" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try asset.Rig.parse(arena.allocator(), testing.mesh_rig_json);
    var skeleton = try init(std.testing.allocator, &rig, &testing.mesh_sizes, null);
    defer skeleton.deinit();
    const skin = skeleton.attachments[0].mesh.?.skin.?;
    try std.testing.expectEqual(@as(u16, 0), skin.bone);
    // (5, 0) is on the root.
    try std.testing.expectEqual(Influence{ .bone = 0, .weight = 1 }, skin.influences[0][0]);
    for (skin.influences[0][1..]) |unused| try std.testing.expectEqual(@as(f32, 0), unused.weight);
    // (5, 5) is 5 from each.
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), skin.influences[1][0].weight, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), skin.influences[1][1].weight, 1e-6);
    try std.testing.expect(skin.influences[1][0].bone != skin.influences[1][1].bone);
    // (5, 2) is 2 from the root and 8 from the top: weights 1/4 and 1/64, the root's 16/17 of their sum.
    const root_weight = for (skin.influences[2]) |influence| {
        if (influence.bone == 0 and influence.weight > 0) break influence.weight;
    } else return error.TestUnexpectedResult;
    try std.testing.expectApproxEqAbs(@as(f32, 16.0 / 17.0), root_weight, 1e-5);
}

test "a weighted vertex moves with its bone from where it rests, and between two bones, half way" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try asset.Rig.parse(arena.allocator(), testing.mesh_rig_json);
    var skeleton = try init(std.testing.allocator, &rig, &testing.mesh_sizes, null);
    defer skeleton.deinit();
    const mesh = skeleton.attachments[1].mesh.?;
    const identity = math.Matrix.identity(4, f32);
    var locals: [2]Local = .{ skeleton.bones[0].rest, skeleton.bones[1].rest };
    var worlds: [2]math.Mat4f = undefined;
    var skinning: [2]math.Mat4f = undefined;
    var out: [3]math.Vec2f = undefined;

    // At rest every vertex is where it was laid out.
    skeleton.computeWorlds(&locals, &worlds);
    skeleton.computeSkinning(&worlds, identity, &skinning);
    placeMesh(mesh, identity, &skinning, &.{}, &out);
    try expectVec(.{ 5, 0 }, out[0]);
    try expectVec(.{ 5, 5 }, out[1]);
    try expectVec(.{ 5, 2 }, out[2]);

    // The top turned a quarter about its start at (0, 10): (5, 2), the top's alone, is 5 along it and 8
    // below; turned, 8 right of it and 5 up — (8, 15). The root's vertex stays.
    locals[1].rotation = 90;
    skeleton.computeWorlds(&locals, &worlds);
    skeleton.computeSkinning(&worlds, identity, &skinning);
    placeMesh(mesh, identity, &skinning, &.{}, &out);
    try expectVec(.{ 5, 0 }, out[0]);
    try expectVec(.{ 8, 15 }, out[2]);

    // The top moved up 4: its vertex with it, and the one half each half as far.
    locals[1] = skeleton.bones[1].rest;
    locals[1].y = 14;
    skeleton.computeWorlds(&locals, &worlds);
    skeleton.computeSkinning(&worlds, identity, &skinning);
    placeMesh(mesh, identity, &skinning, &.{}, &out);
    try expectVec(.{ 5, 7 }, out[1]);
    try expectVec(.{ 5, 6 }, out[2]);
    // Offsets move a vertex in the part's frame before its bones: one up 1 at rest is up 1 moved.
    placeMesh(mesh, identity, &skinning, &.{ .{ .x = 0, .y = 0 }, .{ .x = 0, .y = 0 }, .{ .x = 0, .y = 1 } }, &out);
    try expectVec(.{ 5, 7 }, out[2]);

    // Through a frame: a tenth of a unit a pixel.
    const tenth: math.Mat4f = .{ .{ 0.1, 0, 0, 0 }, .{ 0, 0.1, 0, 0 }, .{ 0, 0, 1, 0 }, .{ 0, 0, 0, 1 } };
    skeleton.computeSkinning(&worlds, tenth, &skinning);
    placeMesh(mesh, identity, &skinning, &.{}, &out);
    try expectVec(.{ 0.5, 0.6 }, out[2]);

    // A mesh no bone weighs is placed through what it is handed, offsets first.
    const grid = skeleton.attachments[2].mesh.?;
    var grid_out: [6]math.Vec2f = undefined;
    var offsets: [6]math.Vec2f = @splat(.{ .x = 0, .y = 0 });
    offsets[0] = .{ .x = 1, .y = 0 };
    placeMesh(grid, tenth, &.{}, &offsets, &grid_out);
    try expectVec(.{ -0.3, 0.2 }, grid_out[0]);
    try expectVec(.{ 0.4, -0.2 }, grid_out[5]);
}

test "a mesh weighted to a bone scaled to nothing at rest is refused by name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const json =
        \\{"format": "egg9.rig", "version": 2, "bones": [{"name": "root"}, {"name": "flat", "parent": "root", "scale_y": 0}],
        \\ "attachments": [{"name": "flag", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "flag",
        \\   "mesh": {"vertices": [[0, 0], [1, 0], [0, 1]], "triangles": [[0, 1, 2]], "bone": "root",
        \\            "weights": [[{"bone": "root", "weight": 1}], [{"bone": "flat", "weight": 1}], [{"bone": "root", "weight": 1}]]}}]}
    ;
    const rig = try asset.Rig.parse(arena.allocator(), json);
    var problem: Problem = .{};
    try std.testing.expectError(error.RigMeshBoneDegenerate, init(std.testing.allocator, &rig, &.{.{ 1, 1 }}, &problem));
    try std.testing.expectEqualStrings("flat", problem.bone);
    // Laid out on it, every vertex weighted to the root.
    const unweighted = try std.mem.replaceOwned(u8, arena.allocator(), json, "{\"bone\": \"flat\", \"weight\": 1}", "{\"bone\": \"root\", \"weight\": 1}");
    const laid = try std.mem.replaceOwned(u8, arena.allocator(), unweighted, "[[0, 1, 2]], \"bone\": \"root\"", "[[0, 1, 2]], \"bone\": \"flat\"");
    const on_flat = try asset.Rig.parse(arena.allocator(), laid);
    try std.testing.expectError(error.RigMeshBoneDegenerate, init(std.testing.allocator, &on_flat, &.{.{ 1, 1 }}, null));
}

test "a skeleton of meshes runs out of memory at every allocation, leaving nothing" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try asset.Rig.parse(arena.allocator(), testing.mesh_rig_json);
    var index: usize = 0;
    while (true) : (index += 1) {
        var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = index });
        var skeleton = init(failing.allocator(), &rig, &testing.mesh_sizes, null) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        skeleton.deinit();
        if (!failing.has_induced_failure) break;
    }
}

/// A mesh's vertices at rest, in the rig's space: placed through its skin with no bone moved.
fn placeAtRest(skeleton: *const Skeleton, mesh: Mesh, out: []math.Vec2f) void {
    var skinning: [8]math.Mat4f = undefined;
    skeleton.computeSkinning(skeleton.rest_worlds, math.Matrix.identity(4, f32), skinning[0..skeleton.bones.len]);
    placeMesh(mesh, math.Matrix.identity(4, f32), skinning[0..skeleton.bones.len], &.{}, out);
}

test "a weighted mesh laid out on a moved, turned bone rests where that bone's rest and its placement put it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    // The arm rests 10 up and turned a quarter; the part sits 4 along it, turned a quarter more. A 2 by 2
    // sprite's top-left corner, (-1, 1) in the part's frame, turns a half in all: (1, -1) from the part's
    // center, which is 4 along the arm — straight up — at (0, 14). So it rests at (1, 13).
    const rig = try asset.Rig.parse(arena.allocator(),
        \\{"format": "egg9.rig", "version": 2, "bones": [{"name": "root"}, {"name": "arm", "parent": "root", "y": 10, "rotation": 90, "length": 8}],
        \\ "attachments": [{"name": "sleeve", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "sleeve", "x": 4, "rotation": 90,
        \\   "mesh": {"vertices": [[0, 0], [2, 0], [0, 2]], "triangles": [[0, 1, 2]], "bone": "arm",
        \\            "weights": [[{"bone": "arm", "weight": 1}], [{"bone": "arm", "weight": 1}], [{"bone": "root", "weight": 1}]]}}]}
    );
    var skeleton = try init(std.testing.allocator, &rig, &.{.{ 2, 2 }}, null);
    defer skeleton.deinit();
    const mesh = skeleton.attachments[0].mesh.?;
    var rested: [3]math.Vec2f = undefined;
    placeAtRest(&skeleton, mesh, &rested);
    try expectVec(.{ 1, 13 }, rested[0]);
    // The top-right corner, (1, 1), turned a half: (-1, -1) from (0, 14).
    try expectVec(.{ -1, 13 }, rested[1]);
    // Weighted to the root, the bottom-left corner rests where the arm lays it out too: (1, 15).
    try expectVec(.{ 1, 15 }, rested[2]);
}

test "given weights are rescaled to sum to 1, so a vertex rests where its layout puts it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    // Weights summing to 0.9995, within the format's tolerance: drawn as given they would pull the vertex
    // at 800 pixels to 799.6.
    const rig = try asset.Rig.parse(arena.allocator(),
        \\{"format": "egg9.rig", "version": 2, "bones": [{"name": "root"}, {"name": "far", "parent": "root", "x": 800}],
        \\ "attachments": [{"name": "strip", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "strip", "x": 400,
        \\   "mesh": {"vertices": [[800, 1], [0, 1], [0, 0]], "triangles": [[0, 1, 2]], "bone": "root",
        \\            "weights": [[{"bone": "root", "weight": 0.4995}, {"bone": "far", "weight": 0.5}], [{"bone": "root", "weight": 1}], [{"bone": "root", "weight": 1}]]}}]}
    );
    var skeleton = try init(std.testing.allocator, &rig, &.{.{ 800, 2 }}, null);
    defer skeleton.deinit();
    var rested: [3]math.Vec2f = undefined;
    placeAtRest(&skeleton, skeleton.attachments[0].mesh.?, &rested);
    try std.testing.expectApproxEqAbs(@as(f32, 800), rested[0].x, 1e-3);
    var sum: f32 = 0;
    for (skeleton.attachments[0].mesh.?.skin.?.influences[0]) |influence| sum += influence.weight;
    try std.testing.expectApproxEqAbs(@as(f32, 1), sum, 1e-6);
}

test "a skin keeps the four nearest bones, and a vertex where two bones meet is shared evenly" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    // The root a bone of 10 along x, `top` starting at its end; five bones of no length at 1 to 5 up the y
    // axis. Each mesh is laid out on the root, at rest the identity, its first vertex a 2 by 2 sprite's
    // center: where its placement puts it.
    const rig = try asset.Rig.parse(arena.allocator(),
        \\{"format": "egg9.rig", "version": 2, "bones": [{"name": "root", "length": 10}, {"name": "top", "parent": "root", "x": 10, "length": 10},
        \\  {"name": "b1", "y": 1}, {"name": "b2", "y": 2}, {"name": "b3", "y": 3}, {"name": "b4", "y": 4}, {"name": "b5", "y": 5}],
        \\ "attachments": [
        \\  {"name": "near", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "dot",
        \\   "mesh": {"vertices": [[1, 1], [0, 0], [2, 0]], "triangles": [[0, 1, 2]], "bone": "root", "skin": {"bones": ["b1", "b2", "b3", "b4", "b5"]}}},
        \\  {"name": "joint", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "dot", "x": 10,
        \\   "mesh": {"vertices": [[1, 1], [0, 0], [2, 0]], "triangles": [[0, 1, 2]], "bone": "root", "skin": {"bones": ["root", "top"]}}}]}
    );
    var skeleton = try init(std.testing.allocator, &rig, &.{ .{ 2, 2 }, .{ 2, 2 } }, null);
    defer skeleton.deinit();
    // At the origin, 1 to 5 from the five bones: b5 the farthest, left out; the rest 1/k² over their sum.
    const near = skeleton.attachments[0].mesh.?.skin.?.influences[0];
    const sum: f32 = 1 + 1.0 / 4.0 + 1.0 / 9.0 + 1.0 / 16.0;
    for (near) |influence| {
        try std.testing.expect(influence.bone != 6);
        const k: f32 = @floatFromInt(influence.bone - 1);
        try std.testing.expectApproxEqAbs(1 / (k * k) / sum, influence.weight, 1e-6);
    }
    // At (10, 0), the root's end and `top`'s start: on both, half each.
    const joint = skeleton.attachments[1].mesh.?;
    var rested: [3]math.Vec2f = undefined;
    placeAtRest(&skeleton, joint, &rested);
    try expectVec(.{ 10, 0 }, rested[0]);
    const shared = joint.skin.?.influences[0];
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), shared[0].weight, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), shared[1].weight, 1e-6);
    try std.testing.expect(shared[0].bone != shared[1].bone);
}

test "a rig's constraints are resolved by index in its order, with the mixes a pose starts from" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try asset.Rig.parse(arena.allocator(), testing.constraint_rig_json);
    var skeleton = try init(std.testing.allocator, &rig, &.{}, null);
    defer skeleton.deinit();
    try std.testing.expectEqual(@as(usize, 2), skeleton.constraints.len);
    // The chain from `upper`, bone 1, to `lower`, bone 2, reaching for `goal`, bone 4, at the defaults.
    const reach = skeleton.constraints[0];
    try std.testing.expectEqual(Constraint.Kind{ .ik = .{ .parent = 1, .child = 2, .target = 4, .stretch = false, .compress = false, .softness = 0 } }, reach.kind);
    try std.testing.expectEqual(@as(u16, 1), reach.first_moved);
    try std.testing.expectEqual(@as(f32, 1), reach.mixes.mix);
    try std.testing.expectEqual(asset.Rig.Constraint.Bend.positive, reach.mixes.bend);
    // The cap, bone 5, toward `lower`, every mix 0.
    const follow = skeleton.constraints[1];
    try std.testing.expectEqual(@as(u16, 5), follow.kind.transform.bone);
    try std.testing.expectEqual(@as(u16, 2), follow.kind.transform.target);
    try std.testing.expectEqual(asset.Rig.Constraint.Space.world, follow.kind.transform.space);
    try std.testing.expectEqual(@as(f32, 5), follow.kind.transform.offset.rotation);
    try std.testing.expectEqual(@as(u16, 5), follow.first_moved);
    try std.testing.expectEqual(Mixes{ .rotate = 0, .translate = 0, .scale = 0, .shear = 0 }, follow.mixes);

    // A rig of a version before constraints has none.
    const old = try asset.Rig.parse(arena.allocator(), testing.rig_json);
    var old_skeleton = try init(std.testing.allocator, &old, &testing.sizes, null);
    defer old_skeleton.deinit();
    try std.testing.expectEqual(@as(usize, 0), old_skeleton.constraints.len);
}

test "a skeleton of constraints runs out of memory at every allocation, leaving nothing" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try asset.Rig.parse(arena.allocator(), testing.constraint_rig_json);
    var index: usize = 0;
    while (true) : (index += 1) {
        var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = index });
        var skeleton = init(failing.allocator(), &rig, &.{}, null) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        skeleton.deinit();
        if (!failing.has_induced_failure) break;
    }
}

test "the bones from one on are placed again, the ones before it left as they were" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try asset.Rig.parse(arena.allocator(), testing.rig_json);
    var skeleton = try init(std.testing.allocator, &rig, &testing.sizes, null);
    defer skeleton.deinit();
    var locals: [3]Local = .{ skeleton.bones[0].rest, skeleton.bones[1].rest, skeleton.bones[2].rest };
    var worlds: [3]math.Mat4f = undefined;
    skeleton.computeWorlds(&locals, &worlds);
    // The root and the arm turned a quarter, placed again from the arm: the root's matrix is as it was,
    // the arm turned at (10, 0), and the hand 5 up from it.
    locals[0].rotation = 90;
    locals[1].rotation = 90;
    skeleton.computeWorldsFrom(&locals, &worlds, 1);
    try expectPoint(.{ 1, 0 }, worlds[0], .{ 1, 0 });
    try expectPoint(.{ 10, 0 }, worlds[1], .{ 0, 0 });
    try expectPoint(.{ 10, 5 }, worlds[2], .{ 0, 0 });
}

test "a group's slots know their group, their place in it and the bones their fades are measured from" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try asset.Rig.parse(arena.allocator(),
        \\{"format": "egg9.rig", "version": 4,
        \\ "bones": [{"name": "root"}, {"name": "arm", "parent": "root", "x": 10}],
        \\ "slots": [{"name": "head", "bone": "root"}, {"name": "body", "bone": "root"}, {"name": "limb", "bone": "arm"}],
        \\ "groups": [{"name": "figure", "slots": [{"slot": "limb", "tone": 0.5, "tone_gradient": {"bone": "arm", "distance": 4}, "edge_fade": {"bone": "root", "far": 2}}, {"slot": "body"}]}]}
    );
    var skeleton = try init(std.testing.allocator, &rig, &.{}, null);
    defer skeleton.deinit();
    try std.testing.expectEqual(@as(?GroupSlot, null), skeleton.slots[0].group);
    try std.testing.expectEqual(GroupSlot{ .group = 0, .member = 1 }, skeleton.slots[1].group.?);
    try std.testing.expectEqual(GroupSlot{ .group = 0, .member = 0, .tone_bone = 1, .edge_bone = 0 }, skeleton.slots[2].group.?);
}

test "a mask holds its bones, the slots on them and the groups with a slot among them" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try asset.Rig.parse(arena.allocator(), testing.layer_rig_json);
    var skeleton = try init(std.testing.allocator, &rig, &testing.sizes, null);
    defer skeleton.deinit();
    try std.testing.expectEqual(@as(usize, 2), skeleton.masks.len);
    // `legs`: the two legs, the back and front slots on them, and the group the back leg is in.
    const legs = skeleton.masks[0];
    try std.testing.expectEqualSlices(bool, &.{ false, false, false, true, true }, legs.bones);
    try std.testing.expectEqualSlices(bool, &.{ false, true, false, true }, legs.slots);
    try std.testing.expectEqualSlices(bool, &.{true}, legs.groups);
    // `upper`: the torso and the arm under it, the weapon and the body on them.
    const upper = skeleton.masks[1];
    try std.testing.expectEqualSlices(bool, &.{ false, true, true, false, false }, upper.bones);
    try std.testing.expectEqualSlices(bool, &.{ true, false, true, false }, upper.slots);
    // A rig of a version before masks has none.
    const old = try asset.Rig.parse(arena.allocator(), testing.rig_json);
    var old_skeleton = try init(std.testing.allocator, &old, &testing.sizes, null);
    defer old_skeleton.deinit();
    try std.testing.expectEqual(@as(usize, 0), old_skeleton.masks.len);
}

test "a skeleton of masks runs out of memory at every allocation, leaving nothing" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try asset.Rig.parse(arena.allocator(), testing.layer_rig_json);
    var index: usize = 0;
    while (true) : (index += 1) {
        var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = index });
        var skeleton = init(failing.allocator(), &rig, &testing.sizes, null) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        skeleton.deinit();
        if (!failing.has_induced_failure) break;
    }
}
