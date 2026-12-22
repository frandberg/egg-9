//! What a new rig starts as (File → New rig): a small side-view skeleton standing in its rest pose — a
//! root between the feet, a torso, a head, and upper and lower arms and legs in `_l` and `_r` pairs —
//! each bone with a shape on it, the far (`_l`) side drawn first and toned darker in one body group
//! outlined as one silhouette, and an ik constraint on each limb, reaching for nothing until a hand or a
//! foot is dragged. Few enough bones to read at once; deleting one is a key.
//!
//! **The rest is a side-view A-pose**, facing right: arms hanging 20° forward of straight down, not a
//! T-pose — what every clip is relative to, so a clip's turns read as moves from standing.

const std = @import("std");
const engine = @import("egg-9");

const Rig = engine.asset.Rig;

const skin = "#f0be96";
const shirt = "#8b5a37";
const sleeve = "#a87042";
const trousers = "#3e5ca2";

/// A capsule of `length` along its bone, `widths` wide at its head and tail, reaching `overlaps` past
/// both so a bent joint shows no gap.
fn capsule(name: []const u8, length: f32, widths: [2]f32, overlaps: [2]f32, color: []const u8) Rig.Attachment {
    return .{ .name = name, .shape = .{ .length = length, .widths = widths, .overlaps = overlaps, .color = color } };
}

const bones = [_]Rig.Bone{
    .{ .name = "root" },
    .{ .name = "torso", .parent = "root", .y = 48, .rotation = 90, .length = 40 },
    .{ .name = "head", .parent = "torso", .x = 44, .length = 30 },
    // Straight down is −90 in the rig, 180 from the torso; 20° forward of it is −160 from the torso.
    .{ .name = "upper_arm_l", .parent = "torso", .x = 36, .rotation = -160, .length = 20 },
    .{ .name = "lower_arm_l", .parent = "upper_arm_l", .x = 20, .rotation = 10, .length = 18 },
    .{ .name = "upper_arm_r", .parent = "torso", .x = 36, .rotation = -160, .length = 20 },
    .{ .name = "lower_arm_r", .parent = "upper_arm_r", .x = 20, .rotation = 10, .length = 18 },
    .{ .name = "upper_leg_l", .parent = "torso", .x = 2, .rotation = 180, .length = 25 },
    .{ .name = "lower_leg_l", .parent = "upper_leg_l", .x = 25, .length = 25 },
    .{ .name = "upper_leg_r", .parent = "torso", .x = 2, .rotation = 180, .length = 25 },
    .{ .name = "lower_leg_r", .parent = "upper_leg_r", .x = 25, .length = 25 },
};

/// The far side first, so the near side and the torso cover it.
const slots = [_]Rig.Slot{
    .{ .name = "upper_arm_l", .bone = "upper_arm_l", .attachment = "upper_arm_l" },
    .{ .name = "lower_arm_l", .bone = "lower_arm_l", .attachment = "lower_arm_l" },
    .{ .name = "upper_leg_l", .bone = "upper_leg_l", .attachment = "upper_leg_l" },
    .{ .name = "lower_leg_l", .bone = "lower_leg_l", .attachment = "lower_leg_l" },
    .{ .name = "torso", .bone = "torso", .attachment = "torso" },
    .{ .name = "head", .bone = "head", .attachment = "head" },
    .{ .name = "upper_leg_r", .bone = "upper_leg_r", .attachment = "upper_leg_r" },
    .{ .name = "lower_leg_r", .bone = "lower_leg_r", .attachment = "lower_leg_r" },
    .{ .name = "upper_arm_r", .bone = "upper_arm_r", .attachment = "upper_arm_r" },
    .{ .name = "lower_arm_r", .bone = "lower_arm_r", .attachment = "lower_arm_r" },
};

const attachments = [_]Rig.Attachment{
    .{ .name = "torso", .shape = .{ .length = 40, .widths = .{ 25, 26 }, .overlaps = .{ 3, 2 }, .roundness = 0.45, .color = shirt } },
    .{ .name = "head", .shape = .{ .kind = .ellipse, .length = 30, .widths = .{ 32, 32 }, .color = skin } },
    capsule("upper_arm_l", 20, .{ 10, 9 }, .{ 4, 1 }, sleeve),
    capsule("lower_arm_l", 18, .{ 8.5, 7.5 }, .{ 2, 1 }, skin),
    capsule("upper_arm_r", 20, .{ 10, 9 }, .{ 4, 1 }, sleeve),
    capsule("lower_arm_r", 18, .{ 8.5, 7.5 }, .{ 2, 1 }, skin),
    capsule("upper_leg_l", 25, .{ 13, 11 }, .{ 4, 1 }, trousers),
    capsule("lower_leg_l", 25, .{ 10, 8.5 }, .{ 2, 1 }, trousers),
    capsule("upper_leg_r", 25, .{ 13, 11 }, .{ 4, 1 }, trousers),
    capsule("lower_leg_r", 25, .{ 10, 8.5 }, .{ 2, 1 }, trousers),
};

/// A knee bends forward, to the right of a leg facing right: the joint left of the line down, a
/// positive bend; an elbow bends back.
const constraints = [_]Rig.Constraint{
    .{ .name = "arm_l_ik", .ik = .{ .bones = &.{ "upper_arm_l", "lower_arm_l" }, .bend = .negative } },
    .{ .name = "arm_r_ik", .ik = .{ .bones = &.{ "upper_arm_r", "lower_arm_r" }, .bend = .negative } },
    .{ .name = "leg_l_ik", .ik = .{ .bones = &.{ "upper_leg_l", "lower_leg_l" } } },
    .{ .name = "leg_r_ik", .ik = .{ .bones = &.{ "upper_leg_r", "lower_leg_r" } } },
};

/// What a far limb's tone is: a step darker than the near one.
pub const far_tone: f32 = 0.82;

const group_slots = [_]Rig.GroupSlot{
    .{ .slot = "upper_arm_l", .tone = far_tone },
    .{ .slot = "lower_arm_l", .tone = far_tone },
    .{ .slot = "upper_leg_l", .tone = far_tone },
    .{ .slot = "lower_leg_l", .tone = far_tone },
    .{ .slot = "torso" },
    .{ .slot = "head" },
    .{ .slot = "upper_leg_r" },
    .{ .slot = "lower_leg_r" },
    .{ .slot = "upper_arm_r" },
    .{ .slot = "lower_arm_r" },
};

const groups = [_]Rig.Group{.{ .name = "body", .outline = .{ .width = 2.5 }, .slots = &group_slots }};

/// The starter rig.
pub const rig: Rig = .{
    .bones = &bones,
    .slots = &slots,
    .attachments = &attachments,
    .constraints = &constraints,
    .groups = &groups,
};

test "the starter is a rig the engine reads, standing on its root with its feet on the ground" {
    try rig.validate();
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try rig.write(&out.writer);
    _ = try Rig.parse(arena.allocator(), out.written());
    var worlds: [bones.len]engine.math.Mat4f = undefined;
    @import("angles.zig").computeRestWorlds(rig, &worlds);
    const foot = engine.rig2d.Skeleton.placePoint(worlds[rig.findBone("lower_leg_r").?], .{ .x = 25, .y = 0 });
    try std.testing.expectApproxEqAbs(@as(f32, 0), foot.y, 1e-3);
    // The arms hang 20° forward of straight down.
    try std.testing.expectApproxEqAbs(@as(f32, -70), @import("angles.zig").findWorldAngle(worlds[rig.findBone("upper_arm_r").?]), 1e-3);
}
