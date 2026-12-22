//! What the editor keeps of how a rig is authored that no game reads: whether its sides are linked, the
//! test pose shown and the named poses kept, the reference images under it and how its teaching aids
//! measure it. A file of its own beside the rig's, `<stem>.editor.json` —
//! `{"format":"egg9.rig_editor","version":1,"data":{…}}` — committed with the rig, read with it and saved after
//! it, as a scene's fitted bodies are beside the scene (`editor/CLAUDE.md`, the rig document). The rig
//! file stays exactly what the engine reads.
//!
//! A plain value (`Data`), every slice in the arena that holds it, which the rig document's history
//! snapshots and diffs with the rig.

const std = @import("std");
const asset = @import("asset");
const plain_data = asset.plain_data;

pub const format_name = "egg9.rig_editor";
pub const format_version = 1;

/// A pose to test the rig's proportions in, laid over its rest: no clip, nothing the game reads.
pub const Pose = struct {
    /// How far the root bones are moved from where they rest, in the rig's pixels: a crouch.
    root: [2]f32 = .{ 0, 0 },
    /// Each bone turned from its rest, by name.
    turns: []const Turn = &.{},
    /// Each ik constraint reaching for a point in the rig, by name: a hand or a foot dragged there.
    reaches: []const Reach = &.{},

    /// Whether it is the rest itself: nothing moved, turned or reached for.
    pub fn isRest(self: Pose) bool {
        return self.root[0] == 0 and self.root[1] == 0 and self.turns.len == 0 and self.reaches.len == 0;
    }
};

pub const Turn = struct {
    bone: []const u8,
    /// Counterclockwise from its rest.
    degrees: f32,
};

pub const Reach = struct {
    constraint: []const u8,
    /// In the rig's pixels, in the rig's space.
    x: f32,
    y: f32,
};

pub const NamedPose = struct {
    name: []const u8,
    pose: Pose,
};

/// An image drawn under the rig to build it over: a texture of the project's, by uuid.
pub const Reference = struct {
    texture: []const u8,
    /// Its center, in the rig's pixels.
    x: f32 = 0,
    y: f32 = 0,
    /// Rig pixels per image pixel.
    scale: f32 = 1,
    opacity: f32 = 0.5,
    shown: bool = true,
};

pub const Data = struct {
    /// An edit to a bone ending `_l` or `_r` copied to its other side (`sides.zig`).
    link_sides: bool = true,
    /// The height of a head, in the rig's pixels, that the ruler counts the figure in; `null` measures
    /// the part on the bone named `head`.
    head_height: ?f32 = null,
    /// Screen points per rig pixel in the previews in the view's corner: about the size the game shows.
    preview_scale: f32 = 0.5,
    /// The test pose shown while posing.
    pose: Pose = .{},
    poses: []const NamedPose = &.{},
    references: []const Reference = &.{},
};

/// Where a rig's editor file goes, beside it: `rigs/chibi.json` → `rigs/chibi.editor.json`. Owned by
/// `allocator`.
pub fn findPath(allocator: std.mem.Allocator, rig_path: []const u8) std.mem.Allocator.Error![]u8 {
    const stem = if (std.mem.endsWith(u8, rig_path, ".json")) rig_path[0 .. rig_path.len - ".json".len] else rig_path;
    return std.fmt.allocPrint(allocator, "{s}.editor.json", .{stem});
}

/// What `parse` fails with: the JSON, and a file of another format or version.
pub const ParseError = std.json.ParseError(std.json.Scanner) || std.json.ParseFromValueError || error{ RigEditorFileUnrecognized, RigEditorVersionUnsupported };

/// The file's data, every slice in `allocator` — pass an arena.
pub fn parse(allocator: std.mem.Allocator, bytes: []const u8) ParseError!Data {
    const root = try std.json.parseFromSliceLeaky(std.json.Value, allocator, bytes, .{});
    if (root != .object) return error.RigEditorFileUnrecognized;
    const object = root.object;
    const format = object.get("format") orelse return error.RigEditorFileUnrecognized;
    if (format != .string or !std.mem.eql(u8, format.string, format_name)) return error.RigEditorFileUnrecognized;
    const version = object.get("version") orelse return error.RigEditorVersionUnsupported;
    if (version != .integer or version.integer != format_version) return error.RigEditorVersionUnsupported;
    const data = object.get("data") orelse return .{};
    return std.json.parseFromValueLeaky(Data, allocator, data, .{});
}

/// `data` as its file: each field on a line of its own, a list one item a line, each item's fields
/// left out where they hold their defaults and each number its shortest decimal
/// (`asset.plain_data.writeValue`). Does not flush.
pub fn write(data: Data, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    try writer.print("{{\n  \"format\": \"{s}\",\n  \"version\": {d},\n  \"data\": {{", .{ format_name, format_version });
    const info = @typeInfo(Data).@"struct";
    inline for (info.field_names, info.field_types, 0..) |name, Field, index| {
        try writer.writeAll((if (index == 0) "\n    \"" else ",\n    \"") ++ name ++ "\": ");
        const value = @field(data, name);
        switch (@typeInfo(Field)) {
            .pointer => |pointer| {
                try writer.writeAll("[");
                for (value, 0..) |item, at| {
                    try writer.writeAll(if (at == 0) "\n      " else ",\n      ");
                    try plain_data.writeValue(pointer.child, writer, item);
                }
                try writer.writeAll(if (value.len == 0) "]" else "\n    ]");
            },
            else => try plain_data.writeValue(Field, writer, value),
        }
    }
    try writer.writeAll("\n  }\n}\n");
}

/// Whether `data` holds nothing a file need keep: every field at its default.
pub fn isEmpty(data: Data) bool {
    return data.link_sides and data.head_height == null and data.preview_scale == (Data{}).preview_scale and data.pose.isRest() and data.poses.len == 0 and data.references.len == 0;
}

/// A copy owning every slice and string it holds, in `allocator` — an arena.
pub fn clone(data: Data, allocator: std.mem.Allocator) std.mem.Allocator.Error!Data {
    return plain_data.copy(allocator, Data, data);
}

test "a rig's editor file is read back as it was written" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const turns = [_]Turn{.{ .bone = "upper_arm_r", .degrees = 35 }};
    const reaches = [_]Reach{.{ .constraint = "leg_r_ik", .x = 4, .y = -2.5 }};
    const poses = [_]NamedPose{.{ .name = "crouch", .pose = .{ .root = .{ 0, -12 }, .turns = &turns } }};
    const references = [_]Reference{.{ .texture = "00000000-0000-4000-8000-000000000001", .x = 3, .scale = 0.25, .opacity = 0.7 }};
    const data: Data = .{ .link_sides = false, .head_height = 30, .pose = .{ .reaches = &reaches }, .poses = &poses, .references = &references };
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try write(data, &out.writer);
    const back = try parse(arena.allocator(), out.written());
    try std.testing.expect(!back.link_sides);
    try std.testing.expectEqual(@as(?f32, 30), back.head_height);
    try std.testing.expectEqualStrings("crouch", back.poses[0].name);
    try std.testing.expectEqual(@as(f32, -12), back.poses[0].pose.root[1]);
    try std.testing.expectEqualStrings("upper_arm_r", back.poses[0].pose.turns[0].bone);
    try std.testing.expectEqualStrings("leg_r_ik", back.pose.reaches[0].constraint);
    try std.testing.expectEqual(@as(f32, 0.7), back.references[0].opacity);
    try std.testing.expect(!isEmpty(back));
    try std.testing.expect(isEmpty(.{}));
    try std.testing.expectError(error.RigEditorFileUnrecognized, parse(arena.allocator(), "{\"format\": \"egg9.editor\", \"version\": 1}"));
    try std.testing.expectError(error.RigEditorVersionUnsupported, parse(arena.allocator(), "{\"format\": \"egg9.rig_editor\", \"version\": 2}"));
    // Numbers as they were typed: a reference's opacity reads as 0.7, not its float's expansion.
    try std.testing.expect(std.mem.indexOf(u8, out.written(), "\"opacity\": 0.7") != null);
}
