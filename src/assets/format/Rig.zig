//! The rig format: a 2D skeleton of bones, the slots its parts are drawn in, and the parts — atlas
//! sprites — that a slot can show. What a clip (`RigClip.zig`) animates, and what entities name to be
//! drawn as a jointed figure (`engine.rig2d`).
//!
//! ```json
//! {
//!   "format": "egg9.rig", "version": 2,
//!   "pixels_per_unit": 100,
//!   "bones": [
//!     { "name": "root" },
//!     { "name": "torso", "parent": "root", "y": 40, "length": 50 },
//!     { "name": "arm_r", "parent": "torso", "x": 10, "y": 45, "rotation": -80, "length": 30 }
//!   ],
//!   "slots": [
//!     { "name": "body", "bone": "torso", "attachment": "body" },
//!     { "name": "hand_r_item", "bone": "arm_r", "attachment": "sword" }
//!   ],
//!   "attachments": [
//!     { "name": "body", "atlas": "<atlas uuid>", "sprite": "body", "y": 20 },
//!     { "name": "sword", "atlas": "<atlas uuid>", "sprite": "sword", "x": 28, "rotation": -90,
//!       "points": [{ "name": "tip", "x": 40 }] },
//!     { "name": "belly", "atlas": "<atlas uuid>", "sprite": "belly", "y": 20,
//!       "mesh": { "grid": { "columns": 2, "rows": 4 }, "bone": "torso", "skin": { "bones": ["root", "torso"] } } }
//!   ]
//! }
//! ```
//!
//! **Units.** Positions and lengths are in the rig's pixels, `pixels_per_unit` of them to a world unit,
//! as an atlas's art is; angles in degrees, counterclockwise; +x right and +y up, as the world's.
//!
//! **A bone's transform is relative to its parent's** — moved, turned, scaled along and across itself
//! and sheared — and its parent comes earlier in `bones`, so a bone's world transform is its parent's
//! composed with its own, in file order. A bone names no parent only at the root of a tree.
//!
//! **A slot is a place a part is drawn**, on a bone, showing one attachment or none; slots are drawn in
//! file order, the first behind. **An attachment is a part**: an atlas sprite placed on the bone of the
//! slot showing it, its center at (`x`, `y`) turned and scaled as it says, with named points — a blade's
//! tip, a grip — that a game reads where they are. Any slot may show any attachment.
//!
//! **A part may be a mesh** (`mesh`): its sprite drawn as triangles whose corners move apart, so it
//! squashes, stretches and bends where a quad could only turn and scale. Its vertices are places on the
//! sprite's image — given one by one with the triangles over them, or as a grid over the whole sprite —
//! and each is moved by the bone of the slot showing the part, as a quad's corners are, or by bones it
//! is weighted to: given per vertex, or worked out from how near each listed bone is at rest (`skin`).
//! A weighted mesh is laid out on a bone (`bone`), its placement relative to that bone at rest, and its
//! vertices follow each of their bones as that bone moves from its rest. A clip may move each vertex
//! too (`RigClip.DeformTrack`).
//!
//! **Versions.** A version-1 file is read as a version-2 file without meshes: the version says which
//! reader a file needs, so a reader of version 1 refuses a file that may hold meshes by its version,
//! not by a field it does not know.
//!
//! Every name is UTF-8 and not empty; names are unique among bones, among slots, among attachments,
//! and among one attachment's points. The atlases are named inside the file, as a tilemap's is.

const std = @import("std");
const envelope = @import("envelope.zig");
const isUuidText = @import("uuid_text.zig").isUuidText;

const Rig = @This();

/// What `registry.json` stores for a rig: nothing (`src/assets/CLAUDE.md`).
pub const MetaData = struct {};

pub const format_name = "egg9.rig";
pub const format_version = 2;
/// The oldest version read, as a file of this version without what later ones added.
pub const oldest_format_version = 1;

pub const Bone = struct {
    name: []const u8,
    /// The bone it hangs from, earlier in `bones`; none at a tree's root.
    parent: ?[]const u8 = null,
    /// How far along itself the bone reaches: where a child at its end is placed, and what an editor
    /// draws. In the rig's pixels.
    length: f32 = 0,
    x: f32 = 0,
    y: f32 = 0,
    /// Degrees, counterclockwise from its parent's x axis.
    rotation: f32 = 0,
    /// Along the bone, and across it.
    scale_x: f32 = 1,
    scale_y: f32 = 1,
    /// Degrees each axis is turned beyond the rotation: the x axis by `shear_x`, the y axis by
    /// `shear_y`, so a bone may be skewed as well as stretched — foreshortening faked.
    shear_x: f32 = 0,
    shear_y: f32 = 0,
    /// What of its parent the bone takes on.
    inherit: Inherit = .normal,
};

pub const Inherit = enum {
    /// All of it: placed, turned, scaled and sheared by its parent.
    normal,
    /// Placed and turned by its parent, at its own scale: a head that does not stretch with its torso.
    no_scale,
    /// Placed and scaled by its parent, turned only by itself: a cape that stays upright.
    no_rotation,
    /// Placed by its parent alone.
    translation_only,
};

pub const Slot = struct {
    name: []const u8,
    bone: []const u8,
    /// The attachment it shows at rest; none for an empty slot.
    attachment: ?[]const u8 = null,
    /// Its tint, linear RGBA, multiplying the part's texels.
    color: [4]f32 = .{ 1, 1, 1, 1 },
};

pub const Attachment = struct {
    name: []const u8,
    /// The atlas's uuid, as text.
    atlas: []const u8,
    /// A sprite name in that atlas.
    sprite: []const u8,
    /// The sprite's center, on the bone, in the rig's pixels.
    x: f32 = 0,
    y: f32 = 0,
    rotation: f32 = 0,
    scale_x: f32 = 1,
    scale_y: f32 = 1,
    /// Named places on the part, in its own frame: what a game reads to spawn an effect at a blade's
    /// tip or line a weapon's grip up with a hand.
    points: []const Point = &.{},
    /// The sprite drawn as a mesh, in place of its quad; none draws the quad.
    mesh: ?Mesh = null,
};

/// A part's sprite as triangles. Its vertices are given by `vertices` and `triangles` together or by
/// `grid` alone. Weighted by `weights` or `skin`, or by neither, when it follows the bone of the slot
/// showing it, placed by its attachment's placement as a quad is.
pub const Mesh = struct {
    /// Each vertex's place on the sprite's image, in its pixels from the untrimmed sprite's top-left,
    /// y down.
    vertices: ?[]const [2]f32 = null,
    /// Three indices into `vertices` each, facing either way.
    triangles: ?[]const [3]u32 = null,
    /// The sprite covered whole by a grid of cells: `(columns + 1) * (rows + 1)` vertices, row by row
    /// from the top-left, each cell two triangles.
    grid: ?Grid = null,
    /// A weighted mesh's bone, the one it is laid out on at rest: its attachment's placement is relative
    /// to this bone's rest. Only a weighted mesh names one.
    bone: ?[]const u8 = null,
    /// Per vertex, the bones it follows and how much — from one to `max_weights`, summing to 1.
    weights: ?[]const []const Weight = null,
    /// The bones the vertices follow, each weighted by how near it is at rest (`Skin`).
    skin: ?Skin = null,

    /// Whether bones other than its slot's move it.
    pub fn isWeighted(self: Mesh) bool {
        return self.weights != null or self.skin != null;
    }

    /// How many vertices it has.
    pub fn vertexCount(self: Mesh) usize {
        if (self.grid) |grid| return (@as(usize, grid.columns) + 1) * (@as(usize, grid.rows) + 1);
        return if (self.vertices) |vertices| vertices.len else 0;
    }
};

pub const Grid = struct {
    columns: u16,
    rows: u16,
};

pub const Weight = struct {
    bone: []const u8,
    weight: f32,
};

/// Weights worked out at the rig's rest: each vertex weighted to each listed bone by the inverse square
/// of its distance from the bone — the segment from the bone's origin along its x axis by its length —
/// the `max_weights` nearest kept and their weights scaled to sum to 1. A vertex on a bone is that
/// bone's alone.
pub const Skin = struct {
    bones: []const []const u8,
};

/// The most bones one vertex follows.
pub const max_weights = 4;
/// The most vertices a mesh has: its triangles index them in 16 bits.
pub const max_mesh_vertices = 1 << 16;
/// How far from 1 a vertex's weights may sum.
pub const weight_sum_tolerance = 1e-3;

pub const Point = struct {
    name: []const u8,
    x: f32 = 0,
    y: f32 = 0,
    rotation: f32 = 0,
};

pixels_per_unit: f32 = 100,
bones: []const Bone,
slots: []const Slot = &.{},
attachments: []const Attachment = &.{},

/// What `validate` refuses.
pub const ValidateError = error{
    RigPixelsPerUnitInvalid,
    RigBonesEmpty,
    RigNameEmpty,
    RigNameNotUtf8,
    RigBoneRepeated,
    RigBoneParentMissing,
    RigSlotRepeated,
    RigSlotBoneMissing,
    RigSlotAttachmentMissing,
    RigAttachmentRepeated,
    RigAttachmentAtlasNotUuid,
    RigPointRepeated,
    RigValueNotFinite,
    /// Neither vertices with triangles nor a grid, both, or vertices without triangles or triangles
    /// without vertices.
    RigMeshShapeInvalid,
    /// Vertices and triangles, but no vertex or no triangle.
    RigMeshEmpty,
    /// A grid of no columns or no rows.
    RigMeshGridEmpty,
    /// More vertices than `max_mesh_vertices`.
    RigMeshVertexCountUnsupported,
    /// A triangle naming a vertex past the mesh's.
    RigMeshTriangleOutOfRange,
    /// Both `weights` and `skin`.
    RigMeshWeightingInvalid,
    /// A weighted mesh naming no bone of the rig to be laid out on.
    RigMeshBoneMissing,
    /// A bone named by a mesh weighted by none, which its slot's bone moves.
    RigMeshBoneUnused,
    /// Weights for another number of vertices than the mesh's.
    RigMeshWeightsMiscounted,
    /// A vertex following no bone, or more than `max_weights`.
    RigMeshWeightCountInvalid,
    /// A weight's or a skin's bone not of the rig.
    RigMeshWeightBoneMissing,
    /// A vertex's weights, or a skin, naming one bone twice.
    RigMeshWeightBoneRepeated,
    /// A vertex's weights not each from 0 to 1 and summing to 1 within `weight_sum_tolerance`.
    RigMeshWeightsUnnormalized,
    /// A skin of no bone.
    RigMeshSkinEmpty,
};

/// What `parse` fails with: the JSON, a file of another format or version, and `ValidateError`.
pub const ParseError = std.json.ParseError(std.json.Scanner) || std.json.ParseFromValueError || error{ RigFileUnrecognized, RigVersionUnsupported } || ValidateError;

/// A rig from its file. Every string and slice is owned by `allocator` — pass an arena. The envelope is
/// checked by name before the body's types: `error.RigFileUnrecognized` for another format,
/// `RigVersionUnsupported` for a version not from `oldest_format_version` to `format_version`, then
/// `validate`'s errors.
pub fn parse(allocator: std.mem.Allocator, bytes: []const u8) ParseError!Rig {
    const root = try std.json.parseFromSliceLeaky(std.json.Value, allocator, bytes, .{});
    var object = envelope.checkEnvelopeVersions(root, format_name, oldest_format_version, format_version) catch |err| return switch (err) {
        error.OtherFormat => error.RigFileUnrecognized,
        error.VersionUnsupported => error.RigVersionUnsupported,
    };
    _ = object.swapRemove("format");
    _ = object.swapRemove("version");
    const rig = try std.json.parseFromValueLeaky(Rig, allocator, .{ .object = object }, .{});
    try rig.validate();
    return rig;
}

/// Refuses a rig that is not whole: `pixels_per_unit` not positive and finite, no bone, a name empty or
/// not UTF-8, two bones, slots, attachments or points of one attachment of one name, a parent not
/// earlier among the bones, a slot on no bone or showing no attachment of the rig, an atlas that is not
/// a version-4 uuid, a number that is not finite, and a mesh that is not whole (`ValidateError`'s
/// `RigMesh…` errors).
pub fn validate(self: Rig) ValidateError!void {
    if (!std.math.isFinite(self.pixels_per_unit) or self.pixels_per_unit <= 0) return error.RigPixelsPerUnitInvalid;
    if (self.bones.len == 0) return error.RigBonesEmpty;
    for (self.bones, 0..) |bone, index| {
        try checkName(bone.name);
        if (findName(Bone, self.bones[0..index], bone.name) != null) return error.RigBoneRepeated;
        if (bone.parent) |parent| {
            if (findName(Bone, self.bones[0..index], parent) == null) return error.RigBoneParentMissing;
        }
        try checkFinite(&.{ bone.length, bone.x, bone.y, bone.rotation, bone.scale_x, bone.scale_y, bone.shear_x, bone.shear_y });
    }
    for (self.attachments, 0..) |attachment, index| {
        try checkName(attachment.name);
        if (findName(Attachment, self.attachments[0..index], attachment.name) != null) return error.RigAttachmentRepeated;
        if (!isUuidText(attachment.atlas)) return error.RigAttachmentAtlasNotUuid;
        try checkName(attachment.sprite);
        try checkFinite(&.{ attachment.x, attachment.y, attachment.rotation, attachment.scale_x, attachment.scale_y });
        for (attachment.points, 0..) |point, point_index| {
            try checkName(point.name);
            if (findName(Point, attachment.points[0..point_index], point.name) != null) return error.RigPointRepeated;
            try checkFinite(&.{ point.x, point.y, point.rotation });
        }
        if (attachment.mesh) |mesh| try self.validateMesh(mesh);
    }
    for (self.slots, 0..) |slot, index| {
        try checkName(slot.name);
        if (findName(Slot, self.slots[0..index], slot.name) != null) return error.RigSlotRepeated;
        if (self.findBone(slot.bone) == null) return error.RigSlotBoneMissing;
        if (slot.attachment) |attachment| {
            if (self.findAttachment(attachment) == null) return error.RigSlotAttachmentMissing;
        }
        try checkFinite(&slot.color);
    }
}

fn validateMesh(self: Rig, mesh: Mesh) ValidateError!void {
    if (mesh.grid) |grid| {
        if (mesh.vertices != null or mesh.triangles != null) return error.RigMeshShapeInvalid;
        if (grid.columns == 0 or grid.rows == 0) return error.RigMeshGridEmpty;
    } else {
        const vertices = mesh.vertices orelse return error.RigMeshShapeInvalid;
        const triangles = mesh.triangles orelse return error.RigMeshShapeInvalid;
        if (vertices.len == 0 or triangles.len == 0) return error.RigMeshEmpty;
        for (vertices) |vertex| try checkFinite(&vertex);
    }
    const count = mesh.vertexCount();
    if (count > max_mesh_vertices) return error.RigMeshVertexCountUnsupported;
    if (mesh.triangles) |triangles| for (triangles) |triangle| for (triangle) |index| {
        if (index >= count) return error.RigMeshTriangleOutOfRange;
    };
    if (!mesh.isWeighted()) {
        if (mesh.bone != null) return error.RigMeshBoneUnused;
        return;
    }
    if (mesh.weights != null and mesh.skin != null) return error.RigMeshWeightingInvalid;
    if (self.findBone(mesh.bone orelse return error.RigMeshBoneMissing) == null) return error.RigMeshBoneMissing;
    if (mesh.skin) |skin| {
        if (skin.bones.len == 0) return error.RigMeshSkinEmpty;
        for (skin.bones, 0..) |bone, index| {
            if (self.findBone(bone) == null) return error.RigMeshWeightBoneMissing;
            for (skin.bones[0..index]) |earlier| if (std.mem.eql(u8, earlier, bone)) return error.RigMeshWeightBoneRepeated;
        }
    }
    if (mesh.weights) |weights| {
        if (weights.len != count) return error.RigMeshWeightsMiscounted;
        for (weights) |vertex| {
            if (vertex.len == 0 or vertex.len > max_weights) return error.RigMeshWeightCountInvalid;
            var sum: f32 = 0;
            for (vertex, 0..) |weight, index| {
                if (self.findBone(weight.bone) == null) return error.RigMeshWeightBoneMissing;
                for (vertex[0..index]) |earlier| if (std.mem.eql(u8, earlier.bone, weight.bone)) return error.RigMeshWeightBoneRepeated;
                try checkFinite(&.{weight.weight});
                if (weight.weight < 0 or weight.weight > 1) return error.RigMeshWeightsUnnormalized;
                sum += weight.weight;
            }
            if (@abs(sum - 1) > weight_sum_tolerance) return error.RigMeshWeightsUnnormalized;
        }
    }
}

/// The index of the bone named `name`.
pub fn findBone(self: Rig, name: []const u8) ?usize {
    return findName(Bone, self.bones, name);
}

/// The index of the slot named `name`.
pub fn findSlot(self: Rig, name: []const u8) ?usize {
    return findName(Slot, self.slots, name);
}

/// The index of the attachment named `name`.
pub fn findAttachment(self: Rig, name: []const u8) ?usize {
    return findName(Attachment, self.attachments, name);
}

fn findName(comptime T: type, items: []const T, name: []const u8) ?usize {
    for (items, 0..) |item, index| if (std.mem.eql(u8, item.name, name)) return index;
    return null;
}

/// A name is text, matched by name and written into generated code: JSON cannot hold it otherwise.
pub fn checkName(name: []const u8) error{ RigNameEmpty, RigNameNotUtf8 }!void {
    if (name.len == 0) return error.RigNameEmpty;
    if (!std.unicode.utf8ValidateSlice(name)) return error.RigNameNotUtf8;
}

fn checkFinite(values: []const f32) error{RigValueNotFinite}!void {
    for (values) |value| if (!std.math.isFinite(value)) return error.RigValueNotFinite;
}

const test_atlas = "00000000-0000-4000-8000-000000000001";

test "a rig is read with its defaults, its bones' parents earlier, its slots and parts by name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try parse(arena.allocator(),
        \\{"format": "egg9.rig", "version": 1, "pixels_per_unit": 32,
        \\ "bones": [{"name": "root"}, {"name": "arm", "parent": "root", "x": 4, "rotation": 90, "scale_x": 2, "shear_y": 10, "inherit": "no_scale"}],
        \\ "slots": [{"name": "hand", "bone": "arm", "attachment": "sword"}, {"name": "empty", "bone": "root"}],
        \\ "attachments": [{"name": "sword", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "sword", "points": [{"name": "tip", "x": 12}]}]}
    );
    try std.testing.expectEqual(@as(f32, 32), rig.pixels_per_unit);
    try std.testing.expectEqual(@as(usize, 2), rig.bones.len);
    try std.testing.expectEqualStrings("root", rig.bones[1].parent.?);
    try std.testing.expectEqual(@as(f32, 2), rig.bones[1].scale_x);
    try std.testing.expectEqual(@as(f32, 1), rig.bones[1].scale_y);
    try std.testing.expectEqual(Inherit.no_scale, rig.bones[1].inherit);
    try std.testing.expectEqual(@as(?usize, 0), rig.findAttachment(rig.slots[0].attachment.?));
    try std.testing.expectEqual(@as(?[]const u8, null), rig.slots[1].attachment);
    try std.testing.expectEqual(@as(f32, 12), rig.attachments[0].points[0].x);
    try std.testing.expectEqual(@as(?usize, 1), rig.findSlot("empty"));
}

test "a rig that is not whole is refused by name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const Case = struct { error_name: anyerror, json: []const u8 };
    const cases = [_]Case{
        .{ .error_name = error.RigFileUnrecognized, .json = "{\"format\": \"egg9.tilemap\", \"version\": 1}" },
        .{ .error_name = error.RigVersionUnsupported, .json = "{\"format\": \"egg9.rig\", \"version\": 3, \"bones\": []}" },
        .{ .error_name = error.RigVersionUnsupported, .json = "{\"format\": \"egg9.rig\", \"version\": 0, \"bones\": []}" },
        .{ .error_name = error.RigBonesEmpty, .json = "{\"format\": \"egg9.rig\", \"version\": 1, \"bones\": []}" },
        .{ .error_name = error.RigPixelsPerUnitInvalid, .json = "{\"format\": \"egg9.rig\", \"version\": 1, \"pixels_per_unit\": 0, \"bones\": [{\"name\": \"a\"}]}" },
        .{ .error_name = error.RigNameEmpty, .json = "{\"format\": \"egg9.rig\", \"version\": 1, \"bones\": [{\"name\": \"\"}]}" },
        .{ .error_name = error.RigBoneRepeated, .json = "{\"format\": \"egg9.rig\", \"version\": 1, \"bones\": [{\"name\": \"a\"}, {\"name\": \"a\"}]}" },
        // A parent named later is refused as missing: parents come first.
        .{ .error_name = error.RigBoneParentMissing, .json = "{\"format\": \"egg9.rig\", \"version\": 1, \"bones\": [{\"name\": \"a\", \"parent\": \"b\"}, {\"name\": \"b\"}]}" },
        .{ .error_name = error.RigSlotBoneMissing, .json = "{\"format\": \"egg9.rig\", \"version\": 1, \"bones\": [{\"name\": \"a\"}], \"slots\": [{\"name\": \"s\", \"bone\": \"b\"}]}" },
        .{ .error_name = error.RigSlotAttachmentMissing, .json = "{\"format\": \"egg9.rig\", \"version\": 1, \"bones\": [{\"name\": \"a\"}], \"slots\": [{\"name\": \"s\", \"bone\": \"a\", \"attachment\": \"x\"}]}" },
        .{ .error_name = error.RigSlotRepeated, .json = "{\"format\": \"egg9.rig\", \"version\": 1, \"bones\": [{\"name\": \"a\"}], \"slots\": [{\"name\": \"s\", \"bone\": \"a\"}, {\"name\": \"s\", \"bone\": \"a\"}]}" },
        .{ .error_name = error.RigAttachmentAtlasNotUuid, .json = "{\"format\": \"egg9.rig\", \"version\": 1, \"bones\": [{\"name\": \"a\"}], \"attachments\": [{\"name\": \"x\", \"atlas\": \"atlas\", \"sprite\": \"x\"}]}" },
        .{ .error_name = error.RigPointRepeated, .json = "{\"format\": \"egg9.rig\", \"version\": 1, \"bones\": [{\"name\": \"a\"}], \"attachments\": [{\"name\": \"x\", \"atlas\": \"" ++ test_atlas ++ "\", \"sprite\": \"x\", \"points\": [{\"name\": \"p\"}, {\"name\": \"p\"}]}]}" },
        .{ .error_name = error.RigAttachmentRepeated, .json = "{\"format\": \"egg9.rig\", \"version\": 1, \"bones\": [{\"name\": \"a\"}], \"attachments\": [{\"name\": \"x\", \"atlas\": \"" ++ test_atlas ++ "\", \"sprite\": \"x\"}, {\"name\": \"x\", \"atlas\": \"" ++ test_atlas ++ "\", \"sprite\": \"y\"}]}" },
        .{ .error_name = error.UnknownField, .json = "{\"format\": \"egg9.rig\", \"version\": 1, \"bones\": [{\"name\": \"a\", \"angle\": 3}]}" },
    };
    for (cases) |case| {
        const result = parse(allocator, case.json);
        try std.testing.expectError(@as(ParseError, @errorCast(case.error_name)), result);
    }
    // A value no JSON number spells is caught too, when a rig is made in code.
    const bones = [_]Bone{.{ .name = "a", .rotation = std.math.inf(f32) }};
    try std.testing.expectError(error.RigValueNotFinite, (Rig{ .bones = &bones }).validate());
    const bad_name = [_]Bone{.{ .name = "\xff" }};
    try std.testing.expectError(error.RigNameNotUtf8, (Rig{ .bones = &bad_name }).validate());
}

test "a version-1 rig is read as a version-2 rig without meshes" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const head = "\"bones\": [{\"name\": \"a\"}], \"attachments\": [{\"name\": \"x\", \"atlas\": \"" ++ test_atlas ++ "\", \"sprite\": \"x\"}]}";
    const old = try parse(arena.allocator(), "{\"format\": \"egg9.rig\", \"version\": 1, " ++ head);
    const new = try parse(arena.allocator(), "{\"format\": \"egg9.rig\", \"version\": 2, " ++ head);
    try std.testing.expectEqual(@as(?Mesh, null), old.attachments[0].mesh);
    try std.testing.expectEqual(@as(?Mesh, null), new.attachments[0].mesh);
}

test "a mesh is read with its vertices and triangles or its grid, weighted by hand, by a skin or by its slot's bone" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try parse(arena.allocator(),
        \\{"format": "egg9.rig", "version": 2,
        \\ "bones": [{"name": "root"}, {"name": "arm", "parent": "root", "length": 10}],
        \\ "attachments": [
        \\  {"name": "flag", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "flag",
        \\   "mesh": {"vertices": [[0, 0], [8, 0], [0, 8]], "triangles": [[0, 1, 2]]}},
        \\  {"name": "belly", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "belly",
        \\   "mesh": {"grid": {"columns": 2, "rows": 3}, "bone": "arm", "skin": {"bones": ["root", "arm"]}}},
        \\  {"name": "tail", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "tail",
        \\   "mesh": {"vertices": [[0, 0], [8, 0], [0, 8]], "triangles": [[0, 1, 2]], "bone": "root",
        \\            "weights": [[{"bone": "root", "weight": 1}], [{"bone": "root", "weight": 0.25}, {"bone": "arm", "weight": 0.75}], [{"bone": "arm", "weight": 1}]]}}]}
    );
    const flag = rig.attachments[0].mesh.?;
    try std.testing.expect(!flag.isWeighted());
    try std.testing.expectEqual(@as(usize, 3), flag.vertexCount());
    try std.testing.expectEqual([3]u32{ 0, 1, 2 }, flag.triangles.?[0]);
    // A grid of two columns and three rows: three vertices a row, four rows.
    const belly = rig.attachments[1].mesh.?;
    try std.testing.expect(belly.isWeighted());
    try std.testing.expectEqual(@as(usize, 12), belly.vertexCount());
    try std.testing.expectEqualStrings("arm", belly.skin.?.bones[1]);
    const tail = rig.attachments[2].mesh.?;
    try std.testing.expectEqual(@as(f32, 0.75), tail.weights.?[1][1].weight);
}

test "a mesh that is not whole is refused by name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const head = "{\"format\": \"egg9.rig\", \"version\": 2, \"bones\": [{\"name\": \"root\"}, {\"name\": \"arm\", \"parent\": \"root\"}], " ++
        "\"attachments\": [{\"name\": \"x\", \"atlas\": \"" ++ test_atlas ++ "\", \"sprite\": \"x\", \"mesh\": ";
    const tail = "}]}";
    const triangle = "\"vertices\": [[0, 0], [1, 0], [0, 1]], \"triangles\": [[0, 1, 2]]";
    const Case = struct { error_name: anyerror, mesh: []const u8 };
    const cases = [_]Case{
        .{ .error_name = error.RigMeshShapeInvalid, .mesh = "{}" },
        .{ .error_name = error.RigMeshShapeInvalid, .mesh = "{\"vertices\": [[0, 0]]}" },
        .{ .error_name = error.RigMeshShapeInvalid, .mesh = "{" ++ triangle ++ ", \"grid\": {\"columns\": 1, \"rows\": 1}}" },
        .{ .error_name = error.RigMeshEmpty, .mesh = "{\"vertices\": [], \"triangles\": [[0, 1, 2]]}" },
        .{ .error_name = error.RigMeshEmpty, .mesh = "{\"vertices\": [[0, 0]], \"triangles\": []}" },
        .{ .error_name = error.RigMeshGridEmpty, .mesh = "{\"grid\": {\"columns\": 0, \"rows\": 4}}" },
        // 256 by 256 cells is 257 squared vertices, past what 16 bits index.
        .{ .error_name = error.RigMeshVertexCountUnsupported, .mesh = "{\"grid\": {\"columns\": 256, \"rows\": 256}}" },
        .{ .error_name = error.RigMeshTriangleOutOfRange, .mesh = "{\"vertices\": [[0, 0], [1, 0], [0, 1]], \"triangles\": [[0, 1, 3]]}" },
        .{ .error_name = error.RigMeshWeightingInvalid, .mesh = "{" ++ triangle ++ ", \"bone\": \"root\", \"skin\": {\"bones\": [\"root\"]}, \"weights\": [[{\"bone\": \"root\", \"weight\": 1}], [{\"bone\": \"root\", \"weight\": 1}], [{\"bone\": \"root\", \"weight\": 1}]]}" },
        .{ .error_name = error.RigMeshBoneMissing, .mesh = "{" ++ triangle ++ ", \"skin\": {\"bones\": [\"root\"]}}" },
        .{ .error_name = error.RigMeshBoneMissing, .mesh = "{" ++ triangle ++ ", \"bone\": \"leg\", \"skin\": {\"bones\": [\"root\"]}}" },
        .{ .error_name = error.RigMeshBoneUnused, .mesh = "{" ++ triangle ++ ", \"bone\": \"root\"}" },
        .{ .error_name = error.RigMeshWeightsMiscounted, .mesh = "{" ++ triangle ++ ", \"bone\": \"root\", \"weights\": [[{\"bone\": \"root\", \"weight\": 1}]]}" },
        .{ .error_name = error.RigMeshWeightCountInvalid, .mesh = "{" ++ triangle ++ ", \"bone\": \"root\", \"weights\": [[], [{\"bone\": \"root\", \"weight\": 1}], [{\"bone\": \"root\", \"weight\": 1}]]}" },
        .{ .error_name = error.RigMeshWeightBoneMissing, .mesh = "{" ++ triangle ++ ", \"bone\": \"root\", \"weights\": [[{\"bone\": \"leg\", \"weight\": 1}], [{\"bone\": \"root\", \"weight\": 1}], [{\"bone\": \"root\", \"weight\": 1}]]}" },
        .{ .error_name = error.RigMeshWeightBoneMissing, .mesh = "{" ++ triangle ++ ", \"bone\": \"root\", \"skin\": {\"bones\": [\"leg\"]}}" },
        .{ .error_name = error.RigMeshWeightBoneRepeated, .mesh = "{" ++ triangle ++ ", \"bone\": \"root\", \"weights\": [[{\"bone\": \"root\", \"weight\": 0.5}, {\"bone\": \"root\", \"weight\": 0.5}], [{\"bone\": \"root\", \"weight\": 1}], [{\"bone\": \"root\", \"weight\": 1}]]}" },
        .{ .error_name = error.RigMeshWeightBoneRepeated, .mesh = "{" ++ triangle ++ ", \"bone\": \"root\", \"skin\": {\"bones\": [\"arm\", \"arm\"]}}" },
        .{ .error_name = error.RigMeshWeightsUnnormalized, .mesh = "{" ++ triangle ++ ", \"bone\": \"root\", \"weights\": [[{\"bone\": \"root\", \"weight\": 0.5}, {\"bone\": \"arm\", \"weight\": 0.4}], [{\"bone\": \"root\", \"weight\": 1}], [{\"bone\": \"root\", \"weight\": 1}]]}" },
        // Summing to 1, but by a weight past it and one below 0.
        .{ .error_name = error.RigMeshWeightsUnnormalized, .mesh = "{" ++ triangle ++ ", \"bone\": \"root\", \"weights\": [[{\"bone\": \"root\", \"weight\": 1.5}, {\"bone\": \"arm\", \"weight\": -0.5}], [{\"bone\": \"root\", \"weight\": 1}], [{\"bone\": \"root\", \"weight\": 1}]]}" },
        .{ .error_name = error.RigMeshSkinEmpty, .mesh = "{" ++ triangle ++ ", \"bone\": \"root\", \"skin\": {\"bones\": []}}" },
    };
    for (cases) |case| {
        const json = try std.mem.concat(allocator, u8, &.{ head, case.mesh, tail });
        try std.testing.expectError(@as(ParseError, @errorCast(case.error_name)), parse(allocator, json));
    }
    // Five bones for a vertex is one more than it may follow.
    const five = [_]Bone{ .{ .name = "a" }, .{ .name = "b" }, .{ .name = "c" }, .{ .name = "d" }, .{ .name = "e" } };
    const fifths = [_]Weight{ .{ .bone = "a", .weight = 0.2 }, .{ .bone = "b", .weight = 0.2 }, .{ .bone = "c", .weight = 0.2 }, .{ .bone = "d", .weight = 0.2 }, .{ .bone = "e", .weight = 0.2 } };
    const weights = [_][]const Weight{&fifths};
    const one_vertex = [_][2]f32{.{ 0, 0 }};
    const degenerate = [_][3]u32{.{ 0, 0, 0 }};
    var attachments = [_]Attachment{.{ .name = "x", .atlas = test_atlas, .sprite = "x", .mesh = .{ .vertices = &one_vertex, .triangles = &degenerate, .bone = "a", .weights = &weights } }};
    try std.testing.expectError(error.RigMeshWeightCountInvalid, (Rig{ .bones = &five, .attachments = &attachments }).validate());
    // A vertex no JSON number spells.
    const infinite = [_][2]f32{.{ std.math.inf(f32), 0 }};
    attachments[0].mesh = .{ .vertices = &infinite, .triangles = &degenerate };
    try std.testing.expectError(error.RigValueNotFinite, (Rig{ .bones = &five, .attachments = &attachments }).validate());
    const nan_weight = [_]Weight{.{ .bone = "a", .weight = std.math.nan(f32) }};
    const nan_weights = [_][]const Weight{&nan_weight};
    attachments[0].mesh = .{ .vertices = &one_vertex, .triangles = &degenerate, .bone = "a", .weights = &nan_weights };
    try std.testing.expectError(error.RigValueNotFinite, (Rig{ .bones = &five, .attachments = &attachments }).validate());
}
