//! Where a rig's bones are and what its slots show at one moment: each bone's transform relative to
//! its parent, each slot's attachment and color, the draw order, each mesh part's vertices' offsets,
//! how much of each constraint is applied, and how each group is lit and each of its slots looks. Its rest pose is the rig's own (`reset`); clips are
//! applied over it (`apply`), each mixed in by how much it counts, its constraints applied after
//! (`constraints.apply`), and the bones' matrices are made from it (`Skeleton.computeWorlds`).

const std = @import("std");
const math = @import("math");
const Skeleton = @import("Skeleton.zig");
const Clip = @import("Clip.zig");

const Pose = @This();

locals: []Skeleton.Local,
attachments: []?u16,
colors: []math.Color,
/// Slot indices, first behind.
order: []u16,
/// Each mesh part's vertices' offsets in its own frame, the skeleton's meshes one after another
/// (`Skeleton.deform_starts`, `findDeform`). An offset moves its vertex wherever the part is shown, by
/// whichever slot.
deforms: []math.Vec2f,
/// Each constraint's mixes, in the skeleton's order (`Skeleton.constraints`).
mixes: []Skeleton.Mixes,
/// Each slot's look in its group (`asset.Rig.GroupSlot`): the rig's own for a slot in none, unread.
looks: []SlotLook,
/// Each group's light, in degrees counterclockwise from +x in its `light_space` (`asset.Rig.Group.light`).
lights: []f32,

/// What of a group slot's look a pose sets, the rest of it the rig's.
pub const SlotLook = struct {
    /// Its color multiplied by this.
    tone: f32 = 1,
    /// Whether it draws the group's inner edge on the earlier slots it lies over.
    edge: bool = true,
    /// Whether its inner edge fades near its bone, where it has a fade.
    edge_fade: bool = true,
    /// Whether it casts its shadow, where it has one.
    shadow: bool = true,
};

/// A pose for `skeleton`, at its rest.
pub fn init(allocator: std.mem.Allocator, skeleton: *const Skeleton) std.mem.Allocator.Error!Pose {
    const locals = try allocator.alloc(Skeleton.Local, skeleton.bones.len);
    errdefer allocator.free(locals);
    const attachments = try allocator.alloc(?u16, skeleton.slots.len);
    errdefer allocator.free(attachments);
    const colors = try allocator.alloc(math.Color, skeleton.slots.len);
    errdefer allocator.free(colors);
    const order = try allocator.alloc(u16, skeleton.slots.len);
    errdefer allocator.free(order);
    const deforms = try allocator.alloc(math.Vec2f, skeleton.deform_count);
    errdefer allocator.free(deforms);
    const mixes = try allocator.alloc(Skeleton.Mixes, skeleton.constraints.len);
    errdefer allocator.free(mixes);
    const looks = try allocator.alloc(SlotLook, skeleton.slots.len);
    errdefer allocator.free(looks);
    const lights = try allocator.alloc(f32, skeleton.rig.groups.len);
    var pose: Pose = .{ .locals = locals, .attachments = attachments, .colors = colors, .order = order, .deforms = deforms, .mixes = mixes, .looks = looks, .lights = lights };
    pose.reset(skeleton);
    return pose;
}

pub fn deinit(self: *Pose, allocator: std.mem.Allocator) void {
    allocator.free(self.locals);
    allocator.free(self.attachments);
    allocator.free(self.colors);
    allocator.free(self.order);
    allocator.free(self.deforms);
    allocator.free(self.mixes);
    allocator.free(self.looks);
    allocator.free(self.lights);
}

/// The offsets of the vertices of the skeleton's attachment at `attachment`: none for a quad, or for an
/// attachment past the skeleton's, which no clip names.
pub fn findDeform(self: Pose, skeleton: *const Skeleton, attachment: u16) []math.Vec2f {
    if (attachment >= skeleton.attachments.len) return &.{};
    const mesh = skeleton.attachments[attachment].mesh orelse return &.{};
    const start = skeleton.deform_starts[attachment];
    return self.deforms[start..][0..mesh.vertices.len];
}

/// Back to the rig's rest: its bones as the file places them, its slots showing and tinted as it
/// says, drawn in its order, its meshes undeformed, its constraints at the file's mixes, its groups lit
/// and their slots looking as it says.
pub fn reset(self: *Pose, skeleton: *const Skeleton) void {
    for (self.locals, skeleton.bones) |*local, bone| local.* = bone.rest;
    for (self.attachments, self.colors, skeleton.slots) |*attachment, *color, slot| {
        attachment.* = slot.attachment;
        color.* = slot.color;
    }
    for (self.order, 0..) |*slot, index| slot.* = @intCast(index);
    @memset(self.deforms, .{ .x = 0, .y = 0 });
    for (self.mixes, skeleton.constraints) |*mixes, constraint| mixes.* = constraint.mixes;
    for (self.looks, skeleton.slots) |*look, slot| {
        const grouped = slot.group orelse {
            look.* = .{};
            continue;
        };
        const member = skeleton.rig.groups[grouped.group].slots[grouped.member];
        look.* = .{ .tone = member.tone, .edge = member.edge };
    }
    for (self.lights, skeleton.rig.groups) |*light, group| light.* = group.light;
}

/// `clip` at `time` seconds laid over this pose, counting for `alpha` from 0 (nothing) to 1 (all of
/// it): each bone the clip moves eased from where it is toward the rig's rest plus the clip's values —
/// a turn the short way round — each color and each deformed mesh's offsets likewise, and from half
/// way, the attachments and draw order the clip shows. A constraint's mixes are eased toward the
/// clip's — its values, not relative to the rig's — and an ik chain's bend taken from half way; a
/// group's light and its slots' tones likewise — the light the short way round — and from half way
/// their switches. What the clip leaves out stays as it is.
pub fn apply(self: *Pose, skeleton: *const Skeleton, clip: *const Clip, time: f32, alpha: f32) void {
    for (clip.bones) |bone| {
        const rest = skeleton.bones[bone.bone].rest;
        const local = &self.locals[bone.bone];
        const tracks = bone.tracks;
        if (Clip.sampleRotate(tracks.rotate, time)) |angle| {
            var delta = rest.rotation + angle - local.rotation;
            delta -= 360 * @round(delta / 360);
            local.rotation += delta * alpha;
        }
        if (Clip.samplePair(tracks.translate, time)) |moved| {
            local.x = mix(local.x, rest.x + moved[0], alpha);
            local.y = mix(local.y, rest.y + moved[1], alpha);
        }
        if (Clip.samplePair(tracks.scale, time)) |scaled| {
            local.scale_x = mix(local.scale_x, rest.scale_x * scaled[0], alpha);
            local.scale_y = mix(local.scale_y, rest.scale_y * scaled[1], alpha);
        }
        if (Clip.samplePair(tracks.shear, time)) |sheared| {
            local.shear_x = mix(local.shear_x, rest.shear_x + sheared[0], alpha);
            local.shear_y = mix(local.shear_y, rest.shear_y + sheared[1], alpha);
        }
    }
    for (clip.slots) |slot| {
        if (Clip.sampleColor(slot.color, time)) |color| {
            const current = &self.colors[slot.slot];
            current.* = .{ .r = mix(current.r, color.r, alpha), .g = mix(current.g, color.g, alpha), .b = mix(current.b, color.b, alpha), .a = mix(current.a, color.a, alpha) };
        }
        for (slot.deforms) |deform| {
            const sampled = Clip.sampleDeform(deform.keys, time) orelse continue;
            for (self.findDeform(skeleton, deform.attachment), 0..) |*offset, index| {
                const target = sampled.offset(index);
                offset.* = .{ .x = mix(offset.x, target.x, alpha), .y = mix(offset.y, target.y, alpha) };
            }
        }
        if (alpha >= 0.5) if (Clip.sampleAttachment(slot, time)) |attachment| {
            self.attachments[slot.slot] = attachment;
        };
    }
    if (alpha >= 0.5) if (clip.sampleDrawOrder(time)) |order| @memcpy(self.order, order);
    for (clip.constraints) |tracks| {
        const mixes = &self.mixes[tracks.constraint];
        inline for (.{ "mix", "rotate", "translate", "scale", "shear" }) |name| {
            if (Clip.sampleMix(@field(tracks, name), time)) |value| @field(mixes, name) = mix(@field(mixes, name), value, alpha);
        }
        if (alpha >= 0.5) if (Clip.sampleBend(tracks.bend, time)) |bend| {
            mixes.bend = bend;
        };
    }
    for (clip.groups) |tracks| {
        if (Clip.sampleLight(tracks.light, time)) |angle| {
            const light = &self.lights[tracks.group];
            var delta = angle - light.*;
            delta -= 360 * @round(delta / 360);
            light.* += delta * alpha;
        }
        for (tracks.slots) |slot| {
            const look = &self.looks[slot.slot];
            if (Clip.sampleTone(slot.tone, time)) |tone| look.tone = mix(look.tone, tone, alpha);
            if (alpha >= 0.5) inline for (.{ "edge", "edge_fade", "shadow" }) |name| {
                if (Clip.sampleSwitch(@field(slot, name), time)) |on| @field(look, name) = on;
            };
        }
    }
}

fn mix(from: f32, to: f32, alpha: f32) f32 {
    return from + (to - from) * alpha;
}

const clip_json =
    \\{"format": "egg9.rig_clip", "version": 1, "rig": "00000000-0000-4000-8000-0000000000a1", "duration": 1,
    \\ "bones": [{"bone": "arm", "rotate": [{"time": 0, "angle": 90}], "translate": [{"time": 0, "x": 1, "y": 2}],
    \\            "scale": [{"time": 0, "x": 2, "y": 0.5}], "shear": [{"time": 0, "x": 10, "y": 0}]}],
    \\ "slots": [{"slot": "item", "attachment": [{"time": 0, "name": "axe"}], "color": [{"time": 0, "color": [0, 0, 0, 1]}]}],
    \\ "draw_order": [{"time": 0, "order": ["item", "body"]}]}
;

test "a clip is laid over the rest: turns and moves added, scales multiplied, slots shown and reordered" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const asset = @import("asset");
    const rig = try asset.Rig.parse(arena.allocator(), Skeleton.testing.rig_json);
    var skeleton = try Skeleton.init(std.testing.allocator, &rig, &Skeleton.testing.sizes, null);
    defer skeleton.deinit();
    const file = try asset.RigClip.parse(arena.allocator(), clip_json);
    var clip = try Clip.init(std.testing.allocator, &skeleton, &file);
    defer clip.deinit();
    var pose = try init(std.testing.allocator, &skeleton);
    defer pose.deinit(std.testing.allocator);

    pose.apply(&skeleton, &clip, 0, 1);
    const arm = pose.locals[1];
    // The arm rests 10 out: the clip's move is added to it, its scale multiplies the rest's 1.
    try std.testing.expectEqual(@as(f32, 11), arm.x);
    try std.testing.expectEqual(@as(f32, 2), arm.y);
    try std.testing.expectEqual(@as(f32, 90), arm.rotation);
    try std.testing.expectEqual(@as(f32, 2), arm.scale_x);
    try std.testing.expectEqual(@as(f32, 0.5), arm.scale_y);
    try std.testing.expectEqual(@as(f32, 10), arm.shear_x);
    // Bones the clip leaves out stay at rest.
    try std.testing.expectEqual(skeleton.bones[2].rest, pose.locals[2]);
    try std.testing.expectEqual(@as(?u16, 1), pose.attachments[1]);
    try std.testing.expectEqual(@as(f32, 0), pose.colors[1].r);
    try std.testing.expectEqualSlices(u16, &.{ 1, 0 }, pose.order);

    pose.reset(&skeleton);
    try std.testing.expectEqual(skeleton.bones[1].rest, pose.locals[1]);
    try std.testing.expectEqual(@as(?u16, 0), pose.attachments[1]);
    try std.testing.expectEqualSlices(u16, &.{ 0, 1 }, pose.order);
}

test "a clip counting for part mixes from where the pose is, and shows its slots only from half way" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const asset = @import("asset");
    const rig = try asset.Rig.parse(arena.allocator(), Skeleton.testing.rig_json);
    var skeleton = try Skeleton.init(std.testing.allocator, &rig, &Skeleton.testing.sizes, null);
    defer skeleton.deinit();
    const file = try asset.RigClip.parse(arena.allocator(), clip_json);
    var clip = try Clip.init(std.testing.allocator, &skeleton, &file);
    defer clip.deinit();
    var pose = try init(std.testing.allocator, &skeleton);
    defer pose.deinit(std.testing.allocator);

    pose.apply(&skeleton, &clip, 0, 0.25);
    try std.testing.expectApproxEqAbs(@as(f32, 22.5), pose.locals[1].rotation, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 10.25), pose.locals[1].x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 1.25), pose.locals[1].scale_x, 1e-4);
    try std.testing.expectEqual(@as(?u16, 0), pose.attachments[1]);
    try std.testing.expectEqualSlices(u16, &.{ 0, 1 }, pose.order);
    pose.apply(&skeleton, &clip, 0, 0.5);
    try std.testing.expectEqual(@as(?u16, 1), pose.attachments[1]);
}

test "a deform's offsets are laid over the mesh it names, mixed by how much the clip counts, and reset to none" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const asset = @import("asset");
    const rig = try asset.Rig.parse(arena.allocator(), Skeleton.testing.mesh_rig_json);
    var skeleton = try Skeleton.init(std.testing.allocator, &rig, &Skeleton.testing.mesh_sizes, null);
    defer skeleton.deinit();
    const file = try asset.RigClip.parse(arena.allocator(),
        \\{"format": "egg9.rig_clip", "version": 2, "rig": "00000000-0000-4000-8000-0000000000a1", "duration": 1,
        \\ "slots": [{"slot": "cloth", "deform": [{"attachment": "weighted", "keys": [{"time": 0, "offsets": [[0, 0], [2, 4], [0, 0]]}]}]}]}
    );
    var clip = try Clip.init(std.testing.allocator, &skeleton, &file);
    defer clip.deinit();
    var pose = try init(std.testing.allocator, &skeleton);
    defer pose.deinit(std.testing.allocator);
    for (pose.deforms) |offset| try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 0 }, offset);

    // Keyed under the cloth's slot, it moves the mesh it names — `weighted`, which no slot shows, at its
    // offsets 3 to 5.
    pose.apply(&skeleton, &clip, 0, 1);
    try std.testing.expectEqual(math.Vec2f{ .x = 2, .y = 4 }, pose.findDeform(&skeleton, 1)[1]);
    try std.testing.expectEqual(math.Vec2f{ .x = 2, .y = 4 }, pose.deforms[4]);
    for (pose.findDeform(&skeleton, 0)) |offset| try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 0 }, offset);
    // A quarter more of it from there: no change; reset, then a quarter from nothing.
    pose.apply(&skeleton, &clip, 0, 0.25);
    try std.testing.expectEqual(math.Vec2f{ .x = 2, .y = 4 }, pose.deforms[4]);
    pose.reset(&skeleton);
    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 0 }, pose.deforms[4]);
    pose.apply(&skeleton, &clip, 0, 0.25);
    try std.testing.expectEqual(math.Vec2f{ .x = 0.5, .y = 1 }, pose.deforms[4]);
    // A part past the skeleton's, which no clip names, has none.
    try std.testing.expectEqual(@as(usize, 0), pose.findDeform(&skeleton, 7).len);
}

test "a clip eases a constraint's mixes toward its values by how much it counts, and its bend from half way" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const asset = @import("asset");
    const rig = try asset.Rig.parse(arena.allocator(), Skeleton.testing.constraint_rig_json);
    var skeleton = try Skeleton.init(std.testing.allocator, &rig, &.{}, null);
    defer skeleton.deinit();
    const file = try asset.RigClip.parse(arena.allocator(), Clip.testing.constraint_clip_json);
    var clip = try Clip.init(std.testing.allocator, &skeleton, &file);
    defer clip.deinit();
    var pose = try init(std.testing.allocator, &skeleton);
    defer pose.deinit(std.testing.allocator);
    // At rest, the rig's: `reach` at a mix of 1 bent counterclockwise, `follow` turning not at all.
    try std.testing.expectEqual(@as(f32, 1), pose.mixes[0].mix);
    try std.testing.expectEqual(asset.Rig.Constraint.Bend.positive, pose.mixes[0].bend);
    try std.testing.expectEqual(@as(f32, 0), pose.mixes[1].rotate);

    // At a quarter second, all of it: the mix in-quad a sixteenth of the way from 0 to 1; no bend keyed
    // yet, nor `follow`'s rotate, so both stay the rig's.
    pose.apply(&skeleton, &clip, 0.25, 1);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0625), pose.mixes[0].mix, 1e-6);
    try std.testing.expectEqual(asset.Rig.Constraint.Bend.positive, pose.mixes[0].bend);
    try std.testing.expectEqual(@as(f32, 0), pose.mixes[1].rotate);
    // At three quarters, half of it over the rest: the mix from 1 half way to 0.5625, the rotate from 0 half
    // way to 0.8, and the bend taken.
    pose.reset(&skeleton);
    pose.apply(&skeleton, &clip, 0.75, 0.5);
    try std.testing.expectApproxEqAbs(@as(f32, 0.78125), pose.mixes[0].mix, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.4), pose.mixes[1].rotate, 1e-6);
    try std.testing.expectEqual(asset.Rig.Constraint.Bend.negative, pose.mixes[0].bend);
    // Short of half of it, the bend is not taken.
    pose.reset(&skeleton);
    pose.apply(&skeleton, &clip, 0.75, 0.25);
    try std.testing.expectEqual(asset.Rig.Constraint.Bend.positive, pose.mixes[0].bend);
    // And reset, the rig's again.
    pose.apply(&skeleton, &clip, 0.75, 1);
    pose.reset(&skeleton);
    try std.testing.expectEqual(skeleton.constraints[0].mixes, pose.mixes[0]);
}

test "a clip sets a group's light and its slots' looks in place of the rig's, mixed by how much it counts, their switches from half way" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const asset = @import("asset");
    const rig = try asset.Rig.parse(arena.allocator(), Skeleton.testing.group_rig_json);
    var skeleton = try Skeleton.init(std.testing.allocator, &rig, &.{}, null);
    defer skeleton.deinit();
    const file = try asset.RigClip.parse(arena.allocator(), Clip.testing.group_clip_json);
    var clip = try Clip.init(std.testing.allocator, &skeleton, &file);
    defer clip.deinit();
    var pose = try init(std.testing.allocator, &skeleton);
    defer pose.deinit(std.testing.allocator);
    // At rest, the rig's: the light at 90°, `limb` toned 0.5 drawing no edge, `body` and `head` — in no
    // group — the defaults.
    try std.testing.expectEqual(@as(f32, 90), pose.lights[0]);
    try std.testing.expectEqual(SlotLook{ .tone = 0.5, .edge = false }, pose.looks[2]);
    try std.testing.expectEqual(SlotLook{}, pose.looks[1]);
    try std.testing.expectEqual(SlotLook{}, pose.looks[0]);

    // At three quarters, all of it: the light 5° past 180°, at −175°; the tone three quarters of the way
    // down from 1; the edge on, its fade and the shadow off.
    pose.apply(&skeleton, &clip, 0.75, 1);
    try std.testing.expectApproxEqAbs(@as(f32, -175), pose.lights[0] - 360 * @round(pose.lights[0] / 360), 1e-4);
    try std.testing.expectEqual(SlotLook{ .tone = 0.25, .edge = true, .edge_fade = false, .shadow = false }, pose.looks[2]);
    // At a quarter, a quarter of it over the rest: the light from 90° a quarter of the way to 175°, the
    // tone from 0.5 a quarter of the way to 0.75; short of half, no switch taken.
    pose.reset(&skeleton);
    pose.apply(&skeleton, &clip, 0.25, 0.25);
    try std.testing.expectApproxEqAbs(@as(f32, 111.25), pose.lights[0], 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5625), pose.looks[2].tone, 1e-6);
    try std.testing.expect(!pose.looks[2].edge and pose.looks[2].edge_fade);
    // From half of it, the switches keyed by then: the fade off, the edge not yet keyed.
    pose.reset(&skeleton);
    pose.apply(&skeleton, &clip, 0.25, 0.5);
    try std.testing.expect(!pose.looks[2].edge and !pose.looks[2].edge_fade and pose.looks[2].shadow);
    // And reset, the rig's again.
    pose.reset(&skeleton);
    try std.testing.expectEqual(SlotLook{ .tone = 0.5, .edge = false }, pose.looks[2]);
    try std.testing.expectEqual(@as(f32, 90), pose.lights[0]);
}

test "a pose of constraints or groups runs out of memory at every allocation, leaving nothing" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    for ([_][]const u8{ Skeleton.testing.constraint_rig_json, Skeleton.testing.group_rig_json }) |json| try expectPoseOutOfMemory(try @import("asset").Rig.parse(arena.allocator(), json));
}

fn expectPoseOutOfMemory(rig: @import("asset").Rig) !void {
    var skeleton = try Skeleton.init(std.testing.allocator, &rig, &.{}, null);
    defer skeleton.deinit();
    var index: usize = 0;
    while (true) : (index += 1) {
        var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = index });
        var pose = init(failing.allocator(), &skeleton) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        pose.deinit(failing.allocator());
        if (!failing.has_induced_failure) break;
    }
}
