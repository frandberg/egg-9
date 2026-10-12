//! The reflective half of scene files: a game's authored entity type to JSON and back, walked at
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
//! | anything with `jsonStringify`/`jsonParseFromValue` | whatever it says — uuids and asset handles |
//! | `EntityUuid` | itself, like any other uuid |
//! | `BoundedString(N)` | a string of at most N bytes, which must be valid UTF-8 |
//! | `BoundedArray(T, N)` | an array of its `len` items, each walked as `T` |
//!
//! Anything else — untagged unions, non-exhaustive enums, tuples — is a **compile error naming the
//! field's path**, not a silent skip.
//!
//! **Pointers and slices are rejected for good, not pending.** A pointer is an address, which means
//! nothing on disk; references to entities and assets already have types that serialize. A slice
//! would give an entity owned memory — copying it would make two owners of the same bytes — so a
//! string or a list is a `BoundedString`/`BoundedArray` stored inline instead. In-play state — caches,
//! pointers into a system's own objects — has no place here at all: it belongs in the game's live
//! entity type, which the engine never sees.
//!
//! **An `EntityHandle` is rejected too**, with its own message. It is a live-entity handle, an index
//! into one store in one process; authored data refers to entities by `EntityUuid`. Without the check
//! a handle would serialize silently as `{ index, generation }` — exactly the authored/live mix-up the
//! two types exist to prevent.
//!
//! **Fields are matched by name**, which is what lets a game's entity type evolve under existing
//! files: a field the file lacks takes its default (or fails with `error.MissingField` if it has
//! none), and a field the type no longer has is ignored.
//!
//! **References are uuids, and resolving them is the game's job.** Nothing here translates or checks
//! them: a uuid is written and read as itself, and whether it names an entity that exists is found out
//! when the game builds its live world from the scene.

const std = @import("std");
const utils = @import("utils");
const scene = @import("scene.zig");
const EntityHandle = @import("../entities/entity_store.zig").EntityHandle;

const EntityUuid = scene.EntityUuid;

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

pub fn writeValue(
    comptime T: type,
    comptime path: []const u8,
    value: T,
    jws: *std.json.Stringify,
    diagnostics: ?*Diagnostics,
) WriteError!void {
    if (T == EntityHandle) @compileError(handleUnsupported(path));
    // Before the `jsonStringify` check, and the containers deliberately have none: their elements are
    // walked here, so every rule above applies inside one too.
    if (comptime isBoundedString(T)) {
        const text = value.text();
        // A JSON string must be UTF-8, and a `BoundedString` is a byte buffer the game can fill with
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
    if (comptime std.meta.hasFn(T, "jsonStringify")) return jws.write(value);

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
            if (info.mode != .exhaustive) @compileError(unsupported(T, path, "a non-exhaustive enum has values with no name"));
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
            if (info.is_tuple) @compileError(unsupported(T, path, "tuples have no field names to key on"));
            try jws.beginObject();
            inline for (info.field_names, info.field_types, info.field_attrs) |field_name, FieldType, attrs| {
                if (attrs.@"comptime") continue;
                try jws.objectField(field_name);
                try writeValue(FieldType, path ++ "." ++ field_name, @field(value, field_name), jws, diagnostics);
            }
            try jws.endObject();
        },
        .@"union" => |info| {
            if (info.tag_type == null) @compileError(unsupported(T, path, "an untagged union cannot say which field is live"));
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
        .pointer => @compileError(pointerUnsupported(T, path)),
        else => @compileError(unsupported(T, path, "the type has no scene representation")),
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
    if (T == EntityHandle) @compileError(handleUnsupported(path));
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
    if (comptime std.meta.hasFn(T, "jsonParseFromValue")) return T.jsonParseFromValue(allocator, json, .{});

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
            if (info.mode != .exhaustive) @compileError(unsupported(T, path, "a non-exhaustive enum has values with no name"));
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
            if (info.is_tuple) @compileError(unsupported(T, path, "tuples have no field names to key on"));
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
            if (info.tag_type == null) @compileError(unsupported(T, path, "an untagged union cannot say which field is live"));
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
        .pointer => @compileError(pointerUnsupported(T, path)),
        else => @compileError(unsupported(T, path, "the type has no scene representation")),
    }
}

/// By identity, not by the declarations alone: another type declaring `Element` and `capacity`
/// must not be walked as a container it is not.
pub fn isBoundedArray(comptime T: type) bool {
    if (@typeInfo(T) != .@"struct" or !@hasDecl(T, "Element") or !@hasDecl(T, "capacity")) return false;
    return T == utils.BoundedArray(T.Element, T.capacity);
}

pub fn isBoundedString(comptime T: type) bool {
    if (@typeInfo(T) != .@"struct" or !@hasDecl(T, "capacity") or @hasDecl(T, "Element")) return false;
    return T == utils.BoundedString(T.capacity);
}

fn pointerUnsupported(comptime T: type, comptime path: []const u8) []const u8 {
    return path ++ ": " ++ @typeName(T) ++ " cannot be saved in a scene — for owned data use BoundedString(N) or " ++
        "BoundedArray(T, N); to refer to an entity use EntityUuid, to an asset an asset handle; in-play " ++
        "state belongs in the game's live entity type";
}

fn handleUnsupported(comptime path: []const u8) []const u8 {
    return path ++ ": EntityHandle is a live-entity handle — authored data refers to entities by EntityUuid";
}

fn unsupported(comptime T: type, comptime path: []const u8, comptime why: []const u8) []const u8 {
    return path ++ ": " ++ @typeName(T) ++ " cannot be saved in a scene — " ++ why;
}
