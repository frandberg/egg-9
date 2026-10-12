//! Scenes: a game's **authored** entities, and the JSON format they are saved and loaded in.
//!
//! An authored entity is a **uuid plus components**, at most one of each type. The game declares
//! which components exist as a struct type — field name for the key on disk, field type for the
//! component — mixing the engine's (`Transform`, `Name`, `engine.Sprite`, `physics.BodyDesc`,
//! `engine.Tilemap`) with its own:
//!
//! ```zig
//! pub const Components = struct {
//!     name: engine.scene.Name,
//!     transform: engine.scene.Transform,
//!     sprite: engine.Sprite,
//!     role: Role,
//! };
//! var level = try engine.scene.Scene(Components).loadAsset(gpa, assets, asset_names.level);
//! ```
//!
//! This is the authored side only, and it is **not a runtime ECS**. A game defines two entity types,
//! and this namespace knows only the first:
//!
//! - **Authored** — these components: plain data, what a level file holds and what an editor edits.
//!   Components are what let an editor know what a thing *is* — a transform to put a gizmo on, a
//!   colour to pick, a tilemap to paint — where a fat struct only had field names. Entities refer to
//!   each other by `EntityUuid`, in memory as well as on disk, so there is nothing to translate when
//!   saving.
//! - **Live** — whatever the game plays with: a fat struct, pointers, handles into systems, caches, a
//!   layout of its own choosing, in an `EntityStore` or anything else. The engine never sees it.
//!
//! Turning one into the other is game logic. The game loads a `Scene`, queries it, and builds its live
//! world — the `src/runtime/` module plays no part, and the engine offers no `instantiate`, because
//! what an authored entity becomes is the decision the game exists to make. The "a live world is
//! built from a loaded scene" test in `scene_test.zig` is the pattern, including the one subtle part:
//! reserve a live slot for every entity before building any, so a reference may point at an entity
//! later in the file.
//!
//! This is Handmade Hero's stored/sim entity split: compact stored entities, unpacked into the form
//! the frame works on, references remapped on the way.
//!
//! A scene reaches a game as an **asset** (registered with `asset-reg -- add --scene=…`), as bytes —
//! `Scene.loadAsset` is the one-call path, `parse` the primitive under it. Bytes because `core.Assets`
//! cannot see this module, and because only the game's `Components` say what the fields are.

const std = @import("std");
const math = @import("math");
const utils = @import("utils");
const core = @import("core");
const asset = @import("asset");

const log = std.log.scoped(.scene);

pub const serialize = @import("serialize.zig");
/// Where a `save` or `load` failed: the field path and the entity. Pass one to either to find out.
pub const Diagnostics = serialize.Diagnostics;
const values = @import("values.zig");
/// Whether two authored values — components, whole `Scene.Entity` values — hold the same data. Not
/// `std.meta.eql`, which compares a `BoundedString`'s undefined tail; see `values.zig`.
pub const eql = values.eql;
/// A starting value for a component added or a variant switched to; see `values.zig`.
pub const defaultValue = values.defaultValue;
/// One value's edit carried to another, leaf by leaf — an edit applied to a selection; see `values.zig`.
pub const copyChanged = values.copyChanged;

/// The field of `Components` whose type is `T`, or `null` if the game has none — how a tool finds the
/// engine's components among a game's, by type rather than by name: a game may call its transform
/// `place`. The first match, if a game declares two of one type.
pub fn componentOfType(comptime Components: type, comptime T: type) ?std.meta.FieldEnum(Components) {
    const info = @typeInfo(Components).@"struct";
    inline for (info.field_names, info.field_types) |name, Field| {
        if (Field == T) return @field(std.meta.FieldEnum(Components), name);
    }
    return null;
}

/// An authored entity's identity, and how authored data refers to an entity — in memory and on disk.
pub const EntityUuid = utils.Uuid(.entity);

/// The `"format"` every scene file carries, so a file that is merely JSON is rejected by name.
pub const format_name = "egg9.scene";
/// The engine's format version: 2 since entities became components. A game's own schema is not
/// versioned here — it evolves through component and field names and defaults, which is what
/// `load`'s missing/unknown rules are for.
pub const format_version = 2;

/// Where an entity is, which way it turns and how large it is: the engine's standard placement
/// component. `z` is depth — farther is larger, and `Renderer2D` draws farthest first.
///
/// Applied scale, then rotation, then position, as any transform is.
pub const Transform = struct {
    position: math.Vec3f,
    /// Radians, anticlockwise.
    rotation: f32 = 0,
    /// Per axis, in the entity's own frame, multiplying what it draws and what it collides with: a
    /// sprite's size, a tilemap's cells, a body's collider (`physics.Collider.scaled`). Negative flips.
    ///
    /// Added after files existed, so it defaults to `{1, 1}` and every file written before it loads
    /// unchanged. It used to be left out on purpose — "a sprite's size comes from its art and a
    /// collider's from its own shape" — and both halves still hold: the art's size is
    /// `world_per_pixel`, the shape's its own extents. Scale is the third thing, an authored choice
    /// about *this* entity, which an editor's scale handle has to have somewhere to write.
    scale: math.Vec2f = .{ .x = 1, .y = 1 },

    pub fn xy(self: Transform) math.Vec2f {
        return .{ .x = self.position.x, .y = self.position.y };
    }
};

/// A label for people: what an editor lists the entity as. It identifies nothing — the uuid does — so
/// two entities may share one.
pub const Name = utils.BoundedString(32);

pub const SaveError = serialize.WriteError || std.mem.Allocator.Error;

/// A game's authored entities: an entity set keyed by uuid, and one sparse map per component type.
///
/// `Components` is a struct type whose fields are the components: the field name is the key on disk
/// and in every call here (`get(id, .transform)`), the field type the component. A struct rather than
/// a list of types so the on-disk names are chosen, not derived from type names that a rename would
/// change.
///
/// **One map per component, each an `ArrayHashMap` keyed by uuid**: a hash lookup for an editor or a
/// query, and dense slices for walking one component type (`all`). The entity set exists apart from
/// the maps because an entity with no components is still an entity — an editor creates one empty and
/// then adds to it. Every order here is insertion order and means nothing to the file — `save` writes
/// by uuid — but removal is ordered, so walking a freshly loaded scene follows the file.
pub fn Scene(comptime Components: type) type {
    const component_info = switch (@typeInfo(Components)) {
        .@"struct" => |info| info,
        else => @compileError("Scene(Components): Components must be a struct whose fields are the component types"),
    };
    if (component_info.is_tuple) @compileError("Scene(Components): Components needs field names — they are the keys on disk");
    for (component_info.field_attrs, component_info.field_names) |attrs, name| {
        if (attrs.@"comptime") @compileError("Scene(Components): '" ++ name ++ "' is a comptime field, not a component");
    }
    const names = component_info.field_names;
    const types = component_info.field_types;

    return struct {
        const Self = @This();

        /// A component's name, as an enum: `.transform`, `.sprite`.
        pub const Component = std.meta.FieldEnum(Components);

        pub fn Type(comptime component: Component) type {
            return @FieldType(Components, @tagName(component));
        }

        /// A whole entity as one plain value: each component, or `null` where the entity has none.
        /// What an editor's undo snapshot or clipboard holds, and how tests and tools build entities —
        /// copying one is a `memcpy`, since components are plain data.
        pub const Entity = blk: {
            var field_types: [names.len]type = undefined;
            var field_attrs: [names.len]std.builtin.Type.Struct.FieldAttributes = undefined;
            for (types, &field_types, &field_attrs) |T, *field_type, *attrs| {
                field_type.* = ?T;
                const none: ?T = null;
                attrs.* = .{ .default_value_ptr = &none };
            }
            break :blk @Struct(.auto, null, names, &field_types, &field_attrs);
        };

        const Maps = blk: {
            var field_types: [names.len]type = undefined;
            var field_attrs: [names.len]std.builtin.Type.Struct.FieldAttributes = undefined;
            for (types, &field_types, &field_attrs) |T, *field_type, *attrs| {
                const Map = std.AutoArrayHashMapUnmanaged(EntityUuid, T);
                field_type.* = Map;
                const empty: Map = .empty;
                attrs.* = .{ .default_value_ptr = &empty };
            }
            break :blk @Struct(.auto, null, names, &field_types, &field_attrs);
        };

        allocator: std.mem.Allocator,
        entity_set: std.AutoArrayHashMapUnmanaged(EntityUuid, void) = .empty,
        maps: Maps = .{},

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{ .allocator = allocator };
        }

        pub fn deinit(self: *Self) void {
            inline for (names) |name| @field(self.maps, name).deinit(self.allocator);
            self.entity_set.deinit(self.allocator);
        }

        /// Add an entity under a fresh uuid — an editor or tool creating one.
        pub fn create(self: *Self, random: std.Random, entity_value: Entity) !EntityUuid {
            const uuid = EntityUuid.generate(random);
            try self.put(uuid, entity_value);
            return uuid;
        }

        /// Add an entity under an identity it already has, with the components `entity_value` holds.
        /// All or nothing: a failure part-way leaves no trace of it.
        pub fn put(self: *Self, uuid: EntityUuid, entity_value: Entity) !void {
            const entry = try self.entity_set.getOrPut(self.allocator, uuid);
            if (entry.found_existing) return error.DuplicateEntityUuid;
            keepSorted(&self.entity_set);
            errdefer _ = self.destroy(uuid);
            inline for (names) |name| {
                if (@field(entity_value, name)) |value| {
                    try @field(self.maps, name).put(self.allocator, uuid, value);
                    keepSorted(&@field(self.maps, name));
                }
            }
        }

        /// Restore uuid order after an insertion. A key larger than every other — a file loading, which
        /// is sorted already — costs one comparison; anything else re-sorts the map, which authored
        /// scenes are small enough to afford on every edit. See "A scene is kept in uuid order" in
        /// `src/engine/CLAUDE.md`.
        fn keepSorted(sorted: anytype) void {
            const keys = sorted.keys();
            if (keys.len < 2 or keys[keys.len - 2].value < keys[keys.len - 1].value) return;
            sorted.sort(UuidOrder{ .keys = keys });
        }

        const UuidOrder = struct {
            keys: []const EntityUuid,
            pub fn lessThan(self: UuidOrder, a: usize, b: usize) bool {
                return self.keys[a].value < self.keys[b].value;
            }
        };

        /// Make an existing entity exactly `entity_value`: components it holds are set, the others
        /// removed. What undo applies.
        pub fn replace(self: *Self, uuid: EntityUuid, entity_value: Entity) !void {
            if (!self.contains(uuid)) return error.UnknownEntity;
            inline for (names) |name| {
                if (@field(entity_value, name)) |value| {
                    try @field(self.maps, name).put(self.allocator, uuid, value);
                    keepSorted(&@field(self.maps, name));
                } else {
                    _ = @field(self.maps, name).orderedRemove(uuid);
                }
            }
        }

        /// Take an entity and every component it has out of the scene.
        ///
        /// References to it elsewhere in the scene are left as they are: whether they still name
        /// something is the game's question when it builds its live world, and an editor's when it
        /// deletes.
        pub fn destroy(self: *Self, uuid: EntityUuid) bool {
            inline for (names) |name| _ = @field(self.maps, name).orderedRemove(uuid);
            return self.entity_set.orderedRemove(uuid);
        }

        pub fn contains(self: *const Self, uuid: EntityUuid) bool {
            return self.entity_set.contains(uuid);
        }

        /// The whole entity, by value, or `null` if there is none.
        pub fn entity(self: *const Self, uuid: EntityUuid) ?Entity {
            if (!self.contains(uuid)) return null;
            var result: Entity = .{};
            inline for (names) |name| @field(result, name) = @field(self.maps, name).get(uuid);
            return result;
        }

        /// Give an entity a component it does not have. One of each type per entity, so a second is
        /// `error.ComponentExists` — `set` is the call that means "add or replace".
        pub fn add(self: *Self, uuid: EntityUuid, comptime component: Component, value: Type(component)) !void {
            if (!self.contains(uuid)) return error.UnknownEntity;
            const entry = try self.map(component).getOrPut(self.allocator, uuid);
            if (entry.found_existing) return error.ComponentExists;
            entry.value_ptr.* = value;
            keepSorted(self.map(component));
        }

        pub fn set(self: *Self, uuid: EntityUuid, comptime component: Component, value: Type(component)) !void {
            if (!self.contains(uuid)) return error.UnknownEntity;
            try self.map(component).put(self.allocator, uuid, value);
            keepSorted(self.map(component));
        }

        pub fn get(self: *Self, uuid: EntityUuid, comptime component: Component) ?*Type(component) {
            return self.map(component).getPtr(uuid);
        }

        pub fn has(self: *const Self, uuid: EntityUuid, comptime component: Component) bool {
            return @field(self.maps, @tagName(component)).contains(uuid);
        }

        pub fn remove(self: *Self, uuid: EntityUuid, comptime component: Component) bool {
            return self.map(component).orderedRemove(uuid);
        }

        /// Every entity, components or not.
        pub fn count(self: *const Self) usize {
            return self.entity_set.count();
        }

        pub fn uuids(self: *const Self) []const EntityUuid {
            return self.entity_set.keys();
        }

        /// Every entity with `component`, as parallel slices: index `i` of each is the same entity.
        pub fn all(self: *Self, comptime component: Component) Column(component) {
            const m = self.map(component);
            return .{ .uuids = m.keys(), .values = m.values() };
        }

        pub fn Column(comptime component: Component) type {
            return struct { uuids: []const EntityUuid, values: []Type(component) };
        }

        /// Every entity that has all of `wanted`, as a uuid and a pointer to each wanted component —
        /// `query(&.{ .transform, .sprite })` yields `.{ .uuid, .transform, .sprite }`.
        ///
        /// Walks the first wanted component's map and looks the rest up, in that map's order. Put the
        /// rarest first if it matters; for authored data, walked once at load and by an editor per
        /// frame, it does not.
        pub fn query(self: *Self, comptime wanted: []const Component) Query(wanted) {
            return .{ .scene = self };
        }

        /// `query` through a `*const Scene`, yielding `*const` components: the same walk for a reader
        /// that may not edit — a game building its live world from a scene its host lent it.
        pub fn constQuery(self: *const Self, comptime wanted: []const Component) ConstQuery(wanted) {
            return .{ .scene = self };
        }

        pub fn Query(comptime wanted: []const Component) type {
            return QueryThrough(*Self, wanted);
        }

        pub fn ConstQuery(comptime wanted: []const Component) type {
            return QueryThrough(*const Self, wanted);
        }

        /// One implementation for both, differing only in the pointer they hold and hand out, so the
        /// query tests cover the const form too.
        fn QueryThrough(comptime ScenePointer: type, comptime wanted: []const Component) type {
            if (wanted.len == 0) @compileError("query: name at least one component");
            const is_const = ScenePointer == *const Self;
            return struct {
                scene: ScenePointer,
                index: usize = 0,

                pub const Item = blk: {
                    var item_names: [wanted.len + 1][]const u8 = undefined;
                    var item_types: [wanted.len + 1]type = undefined;
                    var item_attrs: [wanted.len + 1]std.builtin.Type.Struct.FieldAttributes = @splat(.{});
                    item_names[0] = "uuid";
                    item_types[0] = EntityUuid;
                    for (wanted, 1..) |component, i| {
                        item_names[i] = @tagName(component);
                        item_types[i] = if (is_const) *const Type(component) else *Type(component);
                    }
                    break :blk @Struct(.auto, null, &item_names, &item_types, &item_attrs);
                };

                pub fn next(it: *@This()) ?Item {
                    const first = @field(it.scene.maps, @tagName(wanted[0]));
                    candidates: while (it.index < first.count()) {
                        const i = it.index;
                        it.index += 1;
                        var item: Item = undefined;
                        item.uuid = first.keys()[i];
                        @field(item, @tagName(wanted[0])) = &first.values()[i];
                        inline for (wanted[1..]) |component| {
                            @field(item, @tagName(component)) = @field(it.scene.maps, @tagName(component)).getPtr(item.uuid) orelse continue :candidates;
                        }
                        return item;
                    }
                    return null;
                }
            };
        }

        fn map(self: *Self, comptime component: Component) *std.AutoArrayHashMapUnmanaged(EntityUuid, Type(component)) {
            return &@field(self.maps, @tagName(component));
        }

        /// Write every entity as a scene file. Does not flush `writer`.
        ///
        /// Entities are written **sorted by uuid**, not in insertion order, and each entity's
        /// components **in `Components`' declaration order**, so an unchanged scene always saves to
        /// the same bytes: load-then-save is byte-identical, and a version-control diff shows only
        /// what an edit touched.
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
                try jws.objectField("components");
                if (diagnostics) |d| d.entity = uuid;
                try jws.beginObject();
                inline for (names, types) |name, T| {
                    if (@field(self.maps, name).get(uuid)) |value| {
                        try jws.objectField(name);
                        try serialize.writeValue(T, "components." ++ name, value, &jws, diagnostics);
                    }
                }
                try jws.endObject();
                try jws.endObject();
            }
            try jws.endArray();
            try jws.endObject();
        }

        /// The scene as a fresh load of its own save: every value as a file would hold it.
        ///
        /// What a game playing an editor's scene is handed, so that a scene that cannot be saved
        /// cannot be played either, and `diagnostics` says why. It was also how play got the file's
        /// entity order, back when a scene in memory walked in the order its entities were added; every
        /// scene is kept in uuid order now, so that half is no longer its job.
        pub fn canonicalCopy(self: *const Self, diagnostics: ?*Diagnostics) !Self {
            var out: std.Io.Writer.Allocating = .init(self.allocator);
            defer out.deinit();
            try self.save(&out.writer, diagnostics);
            return parse(self.allocator, out.written(), diagnostics);
        }

        /// Add a copy of every entity in `source`, each under a fresh uuid, and return those uuids in
        /// `source`'s order (caller owns the slice; `self.allocator`). A paste, a duplicate.
        ///
        /// References are remapped like the identities: an `EntityUuid` naming an entity *in* `source`
        /// names its copy, and one naming anything else is kept — a copied door still opens the switch
        /// it was wired to if the switch was not copied with it. All or nothing.
        pub fn insertCopies(self: *Self, random: std.Random, source: *const Self) ![]EntityUuid {
            var renamed: std.AutoHashMapUnmanaged(EntityUuid, EntityUuid) = .empty;
            defer renamed.deinit(self.allocator);
            const fresh = try self.allocator.alloc(EntityUuid, source.count());
            errdefer self.allocator.free(fresh);
            for (source.uuids(), fresh) |original, *copy| {
                copy.* = EntityUuid.generate(random);
                try renamed.put(self.allocator, original, copy.*);
            }

            var added: usize = 0;
            errdefer for (fresh[0..added]) |uuid| {
                _ = self.destroy(uuid);
            };
            for (source.uuids(), fresh) |original, copy| {
                var value = source.entity(original).?;
                values.remapEntityUuids(Entity, &value, &renamed);
                try self.put(copy, value);
                added += 1;
            }
            return fresh;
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
        /// file.
        ///
        /// The bytes are unloaded on every path: `parse` copies what it keeps, and an app that wants
        /// them resident (for a re-parse, a later hot-reload) calls `parse` itself.
        pub fn loadAsset(allocator: std.mem.Allocator, assets: core.Assets, handle: asset.SceneHandle) !Self {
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
        /// against the rest of the file. A component key `Components` does not have is ignored, by the
        /// same rule as an unknown field: removing a component type from a game must not turn every
        /// level into a migration.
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
            try result.entity_set.ensureTotalCapacity(allocator, items.len);

            for (items) |item| {
                if (item != .object) return error.NotASceneFile;
                const uuid_json = item.object.get("uuid") orelse return error.MissingField;
                if (uuid_json != .string) return error.InvalidEntityUuid;
                const uuid = EntityUuid.parse(uuid_json.string) catch return error.InvalidEntityUuid;
                if (diagnostics) |d| d.entity = uuid;
                const components = switch (item.object.get("components") orelse return error.MissingField) {
                    .object => |object| object,
                    else => return error.NotASceneFile,
                };
                var value: Entity = .{};
                inline for (names, types) |name, T| {
                    if (components.get(name)) |json| {
                        @field(value, name) = try serialize.readValue(T, "components." ++ name, arena, json, diagnostics);
                    }
                }
                try result.put(uuid, value);
            }
            return result;
        }
    };
}

test {
    _ = @import("serialize.zig");
    _ = @import("values.zig");
    _ = @import("scene_test.zig");
}
