//! Scenes: a game's **authored** entities, and the JSON format they are saved and loaded in.
//!
//! A game defines two entity types, and this namespace knows only the first:
//!
//! - **Authored** — plain data, a fat struct (or a `union(enum)` of kinds, or a struct with a kind
//!   union inside). What a level file holds and what an editor edits. It refers to other entities by
//!   `EntityUuid`, in memory as well as on disk, so there is nothing to translate when saving.
//! - **Live** — whatever the game plays with: pointers, handles into systems, caches, a layout of its
//!   own choosing, in an `EntityStore` or anything else. The engine never sees it.
//!
//! Turning one into the other is game logic. The game loads a `Scene`, walks it, and builds its live
//! world — the `src/runtime/` module plays no part, and the engine offers no `instantiate`, because
//! what an authored entity becomes is the decision the game exists to make. The "a live world is
//! built from a loaded scene" test in `scene_test.zig` is the pattern, including the one subtle part:
//! reserve a live slot for every entity before building any, so a reference may point at an entity
//! later in the file.
//!
//! This is Handmade Hero's stored/sim entity split: compact stored entities, unpacked into the form
//! the frame works on, references remapped on the way.
//!
//! A scene reaches a game as an **asset** (registered with `asset-reg -- add --scene=…`), as bytes:
//!
//! ```zig
//! try assets.loadScene(asset_names.level_one);
//! var level = try engine.scene.Scene(Authored).parse(gpa, assets.sceneBytes(asset_names.level_one).?, null);
//! defer level.deinit();
//! assets.unload(.{ .scene = asset_names.level_one }); // `parse` copied everything it needs
//! ```
//!
//! Bytes because `core.Assets` cannot see this module, and because only the game's `Authored` type
//! says what the fields are.

const std = @import("std");
const utils = @import("utils");
const core = @import("core");
const asset = @import("asset");

const log = std.log.scoped(.scene);

pub const serialize = @import("serialize.zig");
/// Where a `save` or `load` failed: the field path and the entity. Pass one to either to find out.
pub const Diagnostics = serialize.Diagnostics;

/// An authored entity's identity, and how authored data refers to an entity — in memory and on disk.
pub const EntityUuid = utils.Uuid(.entity);

/// The `"format"` every scene file carries, so a file that is merely JSON is rejected by name.
pub const format_name = "egg9.scene";
/// The engine's format version. A game's own schema is not versioned here — it evolves through
/// field names and defaults, which is what `load`'s missing/unknown field rules are for.
pub const format_version = 1;

pub const SaveError = serialize.WriteError || std.mem.Allocator.Error;

/// A game's authored entities, keyed by uuid.
///
/// One `ArrayHashMap`: uuid lookup for an editor or for resolving references, and dense parallel
/// slices for walking the whole scene, in one structure with no second index to keep in step. The
/// order is insertion order and means nothing — `save` writes by uuid.
pub fn Scene(comptime Entity: type) type {
    return struct {
        const Self = @This();

        allocator: std.mem.Allocator,
        map: std.AutoArrayHashMapUnmanaged(EntityUuid, Entity) = .empty,

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{ .allocator = allocator };
        }

        pub fn deinit(self: *Self) void {
            self.map.deinit(self.allocator);
        }

        /// Add an entity under a fresh uuid — an editor or tool creating one.
        pub fn create(self: *Self, random: std.Random, entity: Entity) !EntityUuid {
            const uuid = EntityUuid.generate(random);
            try self.put(uuid, entity);
            return uuid;
        }

        /// Add an entity under an identity it already has.
        pub fn put(self: *Self, uuid: EntityUuid, entity: Entity) !void {
            const entry = try self.map.getOrPut(self.allocator, uuid);
            if (entry.found_existing) return error.DuplicateEntityUuid;
            entry.value_ptr.* = entity;
        }

        pub fn get(self: *Self, uuid: EntityUuid) ?*Entity {
            return self.map.getPtr(uuid);
        }

        /// References to it elsewhere in the scene are left as they are: whether they still name
        /// something is the game's question when it builds its live world, and an editor's when it
        /// deletes.
        pub fn remove(self: *Self, uuid: EntityUuid) bool {
            return self.map.orderedRemove(uuid);
        }

        pub fn count(self: *const Self) usize {
            return self.map.count();
        }

        /// Parallel to `entities()`: index `i` of each describes the same entity.
        pub fn uuids(self: *const Self) []const EntityUuid {
            return self.map.keys();
        }

        pub fn entities(self: *const Self) []Entity {
            return self.map.values();
        }

        /// Write every entity as a scene file. Does not flush `writer`.
        ///
        /// Entities are written **sorted by uuid**, not in insertion order, so an unchanged scene
        /// always saves to the same bytes: load-then-save is byte-identical, and a version-control
        /// diff shows only what an edit touched.
        pub fn save(self: *const Self, writer: *std.Io.Writer, diagnostics: ?*Diagnostics) SaveError!void {
            const order = try self.allocator.alloc(u32, self.count());
            defer self.allocator.free(order);
            for (order, 0..) |*slot, index| slot.* = @intCast(index);
            std.mem.sort(u32, order, self.uuids(), byUuid);

            var jws: std.json.Stringify = .{ .writer = writer, .options = .{ .whitespace = .indent_2 } };
            try jws.beginObject();
            try jws.objectField("format");
            try jws.write(format_name);
            try jws.objectField("version");
            try jws.write(format_version);
            try jws.objectField("entities");
            try jws.beginArray();
            for (order) |index| {
                const uuid = self.uuids()[index];
                try jws.beginObject();
                try jws.objectField("uuid");
                try jws.write(uuid);
                try jws.objectField("data");
                if (diagnostics) |d| d.entity = uuid;
                try serialize.writeValue(Entity, "data", self.entities()[index], &jws, diagnostics);
                try jws.endObject();
            }
            try jws.endArray();
            try jws.endObject();
        }

        fn byUuid(keys: []const EntityUuid, lhs: u32, rhs: u32) bool {
            return keys[lhs].value < keys[rhs].value;
        }

        /// Load a scene asset, parse it, and release the asset's bytes — the whole path from an asset
        /// handle to authored entities, in one call.
        ///
        /// `parse` stays the primitive, and takes bytes so this module does not depend on the asset
        /// service. This exists because every game wrote the same seven lines around it: load,
        /// parse, unload, and — the part that earns a helper — turn a failure into a log line that
        /// names the field and the entity, since a bare `error.MissingField` is useless in a real
        /// file. Generic over the app's `Config` only because `Assets` is.
        ///
        /// The bytes are unloaded on every path: `parse` copies what it keeps, and an app that wants
        /// them resident (for a re-parse, a later hot-reload) calls `parse` itself.
        pub fn loadAsset(
            comptime config: core.Config,
            allocator: std.mem.Allocator,
            assets: core.Assets(config),
            handle: asset.SceneHandle,
        ) !Self {
            try assets.loadScene(handle);
            defer assets.unload(.{ .scene = handle });
            const bytes = assets.sceneBytes(handle) orelse return error.AssetNotLoaded;

            var diagnostics: Diagnostics = .{};
            return parse(allocator, bytes, &diagnostics) catch |err| {
                log.err("scene {f}: {t} {f}", .{ handle, err, diagnostics });
                return err;
            };
        }

        /// `load` over bytes already in memory — a scene asset's `Assets.sceneBytes`. The result
        /// borrows nothing from `bytes`.
        pub fn parse(allocator: std.mem.Allocator, bytes: []const u8, diagnostics: ?*Diagnostics) !Self {
            var reader: std.Io.Reader = .fixed(bytes);
            return load(allocator, &reader, diagnostics);
        }

        /// Read a scene file into a new `Scene`. A failed load returns the error and nothing else.
        ///
        /// One pass: references are uuids and are read as themselves, so there is nothing to resolve
        /// against the rest of the file.
        pub fn load(allocator: std.mem.Allocator, reader: *std.Io.Reader, diagnostics: ?*Diagnostics) !Self {
            var arena_state = std.heap.ArenaAllocator.init(allocator);
            defer arena_state.deinit();
            const arena = arena_state.allocator();

            var json_reader = std.json.Reader.init(arena, reader);
            // Numbers stay strings until `readValue` knows the field's type, so an `f32` is parsed as
            // an `f32` and a `u64` as a `u64` — never through an `f64`, which would round both.
            const root = try std.json.parseFromTokenSourceLeaky(std.json.Value, arena, &json_reader, .{ .parse_numbers = false });

            const document = switch (root) {
                .object => |object| object,
                else => return error.NotASceneFile,
            };
            const format = document.get("format") orelse return error.NotASceneFile;
            if (format != .string or !std.mem.eql(u8, format.string, format_name)) return error.NotASceneFile;
            const version = document.get("version") orelse return error.NotASceneFile;
            if (version != .number_string or (std.fmt.parseInt(u32, version.number_string, 10) catch return error.NotASceneFile) != format_version) {
                return error.UnsupportedSceneVersion;
            }
            const items = switch (document.get("entities") orelse return error.NotASceneFile) {
                .array => |array| array.items,
                else => return error.NotASceneFile,
            };

            var result = Self.init(allocator);
            errdefer result.deinit();
            try result.map.ensureTotalCapacity(allocator, items.len);

            for (items) |item| {
                if (item != .object) return error.NotASceneFile;
                const uuid_json = item.object.get("uuid") orelse return error.MissingField;
                if (uuid_json != .string) return error.InvalidEntityUuid;
                const uuid = EntityUuid.parse(uuid_json.string) catch return error.InvalidEntityUuid;
                if (diagnostics) |d| d.entity = uuid;
                const data = item.object.get("data") orelse return error.MissingField;
                try result.put(uuid, try serialize.readValue(Entity, "data", arena, data, diagnostics));
            }
            return result;
        }
    };
}

test {
    _ = @import("serialize.zig");
    _ = @import("scene_test.zig");
}
