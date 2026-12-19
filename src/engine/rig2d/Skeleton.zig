//! A rig as it runs: its bones by index, each with its parent's and its rest pose, its slots and its
//! parts by index — resolved once from the rig file (`asset.Rig`), a copy of which it owns, so it runs
//! on whatever happens to the asset after: a reload replaces the asset, not a skeleton made from it.
//!
//! **Bones are placed in the rig's own space** — its pixels, +y up, its root bones under no parent —
//! and the rig is placed in the world as a whole (`placement`): so what a bone inherits of its parent
//! (`asset.Rig.Inherit`) is said within the rig, and a cape that stays upright stays so as its entity
//! turns with it.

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
};

pub const Attachment = struct {
    /// The part's quad on its bone: a unit square centered on the origin taken to the sprite's place,
    /// turn and scale — its size in pixels is the sprite's, which whoever draws it knows.
    placement: Local,
    atlas: asset.AtlasHandle,
    /// The sprite's name in `atlas`.
    sprite: []const u8,
    /// Its points, each in the part's own frame.
    points: []const asset.Rig.Point,
};

/// What everything here is in, the rig's copy included.
arena: std.heap.ArenaAllocator,
/// The rig file, its own copy.
rig: asset.Rig,
bones: []Bone,
slots: []Slot,
attachments: []Attachment,
/// World units a pixel of the rig is: what its placement is scaled by.
scale: f32,

/// The rig's bones, slots and parts by index. An attachment's atlas is checked a uuid by the file's own
/// validation; it is read here.
pub fn init(allocator: std.mem.Allocator, file: *const asset.Rig) std.mem.Allocator.Error!Skeleton {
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
    const slots = try arena.alloc(Slot, rig.slots.len);
    for (rig.slots, slots) |slot, *made| made.* = .{
        .bone = @intCast(rig.findBone(slot.bone).?),
        .attachment = if (slot.attachment) |name| @intCast(rig.findAttachment(name).?) else null,
        .color = .{ .r = slot.color[0], .g = slot.color[1], .b = slot.color[2], .a = slot.color[3] },
    };
    const attachments = try arena.alloc(Attachment, rig.attachments.len);
    for (rig.attachments, attachments) |attachment, *made| made.* = .{
        .placement = .{ .x = attachment.x, .y = attachment.y, .rotation = attachment.rotation, .scale_x = attachment.scale_x, .scale_y = attachment.scale_y },
        .atlas = asset.AtlasHandle.parse(attachment.atlas) catch unreachable, // `asset.Rig.validate` checked it
        .sprite = attachment.sprite,
        .points = attachment.points,
    };
    return .{ .arena = arena_state, .rig = rig, .bones = bones, .slots = slots, .attachments = attachments, .scale = 1 / rig.pixels_per_unit };
}

pub fn deinit(self: *Skeleton) void {
    self.arena.deinit();
}

/// Each bone's matrix in the rig's space from `locals`, one per bone, into `worlds`: its parent's
/// composed with its own, by what it inherits — in bone order, which puts every parent first.
pub fn computeWorlds(self: Skeleton, locals: []const Local, worlds: []math.Mat4f) void {
    std.debug.assert(locals.len == self.bones.len and worlds.len == self.bones.len);
    for (self.bones, locals, worlds) |bone, local, *world| {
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
fn composeInherited(parent: math.Mat4f, own: math.Mat4f, inherit: asset.Rig.Inherit) math.Mat4f {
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
/// the hand showing a sword whose tip is a point.
pub const testing = struct {
    pub const atlas = "00000000-0000-4000-8000-000000000001";
    pub const rig_json =
        \\{"format": "egg9.rig", "version": 1, "pixels_per_unit": 10,
        \\ "bones": [{"name": "root"}, {"name": "arm", "parent": "root", "x": 10}, {"name": "hand", "parent": "arm", "x": 5}],
        \\ "slots": [{"name": "body", "bone": "root"}, {"name": "item", "bone": "hand", "attachment": "sword"}],
        \\ "attachments": [{"name": "sword", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "sword", "x": 2, "points": [{"name": "tip", "x": 4}]},
        \\                 {"name": "axe", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "axe"}]}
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
    var skeleton = try init(std.testing.allocator, &rig);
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
