//! The reflective half of scene files: an app's authored entity type to JSON and back, walked at
//! compile time.
//!
//! What each type becomes:
//!
//! | Type | JSON |
//! |---|---|
//! | `bool`, integers, floats | bool / number — floats in their own width, so an `f32` 0.1 is `0.1` |
//! | enums | the tag's name |
//! | optionals | `null` or the value |
//! | structs, including packed and extern | an object keyed by field name |
//! | `union(enum)` | `{ "<tag>": payload }`, `std.json`'s own shape; a `void` payload is `{}` |
//! | `[N]T` | an array of exactly N |
//! | anything with both `jsonStringify` and `jsonParseFromValue` | whatever it says — uuids and asset handles |
//! | `EntityUuid` | itself, like any other uuid |
//! | `BoundedString(N)` | a string of at most N bytes, which must be valid UTF-8 |
//! | `BoundedArray(T, N)` | an array of its `len` items, each walked as `T` |
//!
//! Anything else — untagged unions, non-exhaustive enums, tuples, a type with only one of the two JSON
//! hooks — is a **compile error naming the field's path**, not a silent skip.
//!
//! **Every rule is one walk, `unsupportedReason`, run when `Scene(Components)` is made** — not at the
//! first `save`, and not as compile errors scattered through the writer and the reader, which is what
//! they were: a component that could never be saved compiled until something saved it, and no rule
//! could be unit-tested, since a test cannot expect a compile error. The walk returns the sentence
//! instead, so each rule has a test that fails without it, and the writer and the reader reach the
//! same sentence if they are ever handed a type that skipped it.
//!
//! **Pointers and slices are rejected for good, not pending.** A pointer is an address, which means
//! nothing on disk; references to entities and assets already have types that serialize. A slice
//! would give an entity owned memory — copying it would make two owners of the same bytes — so a
//! string or a list is a `BoundedString`/`BoundedArray` stored inline instead. In-play state — caches,
//! pointers into a system's own objects — has no place here at all: it belongs in the app's live
//! entity type, which the engine never sees.
//!
//! **A live handle is rejected too, by its own declaration**: a type with `pub const live_only` — a
//! sentence saying why — cannot be saved, whatever else it is. `SlotHandle` declares it (live entities,
//! physics bodies) and so does `DistinctInt` (every GPU and window handle), and an app may mark its
//! own types the same way. Without it a handle would serialize silently as `{ index, generation }` —
//! exactly the authored/live mix-up the two kinds of reference exist to prevent. It used to be one
//! type compared by identity (`T == EntityHandle`), which made the serializer import the entity store
//! and let every other handle through.
//!
//! **Fields are matched by name**, which is what lets an app's entity type evolve under existing
//! files: a field the file lacks takes its default (or fails with `error.MissingField` if it has
//! none), and a field the type no longer has is ignored.
//!
//! **References are uuids, and resolving them is the app's job.** Nothing here translates or checks
//! them: a uuid is written and read as itself, and whether it names an entity that exists is found out
//! when the app builds its live world from the scene.

const std = @import("std");
const utils = @import("utils");
const entities = @import("entities.zig");

const EntityUuid = @import("asset").EntityUuid;

pub const WriteError = std.json.Stringify.Error || error{ NonFiniteFloat, InvalidUtf8 };

pub const ReadError = std.json.ParseFromValueError || error{
    MissingField,
    CapacityExceeded,
};

/// Where a save or load failed, since a Zig error carries no payload. `path` is the field's path
/// from the entity's root (`components.door.target`); `entity` is the entity being written or read.
pub const Diagnostics = struct {
    path: []const u8 = "",
    entity: ?EntityUuid = null,

    /// `"at 'components.door.opens' in entity <uuid>"`, or as much of it as is known — for a log line
    /// after a failed `save` or `load`, with `{f}`.
    pub fn format(self: Diagnostics, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        if (self.path.len != 0) try writer.print("at '{s}'", .{self.path});
        if (self.entity) |entity| {
            if (self.path.len != 0) try writer.writeByte(' ');
            try writer.print("in entity {f}", .{entity});
        }
    }

    fn note(diagnostics: ?*Diagnostics, comptime path: []const u8) void {
        const d = diagnostics orelse return;
        // The innermost failure is the useful one, and it is recorded first: outer frames see the
        // error propagate up through them and must not overwrite it.
        if (d.path.len == 0) d.path = path;
    }
};

/// Why `T`, found at `path`, cannot be saved in a scene — a sentence naming the path and saying what to
/// use instead — or `null` if it can. Every rule the writer and the reader keep, in the order they keep
/// them: a live handle first (it may have JSON hooks of its own, and must still be refused), then the
/// inline containers, whose elements are walked here too, then leaves, then the type's shape.
pub fn unsupportedReason(comptime T: type, comptime path: []const u8) ?[]const u8 {
    @setEvalBranchQuota(100_000);
    if (comptime isLiveOnly(T)) return path ++ ": " ++ @typeName(T) ++ " cannot be saved in a scene — " ++ T.live_only;
    if (comptime isBoundedString(T)) return null;
    if (comptime isBoundedArray(T)) return unsupportedReason(T.Element, path ++ "[]");
    const writes = std.meta.hasFn(T, "jsonStringify");
    const reads = std.meta.hasFn(T, "jsonParseFromValue");
    // The writer keys on one hook and the reader on the other, so a type with only one would be
    // written one way and read back another.
    if (writes and reads) return null;
    if (writes or reads) return unsupported(T, path, "it has one of `jsonStringify` and `jsonParseFromValue` but not the other, so it would be written one way and read back another");

    switch (@typeInfo(T)) {
        .bool, .int, .float => return null,
        .@"enum" => |info| return if (info.mode == .exhaustive) null else unsupported(T, path, "a non-exhaustive enum has values with no name"),
        .optional => |info| return unsupportedReason(info.child, path),
        .array => |info| return unsupportedReason(info.child, path ++ "[]"),
        .@"struct" => |info| {
            if (info.is_tuple) return unsupported(T, path, "tuples have no field names to key on");
            inline for (info.field_names, info.field_types, info.field_attrs) |field_name, FieldType, attrs| {
                if (attrs.@"comptime") continue;
                if (unsupportedReason(FieldType, path ++ "." ++ field_name)) |reason| return reason;
            }
            return null;
        },
        .@"union" => |info| {
            if (info.tag_type == null) return unsupported(T, path, "an untagged union cannot say which field is live");
            inline for (info.field_names, info.field_types) |field_name, FieldType| {
                if (FieldType == void) continue;
                if (unsupportedReason(FieldType, path ++ "." ++ field_name)) |reason| return reason;
            }
            return null;
        },
        .pointer => return pointerUnsupported(T, path),
        else => return unsupported(T, path, "the type has no scene representation"),
    }
}

/// A compile error with `unsupportedReason`'s sentence, for the writer's and reader's arms that a type
/// checked by it never reaches.
fn refuse(comptime T: type, comptime path: []const u8) noreturn {
    @compileError(unsupportedReason(T, path) orelse "serialize: " ++ path ++ ": " ++ @typeName(T) ++ " passed the scene's type check but has no case here");
}

fn isLiveOnly(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .@"struct", .@"union", .@"enum", .@"opaque" => @hasDecl(T, "live_only"),
        else => false,
    };
}

/// A type the writer and reader hand to its own hooks, as `unsupportedReason` allows only with both.
fn isLeaf(comptime T: type) bool {
    return std.meta.hasFn(T, "jsonStringify") and std.meta.hasFn(T, "jsonParseFromValue");
}

pub fn writeValue(
    comptime T: type,
    comptime path: []const u8,
    value: T,
    jws: *std.json.Stringify,
    diagnostics: ?*Diagnostics,
) WriteError!void {
    if (comptime isLiveOnly(T)) refuse(T, path);
    // Before the `jsonStringify` check, and the containers deliberately have none: their elements are
    // walked here, so every rule above applies inside one too.
    if (comptime isBoundedString(T)) {
        const text = value.text();
        // A JSON string must be UTF-8, and a `BoundedString` is a byte buffer the app can fill with
        // anything. Loading needs no check: `std.json` has already validated what it read.
        if (!std.unicode.utf8ValidateSlice(text)) {
            Diagnostics.note(diagnostics, path);
            return error.InvalidUtf8;
        }
        return jws.write(text);
    }
    if (comptime isBoundedArray(T)) {
        try jws.beginArray();
        for (value.constSlice()) |element| try writeValue(T.Element, path ++ "[]", element, jws, diagnostics);
        try jws.endArray();
        return;
    }
    if (comptime isLeaf(T)) return jws.write(value);

    switch (@typeInfo(T)) {
        .bool, .int => return jws.write(value),
        .float => {
            if (!std.math.isFinite(value)) {
                Diagnostics.note(diagnostics, path);
                return error.NonFiniteFloat;
            }
            // In the field's own width, not widened to `f64` as `Stringify.write` would: an `f32`
            // 0.1 is written `0.1`, not `0.10000000149011612`.
            return jws.print("{d}", .{value});
        },
        .@"enum" => |info| {
            if (info.mode != .exhaustive) refuse(T, path);
            return jws.write(@tagName(value));
        },
        .optional => |info| {
            if (value) |payload| return writeValue(info.child, path, payload, jws, diagnostics);
            return jws.write(null);
        },
        .array => |info| {
            try jws.beginArray();
            for (value) |element| try writeValue(info.child, path ++ "[]", element, jws, diagnostics);
            try jws.endArray();
        },
        .@"struct" => |info| {
            if (info.is_tuple) refuse(T, path);
            try jws.beginObject();
            inline for (info.field_names, info.field_types, info.field_attrs) |field_name, FieldType, attrs| {
                if (attrs.@"comptime") continue;
                try jws.objectField(field_name);
                try writeValue(FieldType, path ++ "." ++ field_name, @field(value, field_name), jws, diagnostics);
            }
            try jws.endObject();
        },
        .@"union" => |info| {
            if (info.tag_type == null) refuse(T, path);
            try jws.beginObject();
            switch (value) {
                inline else => |payload, tag| {
                    try jws.objectField(@tagName(tag));
                    if (@TypeOf(payload) == void) {
                        try jws.beginObject();
                        try jws.endObject();
                    } else {
                        try writeValue(@TypeOf(payload), path ++ "." ++ @tagName(tag), payload, jws, diagnostics);
                    }
                },
            }
            try jws.endObject();
        },
        else => refuse(T, path),
    }
}

/// `allocator` is only for types with their own `jsonParseFromValue`; nothing built in allocates,
/// since nothing built in has a slice.
pub fn readValue(
    comptime T: type,
    comptime path: []const u8,
    allocator: std.mem.Allocator,
    json: std.json.Value,
    diagnostics: ?*Diagnostics,
) ReadError!T {
    if (comptime isLiveOnly(T)) refuse(T, path);
    errdefer Diagnostics.note(diagnostics, path);

    if (comptime isBoundedString(T)) {
        return switch (json) {
            .string => |text| try T.fromText(text),
            else => error.UnexpectedToken,
        };
    }
    if (comptime isBoundedArray(T)) {
        const items = switch (json) {
            .array => |array| array.items,
            else => return error.UnexpectedToken,
        };
        if (items.len > T.capacity) return error.CapacityExceeded;
        var result: T = .{};
        for (items) |item| {
            // Cannot overflow: the length was checked against the capacity above.
            result.append(try readValue(T.Element, path ++ "[]", allocator, item, diagnostics)) catch unreachable;
        }
        return result;
    }
    if (comptime isLeaf(T)) return T.jsonParseFromValue(allocator, json, .{});

    switch (@typeInfo(T)) {
        .bool => return switch (json) {
            .bool => |value| value,
            else => error.UnexpectedToken,
        },
        // Numbers arrive as their source text (`parse_numbers = false`), and are parsed straight into
        // the field's type — an `f32` never passes through an `f64`, a `u64` never through an `i64`.
        .int => return switch (json) {
            .number_string => |text| try std.fmt.parseInt(T, text, 10),
            else => error.UnexpectedToken,
        },
        .float => return switch (json) {
            .number_string => |text| try std.fmt.parseFloat(T, text),
            else => error.UnexpectedToken,
        },
        .@"enum" => |info| {
            if (info.mode != .exhaustive) refuse(T, path);
            return switch (json) {
                .string => |name| std.meta.stringToEnum(T, name) orelse error.InvalidEnumTag,
                else => error.UnexpectedToken,
            };
        },
        .optional => |info| {
            if (json == .null) return null;
            return try readValue(info.child, path, allocator, json, diagnostics);
        },
        .array => |info| {
            const items = switch (json) {
                .array => |array| array.items,
                else => return error.UnexpectedToken,
            };
            if (items.len != info.len) return error.LengthMismatch;
            var result: T = undefined;
            for (&result, items) |*element, item| {
                element.* = try readValue(info.child, path ++ "[]", allocator, item, diagnostics);
            }
            return result;
        },
        .@"struct" => |info| {
            if (info.is_tuple) refuse(T, path);
            const object = switch (json) {
                .object => |object| object,
                else => return error.UnexpectedToken,
            };
            var result: T = undefined;
            inline for (info.field_names, info.field_types, info.field_attrs) |field_name, FieldType, attrs| {
                if (attrs.@"comptime") continue;
                if (object.get(field_name)) |field_json| {
                    @field(result, field_name) = try readValue(FieldType, path ++ "." ++ field_name, allocator, field_json, diagnostics);
                } else if (comptime attrs.defaultValue(FieldType)) |default| {
                    @field(result, field_name) = default;
                } else {
                    Diagnostics.note(diagnostics, path ++ "." ++ field_name);
                    return error.MissingField;
                }
            }
            // Keys the type does not have are ignored: that is what a file written before a field was
            // removed looks like, and refusing it would make every removal a migration.
            return result;
        },
        .@"union" => |info| {
            if (info.tag_type == null) refuse(T, path);
            const object = switch (json) {
                .object => |object| object,
                else => return error.UnexpectedToken,
            };
            if (object.count() != 1) return error.UnexpectedToken;
            const tag = object.keys()[0];
            const payload = object.values()[0];
            inline for (info.field_names, info.field_types) |field_name, FieldType| {
                if (std.mem.eql(u8, field_name, tag)) {
                    if (FieldType == void) return @unionInit(T, field_name, {});
                    return @unionInit(T, field_name, try readValue(FieldType, path ++ "." ++ field_name, allocator, payload, diagnostics));
                }
            }
            // A variant the type no longer has. Unlike an unknown field this cannot be ignored: there
            // is no other variant to fall back to.
            return error.InvalidEnumTag;
        },
        else => refuse(T, path),
    }
}

pub const isBoundedArray = utils.isBoundedArray;
pub const isBoundedString = utils.isBoundedString;

fn pointerUnsupported(comptime T: type, comptime path: []const u8) []const u8 {
    return path ++ ": " ++ @typeName(T) ++ " cannot be saved in a scene — for owned data use BoundedString(N) or " ++
        "BoundedArray(T, N); to refer to an entity use EntityUuid, to an asset an asset handle; in-play " ++
        "state belongs in the app's live entity type";
}

fn unsupported(comptime T: type, comptime path: []const u8, comptime why: []const u8) []const u8 {
    return path ++ ": " ++ @typeName(T) ++ " cannot be saved in a scene — " ++ why;
}

fn expectRefused(comptime T: type, comptime needles: []const []const u8) !void {
    const refusal = comptime unsupportedReason(T, "components");
    const reason = refusal orelse return error.TestExpectedRefusal;
    inline for (needles) |needle| {
        if (std.mem.indexOf(u8, reason, needle) == null) {
            std.debug.print("\"{s}\" does not say \"{s}\"\n", .{ reason, needle });
            return error.TestRefusalSaysTheWrongThing;
        }
    }
}

/// An app's own type marked live, with JSON hooks of its own: still refused.
const MarkedLive = struct {
    id: u32,
    pub const live_only = "a test's live type";
    pub fn jsonStringify(self: MarkedLive, jws: anytype) !void {
        try jws.write(self.id);
    }
    pub fn jsonParseFromValue(_: std.mem.Allocator, _: std.json.Value, _: std.json.ParseOptions) !MarkedLive {
        return .{ .id = 0 };
    }
};

test "a live handle is refused by its declaration, wherever it sits" {
    try expectRefused(struct { owner: utils.SlotHandle(.entity) }, &.{ "components.owner:", "SlotMap(.entity" });
    try expectRefused(struct { body: ?utils.SlotHandle(.body) }, &.{ "components.body:", "SlotMap(.body" });
    try expectRefused(struct { textures: utils.BoundedArray(utils.DistinctInt(.texture, u32), 2) }, &.{ "components.textures[]:", "texture handle" });
    try expectRefused(struct { mine: MarkedLive }, &.{ "components.mine:", "a test's live type" });
    // A world placement is computed from authored transforms; a component holding one would save
    // where a child was rather than where it is relative to its parent.
    try expectRefused(struct { at: @import("WorldTransform.zig") }, &.{ "components.at:", "relative to its parent" });
}

test "pointers and slices are refused, saying what to use instead" {
    try expectRefused(struct { owner: *u32 }, &.{ "components.owner:", "BoundedString(N)", "EntityUuid" });
    try expectRefused(struct { name: []const u8 }, &.{ "components.name:", "BoundedString(N)" });
}

test "an untagged union is refused" {
    try expectRefused(struct { value: union { a: u8, b: f32 } }, &.{ "components.value:", "untagged union" });
}

test "a non-exhaustive enum is refused" {
    try expectRefused(struct { kind: enum(u8) { a, _ } }, &.{ "components.kind:", "non-exhaustive" });
}

test "a tuple is refused" {
    try expectRefused(struct { pair: struct { u8, u8 } }, &.{ "components.pair:", "tuples" });
}

test "a type with only one of the JSON hooks is refused" {
    const WritesOnly = struct {
        value: u8,
        pub fn jsonStringify(self: @This(), jws: anytype) !void {
            try jws.write(self.value);
        }
    };
    try expectRefused(struct { half: WritesOnly }, &.{ "components.half:", "written one way and read back another" });
}

test "every kind of value a scene holds passes" {
    const Everything = struct {
        flag: bool,
        count: u16,
        scale: f32,
        kind: enum { a, b },
        maybe: ?i32,
        grid: [2][3]u8,
        nested: struct { x: f32 = 0 },
        choice: union(enum) { none, amount: f32 },
        name: utils.BoundedString(8),
        list: utils.BoundedArray(EntityUuid, 4),
        target: ?EntityUuid,
    };
    try std.testing.expectEqual(@as(?[]const u8, null), comptime unsupportedReason(Everything, "components"));
}
