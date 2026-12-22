//! The rig clip format: one animation of a rig — its bones moved, turned, scaled and sheared over
//! time, its slots' parts swapped and tinted, its draw order changed, its constraints' mixes eased, its
//! groups' light turned and their slots' looks changed, and named events — an asset of its own that
//! names its rig, so a rig gains moves without its file changing (`Rig.zig`).
//!
//! ```json
//! {
//!   "format": "egg9.rig_clip", "version": 5,
//!   "rig": "<rig uuid>",
//!   "duration": 0.6,
//!   "bones": [
//!     { "bone": "arm_r",
//!       "rotate": [{ "time": 0, "angle": 0, "ease": "out_back" }, { "time": 0.2, "angle": -120 }],
//!       "scale": [{ "time": 0.2, "x": 1.2, "y": 0.8, "ease": "bezier", "curve": [0.3, 0, 0.2, 1] }] }
//!   ],
//!   "slots": [
//!     { "slot": "hand_r_item", "attachment": [{ "time": 0.1, "name": "sword_smear" }, { "time": 0.3, "name": "sword" }],
//!       "color": [{ "time": 0, "color": [1, 1, 1, 1] }] },
//!     { "slot": "body",
//!       "deform": [{ "attachment": "belly", "keys": [{ "time": 0, "offsets": [[0, 0], [0, 4], [0, 0]], "ease": "out_back" },
//!                                                    { "time": 0.3, "offsets": [[0, 0], [0, 0], [0, 0]] }] }] }
//!   ],
//!   "draw_order": [{ "time": 0.15, "order": ["arm_l", "body", "hand_r_item"] },
//!                  { "time": 0.4, "order": ["hand_r_item"], "after": "body" }],
//!   "constraints": [
//!     { "constraint": "reach_r", "keys": [{ "time": 0, "mix": 0 }, { "time": 0.2, "mix": 1, "bend": "positive" }] }
//!   ],
//!   "groups": [
//!     { "group": "figure", "light": [{ "time": 0, "angle": 135 }, { "time": 0.3, "angle": 45, "ease": "out_quad" }],
//!       "slots": [{ "slot": "hand_r_item", "tone": [{ "time": 0, "tone": 1 }, { "time": 0.3, "tone": 0.7 }],
//!                   "edge": [{ "time": 0.3, "on": false }], "shadow": [{ "time": 0.1, "on": false }] }] }
//!   ],
//!   "events": [{ "time": 0.18, "name": "hit" }]
//! }
//! ```
//!
//! **Values are relative to the rig's own pose**, so a clip plays on any rig of the same bones however
//! each stands at rest: a rotation and a translation are added to the bone's, a scale multiplies it, a
//! shear is added. A bone, a slot or a channel a clip leaves out stays at the rig's pose — or wherever
//! another clip mixed over it leaves it.
//!
//! **Each key holds from its time, easing toward the next** by its `ease` — `linear`, `stepped` (no
//! change until the next), a named curve, or `bezier` by its `curve`'s two control points
//! (x1, y1, x2, y2, CSS's `cubic-bezier`) — and the last holds to the end. Keys are in time order, from
//! 0 to `duration` seconds. An attachment key and a draw-order key step. An event is reported each time
//! playback passes it.
//!
//! **A draw-order key places the slots it names, and only those** (`DrawOrderKey`), first behind,
//! against the order under it — the rig's, or what the layers below the clip's left (`engine.rig2d`) —
//! every other slot keeping its place there. With an anchor, `after` or `before` a slot it does not
//! name, they are drawn together directly in front of or behind it: a weapon brought in front of the
//! torso. With none, they take the places they hold in the order under it, in the key's order: two legs
//! swapped around the torso between them. A key naming every slot is the whole draw order.
//!
//! **A deform moves a mesh part's vertices** (`DeformTrack`): each key an offset per vertex, in the
//! part's own frame — its pixels, +y up — added to the vertex before any bone moves it. It is keyed
//! under a slot, and moves the mesh it names wherever it is shown.
//!
//! **A constraint track eases a constraint's mixes** (`ConstraintTrack`): each key gives the values it
//! names in place of the constraint's own — a mix from 0 to 1, and an ik chain's bend, which steps.
//! Each value is a track of the keys naming it: a key leaving it out is no key of its, so it eases from
//! the key before that names it to the one after, and a value no key names stays the constraint's own. A transform constraint's keys name
//! `rotate`, `translate`, `scale` and `shear`; an ik constraint's `mix` and `bend`.
//!
//! **A group track sets its group's look over time** (`GroupTracks`): its light's direction, in degrees
//! in the group's own `light_space`, eased the short way round — a rig drawn in views lit for each — and
//! per slot of the group its tone, eased, and whether it draws its inner edge, fades it near its bone and
//! casts its shadow (`edge`, `edge_fade`, `shadow`), which step. Each key's value is in place of the
//! rig's, as a constraint key's is: a look is not a pose to move from.
//!
//! **Versions.** A version-1 file is read as a version-2 file without deforms, either as a version-3
//! file without constraint tracks, any before 4 as a version-4 file without group tracks, and any as a
//! version-5 file whose draw-order keys have no anchor (`Rig.zig`'s versions).
//!
//! What is named — the rig's bones, slots, attachments, constraints and groups, a group's slots and what
//! they have to switch, and a deform's vertices — is checked against the rig where both are read
//! (`checkAgainst`): the build, and whatever plays the clip.

const std = @import("std");
const envelope = @import("envelope.zig");
const isUuidText = @import("uuid_text.zig").isUuidText;
const Rig = @import("Rig.zig");

const RigClip = @This();

/// What `registry.json` stores for a rig clip: nothing (`src/assets/CLAUDE.md`).
pub const MetaData = struct {};

pub const format_name = "egg9.rig_clip";
pub const format_version = 5;
/// The oldest version read, as a file of this version without what later ones added.
pub const oldest_format_version = 1;

/// How a key eases toward the next.
pub const Ease = enum {
    linear,
    /// Holds its value until the next key.
    stepped,
    /// By the key's `curve`.
    bezier,
    in_quad,
    out_quad,
    in_out_quad,
    in_cubic,
    out_cubic,
    in_out_cubic,
    /// Pulls back before going: a wind-up.
    in_back,
    /// Overshoots and settles: a hit landing.
    out_back,
    in_out_back,
};

/// A `bezier` key's control points, x1, y1, x2, y2: each x from 0 to 1, each y any value — past 0 or
/// 1 overshooting. CSS's `ease`, unless said.
pub const Curve = [4]f32;
pub const default_curve: Curve = .{ 0.25, 0.1, 0.25, 1 };

pub const RotateKey = struct {
    time: f32,
    /// Degrees, counterclockwise, added to the bone's own.
    angle: f32,
    ease: Ease = .linear,
    curve: Curve = default_curve,
};

/// A translation (added), a scale (multiplying) or a shear (degrees, added) key.
pub const PairKey = struct {
    time: f32,
    x: f32,
    y: f32,
    ease: Ease = .linear,
    curve: Curve = default_curve,
};

pub const BoneTracks = struct {
    bone: []const u8,
    rotate: []const RotateKey = &.{},
    translate: []const PairKey = &.{},
    scale: []const PairKey = &.{},
    shear: []const PairKey = &.{},
};

pub const AttachmentKey = struct {
    time: f32,
    /// An attachment of the rig, or none to show nothing.
    name: ?[]const u8,
};

pub const ColorKey = struct {
    time: f32,
    /// Linear RGBA, in place of the slot's own.
    color: [4]f32,
    ease: Ease = .linear,
    curve: Curve = default_curve,
};

/// One offset per vertex of a mesh part, in its own frame — its pixels, +y up — added to each vertex.
pub const DeformKey = struct {
    time: f32,
    offsets: []const [2]f32,
    ease: Ease = .linear,
    curve: Curve = default_curve,
};

/// A mesh part's vertices moved over time.
pub const DeformTrack = struct {
    /// A mesh attachment of the rig.
    attachment: []const u8,
    keys: []const DeformKey,
};

pub const SlotTracks = struct {
    slot: []const u8,
    attachment: []const AttachmentKey = &.{},
    color: []const ColorKey = &.{},
    deform: []const DeformTrack = &.{},
};

/// Slots placed in the draw order from this key's time to the next, the rest where the order under the
/// clip has them.
pub const DrawOrderKey = struct {
    time: f32,
    /// Slots of the rig, once each, first behind: with an anchor, drawn together beside it; with none,
    /// in the places they hold in the order under the clip. Every slot is the whole draw order.
    order: []const []const u8,
    /// A slot the key does not name that they are drawn directly in front of.
    after: ?[]const u8 = null,
    /// A slot the key does not name that they are drawn directly behind.
    before: ?[]const u8 = null,

    /// Its anchor, `after` or `before`; none for a key placing its slots where they are.
    pub fn anchor(self: DrawOrderKey) ?[]const u8 {
        return self.after orelse self.before;
    }
};

/// A constraint's values from this key's time, each named in place of the constraint's own. A value left
/// out is keyed by the keys of the track that name it, before and after this one; one no key names is
/// the constraint's own.
pub const ConstraintKey = struct {
    time: f32,
    /// An ik constraint's mix, from 0 to 1.
    mix: ?f32 = null,
    /// A transform constraint's mixes, each from 0 to 1.
    rotate: ?f32 = null,
    translate: ?f32 = null,
    scale: ?f32 = null,
    shear: ?f32 = null,
    /// An ik constraint's bend, which steps: it holds from its key's time to the next key naming one.
    bend: ?Rig.Constraint.Bend = null,
    ease: Ease = .linear,
    curve: Curve = default_curve,

    /// Whether it names a value of a transform constraint's.
    pub fn hasTransformValue(self: ConstraintKey) bool {
        return self.rotate != null or self.translate != null or self.scale != null or self.shear != null;
    }

    /// Whether it names a value of an ik constraint's.
    pub fn hasIkValue(self: ConstraintKey) bool {
        return self.mix != null or self.bend != null;
    }
};

/// A constraint of the rig's mixes eased over time.
pub const ConstraintTrack = struct {
    /// A constraint of the rig.
    constraint: []const u8,
    keys: []const ConstraintKey,
};

/// A group's light from this key's time: degrees counterclockwise from +x in the group's `light_space`,
/// in place of the group's own, eased toward the next the short way round.
pub const LightKey = struct {
    time: f32,
    angle: f32,
    ease: Ease = .linear,
    curve: Curve = default_curve,
};

/// A group slot's tone from this key's time, in place of the slot's own: 0 or more.
pub const ToneKey = struct {
    time: f32,
    tone: f32,
    ease: Ease = .linear,
    curve: Curve = default_curve,
};

/// Whether a group slot's effect is drawn from this key's time to the next, which it steps to.
pub const SwitchKey = struct {
    time: f32,
    on: bool,
};

/// A slot of a group's look over time.
pub const GroupSlotTracks = struct {
    /// A slot of the group.
    slot: []const u8,
    tone: []const ToneKey = &.{},
    /// Whether it draws the group's inner edge on the earlier slots it lies over: the group's must have
    /// one.
    edge: []const SwitchKey = &.{},
    /// Whether its inner edge fades near its bone: the slot must have an `edge_fade`.
    edge_fade: []const SwitchKey = &.{},
    /// Whether it casts its shadow: the slot must have a `shadow`.
    shadow: []const SwitchKey = &.{},
};

/// A group of the rig's look over time.
pub const GroupTracks = struct {
    /// A group of the rig.
    group: []const u8,
    light: []const LightKey = &.{},
    slots: []const GroupSlotTracks = &.{},
};

pub const EventKey = struct {
    time: f32,
    name: []const u8,
};

/// The rig's uuid, as text.
rig: []const u8,
/// Seconds: where a loop wraps and a clip played once ends.
duration: f32,
bones: []const BoneTracks = &.{},
slots: []const SlotTracks = &.{},
draw_order: []const DrawOrderKey = &.{},
constraints: []const ConstraintTrack = &.{},
groups: []const GroupTracks = &.{},
events: []const EventKey = &.{},

pub const ValidateError = error{
    RigClipRigNotUuid,
    RigClipDurationInvalid,
    RigClipKeyTimeInvalid,
    RigClipKeysUnordered,
    RigClipValueNotFinite,
    RigClipCurveInvalid,
    RigClipBoneRepeated,
    RigClipSlotRepeated,
    /// Deforms naming one attachment twice in the clip, from one slot's tracks or two.
    RigClipDeformRepeated,
    /// A deform's keys not each an offset for as many vertices as the first's.
    RigClipDeformMiscounted,
    /// Two tracks of one constraint.
    RigClipConstraintRepeated,
    /// A constraint key's mix not from 0 to 1.
    RigClipConstraintMixInvalid,
    /// Two tracks of one group.
    RigClipGroupRepeated,
    /// Two tracks of one slot in a group's.
    RigClipGroupSlotRepeated,
    /// A tone key's tone below 0.
    RigClipToneInvalid,
    /// A draw-order key both `after` and `before` a slot, or anchored on a slot it names.
    RigClipDrawOrderAnchorInvalid,
    RigNameEmpty,
    RigNameNotUtf8,
};

pub const ParseError = std.json.ParseError(std.json.Scanner) || std.json.ParseFromValueError || error{ RigClipFileUnrecognized, RigClipVersionUnsupported } || ValidateError;

/// A clip from its file. Every string and slice is owned by `allocator` — pass an arena. The envelope
/// first (`RigClipFileUnrecognized`, `RigClipVersionUnsupported` for a version not from
/// `oldest_format_version` to `format_version`), then `validate`'s errors.
pub fn parse(allocator: std.mem.Allocator, bytes: []const u8) ParseError!RigClip {
    const root = try std.json.parseFromSliceLeaky(std.json.Value, allocator, bytes, .{});
    var object = envelope.checkEnvelopeVersions(root, format_name, oldest_format_version, format_version) catch |err| return switch (err) {
        error.OtherFormat => error.RigClipFileUnrecognized,
        error.VersionUnsupported => error.RigClipVersionUnsupported,
    };
    _ = object.swapRemove("format");
    _ = object.swapRemove("version");
    const clip = try std.json.parseFromValueLeaky(RigClip, allocator, .{ .object = object }, .{});
    try clip.validate();
    return clip;
}

/// Refuses a clip that is not whole by itself: a rig that is not a version-4 uuid, a duration not
/// positive and finite, a key outside 0 to the duration or before the one ahead of it in its track, a
/// value not finite, a bezier's x outside 0 to 1, a bone or a slot given tracks twice, deforms naming
/// one attachment twice in the clip, a deform's keys of different lengths, a constraint given tracks
/// twice, a constraint key's mix not from 0 to 1, a group given tracks twice or a slot twice in one, a
/// tone below 0, a draw-order key anchored both after and before or on a slot it names, and a name
/// empty or not UTF-8. That what it names is its rig's is `checkAgainst`'s.
pub fn validate(self: RigClip) ValidateError!void {
    if (!isUuidText(self.rig)) return error.RigClipRigNotUuid;
    if (!std.math.isFinite(self.duration) or self.duration <= 0) return error.RigClipDurationInvalid;
    for (self.bones, 0..) |tracks, index| {
        try Rig.checkName(tracks.bone);
        for (self.bones[0..index]) |earlier| if (std.mem.eql(u8, earlier.bone, tracks.bone)) return error.RigClipBoneRepeated;
        try self.checkKeys(RotateKey, tracks.rotate);
        for (tracks.rotate) |key| try checkFinite(&.{key.angle});
        inline for (.{ "translate", "scale", "shear" }) |channel| {
            const keys = @field(tracks, channel);
            try self.checkKeys(PairKey, keys);
            for (keys) |key| try checkFinite(&.{ key.x, key.y });
        }
    }
    for (self.slots, 0..) |tracks, index| {
        try Rig.checkName(tracks.slot);
        for (self.slots[0..index]) |earlier| if (std.mem.eql(u8, earlier.slot, tracks.slot)) return error.RigClipSlotRepeated;
        try self.checkKeys(AttachmentKey, tracks.attachment);
        for (tracks.attachment) |key| if (key.name) |name| try Rig.checkName(name);
        try self.checkKeys(ColorKey, tracks.color);
        for (tracks.color) |key| try checkFinite(&key.color);
        for (tracks.deform, 0..) |deform, deform_index| {
            try Rig.checkName(deform.attachment);
            // A deform moves its attachment whichever slot shows it, so one attachment is deformed once
            // in the clip, from whichever slot's tracks.
            for (tracks.deform[0..deform_index]) |earlier| if (std.mem.eql(u8, earlier.attachment, deform.attachment)) return error.RigClipDeformRepeated;
            for (self.slots[0..index]) |earlier_slot| for (earlier_slot.deform) |earlier| {
                if (std.mem.eql(u8, earlier.attachment, deform.attachment)) return error.RigClipDeformRepeated;
            };
            try self.checkKeys(DeformKey, deform.keys);
            for (deform.keys) |key| {
                if (key.offsets.len != deform.keys[0].offsets.len) return error.RigClipDeformMiscounted;
                for (key.offsets) |offset| try checkFinite(&offset);
            }
        }
    }
    try self.checkKeys(DrawOrderKey, self.draw_order);
    for (self.draw_order) |key| {
        for (key.order) |slot| try Rig.checkName(slot);
        if (key.after != null and key.before != null) return error.RigClipDrawOrderAnchorInvalid;
        if (key.anchor()) |anchor| {
            try Rig.checkName(anchor);
            for (key.order) |slot| if (std.mem.eql(u8, slot, anchor)) return error.RigClipDrawOrderAnchorInvalid;
        }
    }
    for (self.constraints, 0..) |track, index| {
        try Rig.checkName(track.constraint);
        for (self.constraints[0..index]) |earlier| if (std.mem.eql(u8, earlier.constraint, track.constraint)) return error.RigClipConstraintRepeated;
        try self.checkKeys(ConstraintKey, track.keys);
        for (track.keys) |key| for ([_]?f32{ key.mix, key.rotate, key.translate, key.scale, key.shear }) |value| {
            // Not finite is outside 0 to 1 too: NaN compares false.
            if (value) |mix| if (!(mix >= 0 and mix <= 1)) return error.RigClipConstraintMixInvalid;
        };
    }
    for (self.groups, 0..) |track, index| {
        try Rig.checkName(track.group);
        for (self.groups[0..index]) |earlier| if (std.mem.eql(u8, earlier.group, track.group)) return error.RigClipGroupRepeated;
        try self.checkKeys(LightKey, track.light);
        for (track.light) |key| try checkFinite(&.{key.angle});
        for (track.slots, 0..) |slot, slot_index| {
            try Rig.checkName(slot.slot);
            for (track.slots[0..slot_index]) |earlier| if (std.mem.eql(u8, earlier.slot, slot.slot)) return error.RigClipGroupSlotRepeated;
            try self.checkKeys(ToneKey, slot.tone);
            for (slot.tone) |key| {
                try checkFinite(&.{key.tone});
                if (key.tone < 0) return error.RigClipToneInvalid;
            }
            inline for (.{ "edge", "edge_fade", "shadow" }) |name| try self.checkKeys(SwitchKey, @field(slot, name));
        }
    }
    try self.checkKeys(EventKey, self.events);
    for (self.events) |key| try Rig.checkName(key.name);
}

/// Each key within the clip and no earlier than the one before it; a curve's control points finite,
/// their x from 0 to 1.
fn checkKeys(self: RigClip, comptime Key: type, keys: []const Key) ValidateError!void {
    var last: f32 = 0;
    for (keys) |key| {
        if (!std.math.isFinite(key.time) or key.time < 0 or key.time > self.duration) return error.RigClipKeyTimeInvalid;
        if (key.time < last) return error.RigClipKeysUnordered;
        last = key.time;
        if (@hasField(Key, "curve")) {
            try checkFinite(&key.curve);
            if (key.curve[0] < 0 or key.curve[0] > 1 or key.curve[2] < 0 or key.curve[2] > 1) return error.RigClipCurveInvalid;
        }
    }
}

fn checkFinite(values: []const f32) error{RigClipValueNotFinite}!void {
    for (values) |value| if (!std.math.isFinite(value)) return error.RigClipValueNotFinite;
}

/// What a clip names that its rig lacks, and the name.
pub const Mismatch = struct {
    what: What,
    name: []const u8,

    pub const What = enum {
        bone,
        slot,
        attachment,
        draw_order,
        /// A deform of a part drawn as its quad or as a shape, which has no vertices to move; `name` the
        /// attachment.
        deform_not_mesh,
        /// A deform whose offsets are not one per vertex of its mesh; `name` the attachment.
        deform_miscounted,
        /// A constraint the rig lacks; `name` the constraint.
        constraint,
        /// A key naming a value its constraint's kind lacks — a transform constraint keyed with `mix` or
        /// `bend`, an ik constraint with `rotate`, `translate`, `scale` or `shear`; `name` the constraint.
        constraint_key_mismatched,
        /// A group the rig lacks; `name` the group.
        group,
        /// A slot keyed under a group it is not in; `name` the slot.
        group_slot,
        /// A group's effect keyed where it has none to key — a slot's edge where its group draws no inner
        /// edge, its edge's fade where it has no `edge_fade`, its shadow where it has no `shadow`, `name`
        /// the slot; the group's light where nothing of it falls away from a light — no shade and no
        /// slot's shadow — `name` the group.
        group_effect_missing,
    };
};

/// The first thing this clip names that `rig` lacks — a bone, a slot, an attachment, a constraint, a
/// group, a slot of a group — a draw order naming a slot twice or one not the rig's, its anchor
/// included (`what` = `draw_order`, `name` the slot), a deform of an attachment
/// that is no mesh or of another number of vertices, a constraint keyed with a value its kind lacks, or a
/// group's effect keyed where it has none — a slot's switch, or a light nothing falls away from. A value,
/// not an error, so a caller names the clip and the name.
pub fn checkAgainst(self: RigClip, rig: Rig) ?Mismatch {
    for (self.bones) |tracks| if (rig.findBone(tracks.bone) == null) return .{ .what = .bone, .name = tracks.bone };
    for (self.slots) |tracks| {
        if (rig.findSlot(tracks.slot) == null) return .{ .what = .slot, .name = tracks.slot };
        for (tracks.attachment) |key| if (key.name) |name| {
            if (rig.findAttachment(name) == null) return .{ .what = .attachment, .name = name };
        };
        for (tracks.deform) |deform| {
            const index = rig.findAttachment(deform.attachment) orelse return .{ .what = .attachment, .name = deform.attachment };
            const mesh = rig.attachments[index].mesh orelse return .{ .what = .deform_not_mesh, .name = deform.attachment };
            // Every key holds as many offsets as the first (`validate`).
            if (deform.keys.len > 0 and deform.keys[0].offsets.len != mesh.vertexCount()) return .{ .what = .deform_miscounted, .name = deform.attachment };
        }
    }
    for (self.draw_order) |key| {
        for (key.order, 0..) |slot, index| {
            if (rig.findSlot(slot) == null) return .{ .what = .draw_order, .name = slot };
            for (key.order[0..index]) |earlier| if (std.mem.eql(u8, earlier, slot)) return .{ .what = .draw_order, .name = slot };
        }
        if (key.anchor()) |anchor| if (rig.findSlot(anchor) == null) return .{ .what = .draw_order, .name = anchor };
    }
    for (self.constraints) |track| {
        const index = rig.findConstraint(track.constraint) orelse return .{ .what = .constraint, .name = track.constraint };
        for (track.keys) |key| {
            const mismatched = switch (rig.constraints[index].kind()) {
                .transform => key.hasIkValue(),
                .ik => key.hasTransformValue(),
            };
            if (mismatched) return .{ .what = .constraint_key_mismatched, .name = track.constraint };
        }
    }
    for (self.groups) |track| {
        const group = rig.groups[rig.findGroup(track.group) orelse return .{ .what = .group, .name = track.group }];
        if (track.light.len > 0 and group.shade == null) {
            for (group.slots) |member| {
                if (member.shadow != null) break;
            } else return .{ .what = .group_effect_missing, .name = track.group };
        }
        for (track.slots) |keyed| {
            const slot = for (group.slots) |member| {
                if (std.mem.eql(u8, member.slot, keyed.slot)) break member;
            } else return .{ .what = .group_slot, .name = keyed.slot };
            const missing = (keyed.edge.len > 0 and group.inner_edge == null) or
                (keyed.edge_fade.len > 0 and slot.edge_fade == null) or
                (keyed.shadow.len > 0 and slot.shadow == null);
            if (missing) return .{ .what = .group_effect_missing, .name = keyed.slot };
        }
    }
    return null;
}

/// The names of the clip's events, each once, in the order they first appear: what the build makes an
/// id of each. Owned by `allocator`.
pub fn listEventNames(self: RigClip, allocator: std.mem.Allocator) std.mem.Allocator.Error![]const []const u8 {
    var names: std.ArrayList([]const u8) = .empty;
    errdefer names.deinit(allocator);
    outer: for (self.events) |key| {
        for (names.items) |named| if (std.mem.eql(u8, named, key.name)) continue :outer;
        try names.append(allocator, key.name);
    }
    return names.toOwnedSlice(allocator);
}

const test_rig_uuid = "00000000-0000-4000-8000-0000000000a1";

test "a clip is read with its keys' defaults and its events named once each" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const clip = try parse(arena.allocator(),
        \\{"format": "egg9.rig_clip", "version": 1, "rig": "00000000-0000-4000-8000-0000000000a1", "duration": 1,
        \\ "bones": [{"bone": "arm", "rotate": [{"time": 0, "angle": 0, "ease": "out_back"}, {"time": 0.5, "angle": 90}],
        \\            "scale": [{"time": 0, "x": 1, "y": 1, "ease": "bezier", "curve": [0, 0, 1, 1]}]}],
        \\ "slots": [{"slot": "hand", "attachment": [{"time": 0.25, "name": null}]}],
        \\ "events": [{"time": 0.1, "name": "step"}, {"time": 0.4, "name": "hit"}, {"time": 0.6, "name": "step"}]}
    );
    try std.testing.expectEqual(Ease.out_back, clip.bones[0].rotate[0].ease);
    try std.testing.expectEqual(Ease.linear, clip.bones[0].rotate[1].ease);
    try std.testing.expectEqual(default_curve, clip.bones[0].rotate[1].curve);
    try std.testing.expectEqual(@as(usize, 0), clip.bones[0].translate.len);
    try std.testing.expectEqual(@as(?[]const u8, null), clip.slots[0].attachment[0].name);
    const names = try clip.listEventNames(arena.allocator());
    try std.testing.expectEqual(@as(usize, 2), names.len);
    try std.testing.expectEqualStrings("step", names[0]);
    try std.testing.expectEqualStrings("hit", names[1]);
}

test "a clip that is not whole is refused by name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const head = "{\"format\": \"egg9.rig_clip\", \"version\": 1, \"rig\": \"" ++ test_rig_uuid ++ "\", \"duration\": 1";
    const Case = struct { error_name: anyerror, json: []const u8 };
    const cases = [_]Case{
        .{ .error_name = error.RigClipFileUnrecognized, .json = "{\"format\": \"egg9.rig\", \"version\": 1}" },
        .{ .error_name = error.RigClipVersionUnsupported, .json = "{\"format\": \"egg9.rig_clip\", \"version\": 6}" },
        .{ .error_name = error.RigClipDeformRepeated, .json = head ++ ", \"slots\": [{\"slot\": \"a\", \"deform\": [{\"attachment\": \"m\", \"keys\": []}, {\"attachment\": \"m\", \"keys\": []}]}]}" },
        // Deformed from two slots' tracks: a deform is its attachment's, whichever slot shows it.
        .{ .error_name = error.RigClipDeformRepeated, .json = head ++ ", \"slots\": [{\"slot\": \"a\", \"deform\": [{\"attachment\": \"m\", \"keys\": []}]}, {\"slot\": \"b\", \"deform\": [{\"attachment\": \"m\", \"keys\": []}]}]}" },
        .{ .error_name = error.RigClipDeformMiscounted, .json = head ++ ", \"slots\": [{\"slot\": \"a\", \"deform\": [{\"attachment\": \"m\", \"keys\": [{\"time\": 0, \"offsets\": [[0, 0]]}, {\"time\": 1, \"offsets\": [[0, 0], [1, 1]]}]}]}]}" },
        .{ .error_name = error.RigClipKeysUnordered, .json = head ++ ", \"slots\": [{\"slot\": \"a\", \"deform\": [{\"attachment\": \"m\", \"keys\": [{\"time\": 0.5, \"offsets\": []}, {\"time\": 0, \"offsets\": []}]}]}]}" },
        .{ .error_name = error.RigClipRigNotUuid, .json = "{\"format\": \"egg9.rig_clip\", \"version\": 1, \"rig\": \"hero\", \"duration\": 1}" },
        .{ .error_name = error.RigClipDurationInvalid, .json = "{\"format\": \"egg9.rig_clip\", \"version\": 1, \"rig\": \"" ++ test_rig_uuid ++ "\", \"duration\": 0}" },
        .{ .error_name = error.RigClipKeyTimeInvalid, .json = head ++ ", \"events\": [{\"time\": 1.5, \"name\": \"x\"}]}" },
        .{ .error_name = error.RigClipKeysUnordered, .json = head ++ ", \"bones\": [{\"bone\": \"a\", \"rotate\": [{\"time\": 0.5, \"angle\": 0}, {\"time\": 0.2, \"angle\": 1}]}]}" },
        .{ .error_name = error.RigClipCurveInvalid, .json = head ++ ", \"bones\": [{\"bone\": \"a\", \"rotate\": [{\"time\": 0, \"angle\": 0, \"ease\": \"bezier\", \"curve\": [1.5, 0, 0, 1]}]}]}" },
        .{ .error_name = error.RigClipBoneRepeated, .json = head ++ ", \"bones\": [{\"bone\": \"a\"}, {\"bone\": \"a\"}]}" },
        .{ .error_name = error.RigClipSlotRepeated, .json = head ++ ", \"slots\": [{\"slot\": \"a\"}, {\"slot\": \"a\"}]}" },
        .{ .error_name = error.RigNameEmpty, .json = head ++ ", \"events\": [{\"time\": 0, \"name\": \"\"}]}" },
        .{ .error_name = error.InvalidEnumTag, .json = head ++ ", \"bones\": [{\"bone\": \"a\", \"rotate\": [{\"time\": 0, \"angle\": 0, \"ease\": \"springy\"}]}]}" },
        // Anchored both ways, or on a slot it places: no place says where they go.
        .{ .error_name = error.RigClipDrawOrderAnchorInvalid, .json = head ++ ", \"draw_order\": [{\"time\": 0, \"order\": [\"a\"], \"after\": \"b\", \"before\": \"c\"}]}" },
        .{ .error_name = error.RigClipDrawOrderAnchorInvalid, .json = head ++ ", \"draw_order\": [{\"time\": 0, \"order\": [\"a\", \"b\"], \"before\": \"b\"}]}" },
        .{ .error_name = error.RigNameEmpty, .json = head ++ ", \"draw_order\": [{\"time\": 0, \"order\": [\"a\"], \"after\": \"\"}]}" },
    };
    for (cases) |case| try std.testing.expectError(@as(ParseError, @errorCast(case.error_name)), parse(allocator, case.json));
    // An offset no JSON number spells.
    const offsets = [_][2]f32{.{ std.math.inf(f32), 0 }};
    const keys = [_]DeformKey{.{ .time = 0, .offsets = &offsets }};
    const deforms = [_]DeformTrack{.{ .attachment = "m", .keys = &keys }};
    const slots = [_]SlotTracks{.{ .slot = "a", .deform = &deforms }};
    try std.testing.expectError(error.RigClipValueNotFinite, (RigClip{ .rig = test_rig_uuid, .duration = 1, .slots = &slots }).validate());
}

test "a version-1 clip is read, and a deform with its keys' defaults" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    _ = try parse(arena.allocator(), "{\"format\": \"egg9.rig_clip\", \"version\": 1, \"rig\": \"" ++ test_rig_uuid ++ "\", \"duration\": 1}");
    const clip = try parse(arena.allocator(),
        \\{"format": "egg9.rig_clip", "version": 2, "rig": "00000000-0000-4000-8000-0000000000a1", "duration": 1,
        \\ "slots": [{"slot": "body", "deform": [{"attachment": "belly", "keys": [{"time": 0, "offsets": [[1, 2], [3, 4]], "ease": "stepped"}, {"time": 1, "offsets": [[0, 0], [0, 0]]}]}]}]}
    );
    const deform = clip.slots[0].deform[0];
    try std.testing.expectEqualStrings("belly", deform.attachment);
    try std.testing.expectEqual(Ease.stepped, deform.keys[0].ease);
    try std.testing.expectEqual(Ease.linear, deform.keys[1].ease);
    try std.testing.expectEqual([2]f32{ 3, 4 }, deform.keys[0].offsets[1]);
}

test "what a clip names is checked against its rig: each bone, slot and attachment, a draw order's slots once each and its anchor, and a deform's mesh, never a shape" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const rig = try Rig.parse(allocator,
        \\{"format": "egg9.rig", "version": 8, "bones": [{"name": "root"}, {"name": "arm", "parent": "root"}],
        \\ "slots": [{"name": "body", "bone": "root"}, {"name": "hand", "bone": "arm"}],
        \\ "attachments": [{"name": "sword", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "sword"},
        \\                 {"name": "flag", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "flag",
        \\                  "mesh": {"vertices": [[0, 0], [1, 0], [0, 1]], "triangles": [[0, 1, 2]]}},
        \\                 {"name": "limb", "shape": {"length": 10, "widths": [4, 3]}}]}
    );
    const head = "{\"format\": \"egg9.rig_clip\", \"version\": 2, \"rig\": \"" ++ test_rig_uuid ++ "\", \"duration\": 1";
    // A shape part is keyed as any part is.
    const whole = try parse(allocator, head ++ ", \"bones\": [{\"bone\": \"arm\"}], \"slots\": [{\"slot\": \"hand\", \"attachment\": [{\"time\": 0, \"name\": \"sword\"}, {\"time\": 0.5, \"name\": \"limb\"}], " ++
        "\"deform\": [{\"attachment\": \"flag\", \"keys\": [{\"time\": 0, \"offsets\": [[0, 0], [0, 1], [1, 0]]}]}]}], \"draw_order\": [{\"time\": 0, \"order\": [\"hand\", \"body\"]}]}");
    try std.testing.expectEqual(@as(?Mismatch, null), whole.checkAgainst(rig));
    // A draw order naming some slots places those alone, anchored or not.
    const partial = try parse(allocator, head ++ ", \"draw_order\": [{\"time\": 0, \"order\": [\"hand\"]}, {\"time\": 0.5, \"order\": [\"hand\"], \"after\": \"body\"}]}");
    try std.testing.expectEqual(@as(?Mismatch, null), partial.checkAgainst(rig));
    try std.testing.expectEqualStrings("body", partial.draw_order[1].anchor().?);
    try std.testing.expectEqual(@as(?[]const u8, null), partial.draw_order[0].anchor());

    const Case = struct { what: Mismatch.What, name: []const u8, json: []const u8 };
    const cases = [_]Case{
        .{ .what = .bone, .name = "leg", .json = head ++ ", \"bones\": [{\"bone\": \"leg\"}]}" },
        .{ .what = .slot, .name = "hat", .json = head ++ ", \"slots\": [{\"slot\": \"hat\"}]}" },
        .{ .what = .attachment, .name = "axe", .json = head ++ ", \"slots\": [{\"slot\": \"hand\", \"attachment\": [{\"time\": 0, \"name\": \"axe\"}]}]}" },
        .{ .what = .draw_order, .name = "boot", .json = head ++ ", \"draw_order\": [{\"time\": 0, \"order\": [\"hand\"], \"before\": \"boot\"}]}" },
        .{ .what = .draw_order, .name = "hand", .json = head ++ ", \"draw_order\": [{\"time\": 0, \"order\": [\"hand\", \"hand\"]}]}" },
        .{ .what = .draw_order, .name = "hat", .json = head ++ ", \"draw_order\": [{\"time\": 0, \"order\": [\"hand\", \"hat\"]}]}" },
        .{ .what = .attachment, .name = "cape", .json = head ++ ", \"slots\": [{\"slot\": \"body\", \"deform\": [{\"attachment\": \"cape\", \"keys\": []}]}]}" },
        .{ .what = .deform_not_mesh, .name = "sword", .json = head ++ ", \"slots\": [{\"slot\": \"body\", \"deform\": [{\"attachment\": \"sword\", \"keys\": [{\"time\": 0, \"offsets\": []}]}]}]}" },
        // A shape has no vertices to move either.
        .{ .what = .deform_not_mesh, .name = "limb", .json = head ++ ", \"slots\": [{\"slot\": \"hand\", \"deform\": [{\"attachment\": \"limb\", \"keys\": [{\"time\": 0, \"offsets\": []}]}]}]}" },
        // The flag has three vertices.
        .{ .what = .deform_miscounted, .name = "flag", .json = head ++ ", \"slots\": [{\"slot\": \"body\", \"deform\": [{\"attachment\": \"flag\", \"keys\": [{\"time\": 0, \"offsets\": [[0, 0], [0, 0]]}]}]}]}" },
    };
    for (cases) |case| {
        const mismatch = (try parse(allocator, case.json)).checkAgainst(rig).?;
        try std.testing.expectEqual(case.what, mismatch.what);
        try std.testing.expectEqualStrings(case.name, mismatch.name);
    }
}

test "a clip's constraint tracks are read with their keys' values left out where unnamed, a version-1 or 2 clip with none" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    for ([_][]const u8{ "1", "2" }) |version| {
        const old = try parse(allocator, try std.mem.concat(allocator, u8, &.{ "{\"format\": \"egg9.rig_clip\", \"version\": ", version, ", \"rig\": \"" ++ test_rig_uuid ++ "\", \"duration\": 1}" }));
        try std.testing.expectEqual(@as(usize, 0), old.constraints.len);
    }
    const clip = try parse(allocator,
        \\{"format": "egg9.rig_clip", "version": 3, "rig": "00000000-0000-4000-8000-0000000000a1", "duration": 1,
        \\ "constraints": [{"constraint": "reach", "keys": [{"time": 0, "mix": 0, "ease": "out_back"}, {"time": 0.5, "mix": 1, "bend": "negative"}]},
        \\                 {"constraint": "follow", "keys": [{"time": 0.25, "rotate": 0.5, "shear": 1}]}]}
    );
    const reach = clip.constraints[0];
    try std.testing.expectEqualStrings("reach", reach.constraint);
    try std.testing.expectEqual(@as(?f32, 0), reach.keys[0].mix);
    try std.testing.expectEqual(@as(?Rig.Constraint.Bend, null), reach.keys[0].bend);
    try std.testing.expectEqual(Ease.out_back, reach.keys[0].ease);
    try std.testing.expectEqual(@as(?Rig.Constraint.Bend, .negative), reach.keys[1].bend);
    try std.testing.expectEqual(Ease.linear, reach.keys[1].ease);
    try std.testing.expect(reach.keys[1].hasIkValue() and !reach.keys[1].hasTransformValue());
    const follow = clip.constraints[1].keys[0];
    try std.testing.expectEqual(@as(?f32, 0.5), follow.rotate);
    try std.testing.expectEqual(@as(?f32, null), follow.translate);
    try std.testing.expectEqual(@as(?f32, null), follow.scale);
    try std.testing.expectEqual(@as(?f32, 1), follow.shear);
    try std.testing.expectEqual(@as(?f32, null), follow.mix);
    try std.testing.expect(follow.hasTransformValue() and !follow.hasIkValue());
}

test "a constraint track that is not whole is refused by name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const head = "{\"format\": \"egg9.rig_clip\", \"version\": 3, \"rig\": \"" ++ test_rig_uuid ++ "\", \"duration\": 1, \"constraints\": ";
    const Case = struct { error_name: anyerror, tracks: []const u8 };
    const cases = [_]Case{
        .{ .error_name = error.RigClipConstraintRepeated, .tracks = "[{\"constraint\": \"c\", \"keys\": []}, {\"constraint\": \"c\", \"keys\": []}]" },
        .{ .error_name = error.RigNameEmpty, .tracks = "[{\"constraint\": \"\", \"keys\": []}]" },
        .{ .error_name = error.RigClipConstraintMixInvalid, .tracks = "[{\"constraint\": \"c\", \"keys\": [{\"time\": 0, \"mix\": 1.5}]}]" },
        .{ .error_name = error.RigClipConstraintMixInvalid, .tracks = "[{\"constraint\": \"c\", \"keys\": [{\"time\": 0, \"rotate\": -0.5}]}]" },
        .{ .error_name = error.RigClipConstraintMixInvalid, .tracks = "[{\"constraint\": \"c\", \"keys\": [{\"time\": 0, \"translate\": 2}]}]" },
        .{ .error_name = error.RigClipConstraintMixInvalid, .tracks = "[{\"constraint\": \"c\", \"keys\": [{\"time\": 0, \"scale\": -1}]}]" },
        .{ .error_name = error.RigClipConstraintMixInvalid, .tracks = "[{\"constraint\": \"c\", \"keys\": [{\"time\": 0, \"shear\": 1.01}]}]" },
        .{ .error_name = error.RigClipKeysUnordered, .tracks = "[{\"constraint\": \"c\", \"keys\": [{\"time\": 0.5, \"mix\": 1}, {\"time\": 0.25, \"mix\": 0}]}]" },
        .{ .error_name = error.RigClipKeyTimeInvalid, .tracks = "[{\"constraint\": \"c\", \"keys\": [{\"time\": 2, \"mix\": 1}]}]" },
        .{ .error_name = error.RigClipCurveInvalid, .tracks = "[{\"constraint\": \"c\", \"keys\": [{\"time\": 0, \"mix\": 1, \"ease\": \"bezier\", \"curve\": [0, 0, 2, 1]}]}]" },
        .{ .error_name = error.InvalidEnumTag, .tracks = "[{\"constraint\": \"c\", \"keys\": [{\"time\": 0, \"bend\": \"left\"}]}]" },
        .{ .error_name = error.UnknownField, .tracks = "[{\"constraint\": \"c\", \"keys\": [{\"time\": 0, \"softness\": 1}]}]" },
    };
    for (cases) |case| {
        const json = try std.mem.concat(allocator, u8, &.{ head, case.tracks, "}" });
        try std.testing.expectError(@as(ParseError, @errorCast(case.error_name)), parse(allocator, json));
    }
    // A mix no JSON number spells.
    const keys = [_]ConstraintKey{.{ .time = 0, .mix = std.math.nan(f32) }};
    const tracks = [_]ConstraintTrack{.{ .constraint = "c", .keys = &keys }};
    try std.testing.expectError(error.RigClipConstraintMixInvalid, (RigClip{ .rig = test_rig_uuid, .duration = 1, .constraints = &tracks }).validate());
}

test "a clip's constraint tracks are checked against its rig: each constraint its rig's, each key naming its kind's values" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const rig = try Rig.parse(allocator,
        \\{"format": "egg9.rig", "version": 3, "bones": [{"name": "root"}, {"name": "arm", "parent": "root"}, {"name": "target", "parent": "root"}],
        \\ "constraints": [{"name": "follow", "transform": {"bone": "arm", "target": "target"}}, {"name": "reach", "ik": {"bones": ["arm"], "target": "target"}}]}
    );
    const head = "{\"format\": \"egg9.rig_clip\", \"version\": 3, \"rig\": \"" ++ test_rig_uuid ++ "\", \"duration\": 1, \"constraints\": ";
    const whole = try parse(allocator, head ++ "[{\"constraint\": \"follow\", \"keys\": [{\"time\": 0, \"rotate\": 1, \"translate\": 0.5, \"scale\": 0, \"shear\": 1}]}, " ++
        "{\"constraint\": \"reach\", \"keys\": [{\"time\": 0, \"mix\": 0.5, \"bend\": \"negative\"}, {\"time\": 1}]}]}");
    try std.testing.expectEqual(@as(?Mismatch, null), whole.checkAgainst(rig));

    const Case = struct { what: Mismatch.What, name: []const u8, tracks: []const u8 };
    const cases = [_]Case{
        .{ .what = .constraint, .name = "grip", .tracks = "[{\"constraint\": \"grip\", \"keys\": []}]" },
        .{ .what = .constraint_key_mismatched, .name = "follow", .tracks = "[{\"constraint\": \"follow\", \"keys\": [{\"time\": 0, \"mix\": 1}]}]" },
        .{ .what = .constraint_key_mismatched, .name = "follow", .tracks = "[{\"constraint\": \"follow\", \"keys\": [{\"time\": 0, \"rotate\": 1}, {\"time\": 1, \"bend\": \"positive\"}]}]" },
        .{ .what = .constraint_key_mismatched, .name = "reach", .tracks = "[{\"constraint\": \"reach\", \"keys\": [{\"time\": 0, \"rotate\": 1}]}]" },
        .{ .what = .constraint_key_mismatched, .name = "reach", .tracks = "[{\"constraint\": \"reach\", \"keys\": [{\"time\": 0, \"translate\": 1}]}]" },
        .{ .what = .constraint_key_mismatched, .name = "reach", .tracks = "[{\"constraint\": \"reach\", \"keys\": [{\"time\": 0, \"scale\": 1}]}]" },
        .{ .what = .constraint_key_mismatched, .name = "reach", .tracks = "[{\"constraint\": \"reach\", \"keys\": [{\"time\": 0, \"shear\": 1}]}]" },
    };
    for (cases) |case| {
        const json = try std.mem.concat(allocator, u8, &.{ head, case.tracks, "}" });
        const mismatch = (try parse(allocator, json)).checkAgainst(rig).?;
        try std.testing.expectEqual(case.what, mismatch.what);
        try std.testing.expectEqualStrings(case.name, mismatch.name);
    }
}

test "a clip's group tracks are read with their keys' defaults, a clip before version 4 with none" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    for ([_][]const u8{ "1", "2", "3" }) |version| {
        const old = try parse(allocator, try std.mem.concat(allocator, u8, &.{ "{\"format\": \"egg9.rig_clip\", \"version\": ", version, ", \"rig\": \"" ++ test_rig_uuid ++ "\", \"duration\": 1}" }));
        try std.testing.expectEqual(@as(usize, 0), old.groups.len);
    }
    const clip = try parse(allocator,
        \\{"format": "egg9.rig_clip", "version": 4, "rig": "00000000-0000-4000-8000-0000000000a1", "duration": 1,
        \\ "groups": [{"group": "body", "light": [{"time": 0, "angle": 90, "ease": "out_quad"}, {"time": 1, "angle": -90}],
        \\             "slots": [{"slot": "arm", "tone": [{"time": 0.5, "tone": 0.25}], "edge": [{"time": 0, "on": false}],
        \\                        "edge_fade": [{"time": 0.25, "on": true}], "shadow": [{"time": 1, "on": false}]},
        \\                       {"slot": "leg"}]},
        \\            {"group": "cape"}]}
    );
    const body = clip.groups[0];
    try std.testing.expectEqualStrings("body", body.group);
    try std.testing.expectEqual(@as(f32, 90), body.light[0].angle);
    try std.testing.expectEqual(Ease.out_quad, body.light[0].ease);
    try std.testing.expectEqual(Ease.linear, body.light[1].ease);
    const arm = body.slots[0];
    try std.testing.expectEqual(@as(f32, 0.25), arm.tone[0].tone);
    try std.testing.expectEqual(default_curve, arm.tone[0].curve);
    try std.testing.expect(!arm.edge[0].on);
    try std.testing.expect(arm.edge_fade[0].on);
    try std.testing.expectEqual(@as(f32, 1), arm.shadow[0].time);
    try std.testing.expectEqual(@as(usize, 0), body.slots[1].tone.len);
    try std.testing.expectEqual(@as(usize, 0), clip.groups[1].light.len);
    try std.testing.expectEqual(@as(usize, 0), clip.groups[1].slots.len);
}

test "a group track that is not whole is refused by name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const head = "{\"format\": \"egg9.rig_clip\", \"version\": 4, \"rig\": \"" ++ test_rig_uuid ++ "\", \"duration\": 1, \"groups\": ";
    const Case = struct { error_name: anyerror, tracks: []const u8 };
    const cases = [_]Case{
        .{ .error_name = error.RigClipGroupRepeated, .tracks = "[{\"group\": \"g\"}, {\"group\": \"g\"}]" },
        .{ .error_name = error.RigClipGroupSlotRepeated, .tracks = "[{\"group\": \"g\", \"slots\": [{\"slot\": \"s\"}, {\"slot\": \"s\"}]}]" },
        .{ .error_name = error.RigNameEmpty, .tracks = "[{\"group\": \"\"}]" },
        .{ .error_name = error.RigNameEmpty, .tracks = "[{\"group\": \"g\", \"slots\": [{\"slot\": \"\"}]}]" },
        .{ .error_name = error.RigClipToneInvalid, .tracks = "[{\"group\": \"g\", \"slots\": [{\"slot\": \"s\", \"tone\": [{\"time\": 0, \"tone\": -0.5}]}]}]" },
        .{ .error_name = error.RigClipKeysUnordered, .tracks = "[{\"group\": \"g\", \"light\": [{\"time\": 0.5, \"angle\": 0}, {\"time\": 0.25, \"angle\": 0}]}]" },
        .{ .error_name = error.RigClipKeysUnordered, .tracks = "[{\"group\": \"g\", \"slots\": [{\"slot\": \"s\", \"shadow\": [{\"time\": 0.5, \"on\": true}, {\"time\": 0, \"on\": false}]}]}]" },
        .{ .error_name = error.RigClipKeyTimeInvalid, .tracks = "[{\"group\": \"g\", \"slots\": [{\"slot\": \"s\", \"edge\": [{\"time\": 2, \"on\": true}]}]}]" },
        .{ .error_name = error.RigClipCurveInvalid, .tracks = "[{\"group\": \"g\", \"slots\": [{\"slot\": \"s\", \"tone\": [{\"time\": 0, \"tone\": 1, \"ease\": \"bezier\", \"curve\": [2, 0, 0, 1]}]}]}]" },
        .{ .error_name = error.UnknownField, .tracks = "[{\"group\": \"g\", \"slots\": [{\"slot\": \"s\", \"outline\": []}]}]" },
    };
    for (cases) |case| {
        const json = try std.mem.concat(allocator, u8, &.{ head, case.tracks, "}" });
        try std.testing.expectError(@as(ParseError, @errorCast(case.error_name)), parse(allocator, json));
    }
    // A light and a tone no JSON number spells.
    const lights = [_]LightKey{.{ .time = 0, .angle = std.math.inf(f32) }};
    const lit = [_]GroupTracks{.{ .group = "g", .light = &lights }};
    try std.testing.expectError(error.RigClipValueNotFinite, (RigClip{ .rig = test_rig_uuid, .duration = 1, .groups = &lit }).validate());
    const tones = [_]ToneKey{.{ .time = 0, .tone = std.math.nan(f32) }};
    const slots = [_]GroupSlotTracks{.{ .slot = "s", .tone = &tones }};
    const toned = [_]GroupTracks{.{ .group = "g", .slots = &slots }};
    try std.testing.expectError(error.RigClipValueNotFinite, (RigClip{ .rig = test_rig_uuid, .duration = 1, .groups = &toned }).validate());
}

test "a clip's group tracks are checked against its rig: each group its rig's, each slot its group's, each switch an effect the slot has, a light one the group has" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    // `body` edges, shades and holds `arm`, fading its edge and casting a shadow, and `leg`, neither;
    // `plain` draws no inner edge, shades nothing and holds `hat`, casting none; `tail` is in no group.
    const rig = try Rig.parse(allocator,
        \\{"format": "egg9.rig", "version": 5, "bones": [{"name": "root"}],
        \\ "slots": [{"name": "arm", "bone": "root"}, {"name": "leg", "bone": "root"}, {"name": "hat", "bone": "root"}, {"name": "tail", "bone": "root"}],
        \\ "groups": [{"name": "body", "inner_edge": {"width": 1}, "shade": {"offset": 1},
        \\             "slots": [{"slot": "arm", "edge_fade": {"bone": "root", "far": 2}, "shadow": {"offset": 1}}, {"slot": "leg"}]},
        \\            {"name": "plain", "slots": [{"slot": "hat"}]}]}
    );
    const head = "{\"format\": \"egg9.rig_clip\", \"version\": 4, \"rig\": \"" ++ test_rig_uuid ++ "\", \"duration\": 1, \"groups\": ";
    const whole = try parse(allocator, head ++ "[{\"group\": \"body\", \"light\": [{\"time\": 0, \"angle\": 10}], \"slots\": [" ++
        "{\"slot\": \"arm\", \"tone\": [{\"time\": 0, \"tone\": 2}], \"edge\": [{\"time\": 0, \"on\": false}], \"edge_fade\": [{\"time\": 0, \"on\": false}], \"shadow\": [{\"time\": 0, \"on\": false}]}, " ++
        "{\"slot\": \"leg\", \"tone\": [{\"time\": 0, \"tone\": 0.5}], \"edge\": [{\"time\": 0, \"on\": false}]}]}, " ++
        "{\"group\": \"plain\", \"slots\": [{\"slot\": \"hat\", \"tone\": [{\"time\": 0, \"tone\": 0}]}]}]}");
    try std.testing.expectEqual(@as(?Mismatch, null), whole.checkAgainst(rig));

    const Case = struct { what: Mismatch.What, name: []const u8, tracks: []const u8 };
    const cases = [_]Case{
        .{ .what = .group, .name = "cape", .tracks = "[{\"group\": \"cape\"}]" },
        // A slot of another group, a slot in none and one the rig lacks.
        .{ .what = .group_slot, .name = "hat", .tracks = "[{\"group\": \"body\", \"slots\": [{\"slot\": \"hat\"}]}]" },
        .{ .what = .group_slot, .name = "tail", .tracks = "[{\"group\": \"body\", \"slots\": [{\"slot\": \"tail\"}]}]" },
        .{ .what = .group_slot, .name = "fin", .tracks = "[{\"group\": \"plain\", \"slots\": [{\"slot\": \"fin\"}]}]" },
        .{ .what = .group_effect_missing, .name = "hat", .tracks = "[{\"group\": \"plain\", \"slots\": [{\"slot\": \"hat\", \"edge\": [{\"time\": 0, \"on\": true}]}]}]" },
        .{ .what = .group_effect_missing, .name = "leg", .tracks = "[{\"group\": \"body\", \"slots\": [{\"slot\": \"leg\", \"edge_fade\": [{\"time\": 0, \"on\": true}]}]}]" },
        .{ .what = .group_effect_missing, .name = "leg", .tracks = "[{\"group\": \"body\", \"slots\": [{\"slot\": \"leg\", \"shadow\": [{\"time\": 0, \"on\": true}]}]}]" },
        // `plain` has no shade and no slot casting a shadow: its light falls on nothing.
        .{ .what = .group_effect_missing, .name = "plain", .tracks = "[{\"group\": \"plain\", \"light\": [{\"time\": 0, \"angle\": 0}]}]" },
    };
    for (cases) |case| {
        const json = try std.mem.concat(allocator, u8, &.{ head, case.tracks, "}" });
        const mismatch = (try parse(allocator, json)).checkAgainst(rig).?;
        try std.testing.expectEqual(case.what, mismatch.what);
        try std.testing.expectEqualStrings(case.name, mismatch.name);
    }
}
