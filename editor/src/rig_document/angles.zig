//! A bone's place at rest seen two ways: in the rig — where it starts, which way it points, its
//! **world angle** (0 right, 90 up) — and as the file stores it, relative to its parent (`To parent`).
//! The rig document shows and takes both; each is turned into the other here, through the engine's own
//! composition of a bone under its parent (`rig2d.Skeleton.composeInherited`), so what is typed lands
//! where the game draws it.

const std = @import("std");
const engine = @import("egg-9");

const math = engine.math;
const Rig = engine.asset.Rig;
const Skeleton = engine.rig2d.Skeleton;

/// `bone`'s transform relative to its parent, as the skeleton reads it.
pub fn findLocal(bone: Rig.Bone) Skeleton.Local {
    return .{ .x = bone.x, .y = bone.y, .rotation = bone.rotation, .scale_x = bone.scale_x, .scale_y = bone.scale_y, .shear_x = bone.shear_x, .shear_y = bone.shear_y };
}

/// Each of `rig`'s bones at rest, in the rig's space, into `worlds` — one per bone, parents first as
/// the file has them. A parent the rig lacks places its bone as a root.
pub fn computeRestWorlds(rig: Rig, worlds: []math.Mat4f) void {
    std.debug.assert(worlds.len == rig.bones.len);
    for (rig.bones, worlds, 0..) |bone, *world, index| {
        const own = findLocal(bone).mat4();
        const parent = if (bone.parent) |name| rig.findBone(name) else null;
        world.* = if (parent) |above| if (above < index) Skeleton.composeInherited(worlds[above], own, bone.inherit) else own else own;
    }
}

/// Which way `matrix`'s x axis points in the rig, in degrees counterclockwise from right, from −180
/// to 180.
pub fn findWorldAngle(matrix: math.Mat4f) f32 {
    return std.math.radiansToDegrees(std.math.atan2(matrix[0][1], matrix[0][0]));
}

/// What a bone inheriting `inherit` takes of `parent`'s world matrix: the frame its own transform is
/// placed in, its move the parent's whole.
pub fn findInheritedFrame(parent: math.Mat4f, inherit: Rig.Inherit) math.Mat4f {
    return Skeleton.composeInherited(parent, math.Matrix.identity(4, f32), inherit);
}

/// The rotation, relative to its parent, that points a bone with `shear_x` at `world_angle` in the
/// rig — `parent` its parent's world matrix, `null` for a root — so the bone's world angle reads back
/// as `world_angle` (`findWorldAngle`). A parent of no area keeps the angle as it is.
pub fn findToParent(parent: ?math.Mat4f, inherit: Rig.Inherit, shear_x: f32, world_angle: f32) f32 {
    const radians = std.math.degreesToRadians(world_angle);
    const direction: math.Vec2f = .{ .x = @cos(radians), .y = @sin(radians) };
    const local = if (parent) |above| local: {
        const inverse = Skeleton.invertAffine(findInheritedFrame(above, inherit)) orelse break :local direction;
        // A direction, so the move is left out.
        break :local math.Vec2f{
            .x = inverse[0][0] * direction.x + inverse[1][0] * direction.y,
            .y = inverse[0][1] * direction.x + inverse[1][1] * direction.y,
        };
    } else direction;
    return std.math.radiansToDegrees(std.math.atan2(local.y, local.x)) - shear_x;
}

/// Where a bone starts, relative to its parent — `parent` its parent's world matrix, `null` for a root
/// — to start at `point` in the rig. A parent of no area keeps `point` as it is.
pub fn findPlaceInParent(parent: ?math.Mat4f, point: math.Vec2f) math.Vec2f {
    const above = parent orelse return point;
    // A bone's move is placed by the whole of its parent, whatever it inherits.
    const inverse = Skeleton.invertAffine(above) orelse return point;
    return Skeleton.placePoint(inverse, point);
}

/// A turn in degrees taken into −180 to 180, the way it reads.
pub fn wrapDegrees(degrees: f32) f32 {
    var wrapped = @mod(degrees + 180, 360) - 180;
    if (wrapped == -180 and degrees > 0) wrapped = 180;
    return wrapped;
}

test "a world angle typed becomes the rotation to its parent that points the bone at it, under a turned, stretched and mirrored parent" {
    const parents = [_]Rig.Bone{
        .{ .name = "turned", .rotation = 90 },
        .{ .name = "stretched", .rotation = 30, .scale_x = 2, .scale_y = 0.5 },
        .{ .name = "mirrored", .rotation = -20, .scale_x = -1 },
        .{ .name = "sheared", .rotation = 10, .shear_y = 25 },
    };
    for (parents) |parent_bone| {
        const parent = findLocal(parent_bone).mat4();
        for ([_]f32{ -150, -90, -20, 0, 45, 90, 170 }) |wanted| {
            for ([_]Rig.Inherit{ .normal, .no_scale, .no_rotation }) |inherit| {
                const rotation = findToParent(parent, inherit, 5, wanted);
                const child: Rig.Bone = .{ .name = "child", .rotation = rotation, .shear_x = 5 };
                const world = Skeleton.composeInherited(parent, findLocal(child).mat4(), inherit);
                try std.testing.expectApproxEqAbs(@as(f32, 0), wrapDegrees(findWorldAngle(world) - wanted), 1e-3);
            }
        }
    }
    // A root's rotation is its world angle, less its shear.
    try std.testing.expectApproxEqAbs(@as(f32, 60), findToParent(null, .normal, 0, 60), 1e-4);
}

test "a bone's start in the rig becomes its place relative to its parent, which places it back there" {
    const parent = (Skeleton.Local{ .x = 10, .y = 20, .rotation = 90, .scale_x = 2 }).mat4();
    const point: math.Vec2f = .{ .x = -3, .y = 7 };
    const local = findPlaceInParent(parent, point);
    const back = Skeleton.placePoint(parent, local);
    try std.testing.expectApproxEqAbs(point.x, back.x, 1e-4);
    try std.testing.expectApproxEqAbs(point.y, back.y, 1e-4);
}

test "a rig's rest is each bone under its parent, and a world angle reads which way the bone points" {
    const bones = [_]Rig.Bone{ .{ .name = "root" }, .{ .name = "torso", .parent = "root", .y = 50, .rotation = 90, .length = 40 }, .{ .name = "head", .parent = "torso", .x = 44, .length = 30 } };
    var worlds: [3]math.Mat4f = undefined;
    computeRestWorlds(.{ .bones = &bones }, &worlds);
    try std.testing.expectApproxEqAbs(@as(f32, 90), findWorldAngle(worlds[2]), 1e-4);
    // The head starts 44 up the torso, which starts 50 up.
    try std.testing.expectApproxEqAbs(@as(f32, 94), worlds[2][3][1], 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 0), worlds[2][3][0], 1e-3);
    try std.testing.expectEqual(@as(f32, 180), wrapDegrees(540));
    try std.testing.expectEqual(@as(f32, -90), wrapDegrees(270));
}
