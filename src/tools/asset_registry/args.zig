//! `add`'s command line, derived from the asset formats rather than written out.
//!
//! The kind flags come from `Kind`'s tags and the metadata flags from each kind's `MetaData`
//! fields, so adding a kind or a field needs no edit here — the same property `std.json`'s
//! derivation gives the file format. A field with a default is optional; one without is required.
//!
//! Every value is parsed by clap as `<str>` and converted here (`parseValue`), not by
//! `clap.parsers.enumeration`, so an error names the flag and lists the valid tags (`CLAUDE.md`).

const std = @import("std");
const asset = @import("asset");

const Kind = asset.Kind;

/// Column padding for the generated usage text, clamped at one space: unclamped, an 18-character
/// flag would be a comptime negative length with no message. `clap.help` re-aligns at render time
/// anyway, so the padding only affects the source string.
fn pad(comptime len: usize) []const u8 {
    if (len >= 18) return " ";
    const spaces: [18 - len]u8 = @splat(' ');
    return &spaces;
}

/// The field name as it appears on the command line: `entry_point` becomes `--entry-point`.
///
/// The array has to be a container-level const. Returning `&out` from a comptime block is
/// `error: function called at runtime cannot return value at comptime`.
pub fn flagName(comptime name: []const u8) []const u8 {
    const Frozen = struct {
        const value = blk: {
            var out: [name.len]u8 = undefined;
            for (name, 0..) |char, index| out[index] = if (char == '_') '-' else char;
            break :blk out;
        };
    };
    return &Frozen.value;
}

fn MetaDataFor(comptime kind: Kind) type {
    return @FieldType(asset.MetaData, @tagName(kind));
}

/// `set`'s flags: which asset, optionally a new source path, plus the metadata fields — the same
/// generated set `add` uses, so there is one list to keep in step.
pub const set_params =
    "    --name <str>           Name of the asset to change.\n" ++
    "    --source-path <str>    Move the asset to this path, keeping its uuid.\n" ++
    meta_params;

/// `add`'s flags: one per `Kind` naming a source path, `--name`, and every metadata field.
pub const add_params = blk: {
    // String building and `indexOf` over the accumulated text; the default quota is per-expression,
    // not per-program, so this is a size statement rather than a smell.
    @setEvalBranchQuota(10_000);
    var out: []const u8 = "    --name <str>           Asset name. Defaults to the source filename.\n";

    for (std.meta.fieldNames(Kind)) |kind_name| {
        out = out ++ "    --" ++ flagName(kind_name) ++ " <str>" ++
            pad(kind_name.len) ++
            "Source path for a new " ++ kind_name ++ ".\n";
    }

    break :blk out ++ meta_params;
};

/// One flag per metadata field across every kind, generated from the `MetaData` structs.
///
/// Shared between kinds rather than namespaced, because a field name means the same thing wherever
/// it appears — `--color-space` is the same question for a texture and for an atlas. A flag
/// belonging to another kind is rejected by `metaDataWith`.
const meta_params = blk: {
    // String building and `indexOf` over the accumulated text; the default quota is per-expression,
    // not per-program, so this is a size statement rather than a smell.
    @setEvalBranchQuota(10_000);
    var out: []const u8 = "";

    for (std.meta.tags(Kind)) |kind| {
        for (std.meta.fieldNames(MetaDataFor(kind))) |field_name| {
            const flag = flagName(field_name);
            if (std.mem.indexOf(u8, out, "--" ++ flag ++ " ") != null) continue;
            out = out ++ "    --" ++ flag ++ " <str>" ++
                pad(flag.len) ++
                "Metadata: " ++ field_name ++ ".\n";
        }
    }

    break :blk out;
};

pub const Chosen = struct {
    kind: Kind,
    path: []const u8,
};

/// Which kind flag was given. Exactly one is required: zero leaves nothing to add, and two would
/// make the entry's kind ambiguous.
pub fn chooseKind(parsed: anytype) Chosen {
    var chosen: ?Chosen = null;

    inline for (comptime std.meta.tags(Kind)) |kind| {
        if (@field(parsed, flagName(@tagName(kind)))) |path| {
            if (chosen) |already| {
                fail("--{s} and --{s} are both given; an asset has one kind", .{
                    kindFlag(already.kind),
                    comptime flagName(@tagName(kind)),
                });
            }
            chosen = .{ .kind = kind, .path = path };
        }
    }

    return chosen orelse fail("add needs one of {s}", .{comptime kindList()});
}

/// `kind`'s flag, as `add` takes it: `collision_mesh` is `--collision-mesh`.
fn kindFlag(kind: Kind) []const u8 {
    return switch (kind) {
        inline else => |tag| comptime flagName(@tagName(tag)),
    };
}

fn kindList() []const u8 {
    comptime {
        var out: []const u8 = "";
        for (std.meta.fieldNames(Kind), 0..) |name, index| {
            if (index != 0) out = out ++ ", ";
            out = out ++ "--" ++ flagName(name);
        }
        return out;
    }
}

/// Builds one kind's metadata from the parsed flags.
///
/// A field with no default and no flag is an error naming the flag — which is what makes `--stage`
/// required for a shader without a line of per-kind code. A flag belonging to a *different* kind is
/// also an error, since silently ignoring it would let `--stage=vertex` on a texture look accepted.
pub fn makeMetaData(
    comptime kind: Kind,
    allocator: std.mem.Allocator,
    parsed: anytype,
) std.mem.Allocator.Error!MetaDataFor(kind) {
    return metaDataWith(kind, allocator, parsed, null);
}

/// Whether any flag `set` can act on was given. Without this, `set --name=x` validates the name,
/// patches nothing, rewrites the file and reports `updated` — claiming a change it did not make.
/// `add`'s equivalent (no kind flag) is an error, so this matches it.
pub fn hasChange(parsed: anytype) bool {
    if (parsed.@"source-path" != null) return true;
    inline for (comptime std.meta.tags(Kind)) |kind| {
        inline for (comptime std.meta.fieldNames(MetaDataFor(kind))) |field_name| {
            if (@field(parsed, flagName(field_name)) != null) return true;
        }
    }
    return false;
}

/// The flags `set` accepts, for its error message. Generated, so it cannot fall out of step.
pub fn changeFlagList() []const u8 {
    comptime {
        var out: []const u8 = "--source-path";
        for (std.meta.tags(Kind)) |kind| {
            for (std.meta.fieldNames(MetaDataFor(kind))) |field_name| {
                const flag = "--" ++ flagName(field_name);
                if (std.mem.indexOf(u8, out, flag) != null) continue;
                out = out ++ ", " ++ flag;
            }
        }
        return out;
    }
}

/// The same flags applied as a *patch* to metadata that already exists, for `set`: a field whose
/// flag was not given keeps its current value rather than reverting to the struct default.
///
/// That distinction is the whole point of `set`. Rebuilding the metadata from defaults would mean
/// `set --name=post --stage=fragment` silently resetting the shader's `entry_point` to `"main"`, the
/// same kind of trap as an unstated `color_space` — which the tool spends effort surfacing elsewhere.
pub fn makeMetaDataPatch(
    comptime kind: Kind,
    allocator: std.mem.Allocator,
    parsed: anytype,
    current: MetaDataFor(kind),
) std.mem.Allocator.Error!MetaDataFor(kind) {
    return metaDataWith(kind, allocator, parsed, current);
}

fn metaDataWith(
    comptime kind: Kind,
    allocator: std.mem.Allocator,
    parsed: anytype,
    current: ?MetaDataFor(kind),
) !MetaDataFor(kind) {
    const MetaData = MetaDataFor(kind);
    var metadata: MetaData = undefined;

    const info = @typeInfo(MetaData).@"struct";
    inline for (info.field_names, info.field_types, info.field_attrs) |field_name, FieldType, attrs| {
        const flag = comptime flagName(field_name);
        if (@field(parsed, flag)) |text| {
            @field(metadata, field_name) = try parseValue(FieldType, flag, allocator, text);
        } else if (current) |existing| {
            @field(metadata, field_name) = @field(existing, field_name);
        } else if (comptime attrs.defaultValue(FieldType)) |default| {
            @field(metadata, field_name) = default;
        } else {
            fail("--{s} is required for a {s}", .{ flag, @tagName(kind) });
        }
    }

    // Reject metadata flags that belong to a different kind, so a typo'd pairing is loud.
    inline for (comptime std.meta.tags(Kind)) |other| {
        if (other == kind) continue;
        inline for (comptime std.meta.fieldNames(MetaDataFor(other))) |field_name| {
            if (@hasField(MetaData, field_name)) continue;
            const flag = comptime flagName(field_name);
            if (@field(parsed, flag) != null) {
                fail("--{s} does not apply to a {s}", .{ flag, @tagName(kind) });
            }
        }
    }

    return metadata;
}

/// Field types the metadata flags support. Anything else is a `@compileError` rather than a silent
/// omission, so an unsupported metadata type fails the build instead of being ignored at run time.
///
/// **`ops.echoEntry` must accept the same set.** It formats what this parses, so a type added here
/// and not there is a build break the moment someone uses it.
fn parseValue(
    comptime T: type,
    comptime flag: []const u8,
    allocator: std.mem.Allocator,
    text: []const u8,
) !T {
    return switch (@typeInfo(T)) {
        .@"enum" => std.meta.stringToEnum(T, text) orelse fail(
            "'{s}' is not a valid --{s}; expected one of {s}",
            .{ text, flag, comptime tagList(T) },
        ),
        .bool => if (std.mem.eql(u8, text, "true"))
            true
        else if (std.mem.eql(u8, text, "false"))
            false
        else
            fail("--{s} expects true or false, got '{s}'", .{ flag, text }),
        .int => std.fmt.parseInt(T, text, 10) catch fail(
            "--{s} expects an integer, got '{s}'",
            .{ flag, text },
        ),
        .float => std.fmt.parseFloat(T, text) catch fail(
            "--{s} expects a number, got '{s}'",
            .{ flag, text },
        ),
        // An optional field takes its value as the child type does, or `none` to leave it unset —
        // what `set` writes to clear one.
        .optional => |optional| if (std.mem.eql(u8, text, "none"))
            null
        else
            try parseValue(optional.child, flag, allocator, text),
        .pointer => |pointer| blk: {
            if (pointer.size != .slice or pointer.child != u8) {
                @compileError("unsupported metadata field type: " ++ @typeName(T));
            }
            // clap yields `[]const u8`, so a sentinel-terminated field needs a copy. Hand parsing
            // would keep argv's sentinel for free; this is the cost of letting clap tokenize.
            break :blk if (pointer.sentinel() != null)
                try allocator.dupeSentinel(u8, text, 0)
            else
                text;
        },
        else => @compileError("unsupported metadata field type: " ++ @typeName(T)),
    };
}

fn tagList(comptime T: type) []const u8 {
    comptime {
        var out: []const u8 = "";
        for (std.meta.fieldNames(T), 0..) |name, index| {
            if (index != 0) out = out ++ ", ";
            out = out ++ name;
        }
        return out;
    }
}

/// One exit policy and one message prefix, shared with every other failure in the tool.
const fail = @import("command_line.zig").fail;

test "flag names kebab-case the field name" {
    try std.testing.expectEqualStrings("entry-point", flagName("entry_point"));
    try std.testing.expectEqualStrings("stage", flagName("stage"));
}

test "the generated flags cover every kind and every metadata field" {
    // One flag per kind, so a new kind needs no edit in the tool.
    inline for (comptime std.meta.fieldNames(Kind)) |kind_name| {
        try std.testing.expect(std.mem.indexOf(u8, add_params, "--" ++ comptime flagName(kind_name) ++ " ") != null);
    }

    // And one per metadata field, named after the field.
    try std.testing.expect(std.mem.indexOf(u8, add_params, "--stage ") != null);
    try std.testing.expect(std.mem.indexOf(u8, add_params, "--entry-point ") != null);
    try std.testing.expect(std.mem.indexOf(u8, add_params, "--color-space ") != null);
    try std.testing.expect(std.mem.indexOf(u8, add_params, "--pixels-per-unit ") != null);
    try std.testing.expect(std.mem.indexOf(u8, add_params, "--filter ") != null);
    try std.testing.expect(std.mem.indexOf(u8, add_params, "--compression ") != null);
    try std.testing.expect(std.mem.indexOf(u8, add_params, "--max-simplified-levels ") != null);
    try std.testing.expect(std.mem.indexOf(u8, add_params, "--clusters ") != null);
}

test "a defaulted field left out keeps its default" {
    const parsed = .{
        .@"color-space" = @as(?[]const u8, null),
        .stage = @as(?[]const u8, null),
        .@"entry-point" = @as(?[]const u8, null),
        .@"pixels-per-unit" = @as(?[]const u8, null),
        .filter = @as(?[]const u8, null),
        .mipmaps = @as(?[]const u8, null),
        .compression = @as(?[]const u8, null),
        .@"bake-size" = @as(?[]const u8, null),
        .@"distance-range" = @as(?[]const u8, null),
        .charset = @as(?[]const u8, null),
        .@"normal-map" = @as(?[]const u8, null),
        .collections = @as(?[]const u8, null),
        .@"max-simplified-levels" = @as(?[]const u8, null),
        .clusters = @as(?[]const u8, null),
    };

    const metadata = try makeMetaData(.texture, std.testing.allocator, parsed);
    try std.testing.expectEqual(asset.texture.ColorSpace.linear, metadata.color_space);
}

test "a given enum value is converted, and a sentinel field is duplicated" {
    const allocator = std.testing.allocator;
    const parsed = .{
        .@"color-space" = @as(?[]const u8, null),
        .stage = @as(?[]const u8, "fragment"),
        .@"entry-point" = @as(?[]const u8, "vs_main"),
        .@"pixels-per-unit" = @as(?[]const u8, null),
        .filter = @as(?[]const u8, null),
        .mipmaps = @as(?[]const u8, null),
        .compression = @as(?[]const u8, null),
        .@"bake-size" = @as(?[]const u8, null),
        .@"distance-range" = @as(?[]const u8, null),
        .charset = @as(?[]const u8, null),
        .@"normal-map" = @as(?[]const u8, null),
        .collections = @as(?[]const u8, null),
        .@"max-simplified-levels" = @as(?[]const u8, null),
        .clusters = @as(?[]const u8, null),
    };

    const metadata = try makeMetaData(.shader, allocator, parsed);
    defer allocator.free(metadata.entry_point);

    try std.testing.expectEqual(asset.shader.Stage.fragment, metadata.stage);
    try std.testing.expectEqualStrings("vs_main", metadata.entry_point);
    // The sentinel is what `Pipeline.ShaderCode.entry_point` needs, and clap drops it.
    try std.testing.expectEqual(@as(u8, 0), metadata.entry_point[metadata.entry_point.len]);
}

test "a number flag is parsed as a float" {
    const parsed = .{
        .@"color-space" = @as(?[]const u8, "srgb"),
        .stage = @as(?[]const u8, null),
        .@"entry-point" = @as(?[]const u8, null),
        .@"pixels-per-unit" = @as(?[]const u8, "12.5"),
        .filter = @as(?[]const u8, null),
        .mipmaps = @as(?[]const u8, null),
        .compression = @as(?[]const u8, null),
        .@"bake-size" = @as(?[]const u8, null),
        .@"distance-range" = @as(?[]const u8, null),
        .charset = @as(?[]const u8, null),
        .@"normal-map" = @as(?[]const u8, null),
        .collections = @as(?[]const u8, null),
        .@"max-simplified-levels" = @as(?[]const u8, null),
        .clusters = @as(?[]const u8, null),
    };

    const metadata = try makeMetaData(.atlas, std.testing.allocator, parsed);
    try std.testing.expectEqual(@as(f32, 12.5), metadata.pixels_per_unit);
}

test "a font's integer and enum flags are converted, and the rest keep their defaults" {
    const parsed = .{
        .@"color-space" = @as(?[]const u8, null),
        .stage = @as(?[]const u8, null),
        .@"entry-point" = @as(?[]const u8, null),
        .@"pixels-per-unit" = @as(?[]const u8, null),
        .filter = @as(?[]const u8, null),
        .mipmaps = @as(?[]const u8, null),
        .compression = @as(?[]const u8, null),
        .@"bake-size" = @as(?[]const u8, "64"),
        .@"distance-range" = @as(?[]const u8, null),
        .charset = @as(?[]const u8, "latin1"),
        .@"normal-map" = @as(?[]const u8, null),
        .collections = @as(?[]const u8, null),
        .@"max-simplified-levels" = @as(?[]const u8, null),
        .clusters = @as(?[]const u8, null),
    };

    const metadata = try makeMetaData(.font, std.testing.allocator, parsed);
    try std.testing.expectEqual(@as(u32, 64), metadata.bake_size);
    try std.testing.expectEqual(asset.font.Charset.latin1, metadata.charset);
    try std.testing.expectEqual((asset.font.MetaData{}).distance_range, metadata.distance_range);
}

test "an optional flag takes its child's value, or none to leave it unset" {
    const Parsed = struct {
        @"color-space": ?[]const u8 = null,
        stage: ?[]const u8 = null,
        @"entry-point": ?[]const u8 = null,
        @"pixels-per-unit": ?[]const u8 = null,
        filter: ?[]const u8 = null,
        mipmaps: ?[]const u8 = null,
        compression: ?[]const u8 = null,
        @"bake-size": ?[]const u8 = null,
        @"distance-range": ?[]const u8 = null,
        charset: ?[]const u8 = null,
        @"normal-map": ?[]const u8 = null,
        collections: ?[]const u8 = null,
        @"max-simplified-levels": ?[]const u8 = null,
        clusters: ?[]const u8 = null,
    };
    const given = try makeMetaData(.atlas, std.testing.allocator, Parsed{ .@"normal-map" = "platformer_n.png" });
    try std.testing.expectEqualStrings("platformer_n.png", given.normal_map.?);

    // Left out, it is unset; `none` unsets one that was set, and leaving it out of a patch keeps it.
    try std.testing.expectEqual(@as(?[]const u8, null), (try makeMetaData(.atlas, std.testing.allocator, Parsed{})).normal_map);
    try std.testing.expectEqual(@as(?[]const u8, null), (try makeMetaDataPatch(.atlas, std.testing.allocator, Parsed{ .@"normal-map" = "none" }, given)).normal_map);
    try std.testing.expectEqualStrings("platformer_n.png", (try makeMetaDataPatch(.atlas, std.testing.allocator, Parsed{}, given)).normal_map.?);
}
