//! An animator: states, each a frame tag of a sprite's atlas, parameters an app sets, and transitions
//! between the states on them — what entities name to animate their sprite (`engine.animation`).
//! Copied verbatim as its own artifact, as a scene is.
//!
//! **What is here is the envelope, and the parameters' names and kinds — never the rest.** The format's
//! name and version are here so both sides see one definition: `engine.scene2d` writes an animator file
//! and checks it through `checkEnvelope`, and the build reads its parameters (`readParameters`) to
//! generate a typed id per parameter. That is all the build reads; what a state or a transition holds
//! is the engine's to say, as a scene's components are.

const std = @import("std");
const envelope = @import("envelope.zig");

/// What `registry.json` stores for an animator: nothing (`src/assets/CLAUDE.md`).
pub const MetaData = struct {};

/// The `"format"` every animator file carries.
pub const format_name = "egg9.animator";
pub const format_version = 1;

/// What a parameter holds, by which the generated id is typed: a bool, a float, or a trigger — a
/// one-shot, set and then spent by the transition that reads it.
pub const ParameterKind = enum { bool, float, trigger };

/// A parameter as its file writes it: its name, and its kind — its value's tag.
pub const Parameter = struct {
    name: []const u8,
    kind: ParameterKind,
};

pub const EnvelopeError = error{ AnimatorFileUnrecognized, AnimatorVersionUnsupported };

/// The animator file `root`'s object, once its envelope is checked: an object naming this format at
/// this version. The one statement of the envelope, which the build (`readParameters`) and
/// `engine.scene2d` both read through.
pub fn checkEnvelope(root: std.json.Value) EnvelopeError!std.json.ObjectMap {
    return envelope.checkEnvelope(root, format_name, format_version) catch |err| switch (err) {
        error.OtherFormat => error.AnimatorFileUnrecognized,
        error.VersionUnsupported => error.AnimatorVersionUnsupported,
    };
}

pub const ReadError = EnvelopeError || std.mem.Allocator.Error || error{ AnimatorMalformed, AnimatorParameterNameEmpty, AnimatorParameterKindUnknown };

/// Every parameter of an animator file, in file order: its name, and its kind from its value's tag
/// (`{"bool": true}`, `{"float": 0}`, `{"trigger": {}}`). Reads the envelope and `parameters`,
/// nothing else. Everything returned is in `arena`.
pub fn readParameters(arena: std.mem.Allocator, bytes: []const u8) ReadError![]const Parameter {
    const root = std.json.parseFromSliceLeaky(std.json.Value, arena, bytes, .{}) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.AnimatorMalformed,
    };
    const object = try checkEnvelope(root);
    const parameters = object.get("parameters") orelse return &.{};
    if (parameters != .array) return error.AnimatorMalformed;
    var read: std.ArrayList(Parameter) = .empty;
    for (parameters.array.items) |parameter| {
        if (parameter != .object) return error.AnimatorMalformed;
        const name = parameter.object.get("name") orelse return error.AnimatorMalformed;
        if (name != .string) return error.AnimatorMalformed;
        if (name.string.len == 0) return error.AnimatorParameterNameEmpty;
        const value = parameter.object.get("value") orelse return error.AnimatorMalformed;
        if (value != .object or value.object.count() != 1) return error.AnimatorMalformed;
        const tag = value.object.keys()[0];
        const kind = std.meta.stringToEnum(ParameterKind, tag) orelse return error.AnimatorParameterKindUnknown;
        try read.append(arena, .{ .name = name.string, .kind = kind });
    }
    return read.items;
}

test "an animator's parameters are read with their kinds, in file order" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const parameters = try readParameters(arena.allocator(),
        \\{"format": "egg9.animator", "version": 1, "states": [], "transitions": [], "parameters": [
        \\  {"name": "grounded", "value": {"bool": true}},
        \\  {"name": "speed", "value": {"float": 0}},
        \\  {"name": "hit", "value": {"trigger": {}}}]}
    );
    try std.testing.expectEqual(@as(usize, 3), parameters.len);
    try std.testing.expectEqualStrings("speed", parameters[1].name);
    try std.testing.expectEqual(ParameterKind.float, parameters[1].kind);
    try std.testing.expectEqual(ParameterKind.trigger, parameters[2].kind);
}

test "another format, a parameter of no kind, or an unnamed one is refused" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    try std.testing.expectError(error.AnimatorFileUnrecognized, readParameters(allocator, "{\"format\": \"egg9.scene2d\", \"version\": 2}"));
    try std.testing.expectError(error.AnimatorParameterKindUnknown, readParameters(allocator, "{\"format\": \"egg9.animator\", \"version\": 1, \"parameters\": [{\"name\": \"a\", \"value\": {\"text\": 1}}]}"));
    try std.testing.expectError(error.AnimatorParameterNameEmpty, readParameters(allocator, "{\"format\": \"egg9.animator\", \"version\": 1, \"parameters\": [{\"name\": \"\", \"value\": {\"bool\": true}}]}"));
    try std.testing.expectError(error.AnimatorVersionUnsupported, readParameters(allocator, "{\"format\": \"egg9.animator\", \"version\": 2}"));
    // Not JSON, and parameters that are not a list.
    try std.testing.expectError(error.AnimatorMalformed, readParameters(allocator, "{\"format\": "));
    try std.testing.expectError(error.AnimatorMalformed, readParameters(allocator, "{\"format\": \"egg9.animator\", \"version\": 1, \"parameters\": {}}"));
}
