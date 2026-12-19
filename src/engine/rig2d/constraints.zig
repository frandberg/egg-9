//! A rig's constraints applied to a pose (`apply`), in the rig's order (`Skeleton.constraints`): each
//! reads the bones' matrices as the ones before it left them, sets the transforms of the bones it moves
//! relative to their parents, and places those bones and everything under them again before the next.
//! A constraint moves what it moves whatever posed it — a clip or the game's override.
//!
//! **A transform constraint** eases a bone's channels toward its target's plus an offset, each by its
//! mix: in `local` space their transforms relative to their parents; in `world` space their matrices in
//! the rig, each taken apart into a position, a rotation, scales and a shear of the y axis, the bone's
//! own transform then set from its parent's so it lands where it was eased to. A world-space bone whose
//! parent is scaled to nothing is left as it is.
//!
//! **An ik constraint** turns its one bone so its x axis points at the target, or bends a parent and its
//! child so the child's end — its length along it — reaches the target: the law of cosines over the
//! parent's reach to the child and the child's length, each in the rig's space, the joint to the left of
//! the line to the target for a positive bend. Past the chain's reach both point straight at the target,
//! or the parent stretches along its x axis to reach it (`stretch`); a softness eases the chain toward
//! straight from that far short of its reach (`soften`), at most the reach, and applies only to a chain
//! that does not stretch. Each bone's rotation, and a stretch, is eased by the mix from where it was posed.

const std = @import("std");
const asset = @import("asset");
const math = @import("math");
const Skeleton = @import("Skeleton.zig");
const Pose = @import("Pose.zig");

const identity = math.Matrix.identity(4, f32);

/// Every constraint of `skeleton` applied to `pose`'s bones by its mixes, each ik constraint reaching
/// for its entry of `targets` — a point in the rig's space in place of its target bone, or `null` for
/// the bone — one per constraint, `null` for a transform constraint. `worlds` is made from the pose
/// first, and holds each bone's matrix in the rig's space once every constraint has moved what it moves.
pub fn apply(skeleton: *const Skeleton, pose: *Pose, targets: []const ?math.Vec2f, worlds: []math.Mat4f) void {
    std.debug.assert(targets.len == skeleton.constraints.len and pose.mixes.len == skeleton.constraints.len);
    skeleton.computeWorlds(pose.locals, worlds);
    for (skeleton.constraints, pose.mixes, targets) |constraint, mixes, target| {
        switch (constraint.kind) {
            .transform => |transform| applyTransform(skeleton, transform, mixes, pose.locals, worlds),
            .ik => |ik| applyIk(skeleton, ik, mixes, target, pose.locals, worlds),
        }
        skeleton.computeWorldsFrom(pose.locals, worlds, constraint.first_moved);
    }
}

fn applyTransform(skeleton: *const Skeleton, transform: Skeleton.Constraint.Transform, mixes: Skeleton.Mixes, locals: []Skeleton.Local, worlds: []const math.Mat4f) void {
    if (mixes.rotate == 0 and mixes.translate == 0 and mixes.scale == 0 and mixes.shear == 0) return;
    switch (transform.space) {
        .local => easeToward(&locals[transform.bone], locals[transform.target], transform.offset, mixes),
        .world => {
            const parent_inverse = Skeleton.invertAffine(findParentWorld(skeleton, worlds, transform.bone)) orelse return;
            var placed = decompose(worlds[transform.bone], 0);
            easeToward(&placed, decompose(worlds[transform.target], 0), transform.offset, mixes);
            const local = &locals[transform.bone];
            local.* = decompose(math.Matrix.mulMat(parent_inverse, placed.mat4()), local.shear_x);
        },
    }
}

/// Each channel of `bone` eased toward `target`'s plus `offset`'s by its mix, a turn the short way round:
/// position, rotation, scale and the y axis's shear; the x axis's shear is left as it is.
fn easeToward(bone: *Skeleton.Local, target: Skeleton.Local, offset: asset.Rig.Constraint.Offset, mixes: Skeleton.Mixes) void {
    bone.rotation += mixes.rotate * wrapDegrees(target.rotation + offset.rotation - bone.rotation);
    bone.x += mixes.translate * (target.x + offset.x - bone.x);
    bone.y += mixes.translate * (target.y + offset.y - bone.y);
    bone.scale_x += mixes.scale * (target.scale_x + offset.scale_x - bone.scale_x);
    bone.scale_y += mixes.scale * (target.scale_y + offset.scale_y - bone.scale_y);
    bone.shear_y += mixes.shear * wrapDegrees(target.shear_y + offset.shear_y - bone.shear_y);
}

/// The transform whose matrix (`Skeleton.Local.mat4`) is `matrix`, its x axis's shear `shear_x`: the
/// rotation what is left of the x axis's turn, the scales the axes' lengths — the y axis's negative when
/// the matrix mirrors — and the y axis's shear its turn past a quarter beyond the rotation.
fn decompose(matrix: math.Mat4f, shear_x: f32) Skeleton.Local {
    const x_axis = matrix[0];
    const y_axis = matrix[1];
    const determinant = x_axis[0] * y_axis[1] - x_axis[1] * y_axis[0];
    const y_length = @sqrt(y_axis[0] * y_axis[0] + y_axis[1] * y_axis[1]);
    const scale_y = if (determinant < 0) -y_length else y_length;
    const rotation = std.math.radiansToDegrees(std.math.atan2(x_axis[1], x_axis[0])) - shear_x;
    const y_turn = if (scale_y == 0) rotation + 90 else std.math.radiansToDegrees(std.math.atan2(y_axis[1] / scale_y, y_axis[0] / scale_y));
    return .{
        .x = matrix[3][0],
        .y = matrix[3][1],
        .rotation = rotation,
        .scale_x = @sqrt(x_axis[0] * x_axis[0] + x_axis[1] * x_axis[1]),
        .scale_y = scale_y,
        .shear_x = shear_x,
        .shear_y = wrapDegrees(y_turn - rotation - 90),
    };
}

fn applyIk(skeleton: *const Skeleton, ik: Skeleton.Constraint.Ik, mixes: Skeleton.Mixes, game_target: ?math.Vec2f, locals: []Skeleton.Local, worlds: []const math.Mat4f) void {
    if (mixes.mix == 0) return;
    const target = game_target orelse findOrigin(worlds[ik.target orelse return]);
    const child = ik.child orelse {
        const local = &locals[ik.parent];
        const aim = findAim(skeleton, ik.parent, findParentWorld(skeleton, worlds, ik.parent), local.*, findOrigin(worlds[ik.parent]), target) orelse return;
        local.rotation += mixes.mix * wrapDegrees(aim - local.rotation);
        return;
    };
    bendChain(skeleton, ik, child, mixes, target, locals, worlds);
}

/// A two-bone chain bent so its end reaches `target`.
fn bendChain(skeleton: *const Skeleton, ik: Skeleton.Constraint.Ik, child: u16, mixes: Skeleton.Mixes, target: math.Vec2f, locals: []Skeleton.Local, worlds: []const math.Mat4f) void {
    const parent = ik.parent;
    const start = findOrigin(worlds[parent]);
    const joint = findOrigin(worlds[child]);
    const to_joint: math.Vec2f = .{ .x = joint.x - start.x, .y = joint.y - start.y };
    const to_target: math.Vec2f = .{ .x = target.x - start.x, .y = target.y - start.y };
    const upper = measureLength(to_joint);
    const lower = measureLength(.{ .x = worlds[child][0][0], .y = worlds[child][0][1] }) * skeleton.rig.bones[child].length;
    const distance = measureLength(to_target);
    if (distance == 0) return;
    const reach = upper + lower;

    // How far from the start the chain's end is put, and how much the parent stretches to put it there.
    var stretch: f32 = 1;
    var reached_distance = distance;
    if (ik.stretch) {
        if (distance > reach and reach > 0) {
            stretch = distance / reach;
            reached_distance = reach;
        }
    } else if (ik.softness > 0) reached_distance = soften(distance, reach, @min(ik.softness, reach));
    const direction: math.Vec2f = .{ .x = to_target.x / distance, .y = to_target.y / distance };
    // Stretched, the chain is straight, reaching the target itself.
    const reached: math.Vec2f = if (stretch > 1) target else .{ .x = start.x + direction.x * reached_distance, .y = start.y + direction.y * reached_distance };

    var parent_local = locals[parent];
    const grandparent_world = findParentWorld(skeleton, worlds, parent);
    // A parent of no reach has no joint to place: it is left as posed, and the child turns alone.
    if (upper > 0) {
        // The angle at the start between the line to the end and the line to the joint, by the law of
        // cosines — `reached_distance` is never 0 — out of reach none, and nearer than the bones can fold,
        // all the way round.
        const cosine = (upper * upper + reached_distance * reached_distance - lower * lower) / (2 * upper * reached_distance);
        const turn = std.math.acos(std.math.clamp(cosine, -1, 1));
        const joint_direction = math.rotate(direction, if (mixes.bend == .positive) turn else -turn);
        // The joint's direction from the start keeps its angle to the parent's x axis as the parent turns.
        const joint_off_axis = std.math.atan2(to_joint.y, to_joint.x) - std.math.atan2(worlds[parent][0][1], worlds[parent][0][0]);
        const axis = math.rotate(joint_direction, -joint_off_axis);
        if (findAim(skeleton, parent, grandparent_world, parent_local, start, .{ .x = start.x + axis.x, .y = start.y + axis.y })) |aim| parent_local.rotation = aim;
    }
    parent_local.scale_x *= stretch;
    // The child turned toward the end from where the parent, fully solved, puts it.
    const parent_world = Skeleton.composeInherited(grandparent_world, parent_local.mat4(), skeleton.bones[parent].inherit);
    const child_local = locals[child];
    const child_aim = findAim(skeleton, child, parent_world, child_local, Skeleton.placePoint(parent_world, .{ .x = child_local.x, .y = child_local.y }), reached);

    const mix = mixes.mix;
    locals[parent].rotation += mix * wrapDegrees(parent_local.rotation - locals[parent].rotation);
    locals[parent].scale_x *= (stretch - 1) * mix + 1;
    if (child_aim) |aim| locals[child].rotation += mix * wrapDegrees(aim - child_local.rotation);
}

/// How far from its start a chain reaching `reach` puts its end for a target `distance` away, eased by
/// `softness`, no more than the reach: the distance itself up to `softness` short of the reach, then
/// easing toward the reach, with no kink, which it gets to only at `softness` past it. More than 0 for
/// any distance more than 0.
fn soften(distance: f32, reach: f32, softness: f32) f32 {
    const past = distance - (reach - softness);
    if (past <= 0) return distance;
    const along = @min(1, past / (2 * softness));
    return reach - softness + softness * along * (2 - along);
}

/// The rotation `bone`, posed as `local` under `parent_world` — its parent's matrix in the rig, the
/// identity for a root — takes to turn its x axis from `origin` toward `toward`, both in the rig's
/// space; `null` with no way to: `toward` at `origin`, or what it takes of its parent flattening the
/// plane.
fn findAim(skeleton: *const Skeleton, bone: u16, parent_world: math.Mat4f, local: Skeleton.Local, origin: math.Vec2f, toward: math.Vec2f) ?f32 {
    const x = toward.x - origin.x;
    const y = toward.y - origin.y;
    if (x == 0 and y == 0) return null;
    // The direction in the bone's own frame before it turns: back through what it takes of its parent.
    const inverse = Skeleton.invertAffine(Skeleton.composeInherited(parent_world, identity, skeleton.bones[bone].inherit)) orelse return null;
    const own_x = inverse[0][0] * x + inverse[1][0] * y;
    const own_y = inverse[0][1] * x + inverse[1][1] * y;
    return std.math.radiansToDegrees(std.math.atan2(own_y, own_x)) - local.shear_x;
}

fn findParentWorld(skeleton: *const Skeleton, worlds: []const math.Mat4f, bone: u16) math.Mat4f {
    return if (skeleton.bones[bone].parent) |parent| worlds[parent] else identity;
}

fn findOrigin(world: math.Mat4f) math.Vec2f {
    return .{ .x = world[3][0], .y = world[3][1] };
}

fn measureLength(vector: math.Vec2f) f32 {
    return @sqrt(vector.x * vector.x + vector.y * vector.y);
}

/// `degrees` brought within half a turn of 0, the short way round.
fn wrapDegrees(degrees: f32) f32 {
    return degrees - 360 * @round(degrees / 360);
}

/// A rig of no parts made from `json`, posed at rest, for the tests.
const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    skeleton: Skeleton,
    pose: Pose,
    worlds: []math.Mat4f,

    fn init(fixture: *Fixture, json: []const u8) !void {
        fixture.arena = .init(std.testing.allocator);
        errdefer fixture.arena.deinit();
        const rig = try asset.Rig.parse(fixture.arena.allocator(), json);
        fixture.skeleton = try Skeleton.init(std.testing.allocator, &rig, &.{}, null);
        errdefer fixture.skeleton.deinit();
        fixture.pose = try Pose.init(std.testing.allocator, &fixture.skeleton);
        fixture.worlds = try fixture.arena.allocator().alloc(math.Mat4f, fixture.skeleton.bones.len);
    }

    fn deinit(fixture: *Fixture) void {
        fixture.pose.deinit(std.testing.allocator);
        fixture.skeleton.deinit();
        fixture.arena.deinit();
    }

    /// Back to rest, then every constraint applied, each ik constraint reaching for its bone.
    fn applyAtRest(fixture: *Fixture) void {
        fixture.pose.reset(&fixture.skeleton);
        var targets: [8]?math.Vec2f = @splat(null);
        apply(&fixture.skeleton, &fixture.pose, targets[0..fixture.skeleton.constraints.len], fixture.worlds);
    }

    /// Back to rest, then every constraint applied, the first reaching for `target`.
    fn applyReaching(fixture: *Fixture, target: math.Vec2f) void {
        fixture.pose.reset(&fixture.skeleton);
        var targets: [8]?math.Vec2f = @splat(null);
        targets[0] = target;
        apply(&fixture.skeleton, &fixture.pose, targets[0..fixture.skeleton.constraints.len], fixture.worlds);
    }

    /// Where `bone` starts, in the rig.
    fn findStart(fixture: *const Fixture, bone: u16) math.Vec2f {
        return findOrigin(fixture.worlds[bone]);
    }
};

/// The constraint rig's bones (`Skeleton.testing.constraint_rig_json`).
const bones = struct {
    const upper = 1;
    const lower = 2;
    const hand = 3;
    const cap = 5;
};

fn expectVec(expected: [2]f32, actual: math.Vec2f) !void {
    try std.testing.expectApproxEqAbs(expected[0], actual.x, 1e-4);
    try std.testing.expectApproxEqAbs(expected[1], actual.y, 1e-4);
}

fn expectAngle(expected: f32, actual: f32) !void {
    try std.testing.expectApproxEqAbs(@as(f32, 0), wrapDegrees(expected - actual), 1e-3);
}

/// The direction of a bone's x axis in the rig, in degrees.
fn findAxisAngle(world: math.Mat4f) f32 {
    return std.math.radiansToDegrees(std.math.atan2(world[0][1], world[0][0]));
}

test "a local transform constraint eases each channel toward its target's plus the offset, a turn the short way round" {
    var fixture: Fixture = undefined;
    try fixture.init(
        \\{"format": "egg9.rig", "version": 3, "bones": [{"name": "root"},
        \\  {"name": "follower", "parent": "root", "rotation": -170, "shear_x": 5},
        \\  {"name": "leader", "parent": "root", "x": 4, "y": 2, "rotation": 170, "scale_x": 3, "scale_y": 2, "shear_y": 10}],
        \\ "constraints": [{"name": "follow", "transform": {"bone": "follower", "target": "leader", "rotate": 0.5, "translate": 1, "scale": 0.5, "shear": 1,
        \\   "offset": {"x": 2, "y": -1, "scale_y": 1, "shear_y": 5}}}]}
    );
    defer fixture.deinit();
    fixture.applyAtRest();
    const follower = fixture.pose.locals[1];
    // From -170 to 170 is 20 back through 180, not 340 forward: half of it, -180.
    try expectAngle(-180, follower.rotation);
    // Moved all the way to the leader's (4, 2) plus (2, -1).
    try std.testing.expectApproxEqAbs(@as(f32, 6), follower.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 1), follower.y, 1e-5);
    // Half way from 1 to the leader's 3, and from 1 to its 2 plus 1.
    try std.testing.expectApproxEqAbs(@as(f32, 2), follower.scale_x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 2), follower.scale_y, 1e-5);
    // The y axis's shear all the way to 10 plus 5; the x axis's left alone.
    try std.testing.expectApproxEqAbs(@as(f32, 15), follower.shear_y, 1e-4);
    try std.testing.expectEqual(@as(f32, 5), follower.shear_x);
    // Placed again where it moved.
    try expectVec(.{ 6, 1 }, fixture.findStart(1));
}

test "a world transform constraint lands a bone under a turned parent at its target's rotation and between their places" {
    const json =
        \\{"format": "egg9.rig", "version": 3, "bones": [{"name": "root"},
        \\  {"name": "turned", "parent": "root", "rotation": 90},
        \\  {"name": "follower", "parent": "turned", "x": 10, "shear_x": 10},
        \\  {"name": "goal", "parent": "root", "x": 20, "y": 5, "rotation": 30, "scale_x": 2}],
        \\ "constraints": [{"name": "follow", "transform": {"bone": "follower", "target": "goal", "space": "world", "rotate": 1, "translate": 0.5, "scale": 0.5}}]}
    ;
    var fixture: Fixture = undefined;
    try fixture.init(json);
    defer fixture.deinit();
    fixture.applyAtRest();
    // The follower rests at (0, 10), its x axis turned 100 with its parent's 90 and its own shear of 10;
    // the goal at (20, 5) turned 30, twice as long. In the rig: its x axis turned to 30, half way to
    // (10, 7.5), half way from 1 to 2 long.
    try expectVec(.{ 10, 7.5 }, fixture.findStart(2));
    try expectAngle(30, findAxisAngle(fixture.worlds[2]));
    try std.testing.expectApproxEqAbs(@as(f32, 1.5), @sqrt(fixture.worlds[2][0][0] * fixture.worlds[2][0][0] + fixture.worlds[2][0][1] * fixture.worlds[2][0][1]), 1e-4);
    // Relative to its parent, turned 90 at the origin: (10, 7.5) turned back a quarter is (7.5, -10), and
    // 30 is -60 past the parent's 90 — its own shear of 10 kept, so a rotation of -70. Its y axis, turned
    // 100 past its x axis in the rig as at rest (the shear eased not at all), is so still: no shear of its own.
    const follower = fixture.pose.locals[2];
    try std.testing.expectApproxEqAbs(@as(f32, 7.5), follower.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, -10), follower.y, 1e-4);
    try expectAngle(-70, follower.rotation);
    try std.testing.expectEqual(@as(f32, 10), follower.shear_x);
    try std.testing.expectApproxEqAbs(@as(f32, 1.5), follower.scale_x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 1), follower.scale_y, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 0), follower.shear_y, 1e-3);

    // Under a parent scaled to nothing it cannot be placed anywhere: left as it was.
    var flat: Fixture = undefined;
    try flat.init(try std.mem.replaceOwned(u8, fixture.arena.allocator(), json, "\"rotation\": 90},", "\"rotation\": 90, \"scale_x\": 0, \"scale_y\": 0},"));
    defer flat.deinit();
    flat.applyAtRest();
    try std.testing.expectEqual(flat.skeleton.bones[2].rest, flat.pose.locals[2]);
}

test "a transform taken apart makes the matrix it was taken from, mirrored and sheared" {
    const given: Skeleton.Local = .{ .x = 3, .y = -2, .rotation = 40, .scale_x = 2, .scale_y = -0.5, .shear_x = 7, .shear_y = 12 };
    const taken = decompose(given.mat4(), 7);
    try std.testing.expectApproxEqAbs(given.x, taken.x, 1e-5);
    try std.testing.expectApproxEqAbs(given.y, taken.y, 1e-5);
    try expectAngle(given.rotation, taken.rotation);
    try std.testing.expectApproxEqAbs(given.scale_x, taken.scale_x, 1e-5);
    try std.testing.expectApproxEqAbs(given.scale_y, taken.scale_y, 1e-5);
    try expectAngle(given.shear_y, taken.shear_y);
    // With no shear of the x axis said, its turn is all rotation: 47.
    try expectAngle(47, decompose(given.mat4(), 0).rotation);
}

test "a one-bone ik constraint points its bone at its target under a turned parent, by its mix" {
    var fixture: Fixture = undefined;
    try fixture.init(
        \\{"format": "egg9.rig", "version": 3, "bones": [{"name": "root", "rotation": 90},
        \\  {"name": "arm", "parent": "root", "x": 10, "length": 5}, {"name": "goal", "x": 10, "y": 10}],
        \\ "constraints": [{"name": "aim", "ik": {"bones": ["arm"], "target": "goal"}}]}
    );
    defer fixture.deinit();
    fixture.applyAtRest();
    // The arm starts at (0, 10) under the root's quarter turn; the goal is straight right of it, which is
    // a quarter back from the root's x axis.
    try expectAngle(-90, fixture.pose.locals[1].rotation);
    try expectAngle(0, findAxisAngle(fixture.worlds[1]));
    // At half its mix, half of the way.
    fixture.pose.reset(&fixture.skeleton);
    fixture.pose.mixes[0].mix = 0.5;
    var targets: [1]?math.Vec2f = .{null};
    apply(&fixture.skeleton, &fixture.pose, &targets, fixture.worlds);
    try expectAngle(-45, fixture.pose.locals[1].rotation);
}

test "a two-bone ik constraint reaches a reachable target exactly, bent either way" {
    var fixture: Fixture = undefined;
    try fixture.init(Skeleton.testing.constraint_rig_json);
    defer fixture.deinit();
    // The goal at (10, 10), √200 from the start; bones of 10 and 10. By the law of cosines the angle at
    // the start is acos((100 + 200 - 100) / (2·10·√200)) = acos(1/√2) = 45, either side of the line to
    // the goal at 45: bent counterclockwise the joint is at 90, (0, 10), the lower bone pointing right.
    fixture.applyAtRest();
    try expectAngle(90, fixture.pose.locals[bones.upper].rotation);
    try expectAngle(-90, fixture.pose.locals[bones.lower].rotation);
    try expectVec(.{ 0, 10 }, fixture.findStart(bones.lower));
    try expectVec(.{ 10, 10 }, fixture.findStart(bones.hand));
    // Bent clockwise, its mirror: the joint at 0, (10, 0), the lower bone pointing up.
    fixture.pose.reset(&fixture.skeleton);
    fixture.pose.mixes[0].bend = .negative;
    var targets: [2]?math.Vec2f = .{ null, null };
    apply(&fixture.skeleton, &fixture.pose, &targets, fixture.worlds);
    try expectAngle(0, fixture.pose.locals[bones.upper].rotation);
    try expectAngle(90, fixture.pose.locals[bones.lower].rotation);
    try expectVec(.{ 10, 0 }, fixture.findStart(bones.lower));
    try expectVec(.{ 10, 10 }, fixture.findStart(bones.hand));
    // At half its mix, each bone half way from rest: 45 and -45.
    fixture.pose.reset(&fixture.skeleton);
    fixture.pose.mixes[0].mix = 0.5;
    apply(&fixture.skeleton, &fixture.pose, &targets, fixture.worlds);
    try expectAngle(45, fixture.pose.locals[bones.upper].rotation);
    try expectAngle(-45, fixture.pose.locals[bones.lower].rotation);
}

test "out of reach a chain points straight at its target, or stretches along its bones to reach it" {
    var fixture: Fixture = undefined;
    try fixture.init(Skeleton.testing.constraint_rig_json);
    defer fixture.deinit();
    // 30 straight up, past the chain's 20: both bones up, the hand at (0, 20).
    fixture.applyReaching(.{ .x = 0, .y = 30 });
    try expectAngle(90, fixture.pose.locals[bones.upper].rotation);
    try expectAngle(0, fixture.pose.locals[bones.lower].rotation);
    try expectVec(.{ 0, 20 }, fixture.findStart(bones.hand));

    var stretching: Fixture = undefined;
    try stretching.init(try std.mem.replaceOwned(u8, fixture.arena.allocator(), Skeleton.testing.constraint_rig_json, "\"target\": \"goal\"}", "\"target\": \"goal\", \"stretch\": true}"));
    defer stretching.deinit();
    // Stretched by 30 / 20 along the upper bone, which stretches the lower with it: the hand at the target.
    stretching.applyReaching(.{ .x = 0, .y = 30 });
    try expectAngle(90, stretching.pose.locals[bones.upper].rotation);
    try std.testing.expectApproxEqAbs(@as(f32, 1.5), stretching.pose.locals[bones.upper].scale_x, 1e-5);
    try expectVec(.{ 0, 15 }, stretching.findStart(bones.lower));
    try expectVec(.{ 0, 30 }, stretching.findStart(bones.hand));
    // In reach it does not stretch.
    stretching.applyAtRest();
    try std.testing.expectEqual(@as(f32, 1), stretching.pose.locals[bones.upper].scale_x);
    try expectVec(.{ 10, 10 }, stretching.findStart(bones.hand));
}

test "a soft chain eases toward straight from its softness short of its reach, never straight before it, and continuously" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var fixture: Fixture = undefined;
    try fixture.init(try std.mem.replaceOwned(u8, arena.allocator(), Skeleton.testing.constraint_rig_json, "\"target\": \"goal\"}", "\"target\": \"goal\", \"softness\": 4}"));
    defer fixture.deinit();
    // A reach of 20 and a softness of 4: up to 16 the hand is at the target.
    fixture.applyReaching(.{ .x = 0, .y = 16 });
    try expectVec(.{ 0, 16 }, fixture.findStart(bones.hand));
    // At the reach, 20, 4 past 16: half way through the ease's 8, the hand at 16 + 4·½·(2 - ½) = 19, the
    // chain still bent.
    fixture.applyReaching(.{ .x = 0, .y = 20 });
    try expectVec(.{ 0, 19 }, fixture.findStart(bones.hand));
    try std.testing.expect(@abs(fixture.pose.locals[bones.lower].rotation) > 1);
    // At the reach plus the softness, 24, straight: the hand at 20.
    fixture.applyReaching(.{ .x = 0, .y = 24 });
    try expectVec(.{ 0, 20 }, fixture.findStart(bones.hand));
    try expectAngle(0, fixture.pose.locals[bones.lower].rotation);
    // Between, the hand moves out as the target does, short of the reach before 24, with no jump.
    var last: f32 = 0;
    var distance: f32 = 14;
    while (distance <= 26) : (distance += 0.125) {
        fixture.applyReaching(.{ .x = 0, .y = distance });
        const reached = fixture.findStart(bones.hand).y;
        try std.testing.expect(reached > last or distance > 24);
        if (distance < 24) try std.testing.expect(reached < 20);
        if (last != 0) try std.testing.expect(reached - last <= 0.125 + 1e-4);
        last = reached;
    }
}

test "a chain whose child is off its parent's axis turns the parent so the child lands on the joint" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    // The lower bone at (6, 8) on the upper: 10 from its start, 53.13° off its x axis.
    var fixture: Fixture = undefined;
    try fixture.init(try std.mem.replaceOwned(u8, arena.allocator(), Skeleton.testing.constraint_rig_json, "\"parent\": \"upper\", \"x\": 10,", "\"parent\": \"upper\", \"x\": 6, \"y\": 8,"));
    defer fixture.deinit();
    // Reaches of 10 and 10 as before, so the joint at (0, 10) for the goal at (10, 10): the upper's x axis
    // 53.13° short of 90.
    fixture.applyAtRest();
    try expectVec(.{ 0, 10 }, fixture.findStart(bones.lower));
    try expectVec(.{ 10, 10 }, fixture.findStart(bones.hand));
    try expectAngle(90 - std.math.radiansToDegrees(std.math.atan2(@as(f32, 8), 6)), fixture.pose.locals[bones.upper].rotation);
}

test "a chain of no reach, a bone of no length and a target at the start move nothing to NaN" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    // The lower bone at the upper's start, of no length.
    const json = try std.mem.replaceOwned(u8, arena.allocator(), Skeleton.testing.constraint_rig_json, "\"parent\": \"upper\", \"x\": 10, \"length\": 10", "\"parent\": \"upper\", \"length\": 0");
    var fixture: Fixture = undefined;
    try fixture.init(json);
    defer fixture.deinit();
    for ([_]math.Vec2f{ .{ .x = 5, .y = 5 }, .{ .x = 0, .y = 0 } }) |target| {
        fixture.applyReaching(target);
        for (fixture.pose.locals) |local| inline for (@typeInfo(Skeleton.Local).@"struct".field_names) |name| try std.testing.expect(std.math.isFinite(@field(local, name)));
        for (fixture.worlds) |world| for (world) |column| for (@as([4]f32, column)) |value| try std.testing.expect(std.math.isFinite(value));
    }
    // A lower bone of no length at the upper's end: the upper points its end at the target, 5 up.
    var short: Fixture = undefined;
    try short.init(try std.mem.replaceOwned(u8, arena.allocator(), Skeleton.testing.constraint_rig_json, "\"x\": 10, \"length\": 10}", "\"x\": 10, \"length\": 0}"));
    defer short.deinit();
    short.applyReaching(.{ .x = 0, .y = 5 });
    try expectAngle(90, short.pose.locals[bones.upper].rotation);
    for (short.pose.locals) |local| try std.testing.expect(std.math.isFinite(local.rotation));
    // A softness past the reach eases from the start, as one of the reach does: a target 1 away is
    // 1/40 through the ease's 40, the end at 20·(1/40)·(2 - 1/40) = 0.9875 — ahead of the start, not
    // behind it.
    var soft: Fixture = undefined;
    try soft.init(try std.mem.replaceOwned(u8, arena.allocator(), Skeleton.testing.constraint_rig_json, "\"target\": \"goal\"}", "\"target\": \"goal\", \"softness\": 100}"));
    defer soft.deinit();
    soft.applyReaching(.{ .x = 0, .y = 1 });
    try expectVec(.{ 0, 0.9875 }, soft.findStart(bones.hand));
}

test "constraints apply in order, each reading the bones as the ones before it left them" {
    var fixture: Fixture = undefined;
    try fixture.init(Skeleton.testing.constraint_rig_json);
    defer fixture.deinit();
    // The chain bent clockwise points its lower bone up; the cap, eased all the way toward the lower bone's
    // turn in the rig plus its offset of 5, turns to 95 — where it would be 5 had it read the rest.
    fixture.pose.reset(&fixture.skeleton);
    fixture.pose.mixes[0].bend = .negative;
    fixture.pose.mixes[1].rotate = 1;
    var targets: [2]?math.Vec2f = .{ null, null };
    apply(&fixture.skeleton, &fixture.pose, &targets, fixture.worlds);
    try expectAngle(95, fixture.pose.locals[bones.cap].rotation);
    try expectAngle(95, findAxisAngle(fixture.worlds[bones.cap]));
}
