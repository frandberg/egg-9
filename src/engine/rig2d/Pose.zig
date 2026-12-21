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

/// How a clip is laid over a pose: by replacing what is under it or adding to it.
pub const Blend = enum {
    /// Each value it keys eased from what is under it toward the clip's by how much it counts: an
    /// attack over an idle.
    replace,
    /// Each bone's channels moved by the clip's own move from the rig's rest, scaled by how much it
    /// counts — a turn and a translation added, a scale multiplied by its factor eased from 1, a shear
    /// added — and each deform's offsets added likewise: a breath over whatever plays under it. What is
    /// not a move from the rest — a color, a constraint's mixes, a group's light and tones — is eased
    /// as `replace` eases it, and what steps steps.
    add,
};

/// What of a clip a pose takes, beside how much it counts (`apply`).
pub const Layering = struct {
    /// An index into the skeleton's masks: only what the clip keys of the mask's bones, of the slots on
    /// them and of the groups with a slot among them is taken. None takes everything it keys.
    mask: ?u16 = null,
    blend: Blend = .replace,
};

/// `clip` at `time` seconds laid over this pose, counting for `alpha` from 0 (nothing) to 1 (all of
/// it), limited and blended as `layering` says: each bone the clip moves eased from where it is toward
/// the rig's rest plus the clip's values — a turn the short way round — or, added, moved by the clip's
/// values (`Blend`); each color and each deformed mesh's offsets likewise; and from half way, the
/// attachments the clip shows and the slots its draw order places, the rest of the order as it is
/// (`asset.RigClip.DrawOrderKey`). A constraint's mixes are eased toward the clip's — its values, not
/// relative to the rig's — and an ik chain's bend taken from half way; a group's light and its slots'
/// tones likewise — the light the short way round — and from half way their switches. What the clip
/// leaves out stays as it is, and so does what its mask does not hold: a bone outside it, a slot on
/// such a bone, a constraint whose first moved bone is outside it, the light of a group with no slot in
/// it.
pub fn apply(self: *Pose, skeleton: *const Skeleton, clip: *const Clip, time: f32, alpha: f32, layering: Layering) void {
    const mask: ?Skeleton.Mask = if (layering.mask) |index| skeleton.masks[index] else null;
    const adds = layering.blend == .add;
    for (clip.bones) |bone| {
        if (mask) |held| if (!held.bones[bone.bone]) continue;
        const rest = skeleton.bones[bone.bone].rest;
        const local = &self.locals[bone.bone];
        const tracks = bone.tracks;
        if (Clip.sampleRotate(tracks.rotate, time)) |angle| {
            if (adds) local.rotation += angle * alpha else {
                var delta = rest.rotation + angle - local.rotation;
                delta -= 360 * @round(delta / 360);
                local.rotation += delta * alpha;
            }
        }
        if (Clip.samplePair(tracks.translate, time)) |moved| {
            if (adds) {
                local.x += moved[0] * alpha;
                local.y += moved[1] * alpha;
            } else {
                local.x = mix(local.x, rest.x + moved[0], alpha);
                local.y = mix(local.y, rest.y + moved[1], alpha);
            }
        }
        if (Clip.samplePair(tracks.scale, time)) |scaled| {
            if (adds) {
                local.scale_x *= mix(1, scaled[0], alpha);
                local.scale_y *= mix(1, scaled[1], alpha);
            } else {
                local.scale_x = mix(local.scale_x, rest.scale_x * scaled[0], alpha);
                local.scale_y = mix(local.scale_y, rest.scale_y * scaled[1], alpha);
            }
        }
        if (Clip.samplePair(tracks.shear, time)) |sheared| {
            if (adds) {
                local.shear_x += sheared[0] * alpha;
                local.shear_y += sheared[1] * alpha;
            } else {
                local.shear_x = mix(local.shear_x, rest.shear_x + sheared[0], alpha);
                local.shear_y = mix(local.shear_y, rest.shear_y + sheared[1], alpha);
            }
        }
    }
    for (clip.slots) |slot| {
        if (mask) |held| if (!held.slots[slot.slot]) continue;
        if (Clip.sampleColor(slot.color, time)) |color| {
            const current = &self.colors[slot.slot];
            current.* = .{ .r = mix(current.r, color.r, alpha), .g = mix(current.g, color.g, alpha), .b = mix(current.b, color.b, alpha), .a = mix(current.a, color.a, alpha) };
        }
        for (slot.deforms) |deform| {
            const sampled = Clip.sampleDeform(deform.keys, time) orelse continue;
            for (self.findDeform(skeleton, deform.attachment), 0..) |*offset, index| {
                const target = sampled.offset(index);
                offset.* = if (adds)
                    .{ .x = offset.x + target.x * alpha, .y = offset.y + target.y * alpha }
                else
                    .{ .x = mix(offset.x, target.x, alpha), .y = mix(offset.y, target.y, alpha) };
            }
        }
        if (alpha >= 0.5) if (Clip.sampleAttachment(slot, time)) |attachment| {
            self.attachments[slot.slot] = attachment;
        };
    }
    if (alpha >= 0.5) if (clip.sampleDrawOrder(time)) |key| self.placeSlots(key, mask);
    for (clip.constraints) |tracks| {
        if (mask) |held| if (!held.bones[skeleton.constraints[tracks.constraint].first_moved]) continue;
        const mixes = &self.mixes[tracks.constraint];
        inline for (.{ "mix", "rotate", "translate", "scale", "shear" }) |name| {
            if (Clip.sampleMix(@field(tracks, name), time)) |value| @field(mixes, name) = mix(@field(mixes, name), value, alpha);
        }
        if (alpha >= 0.5) if (Clip.sampleBend(tracks.bend, time)) |bend| {
            mixes.bend = bend;
        };
    }
    for (clip.groups) |tracks| {
        const lit = if (mask) |held| held.groups[tracks.group] else true;
        if (lit) if (Clip.sampleLight(tracks.light, time)) |angle| {
            const light = &self.lights[tracks.group];
            var delta = angle - light.*;
            delta -= 360 * @round(delta / 360);
            light.* += delta * alpha;
        };
        for (tracks.slots) |slot| {
            if (mask) |held| if (!held.slots[slot.slot]) continue;
            const look = &self.looks[slot.slot];
            if (Clip.sampleTone(slot.tone, time)) |tone| look.tone = mix(look.tone, tone, alpha);
            if (alpha >= 0.5) inline for (.{ "edge", "edge_fade", "shadow" }) |name| {
                if (Clip.sampleSwitch(@field(slot, name), time)) |on| @field(look, name) = on;
            };
        }
    }
}

/// Every value of `other`, a pose of the same skeleton, copied over this one's.
pub fn copyFrom(self: *Pose, other: Pose) void {
    @memcpy(self.locals, other.locals);
    @memcpy(self.attachments, other.attachments);
    @memcpy(self.colors, other.colors);
    @memcpy(self.order, other.order);
    @memcpy(self.deforms, other.deforms);
    @memcpy(self.mixes, other.mixes);
    @memcpy(self.looks, other.looks);
    @memcpy(self.lights, other.lights);
}

/// What `entry` — `base` with one clip laid over it whole (`apply` at an alpha of 1) — changed of
/// `base`, added to this pose by `alpha`: each value moved by `alpha` times its difference, so several
/// entries over one base, their alphas summing to 1 at most, add up to their weighted mix and a value
/// none of them keys is left where it is; and, from half way, each value that steps where `entry`
/// differs from `base`. Turns are added as differences, never wrapped: `apply` already took a replaced
/// turn the short way round and an added one whole. All three are poses of one skeleton.
pub fn addChange(self: *Pose, entry: Pose, base: Pose, alpha: f32) void {
    for (self.locals, entry.locals, base.locals) |*local, changed, from| {
        inline for (@typeInfo(Skeleton.Local).@"struct".field_names) |name| {
            @field(local, name) += (@field(changed, name) - @field(from, name)) * alpha;
        }
    }
    for (self.colors, entry.colors, base.colors) |*color, changed, from| {
        inline for (.{ "r", "g", "b", "a" }) |name| @field(color, name) += (@field(changed, name) - @field(from, name)) * alpha;
    }
    for (self.deforms, entry.deforms, base.deforms) |*offset, changed, from| {
        offset.x += (changed.x - from.x) * alpha;
        offset.y += (changed.y - from.y) * alpha;
    }
    for (self.mixes, entry.mixes, base.mixes) |*mixes, changed, from| {
        inline for (.{ "mix", "rotate", "translate", "scale", "shear" }) |name| @field(mixes, name) += (@field(changed, name) - @field(from, name)) * alpha;
    }
    for (self.looks, entry.looks, base.looks) |*look, changed, from| look.tone += (changed.tone - from.tone) * alpha;
    for (self.lights, entry.lights, base.lights) |*light, changed, from| light.* += (changed - from) * alpha;
    if (alpha < 0.5) return;
    for (self.attachments, entry.attachments, base.attachments) |*shown, changed, from| {
        if (changed != from) shown.* = changed;
    }
    if (!std.mem.eql(u16, entry.order, base.order)) @memcpy(self.order, entry.order);
    for (self.mixes, entry.mixes, base.mixes) |*mixes, changed, from| {
        if (changed.bend != from.bend) mixes.bend = changed.bend;
    }
    for (self.looks, entry.looks, base.looks) |*look, changed, from| {
        inline for (.{ "edge", "edge_fade", "shadow" }) |name| {
            if (@field(changed, name) != @field(from, name)) @field(look, name) = @field(changed, name);
        }
    }
}

/// The slots `key` names that `mask` holds placed in the draw order, the rest left where they are:
/// drawn together beside its anchor, or, with none, in the places they hold, in the key's order.
fn placeSlots(self: *Pose, key: Clip.DrawOrder, mask: ?Skeleton.Mask) void {
    const order = self.order;
    const Placed = struct {
        key: Clip.DrawOrder,
        mask: ?Skeleton.Mask,
        fn contains(placed: @This(), slot: u16) bool {
            if (placed.mask) |held| if (!held.slots[slot]) return false;
            return std.mem.indexOfScalar(u16, placed.key.order, slot) != null;
        }
        /// The key's next slot the mask holds from `index`.
        fn next(placed: @This(), index: *usize) u16 {
            while (true) : (index.* += 1) {
                const slot = placed.key.order[index.*];
                if (placed.mask) |held| if (!held.slots[slot]) continue;
                index.* += 1;
                return slot;
            }
        }
    };
    const placed: Placed = .{ .key = key, .mask = mask };
    var from: usize = 0;
    const anchor = key.anchor orelse {
        // Each place one of them holds taken by the next of them in the key: reading a place before
        // writing it, so the places they hold are the order's as it was.
        for (order) |*slot| if (placed.contains(slot.*)) {
            slot.* = placed.next(&from);
        };
        return;
    };
    // The rest drawn up behind, then room made beside the anchor — which is among the rest, the key not
    // naming it — for the placed, in the key's order.
    var kept: usize = 0;
    for (order) |slot| if (!placed.contains(slot)) {
        order[kept] = slot;
        kept += 1;
    };
    const count = order.len - kept;
    if (count == 0) return;
    const at = std.mem.indexOfScalar(u16, order[0..kept], anchor.slot).? + @intFromBool(anchor.side == .after);
    std.mem.copyBackwards(u16, order[at + count ..], order[at..kept]);
    for (order[at..][0..count]) |*slot| slot.* = placed.next(&from);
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

    pose.apply(&skeleton, &clip, 0, 1, .{});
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

    pose.apply(&skeleton, &clip, 0, 0.25, .{});
    try std.testing.expectApproxEqAbs(@as(f32, 22.5), pose.locals[1].rotation, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 10.25), pose.locals[1].x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 1.25), pose.locals[1].scale_x, 1e-4);
    try std.testing.expectEqual(@as(?u16, 0), pose.attachments[1]);
    try std.testing.expectEqualSlices(u16, &.{ 0, 1 }, pose.order);
    pose.apply(&skeleton, &clip, 0, 0.5, .{});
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
    pose.apply(&skeleton, &clip, 0, 1, .{});
    try std.testing.expectEqual(math.Vec2f{ .x = 2, .y = 4 }, pose.findDeform(&skeleton, 1)[1]);
    try std.testing.expectEqual(math.Vec2f{ .x = 2, .y = 4 }, pose.deforms[4]);
    for (pose.findDeform(&skeleton, 0)) |offset| try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 0 }, offset);
    // A quarter more of it from there: no change; reset, then a quarter from nothing.
    pose.apply(&skeleton, &clip, 0, 0.25, .{});
    try std.testing.expectEqual(math.Vec2f{ .x = 2, .y = 4 }, pose.deforms[4]);
    pose.reset(&skeleton);
    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 0 }, pose.deforms[4]);
    pose.apply(&skeleton, &clip, 0, 0.25, .{});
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
    pose.apply(&skeleton, &clip, 0.25, 1, .{});
    try std.testing.expectApproxEqAbs(@as(f32, 0.0625), pose.mixes[0].mix, 1e-6);
    try std.testing.expectEqual(asset.Rig.Constraint.Bend.positive, pose.mixes[0].bend);
    try std.testing.expectEqual(@as(f32, 0), pose.mixes[1].rotate);
    // At three quarters, half of it over the rest: the mix from 1 half way to 0.5625, the rotate from 0 half
    // way to 0.8, and the bend taken.
    pose.reset(&skeleton);
    pose.apply(&skeleton, &clip, 0.75, 0.5, .{});
    try std.testing.expectApproxEqAbs(@as(f32, 0.78125), pose.mixes[0].mix, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.4), pose.mixes[1].rotate, 1e-6);
    try std.testing.expectEqual(asset.Rig.Constraint.Bend.negative, pose.mixes[0].bend);
    // Short of half of it, the bend is not taken.
    pose.reset(&skeleton);
    pose.apply(&skeleton, &clip, 0.75, 0.25, .{});
    try std.testing.expectEqual(asset.Rig.Constraint.Bend.positive, pose.mixes[0].bend);
    // And reset, the rig's again.
    pose.apply(&skeleton, &clip, 0.75, 1, .{});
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
    pose.apply(&skeleton, &clip, 0.75, 1, .{});
    try std.testing.expectApproxEqAbs(@as(f32, -175), pose.lights[0] - 360 * @round(pose.lights[0] / 360), 1e-4);
    try std.testing.expectEqual(SlotLook{ .tone = 0.25, .edge = true, .edge_fade = false, .shadow = false }, pose.looks[2]);
    // At a quarter, a quarter of it over the rest: the light from 90° a quarter of the way to 175°, the
    // tone from 0.5 a quarter of the way to 0.75; short of half, no switch taken.
    pose.reset(&skeleton);
    pose.apply(&skeleton, &clip, 0.25, 0.25, .{});
    try std.testing.expectApproxEqAbs(@as(f32, 111.25), pose.lights[0], 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5625), pose.looks[2].tone, 1e-6);
    try std.testing.expect(!pose.looks[2].edge and pose.looks[2].edge_fade);
    // From half of it, the switches keyed by then: the fade off, the edge not yet keyed.
    pose.reset(&skeleton);
    pose.apply(&skeleton, &clip, 0.25, 0.5, .{});
    try std.testing.expect(!pose.looks[2].edge and !pose.looks[2].edge_fade and pose.looks[2].shadow);
    // And reset, the rig's again.
    pose.reset(&skeleton);
    try std.testing.expectEqual(SlotLook{ .tone = 0.5, .edge = false }, pose.looks[2]);
    try std.testing.expectEqual(@as(f32, 90), pose.lights[0]);
}

test "a clip added moves each bone by its own move from the rest, scaled by how much it counts, over what is under it" {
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

    // The clip in place — the arm at (11, 2), turned 90, scaled 2 by 0.5, sheared 10 — then half of it
    // added: 45 more of turn, (0.5, 1) more of move, its scales' factors half way from 1 — 1.5 and 0.75 —
    // multiplying 2 and 0.5, and 5 more of shear.
    pose.apply(&skeleton, &clip, 0, 1, .{});
    pose.apply(&skeleton, &clip, 0, 0.5, .{ .blend = .add });
    const arm = pose.locals[1];
    try std.testing.expectApproxEqAbs(@as(f32, 135), arm.rotation, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 11.5), arm.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 3), arm.y, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 3), arm.scale_x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 0.375), arm.scale_y, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 15), arm.shear_x, 1e-4);
    // Added twice over the rest, all of it each time: twice the move, the scale twice multiplied — and
    // the turn past half a turn, which replacing would take the short way round to 180 either way.
    pose.reset(&skeleton);
    pose.apply(&skeleton, &clip, 0, 1, .{ .blend = .add });
    pose.apply(&skeleton, &clip, 0, 1, .{ .blend = .add });
    try std.testing.expectApproxEqAbs(@as(f32, 180), pose.locals[1].rotation, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 12), pose.locals[1].x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 4), pose.locals[1].scale_x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 0.25), pose.locals[1].scale_y, 1e-4);
    // What is no move from the rest is eased as in place: the color half way from black to black.
    try std.testing.expectEqual(@as(f32, 0), pose.colors[1].r);

    // A deform added over one in place: offsets (2, 4), then half of them more.
    const mesh_rig = try asset.Rig.parse(arena.allocator(), Skeleton.testing.mesh_rig_json);
    var mesh_skeleton = try Skeleton.init(std.testing.allocator, &mesh_rig, &Skeleton.testing.mesh_sizes, null);
    defer mesh_skeleton.deinit();
    const deform_file = try asset.RigClip.parse(arena.allocator(),
        \\{"format": "egg9.rig_clip", "version": 2, "rig": "00000000-0000-4000-8000-0000000000a1", "duration": 1,
        \\ "slots": [{"slot": "cloth", "deform": [{"attachment": "weighted", "keys": [{"time": 0, "offsets": [[0, 0], [2, 4], [0, 0]]}]}]}]}
    );
    var deform = try Clip.init(std.testing.allocator, &mesh_skeleton, &deform_file);
    defer deform.deinit();
    var mesh_pose = try init(std.testing.allocator, &mesh_skeleton);
    defer mesh_pose.deinit(std.testing.allocator);
    mesh_pose.apply(&mesh_skeleton, &deform, 0, 1, .{});
    mesh_pose.apply(&mesh_skeleton, &deform, 0, 0.5, .{ .blend = .add });
    try std.testing.expectEqual(math.Vec2f{ .x = 3, .y = 6 }, mesh_pose.findDeform(&mesh_skeleton, 1)[1]);
}

/// The layer rig and its two clips, made into a skeleton and resolved, and a pose of it.
const LayerFixture = struct {
    arena: std.heap.ArenaAllocator,
    skeleton: Skeleton,
    legs: Clip,
    upper: Clip,
    pose: Pose,

    const legs_mask = 0;
    const upper_mask = 1;

    fn init(fixture: *LayerFixture) !void {
        const asset = @import("asset");
        fixture.arena = .init(std.testing.allocator);
        errdefer fixture.arena.deinit();
        const allocator = fixture.arena.allocator();
        const rig = try allocator.create(asset.Rig);
        rig.* = try asset.Rig.parse(allocator, Skeleton.testing.layer_rig_json);
        fixture.skeleton = try Skeleton.init(std.testing.allocator, rig, &Skeleton.testing.sizes, null);
        errdefer fixture.skeleton.deinit();
        const legs = try asset.RigClip.parse(allocator, Clip.testing.legs_clip_json);
        fixture.legs = try Clip.init(std.testing.allocator, &fixture.skeleton, &legs);
        errdefer fixture.legs.deinit();
        const upper = try asset.RigClip.parse(allocator, Clip.testing.upper_clip_json);
        fixture.upper = try Clip.init(std.testing.allocator, &fixture.skeleton, &upper);
        errdefer fixture.upper.deinit();
        fixture.pose = try Pose.init(std.testing.allocator, &fixture.skeleton);
    }

    fn deinit(fixture: *LayerFixture) void {
        fixture.pose.deinit(std.testing.allocator);
        fixture.upper.deinit();
        fixture.legs.deinit();
        fixture.skeleton.deinit();
        fixture.arena.deinit();
    }
};

test "a clip limited to a mask takes only what it keys of the mask's bones and the slots on them" {
    var fixture: LayerFixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const pose = &fixture.pose;
    const skeleton = &fixture.skeleton;
    // The legs' clip limited to the upper body: its torso's turn, none of the back leg's; the weapon,
    // on the arm under the torso, shows its sword; its draw order names only legs, outside the mask.
    pose.apply(skeleton, &fixture.legs, 0.5, 1, .{ .mask = LayerFixture.upper_mask });
    try std.testing.expectEqual(@as(f32, 40), pose.locals[1].rotation);
    try std.testing.expectEqual(@as(f32, 0), pose.locals[3].rotation);
    try std.testing.expectEqual(@as(?u16, 0), pose.attachments[0]);
    try std.testing.expectEqualSlices(u16, &.{ 0, 1, 2, 3 }, pose.order);
    // Limited to the legs: the back leg's turn and the legs swapped around the body, nothing of the
    // torso's or the weapon's.
    pose.reset(skeleton);
    pose.apply(skeleton, &fixture.legs, 0.5, 1, .{ .mask = LayerFixture.legs_mask });
    try std.testing.expectEqual(@as(f32, 0), pose.locals[1].rotation);
    try std.testing.expectEqual(@as(f32, 20), pose.locals[3].rotation);
    try std.testing.expectEqual(@as(?u16, null), pose.attachments[0]);
    try std.testing.expectEqualSlices(u16, &.{ 0, 3, 2, 1 }, pose.order);
}

test "draw orders of two layers each place their own slots: the legs swapped around the body, the weapon in front of it" {
    var fixture: LayerFixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const pose = &fixture.pose;
    const skeleton = &fixture.skeleton;
    // The rig draws weapon (0), back leg (1), body (2), front leg (3). Before half way the legs' key
    // keeps them where they are, and the upper body's draws the weapon directly in front of the body:
    // back, body, weapon, front. Its key names the front leg too, which its mask does not hold.
    pose.apply(skeleton, &fixture.legs, 0, 1, .{ .mask = LayerFixture.legs_mask });
    pose.apply(skeleton, &fixture.upper, 0, 1, .{ .mask = LayerFixture.upper_mask });
    try std.testing.expectEqualSlices(u16, &.{ 1, 2, 0, 3 }, pose.order);
    // From half way the legs swap places around the body — weapon, front, body, back — and the weapon
    // is drawn in front of the body as before: front, body, weapon, back. Both show.
    pose.reset(skeleton);
    pose.apply(skeleton, &fixture.legs, 0.5, 1, .{ .mask = LayerFixture.legs_mask });
    try std.testing.expectEqualSlices(u16, &.{ 0, 3, 2, 1 }, pose.order);
    pose.apply(skeleton, &fixture.upper, 0.5, 1, .{ .mask = LayerFixture.upper_mask });
    try std.testing.expectEqualSlices(u16, &.{ 3, 2, 0, 1 }, pose.order);
    // Unmasked, the upper body's key places the front leg as well, both in front of the body in its
    // order: body, weapon, front, back.
    pose.reset(skeleton);
    pose.apply(skeleton, &fixture.legs, 0.5, 1, .{ .mask = LayerFixture.legs_mask });
    pose.apply(skeleton, &fixture.upper, 0.5, 1, .{});
    try std.testing.expectEqualSlices(u16, &.{ 2, 0, 3, 1 }, pose.order);
    // Short of half of it, a layer's draw order is not taken.
    pose.reset(skeleton);
    pose.apply(skeleton, &fixture.upper, 0.5, 0.49, .{});
    try std.testing.expectEqualSlices(u16, &.{ 0, 1, 2, 3 }, pose.order);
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
