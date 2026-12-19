//! The rig format: a 2D skeleton of bones, the slots its parts are drawn in, and the parts — atlas
//! sprites — that a slot can show. What a clip (`RigClip.zig`) animates, and what entities name to be
//! drawn as a jointed figure (`engine.rig2d`).
//!
//! ```json
//! {
//!   "format": "egg9.rig", "version": 1,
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
//!       "points": [{ "name": "tip", "x": 40 }] }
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
//! Every name is UTF-8 and not empty; names are unique among bones, among slots, among attachments,
//! and among one attachment's points. The atlases are named inside the file, as a tilemap's is.

const std = @import("std");
const envelope = @import("envelope.zig");
const isUuidText = @import("uuid_text.zig").isUuidText;

const Rig = @This();

/// What `registry.json` stores for a rig: nothing (`src/assets/CLAUDE.md`).
pub const MetaData = struct {};

pub const format_name = "egg9.rig";
pub const format_version = 1;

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
};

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
};

/// What `parse` fails with: the JSON, a file of another format or version, and `ValidateError`.
pub const ParseError = std.json.ParseError(std.json.Scanner) || std.json.ParseFromValueError || error{ RigFileUnrecognized, RigVersionUnsupported } || ValidateError;

/// A rig from its file. Every string and slice is owned by `allocator` — pass an arena. The envelope is
/// checked by name before the body's types: `error.RigFileUnrecognized` for another format,
/// `RigVersionUnsupported` for another version, then `validate`'s errors.
pub fn parse(allocator: std.mem.Allocator, bytes: []const u8) ParseError!Rig {
    const root = try std.json.parseFromSliceLeaky(std.json.Value, allocator, bytes, .{});
    var object = envelope.checkEnvelope(root, format_name, format_version) catch |err| return switch (err) {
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
/// a version-4 uuid, and a number that is not finite.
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
        .{ .error_name = error.RigVersionUnsupported, .json = "{\"format\": \"egg9.rig\", \"version\": 2, \"bones\": []}" },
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
