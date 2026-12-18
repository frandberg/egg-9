//! A game's own components, described for a tool built without the game: each component's name — the
//! key a scene file holds it under, in an entity's `game` component — and its value's shape, field by
//! field, each with its kind and its default. A game's library exports the description of its types
//! (`application.library`, made by `engine.scene.GameComponents.describe`), and an editor draws a
//! widget for each field from it and writes what it edits as the JSON the game reads.
//!
//! Plain data, made at compile time and read in place: every slice points into the library that made
//! it, trusted within one fingerprint as the rest of its `GameApi` is.

const std = @import("std");
const Kind = @import("kind.zig").Kind;

/// One game component: its name and its value's shape.
pub const Component = struct {
    name: []const u8,
    value: Value,
};

/// A struct's field: its name, its value's shape and default, and whether a file must hold it — a
/// field whose type gives no default.
pub const Field = struct {
    name: []const u8,
    value: Value,
    required: bool = false,
};

/// What a value is, as a widget edits it, with its default.
pub const Value = union(enum) {
    bool: bool,
    int: Int,
    float: f64,
    @"enum": Enum,
    /// The engine's `f32` vectors: `x`, `y`, and `z` and `w` as long as it is.
    vector: Vector,
    /// A linear color, `r`, `g`, `b`, `a`.
    color: [4]f32,
    /// Inline text of at most `capacity` bytes.
    text: Text,
    /// An asset of a kind, named by its uuid's text.
    asset: Asset,
    /// An entity of the scene, named by its uuid's text: its default, or all zeros for none.
    entity: []const u8,
    @"struct": []const Field,
    optional: Optional,
    /// A list of at most `capacity` items, empty by default.
    list: List,
    /// A value of a shape this description does not cover — a union, an array — edited as its JSON. A
    /// default holding one leaves it out, so the game reads its type's default.
    other,
};

pub const Int = struct { min: i128, max: i128, default: i128 = 0 };
/// Its values' names, as a file holds them, and the default's index among them.
pub const Enum = struct { names: []const []const u8, default: usize = 0 };
pub const Vector = struct { len: u8, default: [4]f32 = @splat(0) };
pub const Text = struct { capacity: usize, default: []const u8 = "" };
pub const Asset = struct { kind: Kind, default: []const u8 = nil_uuid };
/// A value that may be left out: what it is when present, and whether it is by default.
pub const Optional = struct { child: *const Value, present: bool = false };
pub const List = struct { child: *const Value, capacity: usize };

/// The text of a uuid naming nothing.
pub const nil_uuid = "00000000-0000-0000-0000-000000000000";

/// The component `name` describes among `components`, or `null`.
pub fn findComponent(components: []const Component, name: []const u8) ?*const Component {
    for (components) |*component| if (std.mem.eql(u8, component.name, name)) return component;
    return null;
}

/// `value`'s default written as JSON: what a game component starts as when a tool adds one. A field of
/// a shape it does not cover (`other`) is left out, which the game reads as its type's default.
pub fn writeDefault(value: Value, jws: *std.json.Stringify) std.json.Stringify.Error!void {
    switch (value) {
        .bool => |default| try jws.write(default),
        .int => |int| try jws.write(int.default),
        .float => |default| try jws.write(default),
        .@"enum" => |choice| try jws.write(choice.names[choice.default]),
        .vector => |vector| {
            try jws.beginObject();
            const axes = [_][]const u8{ "x", "y", "z", "w" };
            for (vector.default[0..vector.len], axes[0..vector.len]) |axis, name| {
                try jws.objectField(name);
                try jws.write(axis);
            }
            try jws.endObject();
        },
        .color => |color| {
            try jws.beginObject();
            for (color, [_][]const u8{ "r", "g", "b", "a" }) |channel, name| {
                try jws.objectField(name);
                try jws.write(channel);
            }
            try jws.endObject();
        },
        .text => |text| try jws.write(text.default),
        .asset => |named| try jws.write(named.default),
        .entity => |default| try jws.write(default),
        .@"struct" => |fields| {
            try jws.beginObject();
            for (fields) |field| {
                if (field.value == .other) continue;
                try jws.objectField(field.name);
                try writeDefault(field.value, jws);
            }
            try jws.endObject();
        },
        .optional => |optional| if (optional.present) try writeDefault(optional.child.*, jws) else try jws.write(null),
        .list => {
            try jws.beginArray();
            try jws.endArray();
        },
        .other => try jws.write(null),
    }
}

test "a description's default is written as the JSON the game reads, its uncovered fields left out" {
    const level: Value = .{ .int = .{ .min = 0, .max = 255, .default = 3 } };
    const fields = [_]Field{
        .{ .name = "kind", .value = .{ .@"enum" = .{ .names = &.{ "tree", "rock" }, .default = 1 } } },
        .{ .name = "charges", .value = level, .required = true },
        .{ .name = "rate", .value = .{ .float = 0.5 } },
        .{ .name = "lit", .value = .{ .bool = true } },
        .{ .name = "at", .value = .{ .vector = .{ .len = 2, .default = .{ 1, 2, 0, 0 } } } },
        .{ .name = "tint", .value = .{ .color = .{ 1, 0, 0, 1 } } },
        .{ .name = "label", .value = .{ .text = .{ .capacity = 16, .default = "oak" } } },
        .{ .name = "icon", .value = .{ .asset = .{ .kind = .texture } } },
        .{ .name = "home", .value = .{ .entity = nil_uuid } },
        .{ .name = "cap", .value = .{ .optional = .{ .child = &level } } },
        .{ .name = "floor", .value = .{ .optional = .{ .child = &level, .present = true } } },
        .{ .name = "drops", .value = .{ .list = .{ .child = &level, .capacity = 4 } } },
        .{ .name = "shape", .value = .other },
        .{ .name = "inner", .value = .{ .@"struct" = &.{.{ .name = "depth", .value = level }} } },
    };
    var buffer: [1024]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    var jws: std.json.Stringify = .{ .writer = &writer };
    try writeDefault(.{ .@"struct" = &fields }, &jws);
    try std.testing.expectEqualStrings(
        \\{"kind":"rock","charges":3,"rate":0.5,"lit":true,"at":{"x":1,"y":2},"tint":{"r":1,"g":0,"b":0,"a":1},"label":"oak","icon":"00000000-0000-0000-0000-000000000000","home":"00000000-0000-0000-0000-000000000000","cap":null,"floor":3,"drops":[],"inner":{"depth":3}}
    , writer.buffered());
}

test "a component is found by its name, and one not described is not" {
    const components = [_]Component{
        .{ .name = "node", .value = .{ .@"struct" = &.{} } },
        .{ .name = "health", .value = .{ .@"struct" = &.{} } },
    };
    try std.testing.expectEqual(&components[1], findComponent(&components, "health").?);
    try std.testing.expectEqual(null, findComponent(&components, "wings"));
}
