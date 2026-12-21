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
//! child so the child's end — its length along it — reaches the target, solved in the parent's inherited
//! frame (`bendChain`), the joint to the left of the line to the target in the rig for a positive bend.
//! Past the chain's reach it points straight at the target, or the parent stretches along its x axis to
//! reach it (`stretch`); a softness eases the chain toward straight from that far short of its reach
//! (`soften`), at most the reach. Nearer than the chain reaches at the bend it was posed with, it may
//! keep that bend and shorten both bones alike to land on the target (`compress`, `compressChild`). One
//! bone stretches and compresses by its x scale. Each bone's rotation, a stretch and a compression are
//! eased by the mix from where they were posed.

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
            local.* = decomposeNear(math.Matrix.mulMat(parent_inverse, placed.mat4()), local.*);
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

/// The transform whose matrix is `matrix`, taken apart nearest `local`, the bone's own transform: its x
/// axis's shear kept; a mirrored bone keeping its negative x scale, as the clips and constraints after
/// it read it, rather than turning half round with its y scale negated; and its rotation keeping on
/// from where it was.
fn decomposeNear(matrix: math.Mat4f, local: Skeleton.Local) Skeleton.Local {
    var next = decompose(matrix, local.shear_x);
    if ((next.scale_x < 0) != (local.scale_x < 0)) {
        next.scale_x = -next.scale_x;
        next.scale_y = -next.scale_y;
        next.rotation += 180;
    }
    next.rotation = local.rotation + wrapDegrees(next.rotation - local.rotation);
    return next;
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
        const parent_world = findParentWorld(skeleton, worlds, ik.parent);
        const origin = findOrigin(worlds[ik.parent]);
        const aim = findAim(skeleton, ik.parent, parent_world, local.*, origin, target) orelse return;
        const scale = findBoneScale(skeleton, ik, parent_world, local.*, origin, target);
        local.rotation += mixes.mix * wrapDegrees(aim - local.rotation);
        local.scale_x *= (scale - 1) * mixes.mix + 1;
        return;
    };
    bendChain(skeleton, ik, child, mixes, target, locals, worlds);
}

/// How much one bone, posed as `local` under `parent_world` from `origin`, scales its x axis so its end
/// lands on `target` once aimed at it: in the frame it inherits, where its end is its length times its
/// x scale along its turned x axis — 1 when it does not stretch to a target past its end or compress to
/// one before it, or has no length.
fn findBoneScale(skeleton: *const Skeleton, ik: Skeleton.Constraint.Ik, parent_world: math.Mat4f, local: Skeleton.Local, origin: math.Vec2f, target: math.Vec2f) f32 {
    if (!ik.stretch and !ik.compress) return 1;
    const inverse = Skeleton.invertAffine(Skeleton.composeInherited(parent_world, identity, skeleton.bones[ik.parent].inherit)) orelse return 1;
    const distance = measureLength(applyLinear(inverse, .{ .x = target.x - origin.x, .y = target.y - origin.y }));
    const reach = @abs(local.scale_x) * skeleton.rig.bones[ik.parent].length;
    if (reach == 0) return 1;
    const scale = distance / reach;
    if ((scale > 1 and !ik.stretch) or (scale < 1 and !ik.compress)) return 1;
    return scale;
}

/// A two-bone chain bent so its end reaches `target`, solved in its parent's inherited frame — what the
/// parent takes of its own parent, which nothing in the chain changes — where the parent's turn moves
/// the chain rigidly: its end at `R(parent) · M · (child offset + R(child) · child's reach)`, `M` the
/// parent's own scale and shear. Under a parent scaled the same both ways the reach is a circle and the
/// law of cosines answers it; under one squashed or sheared it is an ellipse, so the child's turn is
/// found as the reach equal to the distance — bracketed by sampling the turn, refined by halving — and
/// the parent's turn then lays that reach along the line to the target. A negative scale is in `M` and
/// the child's reach like any other, so a mirrored bone bends the right way. A compressing chain nearer
/// than its posed reach keeps its posed bend, the end scaled onto the target by one factor, which the
/// parent's x scale and the child's transform carry (`compressChild`).
fn bendChain(skeleton: *const Skeleton, ik: Skeleton.Constraint.Ik, child: u16, mixes: Skeleton.Mixes, target: math.Vec2f, locals: []Skeleton.Local, worlds: []const math.Mat4f) void {
    const parent = ik.parent;
    const start = findOrigin(worlds[parent]);
    const inherited = Skeleton.composeInherited(findParentWorld(skeleton, worlds, parent), identity, skeleton.bones[parent].inherit);
    const frame_inverse = Skeleton.invertAffine(inherited) orelse return;
    // The target from the chain's start, in the inherited frame.
    const to_target = applyLinear(frame_inverse, .{ .x = target.x - start.x, .y = target.y - start.y });
    const distance: f64 = measureLength(to_target);
    if (distance == 0) return;

    const parent_local = locals[parent];
    const child_local = locals[child];
    const length: f64 = skeleton.rig.bones[child].length;
    const child_shear = std.math.degreesToRadians(@as(f64, child_local.shear_x));
    var chain: Chain = .{
        .scale = .{ parent_local.scale_x, parent_local.shear_x, parent_local.scale_y, parent_local.shear_y },
        .offset = .{ child_local.x, child_local.y },
        .reach = .{ @cos(child_shear) * child_local.scale_x * length, @sin(child_shear) * child_local.scale_x * length },
    };

    // The child's turn, in radians, and how much the parent stretches along its x axis.
    var stretch: f64 = 1;
    var bend: f64 = std.math.degreesToRadians(@as(f64, child_local.rotation));
    const posed_bend = bend;
    const extent = chain.findExtent();
    // A softness eases the end toward the farthest reach from that far short of it (`soften`), which it
    // gets to only that far past; a stretching chain is not soft (`asset.Rig.Constraint.Ik`).
    const reached: f64 = if (!ik.stretch and ik.softness > 0 and extent.most > 0)
        soften(@floatCast(distance), @floatCast(extent.most), @min(ik.softness, @as(f32, @floatCast(extent.most))))
    else
        distance;
    // How much a compressing chain shortens: the end at its posed bend drawn onto what is reached.
    var compress: f64 = 1;
    const posed_reach = chain.findDistance(posed_bend);
    if (ik.compress and reached < posed_reach) {
        compress = reached / posed_reach;
    } else if (reached >= extent.most) {
        if (ik.stretch and extent.most > 0) {
            stretch = chain.findStretch(distance);
            chain.stretch = stretch;
            bend = chain.findExtent().most_at;
        } else bend = extent.most_at;
    } else if (reached <= extent.least) {
        bend = extent.least_at;
    } else if (chain.findBend(reached, inherited, to_target, mixes.bend)) |found| {
        bend = found;
    }
    // The parent turns the chain's end, at this bend, onto the line to the target.
    const end = chain.findEnd(bend);
    if (end[0] == 0 and end[1] == 0) return;
    const turn = std.math.atan2(@as(f64, to_target.y), @as(f64, to_target.x)) - std.math.atan2(end[1], end[0]);

    const mix = mixes.mix;
    const turn_degrees: f32 = @floatCast(std.math.radiansToDegrees(turn));
    const bend_degrees: f32 = @floatCast(std.math.radiansToDegrees(bend));
    locals[parent].rotation += mix * wrapDegrees(turn_degrees - parent_local.rotation);
    locals[parent].scale_x *= (@as(f32, @floatCast(stretch * compress)) - 1) * mix + 1;
    locals[child].rotation += mix * wrapDegrees(bend_degrees - child_local.rotation);
    if (compress != 1) locals[child] = compressChild(locals[child], (@as(f32, @floatCast(compress)) - 1) * mix + 1);
}

/// The child's transform once its parent's x scale is multiplied by `factor`, drawn as the child was
/// with its offset and its own length both `factor` as long and nothing turned: the parent's scale is
/// its matrix times `D = diag(factor, 1)` on the right, so the child's linear part becomes `D⁻¹ L D` —
/// its x axis scaled, then the parent's stretch undone — and its offset `D⁻¹ · factor · offset`, its y
/// `factor` as far. Its y axis, across the bone, is then as long in the rig as it was.
fn compressChild(local: Skeleton.Local, factor: f32) Skeleton.Local {
    var matrix = local.mat4();
    matrix[0][1] *= factor;
    matrix[1][0] /= factor;
    matrix[3][1] *= factor;
    return decomposeNear(matrix, local);
}

/// A two-bone chain in its parent's inherited frame, before the parent turns — in `f64`: near the
/// chain's full reach its distance barely changes with its bend, which `f32` cannot tell apart.
const Chain = struct {
    const Vec = [2]f64;

    /// The parent's own scale and shear: scale_x, shear_x, scale_y, shear_y in degrees.
    scale: [4]f32,
    /// Where the child starts, in the parent's frame.
    offset: Vec,
    /// The child's reach along its x axis before it turns: its length, scaled and sheared.
    reach: Vec,
    /// How much the parent's scale_x is stretched.
    stretch: f64 = 1,

    /// The parent's own scale and shear applied to `vector`: its x axis by `scale_x`, turned by `shear_x`,
    /// its y axis by `scale_y`, turned a quarter and `shear_y`, as `Skeleton.Local.mat4` places them.
    fn scaleBy(chain: Chain, vector: Vec) Vec {
        const x_turn = std.math.degreesToRadians(@as(f64, chain.scale[1]));
        const y_turn = std.math.degreesToRadians(90 + @as(f64, chain.scale[3]));
        const x_scale = @as(f64, chain.scale[0]) * chain.stretch;
        const y_scale: f64 = chain.scale[2];
        return .{
            @cos(x_turn) * x_scale * vector[0] + @cos(y_turn) * y_scale * vector[1],
            @sin(x_turn) * x_scale * vector[0] + @sin(y_turn) * y_scale * vector[1],
        };
    }

    /// The child's end from the chain's start with the child turned `bend` radians and the parent not.
    fn findEnd(chain: Chain, bend: f64) Vec {
        const turned: Vec = .{ @cos(bend) * chain.reach[0] - @sin(bend) * chain.reach[1], @sin(bend) * chain.reach[0] + @cos(bend) * chain.reach[1] };
        return chain.scaleBy(.{ chain.offset[0] + turned[0], chain.offset[1] + turned[1] });
    }

    fn findDistance(chain: Chain, bend: f64) f64 {
        const end = chain.findEnd(bend);
        return @sqrt(end[0] * end[0] + end[1] * end[1]);
    }

    const samples = 64;

    /// The farthest and nearest the chain's end gets from its start, and the bends that put it there.
    fn findExtent(chain: Chain) struct { most: f64, most_at: f64, least: f64, least_at: f64 } {
        var most_at: f64 = sampleBend(0);
        var least_at: f64 = most_at;
        var most = chain.findDistance(most_at);
        var least = most;
        for (1..samples) |index| {
            const bend = sampleBend(index);
            const reached = chain.findDistance(bend);
            if (reached > most) {
                most = reached;
                most_at = bend;
            }
            if (reached < least) {
                least = reached;
                least_at = bend;
            }
        }
        most_at = chain.refineExtreme(most_at, 1);
        least_at = chain.refineExtreme(least_at, -1);
        return .{ .most = chain.findDistance(most_at), .most_at = most_at, .least = chain.findDistance(least_at), .least_at = least_at };
    }

    /// The bend near `around` — a sample's — at which the distance is greatest (`sign` 1) or least (−1),
    /// by golden-section search between its neighbouring samples.
    fn refineExtreme(chain: Chain, around: f64, sign: f64) f64 {
        const step = 2 * std.math.pi / @as(f64, samples);
        var low = around - step;
        var high = around + step;
        const ratio: f64 = 0.6180339887498949;
        for (0..80) |_| {
            const a = high - ratio * (high - low);
            const b = low + ratio * (high - low);
            if (sign * chain.findDistance(a) > sign * chain.findDistance(b)) high = b else low = a;
        }
        return (low + high) / 2;
    }

    /// The parent's stretch at which the chain, straight, reaches `distance`: found by halving, as the
    /// farthest reach grows with the stretch.
    fn findStretch(chain: Chain, distance: f64) f64 {
        var low: f64 = 1;
        var high: f64 = 2;
        var probe = chain;
        while (high < 1e4) : (high *= 2) {
            probe.stretch = high;
            if (probe.findExtent().most >= distance) break;
        }
        for (0..60) |_| {
            probe.stretch = (low + high) / 2;
            if (probe.findExtent().most >= distance) high = probe.stretch else low = probe.stretch;
        }
        return high;
    }

    /// A bend that puts the chain's end `distance` from its start with the joint on the side of the line
    /// to the target that `side` says — counterclockwise of it in the rig for `positive`, through the
    /// inherited frame `inherited`, which may mirror. `null` when no bend reaches it.
    fn findBend(chain: Chain, distance: f64, inherited: math.Mat4f, to_target: math.Vec2f, side: asset.Rig.Constraint.Bend) ?f64 {
        var fallback: ?f64 = null;
        var previous_bend = sampleBend(0);
        var previous = chain.findDistance(previous_bend) - distance;
        for (1..samples + 1) |index| {
            const bend = sampleBend(index);
            const here = chain.findDistance(bend) - distance;
            if ((previous <= 0) != (here <= 0)) {
                var low = previous_bend;
                var high = bend;
                for (0..60) |_| {
                    const middle = (low + high) / 2;
                    if ((chain.findDistance(middle) - distance <= 0) == (previous <= 0)) low = middle else high = middle;
                }
                const found = (low + high) / 2;
                if (chain.isOnSide(found, inherited, to_target, side)) return found;
                if (fallback == null) fallback = found;
            }
            previous_bend = bend;
            previous = here;
        }
        return fallback;
    }

    /// Whether, bent `bend` and turned onto the line to the target, the chain's joint is on `side` of
    /// that line in the rig.
    fn isOnSide(chain: Chain, bend: f64, inherited: math.Mat4f, to_target: math.Vec2f, side: asset.Rig.Constraint.Bend) bool {
        const end = chain.findEnd(bend);
        const turn = std.math.atan2(@as(f64, to_target.y), @as(f64, to_target.x)) - std.math.atan2(end[1], end[0]);
        const joint = chain.scaleBy(chain.offset);
        const turned: math.Vec2f = .{ .x = @floatCast(@cos(turn) * joint[0] - @sin(turn) * joint[1]), .y = @floatCast(@sin(turn) * joint[0] + @cos(turn) * joint[1]) };
        const in_rig = applyLinear(inherited, turned);
        const line = applyLinear(inherited, to_target);
        const cross = line.x * in_rig.y - line.y * in_rig.x;
        return if (side == .positive) cross > 0 else cross < 0;
    }

    fn sampleBend(index: usize) f64 {
        return -std.math.pi + 2 * std.math.pi * @as(f64, @floatFromInt(index)) / @as(f64, samples);
    }
};

/// `vector` through `matrix`'s linear part.
fn applyLinear(matrix: math.Mat4f, vector: math.Vec2f) math.Vec2f {
    return .{ .x = matrix[0][0] * vector.x + matrix[1][0] * vector.y, .y = matrix[0][1] * vector.x + matrix[1][1] * vector.y };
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
    const aim = std.math.radiansToDegrees(std.math.atan2(own_y, own_x)) - local.shear_x;
    // A negative scale points the x axis the other way from its turn: turned half round, it points on.
    return if (local.scale_x < 0) aim + 180 else aim;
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
    // 80 past its x axis in the rig as at rest — a quarter less its x shear of 10 — is so still, the shear
    // eased not at all: no shear of its y axis.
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

/// The constraint rig with `old` replaced by `new`.
fn initVariant(fixture: *Fixture, arena: std.mem.Allocator, old: []const u8, new: []const u8) !void {
    try initVariantOf(fixture, arena, Skeleton.testing.constraint_rig_json, old, new);
}

/// The rig `json` with `old` replaced by `new`, which must be in it.
fn initVariantOf(fixture: *Fixture, arena: std.mem.Allocator, json: []const u8, old: []const u8, new: []const u8) !void {
    const changed = try std.mem.replaceOwned(u8, arena, json, old, new);
    try std.testing.expect(!std.mem.eql(u8, changed, json));
    try fixture.init(changed);
}

/// Whether the joint at `joint` is counterclockwise of the line from the origin to `target`.
fn isLeftOf(target: math.Vec2f, joint: math.Vec2f) bool {
    return target.x * joint.y - target.y * joint.x > 0;
}

// A chain's reach is not its rest's under a parent or grandparent squashed, sheared or mirrored: the
// child's reach turns with the parent's own scale, and the inherited frame stretches the target. Each
// variant still puts the hand exactly on the target, the joint on the side the bend says in the rig.
test "a chain under a squashed, sheared or mirrored parent or grandparent reaches a reachable target exactly" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const upper = "{\"name\": \"upper\", \"parent\": \"root\", \"length\": 10}";
    const lower = "{\"name\": \"lower\", \"parent\": \"upper\", \"x\": 10, \"length\": 10}";
    const root = "{\"name\": \"root\"}";
    const Variant = struct { old: []const u8, new: []const u8, target: math.Vec2f };
    const variants = [_]Variant{
        // The parent twice as tall: its child's reach doubles as the elbow bends across it.
        .{ .old = upper, .new = "{\"name\": \"upper\", \"parent\": \"root\", \"length\": 10, \"scale_y\": 2}", .target = .{ .x = 10, .y = 10 } },
        .{ .old = upper, .new = "{\"name\": \"upper\", \"parent\": \"root\", \"length\": 10, \"shear_y\": 30}", .target = .{ .x = 10, .y = 10 } },
        .{ .old = upper, .new = "{\"name\": \"upper\", \"parent\": \"root\", \"length\": 10, \"scale_x\": 2}", .target = .{ .x = 5, .y = 20 } },
        // A grandparent squashed: the target as the chain sees it is stretched.
        .{ .old = root, .new = "{\"name\": \"root\", \"scale_y\": 2}", .target = .{ .x = 10, .y = 10 } },
        // Mirrored bones, each in turn, and a mirrored grandparent.
        .{ .old = upper, .new = "{\"name\": \"upper\", \"parent\": \"root\", \"length\": 10, \"scale_x\": -1}", .target = .{ .x = 10, .y = 10 } },
        .{ .old = lower, .new = "{\"name\": \"lower\", \"parent\": \"upper\", \"x\": 10, \"length\": 10, \"scale_x\": -1}", .target = .{ .x = 10, .y = 10 } },
        .{ .old = root, .new = "{\"name\": \"root\", \"scale_x\": -1}", .target = .{ .x = -10, .y = 10 } },
    };
    for (variants) |variant| {
        var fixture: Fixture = undefined;
        try initVariant(&fixture, arena.allocator(), variant.old, variant.new);
        defer fixture.deinit();
        for ([_]asset.Rig.Constraint.Bend{ .positive, .negative }) |bend| {
            fixture.pose.reset(&fixture.skeleton);
            fixture.pose.mixes[0].bend = bend;
            var targets: [2]?math.Vec2f = .{ variant.target, null };
            apply(&fixture.skeleton, &fixture.pose, &targets, fixture.worlds);
            const hand = fixture.findStart(bones.hand);
            try std.testing.expectApproxEqAbs(variant.target.x, hand.x, 1e-3);
            try std.testing.expectApproxEqAbs(variant.target.y, hand.y, 1e-3);
            try std.testing.expectEqual(bend == .positive, isLeftOf(variant.target, fixture.findStart(bones.lower)));
        }
    }
}

test "a one-bone chain of a mirrored bone points its x axis at the target, not away from it" {
    var fixture: Fixture = undefined;
    try fixture.init(
        \\{"format": "egg9.rig", "version": 3, "bones": [{"name": "root"}, {"name": "arm", "parent": "root", "length": 10, "scale_x": -1}],
        \\ "constraints": [{"name": "aim", "ik": {"bones": ["arm"]}}]}
    );
    defer fixture.deinit();
    fixture.applyReaching(.{ .x = 0, .y = 10 });
    // The arm's x axis, scaled by -1, points straight up at the target.
    const axis = fixture.worlds[1][0];
    try std.testing.expectApproxEqAbs(@as(f32, 0), axis[0], 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 1), axis[1], 1e-5);
}

test "a stretched chain whose child is off its parent's axis still reaches its target" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var stretching: Fixture = undefined;
    const json = try std.mem.replaceOwned(u8, arena.allocator(), Skeleton.testing.constraint_rig_json, "\"parent\": \"upper\", \"x\": 10,", "\"parent\": \"upper\", \"x\": 6, \"y\": 8,");
    try stretching.init(try std.mem.replaceOwned(u8, arena.allocator(), json, "\"target\": \"goal\"}", "\"target\": \"goal\", \"stretch\": true}"));
    defer stretching.deinit();
    // 30 up, past the chain's 20: the parent's x scale grows until the straight chain reaches it.
    stretching.applyReaching(.{ .x = 0, .y = 30 });
    const hand = stretching.findStart(bones.hand);
    try std.testing.expectApproxEqAbs(@as(f32, 0), hand.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 30), hand.y, 1e-3);
    try std.testing.expect(stretching.pose.locals[bones.upper].scale_x > 1);
}

test "a chain whose parent inherits less than its whole parent bends in the frame it inherits" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    // The root twice as large, the upper bone taking no scale of it: the chain keeps its own size.
    var keeping: Fixture = undefined;
    const json = try std.mem.replaceOwned(u8, arena.allocator(), Skeleton.testing.constraint_rig_json, "{\"name\": \"root\"}", "{\"name\": \"root\", \"scale_x\": 2, \"scale_y\": 2}");
    try keeping.init(try std.mem.replaceOwned(u8, arena.allocator(), json, "{\"name\": \"upper\", \"parent\": \"root\", \"length\": 10}", "{\"name\": \"upper\", \"parent\": \"root\", \"length\": 10, \"inherit\": \"no_scale\"}"));
    defer keeping.deinit();
    keeping.applyReaching(.{ .x = 10, .y = 10 });
    // Bones of 10 and 10 reaching (10, 10): the joint at (0, 10), as unscaled.
    try expectVec(.{ 0, 10 }, keeping.findStart(bones.lower));
    try expectVec(.{ 10, 10 }, keeping.findStart(bones.hand));
}

test "a world transform constraint keeps a mirrored bone's negative x scale and its rotation's run" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    // The cap mirrored along its x axis and turned 350: a translation alone eased leaves its matrix's
    // turn and mirror as they were, and must leave its channels as they were too.
    var fixture: Fixture = undefined;
    try initVariant(&fixture, arena.allocator(), "{\"name\": \"cap\", \"parent\": \"root\"}", "{\"name\": \"cap\", \"parent\": \"root\", \"scale_x\": -1, \"rotation\": 350}");
    defer fixture.deinit();
    fixture.pose.reset(&fixture.skeleton);
    fixture.pose.mixes[0].mix = 0;
    fixture.pose.mixes[1].translate = 1;
    var targets: [2]?math.Vec2f = .{ null, null };
    apply(&fixture.skeleton, &fixture.pose, &targets, fixture.worlds);
    const cap = fixture.pose.locals[bones.cap];
    try std.testing.expectApproxEqAbs(@as(f32, -1), cap.scale_x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 1), cap.scale_y, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 350), cap.rotation, 1e-3);
    // Moved onto the lower bone's start, 10 along x.
    try expectVec(.{ 10, 0 }, fixture.findStart(bones.cap));
}

test "a chain whose target is at its start moves nothing" {
    var fixture: Fixture = undefined;
    try fixture.init(Skeleton.testing.constraint_rig_json);
    defer fixture.deinit();
    fixture.applyReaching(.{ .x = 0, .y = 0 });
    try std.testing.expectEqual(fixture.skeleton.bones[bones.upper].rest, fixture.pose.locals[bones.upper]);
    try std.testing.expectEqual(fixture.skeleton.bones[bones.lower].rest, fixture.pose.locals[bones.lower]);
}

test "three constraints apply in order, the last reading what the first two left" {
    var fixture: Fixture = undefined;
    try fixture.init(
        \\{"format": "egg9.rig", "version": 3, "bones": [{"name": "root"}, {"name": "a", "parent": "root"}, {"name": "b", "parent": "root"}, {"name": "c", "parent": "root"}],
        \\ "constraints": [{"name": "first", "transform": {"bone": "a", "target": "root", "rotate": 1, "offset": {"rotation": 30}}},
        \\                 {"name": "second", "transform": {"bone": "b", "target": "a", "rotate": 1, "offset": {"rotation": 30}}},
        \\                 {"name": "third", "transform": {"bone": "c", "target": "b", "rotate": 1, "offset": {"rotation": 30}}}]}
    );
    defer fixture.deinit();
    fixture.applyAtRest();
    // Each takes the one before it plus 30: 30, 60, 90 — the third would be 30 had it read b at rest.
    try expectAngle(30, fixture.pose.locals[1].rotation);
    try expectAngle(60, fixture.pose.locals[2].rotation);
    try expectAngle(90, fixture.pose.locals[3].rotation);
}

/// A rig of one bone of length 10 at the origin with a `tip` at its end, aimed by `options`, under a
/// root as `root` says.
fn initOneBone(fixture: *Fixture, arena: std.mem.Allocator, root: []const u8, options: []const u8) !void {
    try fixture.init(try std.mem.concat(arena, u8, &.{
        "{\"format\": \"egg9.rig\", \"version\": 6, \"bones\": [",                                                                   root,    ", {\"name\": \"arm\", \"parent\": \"root\", \"length\": 10}, ",
        "{\"name\": \"tip\", \"parent\": \"arm\", \"x\": 10}], \"constraints\": [{\"name\": \"aim\", \"ik\": {\"bones\": [\"arm\"]", options, "}}]}",
    }));
}

test "one bone compresses along itself onto a nearer target and stretches onto a farther one, each only when it says" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var both: Fixture = undefined;
    try initOneBone(&both, arena.allocator(), "{\"name\": \"root\"}", ", \"compress\": true, \"stretch\": true");
    defer both.deinit();
    // 6 straight up of a bone of 10: turned a quarter, 6/10 as long, the tip on the target.
    both.applyReaching(.{ .x = 0, .y = 6 });
    try expectAngle(90, both.pose.locals[1].rotation);
    try std.testing.expectApproxEqAbs(@as(f32, 0.6), both.pose.locals[1].scale_x, 1e-5);
    try expectVec(.{ 0, 6 }, both.findStart(2));
    // 15 up: 15/10 as long.
    both.applyReaching(.{ .x = 0, .y = 15 });
    try std.testing.expectApproxEqAbs(@as(f32, 1.5), both.pose.locals[1].scale_x, 1e-5);
    try expectVec(.{ 0, 15 }, both.findStart(2));
    // At half its mix, half way: turned 45, 0.8 as long.
    both.pose.reset(&both.skeleton);
    both.pose.mixes[0].mix = 0.5;
    var targets: [1]?math.Vec2f = .{.{ .x = 0, .y = 6 }};
    apply(&both.skeleton, &both.pose, &targets, both.worlds);
    try expectAngle(45, both.pose.locals[1].rotation);
    try std.testing.expectApproxEqAbs(@as(f32, 0.8), both.pose.locals[1].scale_x, 1e-5);

    // Compressing only: a farther target is pointed at, the bone kept at its length.
    var compressing: Fixture = undefined;
    try initOneBone(&compressing, arena.allocator(), "{\"name\": \"root\"}", ", \"compress\": true");
    defer compressing.deinit();
    compressing.applyReaching(.{ .x = 0, .y = 15 });
    try std.testing.expectEqual(@as(f32, 1), compressing.pose.locals[1].scale_x);
    try expectVec(.{ 0, 10 }, compressing.findStart(2));
    // Stretching only: a nearer one is pointed at, the tip past it.
    var stretching: Fixture = undefined;
    try initOneBone(&stretching, arena.allocator(), "{\"name\": \"root\"}", ", \"stretch\": true");
    defer stretching.deinit();
    stretching.applyReaching(.{ .x = 0, .y = 6 });
    try std.testing.expectEqual(@as(f32, 1), stretching.pose.locals[1].scale_x);
    try expectVec(.{ 0, 10 }, stretching.findStart(2));
}

test "one bone under a squashed, sheared or mirrored parent compresses onto its target exactly" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    // A root twice as tall: the target (2, 6) is (2, 3) in the frame the bone inherits, so √13/10 as
    // long, and that frame carries the tip back to (2, 6). Mirrored, it is (-2, 6), √40/10. Sheared, it
    // lands the same.
    const roots = [_][]const u8{ "{\"name\": \"root\", \"scale_y\": 2}", "{\"name\": \"root\", \"scale_x\": -1}", "{\"name\": \"root\", \"shear_y\": 30}" };
    const scales = [_]?f32{ @sqrt(13.0) / 10.0, @sqrt(40.0) / 10.0, null };
    for (roots, scales) |root, scale| {
        var fixture: Fixture = undefined;
        try initOneBone(&fixture, arena.allocator(), root, ", \"compress\": true");
        defer fixture.deinit();
        fixture.applyReaching(.{ .x = 2, .y = 6 });
        try expectVec(.{ 2, 6 }, fixture.findStart(2));
        if (scale) |expected| try std.testing.expectApproxEqAbs(expected, fixture.pose.locals[1].scale_x, 1e-5);
    }
}

/// The length of a matrix's x or y axis.
fn measureAxis(axis: @Vector(4, f32)) f32 {
    return @sqrt(axis[0] * axis[0] + axis[1] * axis[1]);
}

test "a compressing chain posed straight shortens straight onto a nearer target, by its mix" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var fixture: Fixture = undefined;
    try initVariant(&fixture, arena.allocator(), "\"target\": \"goal\"}", "\"target\": \"goal\", \"compress\": true}");
    defer fixture.deinit();
    // At rest both bones lie along x, 20 long. 12 straight up: turned a quarter, still straight, both
    // 12/20 as long — the joint at 6 and the hand on the target.
    fixture.applyReaching(.{ .x = 0, .y = 12 });
    try expectAngle(90, fixture.pose.locals[bones.upper].rotation);
    try expectAngle(0, fixture.pose.locals[bones.lower].rotation);
    try std.testing.expectApproxEqAbs(@as(f32, 0.6), fixture.pose.locals[bones.upper].scale_x, 1e-5);
    try expectVec(.{ 0, 6 }, fixture.findStart(bones.lower));
    try expectVec(.{ 0, 12 }, fixture.findStart(bones.hand));
    // Each bone as thick as it was.
    try std.testing.expectApproxEqAbs(@as(f32, 1), measureAxis(fixture.worlds[bones.upper][1]), 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 1), measureAxis(fixture.worlds[bones.lower][1]), 1e-5);
    // At half its mix: turned 45, 0.8 as long, still straight.
    fixture.pose.reset(&fixture.skeleton);
    fixture.pose.mixes[0].mix = 0.5;
    var targets: [2]?math.Vec2f = .{ .{ .x = 0, .y = 12 }, null };
    apply(&fixture.skeleton, &fixture.pose, &targets, fixture.worlds);
    try expectAngle(45, fixture.pose.locals[bones.upper].rotation);
    try std.testing.expectApproxEqAbs(@as(f32, 0.8), fixture.pose.locals[bones.upper].scale_x, 1e-5);
    try expectAngle(0, fixture.pose.locals[bones.lower].rotation);
    // Past its posed reach of 20 it does as without: straight at its full length.
    fixture.applyReaching(.{ .x = 0, .y = 30 });
    try std.testing.expectEqual(@as(f32, 1), fixture.pose.locals[bones.upper].scale_x);
    try expectVec(.{ 0, 20 }, fixture.findStart(bones.hand));
}

test "a compressing chain posed bent keeps its angle and shortens both bones alike" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var fixture: Fixture = undefined;
    const json = try std.mem.replaceOwned(u8, arena.allocator(), Skeleton.testing.constraint_rig_json, "\"x\": 10, \"length\": 10},", "\"x\": 10, \"length\": 10, \"rotation\": 90},");
    try initVariantOf(&fixture, arena.allocator(), json, "\"target\": \"goal\"}", "\"target\": \"goal\", \"compress\": true}");
    defer fixture.deinit();
    // Posed bent a quarter, its end at (10, 10), √200 away at 45. A target 10 straight up: shortened by
    // 10/√200 = 1/√2, the chain turned 45 onto it — the joint 10/√2 along 45, at (5, 5), the lower bone
    // still a quarter past the upper, at 135 in the rig, each bone 1/√2 as long and as thick as it was,
    // square to itself.
    fixture.applyReaching(.{ .x = 0, .y = 10 });
    const factor = 1 / @sqrt(@as(f32, 2));
    try expectVec(.{ 5, 5 }, fixture.findStart(bones.lower));
    try expectVec(.{ 0, 10 }, fixture.findStart(bones.hand));
    try expectAngle(45, findAxisAngle(fixture.worlds[bones.upper]));
    try expectAngle(135, findAxisAngle(fixture.worlds[bones.lower]));
    for ([_]u16{ bones.upper, bones.lower }) |bone| {
        const world = fixture.worlds[bone];
        try std.testing.expectApproxEqAbs(factor, measureAxis(world[0]), 1e-5);
        try std.testing.expectApproxEqAbs(@as(f32, 1), measureAxis(world[1]), 1e-5);
        try std.testing.expectApproxEqAbs(@as(f32, 0), world[0][0] * world[1][0] + world[0][1] * world[1][1], 1e-5);
    }
}

test "a chain compressing and stretching lands on every target, posed straight or bent" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const bent = try std.mem.replaceOwned(u8, arena.allocator(), Skeleton.testing.constraint_rig_json, "\"x\": 10, \"length\": 10},", "\"x\": 10, \"length\": 10, \"rotation\": 60},");
    for ([_][]const u8{ Skeleton.testing.constraint_rig_json, bent }) |json| {
        var fixture: Fixture = undefined;
        try initVariantOf(&fixture, arena.allocator(), json, "\"target\": \"goal\"}", "\"target\": \"goal\", \"compress\": true, \"stretch\": true}");
        defer fixture.deinit();
        var distance: f32 = 0.5;
        while (distance <= 40) : (distance += 0.5) {
            const target: math.Vec2f = .{ .x = -0.6 * distance, .y = 0.8 * distance };
            fixture.applyReaching(target);
            const hand = fixture.findStart(bones.hand);
            try std.testing.expectApproxEqAbs(target.x, hand.x, 1e-3);
            try std.testing.expectApproxEqAbs(target.y, hand.y, 1e-3);
        }
    }
}

test "a soft compressing chain shortens to the distance its softness eased to, straight" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var fixture: Fixture = undefined;
    try initVariant(&fixture, arena.allocator(), "\"target\": \"goal\"}", "\"target\": \"goal\", \"compress\": true, \"softness\": 4}");
    defer fixture.deinit();
    // At the reach, 20, eased to 19 (as a soft chain alone): shortened to 19/20, not bent.
    fixture.applyReaching(.{ .x = 0, .y = 20 });
    try expectVec(.{ 0, 19 }, fixture.findStart(bones.hand));
    try expectAngle(0, fixture.pose.locals[bones.lower].rotation);
    try std.testing.expectApproxEqAbs(@as(f32, 0.95), fixture.pose.locals[bones.upper].scale_x, 1e-5);
    // Below the softness, on the target.
    fixture.applyReaching(.{ .x = 0, .y = 10 });
    try expectVec(.{ 0, 10 }, fixture.findStart(bones.hand));
    try expectAngle(0, fixture.pose.locals[bones.lower].rotation);
}

/// Whether `point` lies on the line through `a` and `b`.
fn isOnLine(a: math.Vec2f, b: math.Vec2f, point: math.Vec2f) bool {
    return @abs((b.x - a.x) * (point.y - a.y) - (b.y - a.y) * (point.x - a.x)) < 1e-3;
}

test "a compressing chain under a squashed, sheared or mirrored parent or grandparent lands on its target, straight" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const upper = "{\"name\": \"upper\", \"parent\": \"root\", \"length\": 10}";
    const lower = "{\"name\": \"lower\", \"parent\": \"upper\", \"x\": 10, \"length\": 10}";
    const root = "{\"name\": \"root\"}";
    const Variant = struct { old: []const u8, new: []const u8 };
    const variants = [_]Variant{
        .{ .old = upper, .new = "{\"name\": \"upper\", \"parent\": \"root\", \"length\": 10, \"scale_y\": 2}" },
        .{ .old = upper, .new = "{\"name\": \"upper\", \"parent\": \"root\", \"length\": 10, \"shear_y\": 30}" },
        .{ .old = root, .new = "{\"name\": \"root\", \"scale_y\": 2}" },
        .{ .old = root, .new = "{\"name\": \"root\", \"shear_y\": 30}" },
        .{ .old = upper, .new = "{\"name\": \"upper\", \"parent\": \"root\", \"length\": 10, \"scale_x\": -1}" },
        // Mirrored and turned half round, the lower bone still points on along the upper.
        .{ .old = lower, .new = "{\"name\": \"lower\", \"parent\": \"upper\", \"x\": 10, \"length\": 10, \"scale_x\": -1, \"rotation\": 180}" },
        .{ .old = root, .new = "{\"name\": \"root\", \"scale_x\": -1}" },
    };
    for (variants) |variant| {
        const json = try std.mem.replaceOwned(u8, arena.allocator(), Skeleton.testing.constraint_rig_json, variant.old, variant.new);
        var fixture: Fixture = undefined;
        try initVariantOf(&fixture, arena.allocator(), json, "\"target\": \"goal\"}", "\"target\": \"goal\", \"compress\": true}");
        defer fixture.deinit();
        // Each posed straight, whatever its frame: a target a few units away is landed on, the joint on
        // the line from the start to it.
        const target: math.Vec2f = .{ .x = 2, .y = 3 };
        fixture.applyReaching(target);
        const hand = fixture.findStart(bones.hand);
        try std.testing.expectApproxEqAbs(target.x, hand.x, 1e-3);
        try std.testing.expectApproxEqAbs(target.y, hand.y, 1e-3);
        try std.testing.expect(isOnLine(.{ .x = 0, .y = 0 }, target, fixture.findStart(bones.lower)));
    }
}

test "a compressing chain or bone of no reach and a target at the start move nothing to NaN" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const chains = [_][]const u8{
        try std.mem.replaceOwned(u8, arena.allocator(), Skeleton.testing.constraint_rig_json, "\"parent\": \"upper\", \"x\": 10, \"length\": 10", "\"parent\": \"upper\", \"length\": 0"),
        try std.mem.replaceOwned(u8, arena.allocator(), Skeleton.testing.constraint_rig_json, "\"x\": 10, \"length\": 10}", "\"x\": 10, \"length\": 0}"),
        Skeleton.testing.constraint_rig_json,
    };
    for (chains) |json| {
        var fixture: Fixture = undefined;
        try initVariantOf(&fixture, arena.allocator(), json, "\"target\": \"goal\"}", "\"target\": \"goal\", \"compress\": true, \"stretch\": true}");
        defer fixture.deinit();
        for ([_]math.Vec2f{ .{ .x = 5, .y = 5 }, .{ .x = 0, .y = 0 }, .{ .x = 1e-6, .y = 0 } }) |target| {
            fixture.applyReaching(target);
            try expectFinite(&fixture);
        }
    }
    var bone: Fixture = undefined;
    try bone.init(
        \\{"format": "egg9.rig", "version": 6, "bones": [{"name": "root"}, {"name": "arm", "parent": "root"}],
        \\ "constraints": [{"name": "aim", "ik": {"bones": ["arm"], "compress": true, "stretch": true}}]}
    );
    defer bone.deinit();
    for ([_]math.Vec2f{ .{ .x = 5, .y = 5 }, .{ .x = 0, .y = 0 } }) |target| {
        bone.applyReaching(target);
        try expectFinite(&bone);
        try std.testing.expectEqual(@as(f32, 1), bone.pose.locals[1].scale_x);
    }
}

fn expectFinite(fixture: *const Fixture) !void {
    for (fixture.pose.locals) |local| inline for (@typeInfo(Skeleton.Local).@"struct".field_names) |name| try std.testing.expect(std.math.isFinite(@field(local, name)));
    for (fixture.worlds) |world| for (world) |column| for (@as([4]f32, column)) |value| try std.testing.expect(std.math.isFinite(value));
}
