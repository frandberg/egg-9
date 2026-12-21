//! `names`: the generated `asset_names.zig` — every registry asset as a kind-typed handle, every
//! atlas's sprites and animations as indices, every scene's named entities as uuids and every
//! prefab's as `asset.PrefabEntity`, each scene's collections as arrays, each animator's
//! parameters typed by kind, each rig's bones, slots, attachments and constraints and each rig clip's events —
//! which an app `@import`s so a renamed or removed asset, sprite, entity, parameter or part breaks its
//! build. A rig clip is checked against its rig here, where the registry's uuids are.
//!
//! Its own file, apart from `main.zig`, which is the command line: this is a generator.

const std = @import("std");
const asset = @import("asset");
const ops = @import("registry_ops");

const Context = ops.Context;
const fail = @import("command_line.zig").fail;

/// A generated Zig file naming every asset in the registry, for the app to `@import`:
///
///     pub const test_texture: asset.TextureHandle = .fromInt(0x59872d1c…);
///
/// Referencing an asset by name means renaming or deleting it breaks the build, rather than
/// failing with `AssetNotFound` at run time. Handles are kind-typed rather than the `Handle` union,
/// so they pass straight into `Assets.texture`/`shaderCode` and using a shader name where a texture
/// is wanted is a compile error.
///
/// Names are free-form in the registry, an atlas's layout and a scene, so one that cannot be a bare
/// declaration name — a space, a keyword, a primitive such as `type`, `u8` or `null`, or `_` — is
/// written quoted (`std.zig.fmtId`): `@"my asset"` is referenced as `names.@"my asset"`.
pub fn renderNames(ctx: Context, writer: *std.Io.Writer, registry: asset.Registry, sources: Sources) (std.Io.Writer.Error || std.Io.Dir.ReadFileAllocError || asset.EntityUuid.ParseError)!void {
    try writer.writeAll(
        \\//! Generated from registry.json — do not edit.
        \\
        \\const asset = @import("asset");
        \\
        \\
    );

    for (registry.entries.items) |entry| {
        const type_name = switch (entry.kind()) {
            .texture => "TextureHandle",
            .shader => "ShaderHandle",
            .atlas => "AtlasHandle",
            .scene => "SceneHandle",
            .tilemap => "TilemapHandle",
            .prefab => "PrefabHandle",
            .font => "FontHandle",
            .animator => "AnimatorHandle",
            .mesh => "MeshHandle",
            .collision_mesh => "CollisionMeshHandle",
            .sound => "SoundHandle",
            .rig => "RigHandle",
            .rig_clip => "RigClipHandle",
        };
        try writer.writeAll("pub const ");
        try writer.print("{f}", .{std.zig.fmtId(entry.name)});
        // `fromInt` asserts the v4 bits, and these are comptime-evaluated container-level consts,
        // so a malformed uuid in the registry becomes a compile error rather than a bad handle.
        try writer.print(": asset.{s} = .fromInt(0x{x:0>32});\n", .{ type_name, entry.uuid.value });

        switch (entry.kind()) {
            .atlas => {
                const layout_path = sources.atlases.find(entry.name) orelse
                    return fail("no --atlas-source given for atlas '{s}'", .{entry.name});
                try renderAtlasSprites(ctx, writer, entry.name, layout_path);
            },
            inline .scene, .prefab => |kind| {
                const what = @tagName(kind);
                const pairs = if (kind == .scene) sources.scenes else sources.prefabs;
                const path = pairs.find(entry.name) orelse
                    return fail("no --" ++ what ++ "-source given for " ++ what ++ " '{s}'", .{entry.name});
                const bytes = try ops.readFile(ctx, path);
                const read = if (kind == .scene) asset.scene.readEntityTags(ctx.allocator, bytes) else asset.scene.readPrefabEntityNames(ctx.allocator, bytes);
                const tagged = read catch |err| {
                    return fail("unable to read the entities of " ++ what ++ " '{s}' ({s}): {t}", .{ entry.name, path, err });
                };
                const conflicts = renderEntityNames(ctx.allocator, writer, entry.name, tagged, if (kind == .scene) .scene else .{ .prefab = entry.uuid.as(asset.PrefabHandle) }) catch |err| {
                    return fail(what ++ " '{s}' ({s}): {t}", .{ entry.name, path, err });
                };
                if (conflicts.len != 0) {
                    var message: std.Io.Writer.Allocating = .init(ctx.allocator);
                    for (conflicts) |conflict| {
                        try message.writer.print("\n  '{s}' is the tag of", .{conflict.tag});
                        for (conflict.entities) |index| try message.writer.print(" {s}", .{tagged[index].uuid});
                    }
                    return fail(what ++ " '{s}' ({s}): a tag is one entity's, and these are shared:{s}", .{ entry.name, path, message.written() });
                }
                if (kind == .scene) if (sources.collections.find(entry.name)) |collections_path| {
                    const collections_bytes = try ops.readFile(ctx, collections_path);
                    const collections = asset.Collections.parse(ctx.allocator, collections_bytes) catch |err| {
                        return fail("unable to read the collections of scene '{s}' ({s}): {t}", .{ entry.name, collections_path, err });
                    };
                    if (try renderCollections(ctx.allocator, writer, entry.name, collections, tagged)) |failure| {
                        const collection = collections.collections[failure.collection];
                        const entity = if (failure.entity) |index| collection.entities[index] else "";
                        const why = switch (failure.kind) {
                            .name_invalid => "its name is not an identifier, which a constant needs",
                            .name_taken => "an earlier collection has its name",
                            .entity_not_uuid => "it lists an entity that is not a uuid:",
                            .entity_repeated => "it lists an entity twice:",
                            .entity_unknown => "it lists an entity the scene has none of:",
                        };
                        return fail("scene '{s}' ({s}): collection '{s}': {s} {s}", .{ entry.name, collections_path, collection.name, why, entity });
                    }
                };
            },
            .animator => {
                const path = sources.animators.find(entry.name) orelse
                    return fail("no --animator-source given for animator '{s}'", .{entry.name});
                const bytes = try ops.readFile(ctx, path);
                const parameters = asset.animator.readParameters(ctx.allocator, bytes) catch |err| {
                    return fail("unable to read the parameters of animator '{s}' ({s}): {t}", .{ entry.name, path, err });
                };
                if (try renderParameters(ctx.allocator, writer, entry.name, entry.uuid.as(asset.AnimatorHandle), parameters)) |taken| {
                    return fail("animator '{s}' ({s}): two parameters are named '{s}'", .{ entry.name, path, taken });
                }
            },
            .rig => {
                const path = sources.rigs.find(entry.name) orelse
                    return fail("no --rig-source given for rig '{s}'", .{entry.name});
                const rig = try readRig(ctx, entry.name, path);
                try renderRigParts(ctx.allocator, writer, entry.name, entry.uuid.as(asset.RigHandle), rig);
            },
            .rig_clip => {
                const path = sources.rig_clips.find(entry.name) orelse
                    return fail("no --rig-clip-source given for rig clip '{s}'", .{entry.name});
                const bytes = try ops.readFile(ctx, path);
                const clip = asset.RigClip.parse(ctx.allocator, bytes) catch |err| {
                    return fail("unable to read rig clip '{s}' ({s}): {t}", .{ entry.name, path, err });
                };
                const rig_entry = switch (findClipRig(registry, clip)) {
                    .rig => |rig_entry| rig_entry,
                    .missing => return fail("rig clip '{s}' ({s}) names the rig {s}, which the registry has no asset of", .{ entry.name, path, clip.rig }),
                    .other => |other| return fail("rig clip '{s}' ({s}) names the rig {s}, which is the {t} '{s}', not a rig", .{ entry.name, path, clip.rig, other.kind(), other.name }),
                };
                const rig_path = sources.rigs.find(rig_entry.name) orelse
                    return fail("no --rig-source given for rig '{s}'", .{rig_entry.name});
                const rig = try readRig(ctx, rig_entry.name, rig_path);
                if (clip.checkAgainst(rig)) |mismatch| return fail("{f}", .{ClipMismatch{ .clip = entry.name, .path = path, .rig = rig_entry.name, .mismatch = mismatch }});
                try renderRigEvents(ctx.allocator, writer, entry.name, entry.uuid.as(asset.RigClipHandle), clip);
            },
            else => {},
        }
    }
}

/// A rig from its source, or the step failed naming it.
/// What the step says of a clip that names what its rig lacks (`RigClip.checkAgainst`): the clip, its
/// file, its rig and the name, and what of the rig it needed.
const ClipMismatch = struct {
    clip: []const u8,
    path: []const u8,
    rig: []const u8,
    mismatch: asset.RigClip.Mismatch,

    pub fn format(self: ClipMismatch, w: *std.Io.Writer) std.Io.Writer.Error!void {
        const name = self.mismatch.name;
        try w.print("rig clip '{s}' ({s}) ", .{ self.clip, self.path });
        switch (self.mismatch.what) {
            .draw_order => try w.print("has a draw order naming a slot twice or one its rig '{s}' lacks: '{s}'", .{ self.rig, name }),
            .deform_not_mesh => try w.print("deforms the attachment '{s}', which its rig '{s}' draws as a quad, not a mesh", .{ name, self.rig }),
            .deform_miscounted => try w.print("deforms the attachment '{s}' by offsets that are not one per vertex of its mesh in its rig '{s}'", .{ name, self.rig }),
            .constraint_key_mismatched => try w.print("keys the constraint '{s}' with a value its kind in its rig '{s}' lacks: a transform constraint's are rotate, translate, scale and shear, an ik constraint's mix and bend", .{ name, self.rig }),
            .group_slot => try w.print("keys the slot '{s}' under a group of its rig '{s}' that does not hold it", .{ name, self.rig }),
            .group_effect_missing => try w.print("keys an effect of '{s}' that its rig '{s}' does not draw: a slot's edge needs its group's inner_edge, its edge fade its edge_fade, its shadow its shadow, and a group's light its shade or a slot's shadow", .{ name, self.rig }),
            .bone, .slot, .attachment, .constraint, .group => |what| try w.print("names the {t} '{s}', which its rig '{s}' has none of", .{ what, name, self.rig }),
        }
    }
};

fn readRig(ctx: Context, name: []const u8, path: []const u8) !asset.Rig {
    const bytes = try ops.readFile(ctx, path);
    return asset.Rig.parse(ctx.allocator, bytes) catch |err| {
        return fail("unable to read rig '{s}' ({s}): {t}", .{ name, path, err });
    };
}

/// What a clip's rig uuid names in the registry: a rig, nothing, or an asset of another kind.
const ClipRig = union(enum) {
    rig: *const asset.Registry.Entry,
    missing,
    other: *const asset.Registry.Entry,
};

/// The registry entry `clip` names as its rig, by uuid.
fn findClipRig(registry: asset.Registry, clip: asset.RigClip) ClipRig {
    // `RigClip.validate` checked the text is a version-4 uuid, which is all `parse` checks.
    const wanted = asset.RigHandle.parse(clip.rig) catch unreachable;
    for (registry.entries.items) |*entry| {
        if (!entry.uuid.as(asset.RigHandle).eql(wanted)) continue;
        return if (entry.kind() == .rig) .{ .rig = entry } else .{ .other = entry };
    }
    return .missing;
}

/// The files the build hands over, each paired with its asset's name: every atlas's layout, every
/// scene's, prefab's, animator's, rig's and rig clip's source, and each scene's collections file it
/// has one.
pub const Sources = struct {
    atlases: Pairs = .{},
    scenes: Pairs = .{},
    prefabs: Pairs = .{},
    collections: Pairs = .{},
    animators: Pairs = .{},
    rigs: Pairs = .{},
    rig_clips: Pairs = .{},

    /// Asset names and their files, by index: `--atlas`/`--atlas-source`, `--scene`/`--scene-source`,
    /// `--prefab`/`--prefab-source`, `--collections`/`--collections-source`, `--animator`/
    /// `--animator-source`, `--rig`/`--rig-source`, `--rig-clip`/`--rig-clip-source`.
    pub const Pairs = struct {
        names: []const []const u8 = &.{},
        paths: []const []const u8 = &.{},

        /// The file given for the asset `name`.
        pub fn find(self: Pairs, name: []const u8) ?[]const u8 {
            for (self.names, self.paths) |asset_name, path| {
                if (std.mem.eql(u8, asset_name, name)) return path;
            }
            return null;
        }
    };
};

/// A namespace per scene or prefab, one constant per named entity, so an app finds its player the way
/// it finds an asset and retagging the entity breaks the build rather than losing it at run time:
///
///     pub const level_entities = struct { pub const player: asset.EntityUuid = .fromInt(0x…); };
///
/// A prefab's are `asset.PrefabEntity`s — the prefab and the entity's uuid in it — which no scene
/// holds, and which an app finds an instance's entity by (`engine.scene2d.findInstanceEntity`):
///
///     pub const coin_entities = struct { pub const glow: asset.PrefabEntity = .{ .prefab = .fromInt(0x…), .uuid = .fromInt(0x…) }; };
///
/// Returns the tag conflicts instead, writing nothing, when a tag is used twice
/// (`asset.scene.findTagConflicts`) — the caller names the entities. Empty when it wrote the namespace. What it returns is in `allocator`, freed with the arena the tool runs in.
fn renderEntityNames(
    allocator: std.mem.Allocator,
    writer: *std.Io.Writer,
    name: []const u8,
    tagged: []const asset.scene.Tagged,
    of: union(enum) { scene, prefab: asset.PrefabHandle },
) ![]const asset.scene.TagConflict {
    const tags = try allocator.alloc([]const u8, tagged.len);
    for (tagged, tags) |entity, *tag| tag.* = entity.tag;
    const conflicts = try asset.scene.findTagConflicts(allocator, tags);
    if (conflicts.len != 0) return conflicts;

    switch (of) {
        .scene => try writer.print("/// The tagged entities of the scene `{s}`, each its uuid.\n", .{name}),
        .prefab => try writer.print("/// The named entities of the prefab `{s}`: what an instance's entity is found by.\n", .{name}),
    }
    try writer.writeAll("pub const ");
    const namespace = try std.fmt.allocPrint(allocator, "{s}_entities", .{name});
    defer allocator.free(namespace);
    try writer.print("{f}", .{std.zig.fmtId(namespace)});
    try writer.writeAll(" = struct {\n");
    for (tagged) |entity| {
        const uuid = try asset.EntityUuid.parse(entity.uuid);
        try writer.writeAll("    pub const ");
        try writer.print("{f}", .{std.zig.fmtId(entity.tag)});
        switch (of) {
            .scene => try writer.print(": asset.EntityUuid = .fromInt(0x{x:0>32});\n", .{uuid.value}),
            .prefab => |prefab| try writer.print(": asset.PrefabEntity = .{{ .prefab = .fromInt(0x{x:0>32}), .uuid = .fromInt(0x{x:0>32}) }};\n", .{ prefab.value, uuid.value }),
        }
    }
    try writer.writeAll("};\n");
    return &.{};
}

/// Why a scene's collections cannot become names: a problem with the file itself
/// (`asset.Collections.Problem`), or an entity the scene has none of.
const CollectionsFailure = struct {
    collection: usize,
    entity: ?usize = null,
    kind: Kind,

    const Kind = enum { name_invalid, name_taken, entity_not_uuid, entity_repeated, entity_unknown };
};

/// A namespace per scene with collections, an array per collection of its entities' uuids in their
/// authored order, each member's tag in its doc comment — so code treats a collection as one and
/// still names each member by its own constant:
///
///     pub const level_collections = struct { /// coin_1, coin_2 \n pub const coins = [_]asset.EntityUuid{ … }; };
///
/// Returns why instead, writing nothing, when a collection is no good or lists an entity `tagged`
/// does not have — a scene's own entities only, never an instance's or an override entry.
fn renderCollections(
    allocator: std.mem.Allocator,
    writer: *std.Io.Writer,
    scene_name: []const u8,
    collections: asset.Collections,
    tagged: []const asset.scene.Tagged,
) !?CollectionsFailure {
    if (collections.findProblem()) |problem| return .{ .collection = problem.collection, .entity = problem.entity, .kind = switch (problem.kind) {
        .name_invalid => .name_invalid,
        .name_taken => .name_taken,
        .entity_not_uuid => .entity_not_uuid,
        .entity_repeated => .entity_repeated,
    } };
    // Each member's tag, found by its uuid's value, so the file's case does not matter.
    const tags = try allocator.alloc([]const []const u8, collections.collections.len);
    for (collections.collections, tags, 0..) |collection, *members, index| {
        const found = try allocator.alloc([]const u8, collection.entities.len);
        for (collection.entities, found, 0..) |uuid_text, *tag, at| {
            const uuid = try asset.EntityUuid.parse(uuid_text);
            tag.* = for (tagged) |entity| {
                if ((try asset.EntityUuid.parse(entity.uuid)).eql(uuid)) break entity.tag;
            } else return .{ .collection = index, .entity = at, .kind = .entity_unknown };
        }
        members.* = found;
    }

    try writer.print("/// The collections of the scene `{s}`: each its entities' uuids, in order.\n", .{scene_name});
    try writer.writeAll("pub const ");
    const namespace = try std.fmt.allocPrint(allocator, "{s}_collections", .{scene_name});
    try writer.print("{f}", .{std.zig.fmtId(namespace)});
    try writer.writeAll(" = struct {\n");
    for (collections.collections, tags) |collection, members| {
        try writer.writeAll("    ///");
        for (members, 0..) |tag, at| try writer.print("{s} {s}", .{ if (at == 0) "" else ",", tag });
        try writer.writeAll("\n    pub const ");
        try writer.print("{f}", .{std.zig.fmtId(collection.name)});
        try writer.writeAll(" = [_]asset.EntityUuid{");
        for (collection.entities, 0..) |uuid_text, at| {
            const uuid = try asset.EntityUuid.parse(uuid_text);
            try writer.print("{s} .fromInt(0x{x:0>32})", .{ if (at == 0) "" else ",", uuid.value });
        }
        try writer.writeAll(if (collection.entities.len == 0) "};\n" else " };\n");
    }
    try writer.writeAll("};\n");
    return null;
}

/// A namespace per animator, one constant per parameter typed by its kind — `asset.BoolParameter`,
/// `asset.FloatParameter`, `asset.Trigger` — carrying the animator, so code sets a parameter by a name
/// the build checks and a float is never set on a bool:
///
///     pub const player_parameters = struct { pub const grounded: asset.BoolParameter = .{ .animator = .fromInt(0x…), .index = 0 }; };
///
/// Returns the name two parameters share instead, writing nothing.
fn renderParameters(
    allocator: std.mem.Allocator,
    writer: *std.Io.Writer,
    name: []const u8,
    animator: asset.AnimatorHandle,
    parameters: []const asset.animator.Parameter,
) !?[]const u8 {
    for (parameters, 0..) |parameter, index| {
        for (parameters[0..index]) |earlier| if (std.mem.eql(u8, earlier.name, parameter.name)) return parameter.name;
    }
    try writer.print("/// The parameters of the animator `{s}`, each typed by its kind.\n", .{name});
    try writer.writeAll("pub const ");
    const namespace = try std.fmt.allocPrint(allocator, "{s}_parameters", .{name});
    try writer.print("{f}", .{std.zig.fmtId(namespace)});
    try writer.writeAll(" = struct {\n");
    for (parameters, 0..) |parameter, index| {
        const type_name = switch (parameter.kind) {
            .bool => "BoolParameter",
            .float => "FloatParameter",
            .trigger => "Trigger",
        };
        try writer.writeAll("    pub const ");
        try writer.print("{f}", .{std.zig.fmtId(parameter.name)});
        try writer.print(": asset.{s} = .{{ .animator = .fromInt(0x{x:0>32}), .index = {d} }};\n", .{ type_name, animator.value, index });
    }
    try writer.writeAll("};\n");
    return null;
}

/// Five namespaces per rig — its bones, its slots, its attachments, its constraints and its masks, each
/// an id carrying the rig and the part's index in the file — so code reaches a hand, swaps a sword, sets
/// where a foot reaches or limits a clip layer to the upper body by a name the build checks:
///
///     pub const hero_bones = struct { pub const arm_r: asset.RigBone = .{ .rig = .fromInt(0x…), .index = 2 }; };
///
/// `Rig.validate` refuses a name two parts of one list share, so there is nothing to refuse here.
fn renderRigParts(
    allocator: std.mem.Allocator,
    writer: *std.Io.Writer,
    name: []const u8,
    rig: asset.RigHandle,
    parts: asset.Rig,
) !void {
    inline for (.{
        .{ "bones", "RigBone", "bones" },
        .{ "slots", "RigSlot", "slots" },
        .{ "attachments", "RigAttachment", "attachments (its parts)" },
        .{ "constraints", "RigConstraint", "constraints" },
        .{ "masks", "RigMask", "masks" },
    }) |list| {
        try writer.print("/// The " ++ list[2] ++ " of the rig `{s}`, in the order its file lists them.\n", .{name});
        try writer.writeAll("pub const ");
        const namespace = try std.fmt.allocPrint(allocator, "{s}_" ++ list[0], .{name});
        defer allocator.free(namespace);
        try writer.print("{f}", .{std.zig.fmtId(namespace)});
        try writer.writeAll(" = struct {\n");
        for (@field(parts, list[0]), 0..) |part, index| {
            try writer.writeAll("    pub const ");
            try writer.print("{f}", .{std.zig.fmtId(part.name)});
            try writer.print(": asset." ++ list[1] ++ " = .{{ .rig = .fromInt(0x{x:0>32}), .index = {d} }};\n", .{ rig.value, index });
        }
        try writer.writeAll("};\n");
    }
}

/// A namespace per rig clip, one id per event name, each once in the order it first appears
/// (`RigClip.listEventNames`), carrying the clip — so code tells which event playback passed by a name
/// the build checks:
///
///     pub const hero_attack_events = struct { pub const hit: asset.RigEvent = .{ .clip = .fromInt(0x…), .index = 0 }; };
fn renderRigEvents(
    allocator: std.mem.Allocator,
    writer: *std.Io.Writer,
    name: []const u8,
    clip_handle: asset.RigClipHandle,
    clip: asset.RigClip,
) !void {
    const event_names = try clip.listEventNames(allocator);
    defer allocator.free(event_names);
    try writer.print("/// The events of the rig clip `{s}`, each name once, in the order they first appear.\n", .{name});
    try writer.writeAll("pub const ");
    const namespace = try std.fmt.allocPrint(allocator, "{s}_events", .{name});
    defer allocator.free(namespace);
    try writer.print("{f}", .{std.zig.fmtId(namespace)});
    try writer.writeAll(" = struct {\n");
    for (event_names, 0..) |event, index| {
        try writer.writeAll("    pub const ");
        try writer.print("{f}", .{std.zig.fmtId(event)});
        try writer.print(": asset.RigEvent = .{{ .clip = .fromInt(0x{x:0>32}), .index = {d} }};\n", .{ clip_handle.value, index });
    }
    try writer.writeAll("};\n");
}

/// A namespace of sprite indices per atlas, so an app names a sprite the way it names an asset and
/// renaming one in the layout breaks the build rather than silently drawing the wrong thing.
///
/// Indices rather than names: the value goes straight into `Atlas.sprite`, so the per-quad cost is
/// an array index instead of a string compare.
fn renderAtlasSprites(
    ctx: Context,
    writer: *std.Io.Writer,
    name: []const u8,
    layout_path: []const u8,
) !void {
    const bytes = try ops.readFile(ctx, layout_path);
    const layout = asset.AtlasLayout.parse(ctx.allocator, bytes) catch |err| {
        return fail("unable to parse atlas layout '{s}': {t}", .{ layout_path, err });
    };

    try writer.print("/// Sprite indices for `{s}`, in the order its layout lists them.\n", .{name});
    try writer.writeAll("pub const ");
    const namespace = try std.fmt.allocPrint(ctx.allocator, "{s}_sprites", .{name});
    try writer.print("{f}", .{std.zig.fmtId(namespace)});
    try writer.writeAll(" = struct {\n");
    for (layout.frames, 0..) |frame, index| {
        try writer.writeAll("    pub const ");
        // Exporters commonly write a filename with an extension here ("player 0.png"), which is not
        // a bare identifier — `fmtId` quotes it rather than mangling it.
        try writer.print("{f}", .{std.zig.fmtId(frame.filename)});
        try writer.print(": u32 = {d};\n", .{index});
    }
    try writer.writeAll("};\n");
    try renderAtlasAnimations(ctx.allocator, writer, name, layout);
}

/// A namespace of animation indices per atlas — one per frame tag, as `<atlas>_sprites` has one per
/// frame — so code plays an animation by a name the build checks, and renaming the tag breaks the
/// build. Indices, for `Atlas.animation`, as sprites' are for `Atlas.sprite`. Written for every atlas,
/// empty for one with no tags, so naming the namespace never depends on the art.
fn renderAtlasAnimations(
    allocator: std.mem.Allocator,
    writer: *std.Io.Writer,
    name: []const u8,
    layout: asset.AtlasLayout,
) !void {
    try writer.print("/// Animation indices for `{s}`: its frame tags, in the order its layout lists them.\n", .{name});
    try writer.writeAll("pub const ");
    const namespace = try std.fmt.allocPrint(allocator, "{s}_animations", .{name});
    defer allocator.free(namespace);
    try writer.print("{f}", .{std.zig.fmtId(namespace)});
    try writer.writeAll(" = struct {\n");
    for (layout.meta.frameTags, 0..) |tag, index| {
        try writer.writeAll("    pub const ");
        try writer.print("{f}", .{std.zig.fmtId(tag.name)});
        try writer.print(": u32 = {d};\n", .{index});
    }
    try writer.writeAll("};\n");
}

test "every asset becomes a handle typed by its kind" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const registry = try asset.Registry.parse(arena.allocator(),
        \\[{"name": "hero", "uuid": "11111111-1111-4111-8111-111111111111", "source_path": "textures/hero.png", "metadata": {"texture": {}}},
        \\ {"name": "crate", "uuid": "22222222-2222-4222-8222-222222222222", "source_path": "models/crate.glb", "metadata": {"mesh": {}}},
        \\ {"name": "jump", "uuid": "33333333-3333-4333-8333-333333333333", "source_path": "sounds/jump.wav", "metadata": {"sound": {}}}]
    );
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try renderNames(.{ .allocator = arena.allocator(), .io = std.testing.io, .registry_path = "registry.json" }, &out.writer, registry, .{});
    try std.testing.expectEqualStrings(
        \\//! Generated from registry.json — do not edit.
        \\
        \\const asset = @import("asset");
        \\
        \\pub const hero: asset.TextureHandle = .fromInt(0x11111111111141118111111111111111);
        \\pub const crate: asset.MeshHandle = .fromInt(0x22222222222242228222222222222222);
        \\pub const jump: asset.SoundHandle = .fromInt(0x33333333333343338333333333333333);
        \\
    , out.written());
}

test "a scene's tagged entities become uuid constants, quoted where they are not identifiers" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    const conflicts = try renderEntityNames(arena.allocator(), &out.writer, "level", &.{
        .{ .tag = "player", .uuid = "11111111-1111-4111-8111-111111111111" },
        .{ .tag = "coin 1", .uuid = "22222222-2222-4222-8222-222222222222" },
    }, .scene);
    try std.testing.expectEqual(@as(usize, 0), conflicts.len);
    try std.testing.expectEqualStrings(
        \\/// The tagged entities of the scene `level`, each its uuid.
        \\pub const level_entities = struct {
        \\    pub const player: asset.EntityUuid = .fromInt(0x11111111111141118111111111111111);
        \\    pub const @"coin 1": asset.EntityUuid = .fromInt(0x22222222222242228222222222222222);
        \\};
        \\
    , out.written());
}

test "a name that is a primitive or `_` is quoted, as a bare one would not compile as a declaration" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    _ = try renderEntityNames(arena.allocator(), &out.writer, "level", &.{
        .{ .tag = "type", .uuid = "11111111-1111-4111-8111-111111111111" },
        .{ .tag = "u8", .uuid = "22222222-2222-4222-8222-222222222222" },
        .{ .tag = "null", .uuid = "33333333-3333-4333-8333-333333333333" },
        .{ .tag = "true", .uuid = "44444444-4444-4444-8444-444444444444" },
        .{ .tag = "_", .uuid = "55555555-5555-4555-8555-555555555555" },
    }, .scene);
    try std.testing.expectEqualStrings(
        \\/// The tagged entities of the scene `level`, each its uuid.
        \\pub const level_entities = struct {
        \\    pub const @"type": asset.EntityUuid = .fromInt(0x11111111111141118111111111111111);
        \\    pub const @"u8": asset.EntityUuid = .fromInt(0x22222222222242228222222222222222);
        \\    pub const @"null": asset.EntityUuid = .fromInt(0x33333333333343338333333333333333);
        \\    pub const @"true": asset.EntityUuid = .fromInt(0x44444444444444448444444444444444);
        \\    pub const @"_": asset.EntityUuid = .fromInt(0x55555555555545558555555555555555);
        \\};
        \\
    , out.written());
}

test "a prefab's named entities become prefab entities, carrying the prefab, said to be what an instance's entity is found by" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    const conflicts = try renderEntityNames(arena.allocator(), &out.writer, "coin", &.{
        .{ .tag = "glow", .uuid = "11111111-1111-4111-8111-111111111111" },
    }, .{ .prefab = .fromInt(0x99999999999949998999999999999999) });
    try std.testing.expectEqual(@as(usize, 0), conflicts.len);
    try std.testing.expectEqualStrings(
        \\/// The named entities of the prefab `coin`: what an instance's entity is found by.
        \\pub const coin_entities = struct {
        \\    pub const glow: asset.PrefabEntity = .{ .prefab = .fromInt(0x99999999999949998999999999999999), .uuid = .fromInt(0x11111111111141118111111111111111) };
        \\};
        \\
    , out.written());
}

test "a scene tagging two entities alike writes nothing and says which" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    const conflicts = try renderEntityNames(arena.allocator(), &out.writer, "level", &.{
        .{ .tag = "coin", .uuid = "11111111-1111-4111-8111-111111111111" },
        .{ .tag = "saw", .uuid = "22222222-2222-4222-8222-222222222222" },
        .{ .tag = "coin", .uuid = "33333333-3333-4333-8333-333333333333" },
    }, .scene);
    try std.testing.expectEqual(@as(usize, 1), conflicts.len);
    try std.testing.expectEqualStrings("coin", conflicts[0].tag);
    try std.testing.expectEqualSlices(usize, &.{ 0, 2 }, conflicts[0].entities);
    try std.testing.expectEqualStrings("", out.written());
}

test "an atlas's frame tags become animation indices, and an atlas without tags an empty namespace" {
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    const layout: asset.AtlasLayout = .{
        .frames = &.{},
        .meta = .{ .image = "p.png", .size = .{ .w = 1, .h = 1 }, .frameTags = &.{
            .{ .name = "run", .from = 0, .to = 1 },
            .{ .name = "jump up", .from = 2, .to = 2 },
        } },
    };
    try renderAtlasAnimations(std.testing.allocator, &out.writer, "hero", layout);
    try std.testing.expectEqualStrings(
        \\/// Animation indices for `hero`: its frame tags, in the order its layout lists them.
        \\pub const hero_animations = struct {
        \\    pub const run: u32 = 0;
        \\    pub const @"jump up": u32 = 1;
        \\};
        \\
    , out.written());

    var bare: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer bare.deinit();
    try renderAtlasAnimations(std.testing.allocator, &bare.writer, "tiles", .{ .frames = &.{}, .meta = .{ .image = "p.png", .size = .{ .w = 1, .h = 1 } } });
    try std.testing.expect(std.mem.indexOf(u8, bare.written(), "pub const tiles_animations = struct {\n};") != null);
}

test "a scene's collections become arrays of its entities' uuids in order, each member's tag said" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    const tagged: []const asset.scene.Tagged = &.{
        .{ .tag = "gold", .uuid = "11111111-1111-4111-8111-111111111111" },
        .{ .tag = "silver", .uuid = "22222222-2222-4222-8222-222222222222" },
    };
    const failure = try renderCollections(arena.allocator(), &out.writer, "level", .{ .collections = &.{
        .{ .name = "coins", .entities = &.{ "22222222-2222-4222-8222-222222222222", "11111111-1111-4111-8111-111111111111" } },
        .{ .name = "none", .entities = &.{} },
    } }, tagged);
    try std.testing.expectEqual(@as(?CollectionsFailure, null), failure);
    try std.testing.expectEqualStrings(
        \\/// The collections of the scene `level`: each its entities' uuids, in order.
        \\pub const level_collections = struct {
        \\    /// silver, gold
        \\    pub const coins = [_]asset.EntityUuid{ .fromInt(0x22222222222242228222222222222222), .fromInt(0x11111111111141118111111111111111) };
        \\    ///
        \\    pub const none = [_]asset.EntityUuid{};
        \\};
        \\
    , out.written());
}

test "a collection listing an entity the scene lacks, or with a bad name, writes nothing and says which" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    const tagged: []const asset.scene.Tagged = &.{.{ .tag = "gold", .uuid = "11111111-1111-4111-8111-111111111111" }};
    const unknown = try renderCollections(arena.allocator(), &out.writer, "level", .{ .collections = &.{
        .{ .name = "coins", .entities = &.{ "11111111-1111-4111-8111-111111111111", "33333333-3333-4333-8333-333333333333" } },
    } }, tagged);
    try std.testing.expectEqual(CollectionsFailure{ .collection = 0, .entity = 1, .kind = .entity_unknown }, unknown.?);
    const named = try renderCollections(arena.allocator(), &out.writer, "level", .{ .collections = &.{
        .{ .name = "coins", .entities = &.{} },
        .{ .name = "coins", .entities = &.{} },
    } }, tagged);
    try std.testing.expectEqual(CollectionsFailure{ .collection = 1, .kind = .name_taken }, named.?);
    try std.testing.expectEqualStrings("", out.written());
}

test "an animator's parameters become ids typed by kind, carrying the animator, and a name used twice writes nothing" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    const animator: asset.AnimatorHandle = .fromInt(0x99999999999949998999999999999999);
    const taken = try renderParameters(arena.allocator(), &out.writer, "player", animator, &.{
        .{ .name = "grounded", .kind = .bool },
        .{ .name = "speed", .kind = .float },
        .{ .name = "hit", .kind = .trigger },
    });
    try std.testing.expectEqual(@as(?[]const u8, null), taken);
    try std.testing.expectEqualStrings(
        \\/// The parameters of the animator `player`, each typed by its kind.
        \\pub const player_parameters = struct {
        \\    pub const grounded: asset.BoolParameter = .{ .animator = .fromInt(0x99999999999949998999999999999999), .index = 0 };
        \\    pub const speed: asset.FloatParameter = .{ .animator = .fromInt(0x99999999999949998999999999999999), .index = 1 };
        \\    pub const hit: asset.Trigger = .{ .animator = .fromInt(0x99999999999949998999999999999999), .index = 2 };
        \\};
        \\
    , out.written());

    var refused: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer refused.deinit();
    const twice = try renderParameters(arena.allocator(), &refused.writer, "player", animator, &.{
        .{ .name = "speed", .kind = .float },
        .{ .name = "speed", .kind = .bool },
    });
    try std.testing.expectEqualStrings("speed", twice.?);
    try std.testing.expectEqualStrings("", refused.written());
}

test "a rig's bones, slots, attachments, constraints and masks become ids carrying the rig, quoted where they are not identifiers" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    const rig = try asset.Rig.parse(arena.allocator(),
        \\{"format": "egg9.rig", "version": 7, "bones": [{"name": "root"}, {"name": "arm r", "parent": "root"}],
        \\ "slots": [{"name": "hand", "bone": "arm r", "attachment": "sword"}],
        \\ "attachments": [{"name": "shield", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "shield"},
        \\                 {"name": "sword", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "sword"}],
        \\ "constraints": [{"name": "reach", "ik": {"bones": ["arm r"]}}, {"name": "follow", "transform": {"bone": "arm r", "target": "root", "rotate": 1}}],
        \\ "masks": [{"name": "upper", "bones": [{"bone": "arm r", "children": true}]}]}
    );
    try renderRigParts(std.testing.allocator, &out.writer, "hero", .fromInt(0x99999999999949998999999999999999), rig);
    try std.testing.expectEqualStrings(
        \\/// The bones of the rig `hero`, in the order its file lists them.
        \\pub const hero_bones = struct {
        \\    pub const root: asset.RigBone = .{ .rig = .fromInt(0x99999999999949998999999999999999), .index = 0 };
        \\    pub const @"arm r": asset.RigBone = .{ .rig = .fromInt(0x99999999999949998999999999999999), .index = 1 };
        \\};
        \\/// The slots of the rig `hero`, in the order its file lists them.
        \\pub const hero_slots = struct {
        \\    pub const hand: asset.RigSlot = .{ .rig = .fromInt(0x99999999999949998999999999999999), .index = 0 };
        \\};
        \\/// The attachments (its parts) of the rig `hero`, in the order its file lists them.
        \\pub const hero_attachments = struct {
        \\    pub const shield: asset.RigAttachment = .{ .rig = .fromInt(0x99999999999949998999999999999999), .index = 0 };
        \\    pub const sword: asset.RigAttachment = .{ .rig = .fromInt(0x99999999999949998999999999999999), .index = 1 };
        \\};
        \\/// The constraints of the rig `hero`, in the order its file lists them.
        \\pub const hero_constraints = struct {
        \\    pub const reach: asset.RigConstraint = .{ .rig = .fromInt(0x99999999999949998999999999999999), .index = 0 };
        \\    pub const follow: asset.RigConstraint = .{ .rig = .fromInt(0x99999999999949998999999999999999), .index = 1 };
        \\};
        \\/// The masks of the rig `hero`, in the order its file lists them.
        \\pub const hero_masks = struct {
        \\    pub const upper: asset.RigMask = .{ .rig = .fromInt(0x99999999999949998999999999999999), .index = 0 };
        \\};
        \\
    , out.written());
}

test "a rig clip's events become ids carrying the clip, each name once in the order it first appears" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    const clip = try asset.RigClip.parse(arena.allocator(),
        \\{"format": "egg9.rig_clip", "version": 1, "rig": "00000000-0000-4000-8000-0000000000a1", "duration": 1,
        \\ "events": [{"time": 0.1, "name": "step"}, {"time": 0.4, "name": "hit"}, {"time": 0.6, "name": "step"}]}
    );
    try renderRigEvents(std.testing.allocator, &out.writer, "hero_attack", .fromInt(0x88888888888848888888888888888888), clip);
    try std.testing.expectEqualStrings(
        \\/// The events of the rig clip `hero_attack`, each name once, in the order they first appear.
        \\pub const hero_attack_events = struct {
        \\    pub const step: asset.RigEvent = .{ .clip = .fromInt(0x88888888888848888888888888888888), .index = 0 };
        \\    pub const hit: asset.RigEvent = .{ .clip = .fromInt(0x88888888888848888888888888888888), .index = 1 };
        \\};
        \\
    , out.written());
}

test "a rig clip's rig is found by the uuid in its file, in either case, and is a rig, another kind or none" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const registry = try asset.Registry.parse(arena.allocator(),
        \\[{"name": "hero", "uuid": "11111111-1111-4111-8111-11111111111a", "source_path": "rigs/hero.json", "metadata": {"rig": {}}},
        \\ {"name": "tiles", "uuid": "22222222-2222-4222-8222-222222222222", "source_path": "atlases/tiles.json", "metadata": {"atlas": {}}}]
    );
    const head = "{\"format\": \"egg9.rig_clip\", \"version\": 1, \"duration\": 1, \"rig\": ";
    const found = findClipRig(registry, try asset.RigClip.parse(arena.allocator(), head ++ "\"11111111-1111-4111-8111-11111111111A\"}"));
    try std.testing.expectEqualStrings("hero", found.rig.name);
    const other = findClipRig(registry, try asset.RigClip.parse(arena.allocator(), head ++ "\"22222222-2222-4222-8222-222222222222\"}"));
    try std.testing.expectEqualStrings("tiles", other.other.name);
    const missing = findClipRig(registry, try asset.RigClip.parse(arena.allocator(), head ++ "\"33333333-3333-4333-8333-333333333333\"}"));
    try std.testing.expect(missing == .missing);
}

test "a clip naming what its rig lacks is said by the clip, its file, its rig and the name, for every kind of mismatch" {
    const Case = struct { what: asset.RigClip.Mismatch.What, name: []const u8, says: []const u8 };
    const cases = [_]Case{
        .{ .what = .bone, .name = "leg", .says = "names the bone 'leg', which its rig 'hero' has none of" },
        .{ .what = .slot, .name = "hat", .says = "names the slot 'hat', which its rig 'hero' has none of" },
        .{ .what = .attachment, .name = "axe", .says = "names the attachment 'axe', which its rig 'hero' has none of" },
        .{ .what = .constraint, .name = "grip", .says = "names the constraint 'grip', which its rig 'hero' has none of" },
        .{ .what = .group, .name = "cape", .says = "names the group 'cape', which its rig 'hero' has none of" },
        .{ .what = .draw_order, .name = "body", .says = "has a draw order naming a slot twice or one its rig 'hero' lacks: 'body'" },
        .{ .what = .deform_not_mesh, .name = "sword", .says = "deforms the attachment 'sword', which its rig 'hero' draws as a quad, not a mesh" },
        .{ .what = .deform_miscounted, .name = "flag", .says = "deforms the attachment 'flag' by offsets that are not one per vertex of its mesh in its rig 'hero'" },
        .{ .what = .constraint_key_mismatched, .name = "reach", .says = "keys the constraint 'reach' with a value its kind in its rig 'hero' lacks: a transform constraint's are rotate, translate, scale and shear, an ik constraint's mix and bend" },
        .{ .what = .group_slot, .name = "tail", .says = "keys the slot 'tail' under a group of its rig 'hero' that does not hold it" },
        .{ .what = .group_effect_missing, .name = "arm", .says = "keys an effect of 'arm' that its rig 'hero' does not draw: a slot's edge needs its group's inner_edge, its edge fade its edge_fade, its shadow its shadow, and a group's light its shade or a slot's shadow" },
    };
    comptime std.debug.assert(cases.len == std.enums.values(asset.RigClip.Mismatch.What).len);
    for (cases) |case| {
        const said = try std.fmt.allocPrint(std.testing.allocator, "{f}", .{ClipMismatch{ .clip = "swing", .path = "rigs/swing.json", .rig = "hero", .mismatch = .{ .what = case.what, .name = case.name } }});
        defer std.testing.allocator.free(said);
        const expected = try std.mem.concat(std.testing.allocator, u8, &.{ "rig clip 'swing' (rigs/swing.json) ", case.says });
        defer std.testing.allocator.free(expected);
        try std.testing.expectEqualStrings(expected, said);
    }
}
