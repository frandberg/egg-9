//! A rig clip as it plays on one skeleton: its tracks by bone, slot, constraint and group index, its draw
//! orders as slot indices and its events as ids — resolved once from the clip file (`asset.RigClip`), a copy of which
//! it owns, as a skeleton owns its rig's.
//!
//! **Sampling is pure**: a time in, a value out, nothing kept — so a pose sampled twice at one time is
//! the same pose, and a clip plays the same headless, at any step, run after run.

const std = @import("std");
const asset = @import("asset");
const math = @import("math");
const Skeleton = @import("Skeleton.zig");
const owned = @import("owned.zig");

const Clip = @This();
const RigClip = asset.RigClip;

pub const BoneTracks = struct {
    bone: u16,
    tracks: *const RigClip.BoneTracks,
};

pub const SlotTracks = struct {
    slot: u16,
    color: []const RigClip.ColorKey,
    /// Each attachment key's attachment, by index into the skeleton's, beside its time.
    attachment_times: []f32,
    attachments: []?u16,
    deforms: []Deform,
};

/// A mesh part's vertices moved over time: an index into the skeleton's attachments, a mesh's, and
/// its keys, each an offset per vertex of the mesh.
pub const Deform = struct {
    attachment: u16,
    keys: []const RigClip.DeformKey,
};

/// A deform at a time: each vertex's offset is `from`'s eased `along` the way to `to`'s.
pub const DeformSample = struct {
    from: []const [2]f32,
    to: []const [2]f32,
    along: f32,

    /// The offset of the vertex at `index`.
    pub fn offset(self: DeformSample, index: usize) math.Vec2f {
        const from = self.from[index];
        const to = self.to[index];
        return .{ .x = from[0] + (to[0] - from[0]) * self.along, .y = from[1] + (to[1] - from[1]) * self.along };
    }
};

/// A constraint's mixes over time, each value a track of the keys that name it (`RigClip.ConstraintKey`),
/// in their order: a key leaving a value out is no key of that value's track, so the value eases from the
/// key before that names it to the one after. A value no key names is not touched.
pub const ConstraintTracks = struct {
    /// An index into the skeleton's constraints.
    constraint: u16,
    mix: []MixKey,
    rotate: []MixKey,
    translate: []MixKey,
    scale: []MixKey,
    shear: []MixKey,
    bend: []BendKey,
};

/// A mix at a time, eased toward the next key of its track.
pub const MixKey = struct {
    time: f32,
    value: f32,
    ease: RigClip.Ease,
    curve: RigClip.Curve,
};

/// An ik chain's bend from a time until the next key of its track.
pub const BendKey = struct {
    time: f32,
    bend: asset.Rig.Constraint.Bend,
};

/// A group's look over time: its light, and its slots'.
pub const GroupTracks = struct {
    /// An index into the rig's groups.
    group: u8,
    light: []const RigClip.LightKey,
    slots: []GroupSlotTracks,
};

/// A group slot's look over time.
pub const GroupSlotTracks = struct {
    /// An index into the skeleton's slots.
    slot: u16,
    tone: []const RigClip.ToneKey,
    edge: []const RigClip.SwitchKey,
    edge_fade: []const RigClip.SwitchKey,
    shadow: []const RigClip.SwitchKey,
};

/// Slots placed in the draw order from a time (`asset.RigClip.DrawOrderKey`), the rest where the order
/// under the clip has them.
pub const DrawOrder = struct {
    time: f32,
    /// Slot indices, first behind.
    order: []u16,
    /// The slot they are drawn together beside; none places them in the places they hold.
    anchor: ?Anchor,
};

/// A slot a draw order's slots are drawn directly in front of or behind.
pub const Anchor = struct {
    slot: u16,
    side: enum { after, before },
};

pub const Event = struct {
    time: f32,
    /// Its index among the clip's names, each once in the order they first appear — the generated
    /// `asset.RigEvent`'s `index`.
    id: u16,
};

/// What everything here is in, the clip's copy included.
arena: std.heap.ArenaAllocator,
duration: f32,
bones: []BoneTracks,
slots: []SlotTracks,
constraints: []ConstraintTracks,
groups: []GroupTracks,
draw_orders: []DrawOrder,
events: []Event,

/// What `init` fails with: what the clip names that the skeleton's rig lacks, a deform its rig's part
/// cannot take, a constraint keyed with the other kind's values and a group's effect keyed where it has
/// none — logged by the caller, who knows the clip's name — and out of memory.
pub const InitError = std.mem.Allocator.Error || error{ RigClipNameMissing, RigClipDeformMismatched, RigClipConstraintKeyMismatched, RigClipGroupEffectMissing };

/// `file` resolved against `skeleton`. `error.RigClipNameMissing` when it names a bone, a slot, an
/// attachment, a constraint or a group the skeleton's rig lacks, a slot under a group not holding it, or
/// a draw order not of its slots; `error.RigClipDeformMismatched` when it deforms a part that is no mesh,
/// or by offsets not one per vertex of its mesh; `error.RigClipConstraintKeyMismatched` when it keys a
/// transform constraint with `mix` or `bend`, or an ik constraint with a transform's mixes;
/// `error.RigClipGroupEffectMissing` when it switches a group slot's edge, edge fade or shadow where the
/// rig gives it none, or keys a group's light where nothing of the group falls away from one
/// (`RigClip.checkAgainst` says which).
pub fn init(allocator: std.mem.Allocator, skeleton: *const Skeleton, file: *const RigClip) InitError!Clip {
    const rig = &skeleton.rig;
    if (file.checkAgainst(rig.*)) |mismatch| return switch (mismatch.what) {
        .bone, .slot, .attachment, .draw_order, .constraint, .group, .group_slot => error.RigClipNameMissing,
        .deform_not_mesh, .deform_miscounted => error.RigClipDeformMismatched,
        .constraint_key_mismatched => error.RigClipConstraintKeyMismatched,
        .group_effect_missing => error.RigClipGroupEffectMissing,
    };
    var arena_state: std.heap.ArenaAllocator = .init(allocator);
    errdefer arena_state.deinit();
    const arena = arena_state.allocator();
    const clip = try owned.copy(arena, RigClip, file.*);

    const bones = try arena.alloc(BoneTracks, clip.bones.len);
    for (clip.bones, bones) |*tracks, *made| made.* = .{ .bone = @intCast(rig.findBone(tracks.bone).?), .tracks = tracks };

    const slots = try arena.alloc(SlotTracks, clip.slots.len);
    for (clip.slots, slots) |tracks, *made| {
        const times = try arena.alloc(f32, tracks.attachment.len);
        const attachments = try arena.alloc(?u16, tracks.attachment.len);
        for (tracks.attachment, times, attachments) |key, *time, *attachment| {
            time.* = key.time;
            attachment.* = if (key.name) |name| @intCast(rig.findAttachment(name).?) else null;
        }
        const deforms = try arena.alloc(Deform, tracks.deform.len);
        for (tracks.deform, deforms) |deform, *resolved| resolved.* = .{ .attachment = @intCast(rig.findAttachment(deform.attachment).?), .keys = deform.keys };
        made.* = .{ .slot = @intCast(rig.findSlot(tracks.slot).?), .color = tracks.color, .attachment_times = times, .attachments = attachments, .deforms = deforms };
    }

    const constraints = try arena.alloc(ConstraintTracks, clip.constraints.len);
    for (clip.constraints, constraints) |track, *made| {
        made.constraint = @intCast(rig.findConstraint(track.constraint).?);
        inline for (.{ "mix", "rotate", "translate", "scale", "shear" }) |name| {
            var count: usize = 0;
            for (track.keys) |key| count += @intFromBool(@field(key, name) != null);
            const keys = try arena.alloc(MixKey, count);
            var index: usize = 0;
            for (track.keys) |key| if (@field(key, name)) |value| {
                keys[index] = .{ .time = key.time, .value = value, .ease = key.ease, .curve = key.curve };
                index += 1;
            };
            @field(made, name) = keys;
        }
        var count: usize = 0;
        for (track.keys) |key| count += @intFromBool(key.bend != null);
        made.bend = try arena.alloc(BendKey, count);
        var index: usize = 0;
        for (track.keys) |key| if (key.bend) |bend| {
            made.bend[index] = .{ .time = key.time, .bend = bend };
            index += 1;
        };
    }

    const groups = try arena.alloc(GroupTracks, clip.groups.len);
    for (clip.groups, groups) |track, *made| {
        const group_slots = try arena.alloc(GroupSlotTracks, track.slots.len);
        for (track.slots, group_slots) |keyed, *slot| slot.* = .{
            .slot = @intCast(rig.findSlot(keyed.slot).?),
            .tone = keyed.tone,
            .edge = keyed.edge,
            .edge_fade = keyed.edge_fade,
            .shadow = keyed.shadow,
        };
        made.* = .{ .group = @intCast(rig.findGroup(track.group).?), .light = track.light, .slots = group_slots };
    }

    const draw_orders = try arena.alloc(DrawOrder, clip.draw_order.len);
    for (clip.draw_order, draw_orders) |key, *made| {
        const order = try arena.alloc(u16, key.order.len);
        for (key.order, order) |name, *slot| slot.* = @intCast(rig.findSlot(name).?);
        const anchor: ?Anchor = if (key.after) |name| .{ .slot = @intCast(rig.findSlot(name).?), .side = .after } else if (key.before) |name| .{ .slot = @intCast(rig.findSlot(name).?), .side = .before } else null;
        made.* = .{ .time = key.time, .order = order, .anchor = anchor };
    }

    const names = try clip.listEventNames(arena);
    const events = try arena.alloc(Event, clip.events.len);
    for (clip.events, events) |key, *made| {
        const id = for (names, 0..) |name, index| {
            if (std.mem.eql(u8, name, key.name)) break index;
        } else unreachable; // every event's name is listed
        made.* = .{ .time = key.time, .id = @intCast(id) };
    }
    return .{ .arena = arena_state, .duration = clip.duration, .bones = bones, .slots = slots, .constraints = constraints, .groups = groups, .draw_orders = draw_orders, .events = events };
}

pub fn deinit(self: *Clip) void {
    self.arena.deinit();
}

/// The key a track is in at `time`, and how far toward the next: `null` before the first key.
fn findSpan(comptime Key: type, keys: []const Key, time: f32) ?struct { index: usize, fraction: f32 } {
    if (keys.len == 0 or time < keys[0].time) return null;
    // The last key at or before `time`: keys are in time order, so a binary search.
    var low: usize = 0;
    var high: usize = keys.len;
    while (high - low > 1) {
        const middle = (low + high) / 2;
        if (keys[middle].time <= time) low = middle else high = middle;
    }
    if (low + 1 == keys.len) return .{ .index = low, .fraction = 0 };
    const span = keys[low + 1].time - keys[low].time;
    return .{ .index = low, .fraction = if (span <= 0) 1 else (time - keys[low].time) / span };
}

/// How far along a key's easing is at `fraction` of its way to the next.
fn ease(key: anytype, fraction: f32) f32 {
    return switch (key.ease) {
        .linear => fraction,
        .stepped => 0,
        .bezier => math.easing.cubicBezier(key.curve[0], key.curve[1], key.curve[2], key.curve[3], fraction),
        .in_quad => math.easing.inQuad(fraction),
        .out_quad => math.easing.outQuad(fraction),
        .in_out_quad => math.easing.inOutQuad(fraction),
        .in_cubic => math.easing.inCubic(fraction),
        .out_cubic => math.easing.outCubic(fraction),
        .in_out_cubic => math.easing.inOutCubic(fraction),
        .in_back => math.easing.inBack(fraction),
        .out_back => math.easing.outBack(fraction),
        .in_out_back => math.easing.inOutBack(fraction),
    };
}

/// A rotation track at `time`, in degrees: the way from one key to the next the short way round, as a
/// turn of more than half needs a key between. `null` before its first key, or with none.
pub fn sampleRotate(keys: []const RigClip.RotateKey, time: f32) ?f32 {
    const span = findSpan(RigClip.RotateKey, keys, time) orelse return null;
    const from = keys[span.index];
    if (span.fraction == 0) return from.angle;
    var delta = keys[span.index + 1].angle - from.angle;
    delta -= 360 * @round(delta / 360);
    return from.angle + delta * ease(from, span.fraction);
}

/// A translation, scale or shear track at `time`.
pub fn samplePair(keys: []const RigClip.PairKey, time: f32) ?[2]f32 {
    const span = findSpan(RigClip.PairKey, keys, time) orelse return null;
    const from = keys[span.index];
    if (span.fraction == 0) return .{ from.x, from.y };
    const to = keys[span.index + 1];
    const along = ease(from, span.fraction);
    return .{ from.x + (to.x - from.x) * along, from.y + (to.y - from.y) * along };
}

/// A color track at `time`.
pub fn sampleColor(keys: []const RigClip.ColorKey, time: f32) ?math.Color {
    const span = findSpan(RigClip.ColorKey, keys, time) orelse return null;
    const from = keys[span.index];
    const to = if (span.fraction == 0) from else keys[span.index + 1];
    const along = ease(from, span.fraction);
    var mixed: [4]f32 = undefined;
    for (&mixed, from.color, to.color) |*channel, a, b| channel.* = a + (b - a) * along;
    return .{ .r = mixed[0], .g = mixed[1], .b = mixed[2], .a = mixed[3] };
}

/// A constraint's mix track at `time`; `null` before its first key, or with none.
pub fn sampleMix(keys: []const MixKey, time: f32) ?f32 {
    const span = findSpan(MixKey, keys, time) orelse return null;
    const from = keys[span.index];
    if (span.fraction == 0) return from.value;
    // Held to 0 to 1, what a mix is, where a curve that overshoots would carry it past.
    return std.math.clamp(from.value + (keys[span.index + 1].value - from.value) * ease(from, span.fraction), 0, 1);
}

/// An ik chain's bend at `time`, which steps; `null` before its first key, or with none.
pub fn sampleBend(keys: []const BendKey, time: f32) ?asset.Rig.Constraint.Bend {
    const span = findSpan(BendKey, keys, time) orelse return null;
    return keys[span.index].bend;
}

/// A group's light at `time`, in degrees: the way from one key to the next the short way round, as a
/// rotation's. `null` before its first key, or with none.
pub fn sampleLight(keys: []const RigClip.LightKey, time: f32) ?f32 {
    const span = findSpan(RigClip.LightKey, keys, time) orelse return null;
    const from = keys[span.index];
    if (span.fraction == 0) return from.angle;
    var delta = keys[span.index + 1].angle - from.angle;
    delta -= 360 * @round(delta / 360);
    return from.angle + delta * ease(from, span.fraction);
}

/// A group slot's tone at `time`, held to 0 or more where a curve that overshoots would carry it below;
/// `null` before its first key, or with none.
pub fn sampleTone(keys: []const RigClip.ToneKey, time: f32) ?f32 {
    const span = findSpan(RigClip.ToneKey, keys, time) orelse return null;
    const from = keys[span.index];
    if (span.fraction == 0) return from.tone;
    return @max(from.tone + (keys[span.index + 1].tone - from.tone) * ease(from, span.fraction), 0);
}

/// Whether a group slot's effect is on at `time`, which steps; `null` before its first key, or with none.
pub fn sampleSwitch(keys: []const RigClip.SwitchKey, time: f32) ?bool {
    const span = findSpan(RigClip.SwitchKey, keys, time) orelse return null;
    return keys[span.index].on;
}

/// A deform's offsets at `time`; `null` before its first key, or with none.
pub fn sampleDeform(keys: []const RigClip.DeformKey, time: f32) ?DeformSample {
    const span = findSpan(RigClip.DeformKey, keys, time) orelse return null;
    const from = keys[span.index];
    if (span.fraction == 0) return .{ .from = from.offsets, .to = from.offsets, .along = 0 };
    return .{ .from = from.offsets, .to = keys[span.index + 1].offsets, .along = ease(from, span.fraction) };
}

/// The attachment a slot's track shows at `time`; `null` before its first key, and the outer optional
/// set but empty for a key showing nothing.
pub fn sampleAttachment(slot: SlotTracks, time: f32) ??u16 {
    const Key = extern struct { time: f32 };
    // The times as keys, for the one search.
    const keys: []const Key = @ptrCast(slot.attachment_times);
    const span = findSpan(Key, keys, time) orelse return null;
    return slot.attachments[span.index];
}

/// The draw-order key at `time`; `null` before the first.
pub fn sampleDrawOrder(self: Clip, time: f32) ?DrawOrder {
    const span = findSpan(DrawOrder, self.draw_orders, time) orelse return null;
    return self.draw_orders[span.index];
}

/// Each event from `from` up to `to` — at or after `from`, before `to`, or at `to` too when
/// `through_end` — in time order, each handed to `found`. Within one pass of the clip: a loop's wrap is
/// two calls.
pub fn findEvents(self: Clip, from: f32, to: f32, through_end: bool, context: anytype, comptime found: fn (@TypeOf(context), Event) void) void {
    for (self.events) |event| {
        if (event.time < from) continue;
        if (event.time > to or (event.time == to and !through_end)) break;
        found(context, event);
    }
}

/// Clips for tests.
pub const testing = struct {
    /// A clip of `Skeleton.testing.constraint_rig_json` keying both its constraints.
    pub const constraint_clip_json =
        \\{"format": "egg9.rig_clip", "version": 3, "rig": "00000000-0000-4000-8000-0000000000a1", "duration": 1,
        \\ "constraints": [{"constraint": "follow", "keys": [{"time": 0.5, "rotate": 0.8}]},
        \\                 {"constraint": "reach", "keys": [{"time": 0, "mix": 0, "ease": "in_quad"}, {"time": 0.5, "bend": "negative"}, {"time": 1, "mix": 1}]}]}
    ;

    /// A clip of `Skeleton.testing.group_rig_json` keying its group: the light from 170° to −170° over the
    /// second, `limb`'s tone from 1 to 0, its edge on from half way, its edge's fade off from the start
    /// and its shadow off from half way.
    pub const group_clip_json =
        \\{"format": "egg9.rig_clip", "version": 4, "rig": "00000000-0000-4000-8000-0000000000a1", "duration": 1,
        \\ "groups": [{"group": "figure", "light": [{"time": 0, "angle": 170}, {"time": 1, "angle": -170}],
        \\             "slots": [{"slot": "limb", "tone": [{"time": 0, "tone": 1}, {"time": 1, "tone": 0}], "edge": [{"time": 0.5, "on": true}],
        \\                        "edge_fade": [{"time": 0, "on": false}], "shadow": [{"time": 0.5, "on": false}]}]}]}
    ;

    /// A clip of `Skeleton.testing.layer_rig_json` for a lower layer: over a second the back leg turned
    /// 20° and the torso 40°, the weapon showing the sword, the legs in their order and from half way
    /// swapped around the body, and a `step` at a quarter.
    pub const legs_clip_json =
        \\{"format": "egg9.rig_clip", "version": 5, "rig": "00000000-0000-4000-8000-0000000000a1", "duration": 1,
        \\ "bones": [{"bone": "leg_back", "rotate": [{"time": 0, "angle": 20}]}, {"bone": "torso", "rotate": [{"time": 0, "angle": 40}]}],
        \\ "slots": [{"slot": "weapon", "attachment": [{"time": 0, "name": "sword"}]}],
        \\ "draw_order": [{"time": 0, "order": ["back", "front"]}, {"time": 0.5, "order": ["front", "back"]}],
        \\ "events": [{"time": 0.25, "name": "step"}]}
    ;

    /// A clip of `Skeleton.testing.layer_rig_json` for an upper layer: over two seconds the arm turned 90°
    /// and the front leg −30°, the weapon showing the axe, the weapon and the front leg drawn in front of
    /// the body, and a `swing` at half a second.
    pub const upper_clip_json =
        \\{"format": "egg9.rig_clip", "version": 5, "rig": "00000000-0000-4000-8000-0000000000a1", "duration": 2,
        \\ "bones": [{"bone": "arm", "rotate": [{"time": 0, "angle": 90}]}, {"bone": "leg_front", "rotate": [{"time": 0, "angle": -30}]}],
        \\ "slots": [{"slot": "weapon", "attachment": [{"time": 0, "name": "axe"}]}],
        \\ "draw_order": [{"time": 0, "order": ["weapon", "front"], "after": "body"}],
        \\ "events": [{"time": 0.5, "name": "swing"}]}
    ;

    const clip_json =
        \\{"format": "egg9.rig_clip", "version": 5, "rig": "00000000-0000-4000-8000-0000000000a1", "duration": 1,
        \\ "bones": [{"bone": "arm", "rotate": [{"time": 0, "angle": 0}, {"time": 0.5, "angle": 90, "ease": "stepped"}, {"time": 0.75, "angle": 0}],
        \\            "translate": [{"time": 0.5, "x": 2, "y": -2, "ease": "out_quad"}, {"time": 1, "x": 4, "y": 0}]}],
        \\ "slots": [{"slot": "item", "attachment": [{"time": 0.25, "name": "axe"}, {"time": 0.5, "name": null}],
        \\            "color": [{"time": 0, "color": [1, 1, 1, 1]}, {"time": 1, "color": [1, 0, 0, 0]}]}],
        \\ "draw_order": [{"time": 0.5, "order": ["item", "body"]}, {"time": 0.75, "order": ["body"], "after": "item"}],
        \\ "events": [{"time": 0, "name": "start"}, {"time": 0.5, "name": "hit"}, {"time": 1, "name": "start"}]}
    ;
};

test "a clip resolves its names to the skeleton's indices, and refuses one the rig lacks" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try asset.Rig.parse(arena.allocator(), Skeleton.testing.rig_json);
    var skeleton = try Skeleton.init(std.testing.allocator, &rig, &Skeleton.testing.sizes, null);
    defer skeleton.deinit();
    const file = try RigClip.parse(arena.allocator(), testing.clip_json);
    var clip = try init(std.testing.allocator, &skeleton, &file);
    defer clip.deinit();
    try std.testing.expectEqual(@as(u16, 1), clip.bones[0].bone);
    try std.testing.expectEqual(@as(u16, 1), clip.slots[0].slot);
    try std.testing.expectEqualSlices(?u16, &.{ 1, null }, clip.slots[0].attachments);
    try std.testing.expectEqualSlices(u16, &.{ 1, 0 }, clip.draw_orders[0].order);
    try std.testing.expectEqual(@as(?Anchor, null), clip.draw_orders[0].anchor);
    try std.testing.expectEqual(Anchor{ .slot = 1, .side = .after }, clip.draw_orders[1].anchor.?);
    // `start` is the first name, `hit` the second, and `start` again keeps its id.
    try std.testing.expectEqual(@as(u16, 0), clip.events[2].id);
    try std.testing.expectEqual(@as(u16, 1), clip.events[1].id);

    const other = try RigClip.parse(arena.allocator(), "{\"format\": \"egg9.rig_clip\", \"version\": 1, \"rig\": \"00000000-0000-4000-8000-0000000000a1\", \"duration\": 1, \"bones\": [{\"bone\": \"tail\"}]}");
    try std.testing.expectError(error.RigClipNameMissing, init(std.testing.allocator, &skeleton, &other));
    // The sword is drawn as its quad: it has no vertices to move.
    const quad = try RigClip.parse(arena.allocator(), "{\"format\": \"egg9.rig_clip\", \"version\": 2, \"rig\": \"00000000-0000-4000-8000-0000000000a1\", \"duration\": 1, \"slots\": [{\"slot\": \"item\", \"deform\": [{\"attachment\": \"sword\", \"keys\": [{\"time\": 0, \"offsets\": []}]}]}]}");
    try std.testing.expectError(error.RigClipDeformMismatched, init(std.testing.allocator, &skeleton, &quad));
}

test "a deform resolves to its mesh's index, refuses offsets not one per vertex, and eases between its keys" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try asset.Rig.parse(arena.allocator(), Skeleton.testing.mesh_rig_json);
    var skeleton = try Skeleton.init(std.testing.allocator, &rig, &Skeleton.testing.mesh_sizes, null);
    defer skeleton.deinit();
    const file = try RigClip.parse(arena.allocator(),
        \\{"format": "egg9.rig_clip", "version": 2, "rig": "00000000-0000-4000-8000-0000000000a1", "duration": 1,
        \\ "slots": [{"slot": "body", "deform": [{"attachment": "weighted", "keys": [
        \\   {"time": 0.5, "offsets": [[0, 0], [2, 4], [0, 0]], "ease": "out_quad"}, {"time": 1, "offsets": [[0, 0], [4, 0], [0, 0]]}]}]}]}
    );
    var clip = try init(std.testing.allocator, &skeleton, &file);
    defer clip.deinit();
    const deform = clip.slots[0].deforms[0];
    try std.testing.expectEqual(@as(u16, 1), deform.attachment);
    try std.testing.expectEqual(@as(?DeformSample, null), sampleDeform(deform.keys, 0.25));
    // Out-quad half way is three quarters: (2, 4) three quarters toward (4, 0).
    const eased = sampleDeform(deform.keys, 0.75).?.offset(1);
    try std.testing.expectApproxEqAbs(@as(f32, 3.5), eased.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 1), eased.y, 1e-5);
    try std.testing.expectEqual(math.Vec2f{ .x = 4, .y = 0 }, sampleDeform(deform.keys, 1).?.offset(1));

    // The weighted mesh has three vertices, not two.
    const short = try RigClip.parse(arena.allocator(), "{\"format\": \"egg9.rig_clip\", \"version\": 2, \"rig\": \"00000000-0000-4000-8000-0000000000a1\", \"duration\": 1, \"slots\": [{\"slot\": \"body\", \"deform\": [{\"attachment\": \"weighted\", \"keys\": [{\"time\": 0, \"offsets\": [[0, 0], [0, 0]]}]}]}]}");
    try std.testing.expectError(error.RigClipDeformMismatched, init(std.testing.allocator, &skeleton, &short));
}

test "a clip resolving runs out of memory at every allocation, leaving nothing" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try asset.Rig.parse(arena.allocator(), Skeleton.testing.rig_json);
    var skeleton = try Skeleton.init(std.testing.allocator, &rig, &Skeleton.testing.sizes, null);
    defer skeleton.deinit();
    const file = try RigClip.parse(arena.allocator(), testing.clip_json);
    var index: usize = 0;
    while (true) : (index += 1) {
        var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = index });
        var clip = init(failing.allocator(), &skeleton, &file) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        clip.deinit();
        if (!failing.has_induced_failure) break;
    }
}

test "a track holds its first key's value from it, eases toward the next and holds the last" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const file = try RigClip.parse(arena.allocator(), testing.clip_json);
    const rotate = file.bones[0].rotate;
    try std.testing.expectEqual(@as(?f32, 0), sampleRotate(rotate, 0));
    try std.testing.expectApproxEqAbs(@as(f32, 45), sampleRotate(rotate, 0.25).?, 1e-4);
    // Stepped: holds 90 until the next key, then is it.
    try std.testing.expectEqual(@as(?f32, 90), sampleRotate(rotate, 0.7));
    try std.testing.expectEqual(@as(?f32, 0), sampleRotate(rotate, 0.9));

    const translate = file.bones[0].translate;
    // Before its first key, a track says nothing: the rest pose, or what is mixed under it, stands.
    try std.testing.expectEqual(@as(?[2]f32, null), samplePair(translate, 0.25));
    // Out-quad halfway is three quarters of the way.
    const eased = samplePair(translate, 0.75).?;
    try std.testing.expectApproxEqAbs(@as(f32, 3.5), eased[0], 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, -0.5), eased[1], 1e-5);
    try std.testing.expectEqual(@as(?[2]f32, .{ 4, 0 }), samplePair(translate, 1));

    const color = sampleColor(file.slots[0].color, 0.5).?;
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), color.g, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 1), color.r, 1e-6);
}

test "a turn between keys goes the short way round" {
    const keys = [_]RigClip.RotateKey{ .{ .time = 0, .angle = 170 }, .{ .time = 1, .angle = -170 } };
    // From 170 to -170 is 20 degrees through 180, not 340 back through 0.
    try std.testing.expectApproxEqAbs(@as(f32, 180), sampleRotate(&keys, 0.5).?, 1e-4);
}

test "attachments and draw orders step, and events are found once each within a span" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try asset.Rig.parse(arena.allocator(), Skeleton.testing.rig_json);
    var skeleton = try Skeleton.init(std.testing.allocator, &rig, &Skeleton.testing.sizes, null);
    defer skeleton.deinit();
    const file = try RigClip.parse(arena.allocator(), testing.clip_json);
    var clip = try init(std.testing.allocator, &skeleton, &file);
    defer clip.deinit();

    try std.testing.expectEqual(@as(??u16, null), sampleAttachment(clip.slots[0], 0.1));
    try std.testing.expectEqual(@as(??u16, @as(?u16, 1)), sampleAttachment(clip.slots[0], 0.3));
    try std.testing.expectEqual(@as(??u16, @as(?u16, null)), sampleAttachment(clip.slots[0], 0.6));
    try std.testing.expectEqual(@as(?DrawOrder, null), clip.sampleDrawOrder(0.4));
    try std.testing.expectEqualSlices(u16, &.{ 1, 0 }, clip.sampleDrawOrder(0.5).?.order);
    try std.testing.expectEqualSlices(u16, &.{0}, clip.sampleDrawOrder(0.8).?.order);

    var found: std.ArrayList(Event) = .empty;
    defer found.deinit(std.testing.allocator);
    const Collect = struct {
        list: *std.ArrayList(Event),
        fn add(self: @This(), event: Event) void {
            self.list.append(std.testing.allocator, event) catch unreachable;
        }
    };
    const collect: Collect = .{ .list = &found };
    clip.findEvents(0, 0.5, false, collect, Collect.add);
    try std.testing.expectEqual(@as(usize, 1), found.items.len);
    clip.findEvents(0.5, 1, false, collect, Collect.add);
    try std.testing.expectEqual(@as(usize, 2), found.items.len);
    // The end's own event, once a span reaches it.
    clip.findEvents(0.9, 1, true, collect, Collect.add);
    try std.testing.expectEqual(@as(usize, 3), found.items.len);
    try std.testing.expectEqual(@as(f32, 1), found.items[2].time);
}

test "a constraint track resolves to its constraint's index, each value a track of the keys naming it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try asset.Rig.parse(arena.allocator(), Skeleton.testing.constraint_rig_json);
    var skeleton = try Skeleton.init(std.testing.allocator, &rig, &.{}, null);
    defer skeleton.deinit();
    const file = try RigClip.parse(arena.allocator(), testing.constraint_clip_json);
    var clip = try init(std.testing.allocator, &skeleton, &file);
    defer clip.deinit();
    // `follow` is the rig's second constraint, `reach` its first.
    try std.testing.expectEqual(@as(u16, 1), clip.constraints[0].constraint);
    try std.testing.expectEqual(@as(u16, 0), clip.constraints[1].constraint);
    const reach = clip.constraints[1];
    // The key at 0.5 names no mix: the mix eases from 0 to 1 over the whole second, in-quad — a quarter
    // of the way at half time, a sixteenth at a quarter.
    try std.testing.expectEqual(@as(usize, 2), reach.mix.len);
    try std.testing.expectApproxEqAbs(@as(f32, 0.25), sampleMix(reach.mix, 0.5).?, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0625), sampleMix(reach.mix, 0.25).?, 1e-6);
    try std.testing.expectEqual(@as(?f32, 1), sampleMix(reach.mix, 1));
    // The bend steps from the one key naming it, nothing before it.
    try std.testing.expectEqual(@as(?asset.Rig.Constraint.Bend, null), sampleBend(reach.bend, 0.4));
    try std.testing.expectEqual(@as(?asset.Rig.Constraint.Bend, .negative), sampleBend(reach.bend, 0.5));
    try std.testing.expectEqual(@as(usize, 0), reach.rotate.len);
    const follow = clip.constraints[0];
    try std.testing.expectEqual(@as(?f32, null), sampleMix(follow.rotate, 0.25));
    try std.testing.expectEqual(@as(?f32, 0.8), sampleMix(follow.rotate, 0.75));
    try std.testing.expectEqual(@as(usize, 0), follow.mix.len);
}

test "a clip keying a constraint its rig lacks, or with the other kind's values, is refused by name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try asset.Rig.parse(arena.allocator(), Skeleton.testing.constraint_rig_json);
    var skeleton = try Skeleton.init(std.testing.allocator, &rig, &.{}, null);
    defer skeleton.deinit();
    const head = "{\"format\": \"egg9.rig_clip\", \"version\": 3, \"rig\": \"00000000-0000-4000-8000-0000000000a1\", \"duration\": 1, \"constraints\": ";
    const missing = try RigClip.parse(arena.allocator(), head ++ "[{\"constraint\": \"grip\", \"keys\": [{\"time\": 0, \"mix\": 1}]}]}");
    try std.testing.expectError(error.RigClipNameMissing, init(std.testing.allocator, &skeleton, &missing));
    // `reach` is an ik constraint, which has no rotate mix; `follow` a transform one, which has no bend.
    const rotated = try RigClip.parse(arena.allocator(), head ++ "[{\"constraint\": \"reach\", \"keys\": [{\"time\": 0, \"rotate\": 1}]}]}");
    try std.testing.expectError(error.RigClipConstraintKeyMismatched, init(std.testing.allocator, &skeleton, &rotated));
    const bent = try RigClip.parse(arena.allocator(), head ++ "[{\"constraint\": \"follow\", \"keys\": [{\"time\": 0, \"bend\": \"negative\"}]}]}");
    try std.testing.expectError(error.RigClipConstraintKeyMismatched, init(std.testing.allocator, &skeleton, &bent));
}

test "a clip of constraint tracks resolving runs out of memory at every allocation, leaving nothing" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try asset.Rig.parse(arena.allocator(), Skeleton.testing.constraint_rig_json);
    var skeleton = try Skeleton.init(std.testing.allocator, &rig, &.{}, null);
    defer skeleton.deinit();
    const file = try RigClip.parse(arena.allocator(), testing.constraint_clip_json);
    var index: usize = 0;
    while (true) : (index += 1) {
        var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = index });
        var clip = init(failing.allocator(), &skeleton, &file) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        clip.deinit();
        if (!failing.has_induced_failure) break;
    }
}

test "a mix eased by a curve that overshoots is held to 0 to 1" {
    // Out-back from 0 to 1 passes 1 by a tenth before it settles; a mix is never more than 1.
    const keys = [_]MixKey{ .{ .time = 0, .value = 0, .ease = .out_back, .curve = RigClip.default_curve }, .{ .time = 1, .value = 1, .ease = .linear, .curve = RigClip.default_curve } };
    var highest: f32 = 0;
    for (0..101) |step| highest = @max(highest, sampleMix(&keys, @as(f32, @floatFromInt(step)) / 100).?);
    try std.testing.expectEqual(@as(f32, 1), highest);
    // Out-back from 1 to 0 passes 0 by a tenth; never under it.
    const falling = [_]MixKey{ .{ .time = 0, .value = 1, .ease = .out_back, .curve = RigClip.default_curve }, .{ .time = 1, .value = 0, .ease = .linear, .curve = RigClip.default_curve } };
    var lowest: f32 = 1;
    for (0..101) |step| lowest = @min(lowest, sampleMix(&falling, @as(f32, @floatFromInt(step)) / 100).?);
    try std.testing.expectEqual(@as(f32, 0), lowest);
}

test "a group track resolves to its group's and its slots' indices, its light turned the short way round, its tone eased and its switches stepping" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try asset.Rig.parse(arena.allocator(), Skeleton.testing.group_rig_json);
    var skeleton = try Skeleton.init(std.testing.allocator, &rig, &.{}, null);
    defer skeleton.deinit();
    const file = try RigClip.parse(arena.allocator(), testing.group_clip_json);
    var clip = try init(std.testing.allocator, &skeleton, &file);
    defer clip.deinit();
    try std.testing.expectEqual(@as(u8, 0), clip.groups[0].group);
    const limb = clip.groups[0].slots[0];
    // `limb` is the rig's third slot.
    try std.testing.expectEqual(@as(u16, 2), limb.slot);
    // From 170° to −170° through 180°, not back through 0°.
    try std.testing.expectApproxEqAbs(@as(f32, 180), sampleLight(clip.groups[0].light, 0.5).?, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 0.75), sampleTone(limb.tone, 0.25).?, 1e-6);
    try std.testing.expectEqual(@as(?bool, null), sampleSwitch(limb.edge, 0.4));
    try std.testing.expectEqual(@as(?bool, true), sampleSwitch(limb.edge, 0.5));
    try std.testing.expectEqual(@as(?bool, false), sampleSwitch(limb.edge_fade, 0));
    // A tone a curve carries below 0 is held there: in-back pulls back past its start before going.
    const overshooting = [_]RigClip.ToneKey{ .{ .time = 0, .tone = 0, .ease = .in_back }, .{ .time = 1, .tone = 1 } };
    try std.testing.expectEqual(@as(?f32, 0), sampleTone(&overshooting, 0.25));
}

test "a clip keying a group its rig lacks, or switching what a group slot does not draw, is refused by name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try asset.Rig.parse(arena.allocator(), Skeleton.testing.group_rig_json);
    var skeleton = try Skeleton.init(std.testing.allocator, &rig, &.{}, null);
    defer skeleton.deinit();
    const head = "{\"format\": \"egg9.rig_clip\", \"version\": 4, \"rig\": \"00000000-0000-4000-8000-0000000000a1\", \"duration\": 1, \"groups\": ";
    const missing = try RigClip.parse(arena.allocator(), head ++ "[{\"group\": \"cape\"}]}");
    try std.testing.expectError(error.RigClipNameMissing, init(std.testing.allocator, &skeleton, &missing));
    // `head` is in no group.
    const outside = try RigClip.parse(arena.allocator(), head ++ "[{\"group\": \"figure\", \"slots\": [{\"slot\": \"head\"}]}]}");
    try std.testing.expectError(error.RigClipNameMissing, init(std.testing.allocator, &skeleton, &outside));
    // `body` casts no shadow.
    const shadowless = try RigClip.parse(arena.allocator(), head ++ "[{\"group\": \"figure\", \"slots\": [{\"slot\": \"body\", \"shadow\": [{\"time\": 0, \"on\": true}]}]}]}");
    try std.testing.expectError(error.RigClipGroupEffectMissing, init(std.testing.allocator, &skeleton, &shadowless));
}
