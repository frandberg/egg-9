//! The reflective half of scene files: any game type to JSON and back, walked at compile time.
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
//! | `EntityHandle` | the target entity's uuid |
//! | `BoundedString(N)` | a string of at most N bytes, which must be valid UTF-8 |
//! | `BoundedArray(T, N)` | an array of its `len` items, each walked as `T` |
//!
//! Anything else — untagged unions, non-exhaustive enums, tuples — is a **compile error naming the
//! field's path**, not a silent skip.
//!
//! **Pointers and slices are rejected for good, not pending.** A pointer is an address, which means
//! nothing on disk; references to entities and assets already have types that serialize. A slice
//! would give an entity owned memory — copying it would make two owners of the same bytes — so a
//! string or a list is a `BoundedString`/`BoundedArray` stored inline instead. A pointer that is only
//! runtime state (a cache, a system's own object) is fine in a `scene_transient` field.
//!
//! **Fields are matched by name**, which is what lets a game's entity type evolve under existing
//! files: a field the file lacks takes its default (or fails with `error.MissingField` if it has
//! none), and a field the type no longer has is ignored.
//!
//! **Transient fields** are runtime-only state a scene file should not carry — a cached velocity,
//! a handle into some system's storage. A struct lists them as enum literals:
//!
//! ```zig
//! pub const scene_transient = .{ .velocity, .physics_body };
//! ```
//!
//! They are never written and take their default when read, so each must have one. A name that is
//! not a field, or a transient field without a default, is a compile error.
//!
//! Entity references are translated through `refs`, which must have `toUuid(EntityHandle)
//! ?EntityUuid` and `toHandle(EntityUuid) ?EntityHandle`. The walkers never see a store — that seam
//! is what will let a container other than `EntityStore` be saved, and an editor resolve references
//! its own way.

const std = @import("std");
const utils = @import("utils");
const scene = @import("scene.zig");

const EntityHandle = scene.EntityHandle;
const EntityUuid = scene.EntityUuid;

pub const WriteError = std.json.Stringify.Error || error{ DanglingEntityHandle, NonFiniteFloat, InvalidUtf8 };

pub const ReadError = std.json.ParseFromValueError || error{
    MissingField,
    UnknownEntityUuid,
    InvalidEntityUuid,
    CapacityExceeded,
};

/// Where a save or load failed, since a Zig error carries no payload. `path` is the field's path
/// from the entity's root (`data.kind.door.target`); `entity` is the entity being written or read.
pub const Diagnostics = struct {
    path: []const u8 = "",
    entity: ?EntityUuid = null,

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
    refs: anytype,
    diagnostics: ?*Diagnostics,
) WriteError!void {
    if (T == EntityHandle) {
        // A handle whose entity is gone was left behind by the game. Writing `null` instead would
        // quietly drop a reference the game believed it had, so the save refuses.
        const uuid = refs.toUuid(value) orelse {
            Diagnostics.note(diagnostics, path);
            return error.DanglingEntityHandle;
        };
        return jws.write(uuid);
    }
    // Before the `jsonStringify` check, and the containers deliberately have none: their elements are
    // walked here so an `EntityHandle` inside one is translated like any other.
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
        for (value.constSlice()) |element| try writeValue(T.Element, path ++ "[]", element, jws, refs, diagnostics);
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
            if (!info.is_exhaustive) @compileError(unsupported(T, path, "a non-exhaustive enum has values with no name"));
            return jws.write(@tagName(value));
        },
        .optional => |info| {
            if (value) |payload| return writeValue(info.child, path, payload, jws, refs, diagnostics);
            return jws.write(null);
        },
        .array => |info| {
            try jws.beginArray();
            for (value) |element| try writeValue(info.child, path ++ "[]", element, jws, refs, diagnostics);
            try jws.endArray();
        },
        .@"struct" => |info| {
            if (info.is_tuple) @compileError(unsupported(T, path, "tuples have no field names to key on"));
            comptime checkTransient(T, path);
            try jws.beginObject();
            inline for (info.fields) |field| {
                if (field.is_comptime or comptime isTransient(T, field.name)) continue;
                try jws.objectField(field.name);
                try writeValue(field.type, path ++ "." ++ field.name, @field(value, field.name), jws, refs, diagnostics);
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
                        try writeValue(@TypeOf(payload), path ++ "." ++ @tagName(tag), payload, jws, refs, diagnostics);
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
    refs: anytype,
    diagnostics: ?*Diagnostics,
) ReadError!T {
    errdefer Diagnostics.note(diagnostics, path);

    if (T == EntityHandle) {
        if (json != .string) return error.UnexpectedToken;
        const uuid = EntityUuid.parse(json.string) catch return error.InvalidEntityUuid;
        return refs.toHandle(uuid) orelse error.UnknownEntityUuid;
    }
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
            result.append(try readValue(T.Element, path ++ "[]", allocator, item, refs, diagnostics)) catch unreachable;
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
            if (!info.is_exhaustive) @compileError(unsupported(T, path, "a non-exhaustive enum has values with no name"));
            return switch (json) {
                .string => |name| std.meta.stringToEnum(T, name) orelse error.InvalidEnumTag,
                else => error.UnexpectedToken,
            };
        },
        .optional => |info| {
            if (json == .null) return null;
            return try readValue(info.child, path, allocator, json, refs, diagnostics);
        },
        .array => |info| {
            const items = switch (json) {
                .array => |array| array.items,
                else => return error.UnexpectedToken,
            };
            if (items.len != info.len) return error.LengthMismatch;
            var result: T = undefined;
            for (&result, items) |*element, item| {
                element.* = try readValue(info.child, path ++ "[]", allocator, item, refs, diagnostics);
            }
            return result;
        },
        .@"struct" => |info| {
            if (info.is_tuple) @compileError(unsupported(T, path, "tuples have no field names to key on"));
            comptime checkTransient(T, path);
            const object = switch (json) {
                .object => |object| object,
                else => return error.UnexpectedToken,
            };
            var result: T = undefined;
            inline for (info.fields) |field| {
                if (field.is_comptime) continue;
                if (comptime isTransient(T, field.name)) {
                    @field(result, field.name) = comptime field.defaultValue().?;
                } else if (object.get(field.name)) |field_json| {
                    @field(result, field.name) = try readValue(field.type, path ++ "." ++ field.name, allocator, field_json, refs, diagnostics);
                } else if (comptime field.defaultValue()) |default| {
                    @field(result, field.name) = default;
                } else {
                    Diagnostics.note(diagnostics, path ++ "." ++ field.name);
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
            inline for (info.fields) |field| {
                if (std.mem.eql(u8, field.name, tag)) {
                    if (field.type == void) return @unionInit(T, field.name, {});
                    return @unionInit(T, field.name, try readValue(field.type, path ++ "." ++ field.name, allocator, payload, refs, diagnostics));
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

fn isTransient(comptime T: type, comptime name: []const u8) bool {
    if (!@hasDecl(T, "scene_transient")) return false;
    inline for (T.scene_transient) |entry| {
        if (std.mem.eql(u8, @tagName(entry), name)) return true;
    }
    return false;
}

fn checkTransient(comptime T: type, comptime path: []const u8) void {
    if (!@hasDecl(T, "scene_transient")) return;
    inline for (T.scene_transient) |entry| {
        const name = @tagName(entry);
        if (!@hasField(T, name)) {
            @compileError(path ++ ": scene_transient names `" ++ name ++ "`, which is not a field of " ++ @typeName(T));
        }
        for (@typeInfo(T).@"struct".fields) |field| {
            if (std.mem.eql(u8, field.name, name) and field.defaultValue() == null) {
                @compileError(path ++ "." ++ name ++ ": a transient field needs a default, since a load has nothing else to give it");
            }
        }
    }
}

/// By identity, not by the declarations alone: another type declaring `Element` and `capacity`
/// must not be walked as a container it is not.
fn isBoundedArray(comptime T: type) bool {
    if (@typeInfo(T) != .@"struct" or !@hasDecl(T, "Element") or !@hasDecl(T, "capacity")) return false;
    return T == utils.BoundedArray(T.Element, T.capacity);
}

fn isBoundedString(comptime T: type) bool {
    if (@typeInfo(T) != .@"struct" or !@hasDecl(T, "capacity") or @hasDecl(T, "Element")) return false;
    return T == utils.BoundedString(T.capacity);
}

fn pointerUnsupported(comptime T: type, comptime path: []const u8) []const u8 {
    return path ++ ": " ++ @typeName(T) ++ " cannot be saved in a scene — for owned data use BoundedString(N) or " ++
        "BoundedArray(T, N); to refer to an entity or asset use EntityHandle or an asset handle; for " ++
        "runtime-only state list the field in scene_transient";
}

fn unsupported(comptime T: type, comptime path: []const u8, comptime why: []const u8) []const u8 {
    return path ++ ": " ++ @typeName(T) ++ " cannot be saved in a scene — " ++ why;
}
