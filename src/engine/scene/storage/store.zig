//! `Store(Components, Settings, format)`: authored entities keyed by uuid, at most one component of each type,
//! and what the file holds one of beside them, saved and loaded as a scene file — the machinery
//! `engine.scene` fixes to the engine's own components and settings.

const std = @import("std");
const utils = @import("utils");
const asset = @import("asset");

const serialize = @import("serialize.zig");
const values = @import("values.zig");
const Diagnostics = serialize.Diagnostics;

const EntityUuid = asset.EntityUuid;

/// The envelope's name and version, defined where the build can read them too (`asset.scene`).
const format_version = asset.scene.format_version;
/// The key a tag is stored under, which the build reads from the file.
const tag_component = asset.scene.tag_component;
const override_component = asset.scene.override_component;

pub const SaveError = serialize.WriteError || error{EmptyTag};

/// What adding an entity fails with: out of memory, and a uuid already taken.
pub const PutError = std.mem.Allocator.Error || error{DuplicateEntityUuid};

/// What changing an entity fails with: out of memory, and a uuid that names none.
pub const ReplaceError = std.mem.Allocator.Error || error{UnknownEntity};

/// What `add` fails with: `ReplaceError`, and a component the entity has already.
pub const AddError = ReplaceError || error{ComponentExists};

/// What reading a scene file fails with: the JSON, the envelope, a value's own parse errors, and an
/// entity whose uuid is malformed, taken, or whose tag is empty.
pub const LoadError = std.json.ParseError(std.json.Reader) || asset.scene.EnvelopeError || serialize.ReadError || error{ InvalidEntityUuid, DuplicateEntityUuid, EmptyTag };

/// Authored entities: a set of uuids, and one sparse map per component type keyed by uuid.
///
/// `Components` is a struct type whose fields are the components: the field name is the key on disk
/// and in every call here (`get(id, .transform)`), the field type the component. A component type
/// that could never be saved is a compile error here, naming the field's path.
///
/// An entity may have no components and is still an entity. A lookup is a hash; walking one
/// component type (`all`) is a dense slice. **Every walk is in uuid order** — `uuids`, `all`,
/// `query`, the order `save` writes — however entities and components were added, so an app building
/// its live world in walk order builds it in the same order from a scene in memory as from its file.
///
/// `Settings` is what the file holds exactly one of beside its entities — a struct whose every field
/// has a default, written as the `settings` block only when not all default — or `void` for a store
/// with none. `format` is the kind of scene its file is (`asset.scene.Format`), which it writes and
/// which it refuses the other kind's file for.
///
/// Errors: `error.UnknownEntity` for a uuid the store does not hold, `error.DuplicateEntityUuid` for
/// one it already does, `error.ComponentExists` for a second component of one type, and out of
/// memory.
pub fn Store(comptime Components: type, comptime Settings: type, comptime format: asset.scene.Format) type {
    const component_info = switch (@typeInfo(Components)) {
        .@"struct" => |info| info,
        else => @compileError("Store(Components): Components must be a struct whose fields are the component types"),
    };
    if (component_info.is_tuple) @compileError("Store(Components): Components needs field names — they are the keys on disk");
    for (component_info.field_attrs, component_info.field_names) |attrs, name| {
        if (attrs.@"comptime") @compileError("Store(Components): '" ++ name ++ "' is a comptime field, not a component");
    }
    // Every rule the file format keeps, here rather than at the first `save`: a component that can
    // never be saved fails where the scene type is made, with the field's path.
    if (comptime serialize.findUnsupportedReason(Components, "components")) |reason| @compileError(reason);
    const has_settings = Settings != void;
    if (has_settings) if (comptime serialize.findUnsupportedReason(Settings, "settings")) |reason| @compileError(reason);
    const default_settings: Settings = if (has_settings) .{} else {};
    // The build reads a tag from the file as a string under this key, and the store refuses an empty
    // one there, so a set that uses the key uses it for a tag.
    if (@hasField(Components, tag_component) and !utils.isBoundedString(@FieldType(Components, tag_component))) {
        @compileError("Store(Components): '" ++ tag_component ++ "' is the key a tag is read from (`asset.scene.tag_component`), so it must be a `Tag`");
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
        /// What a snapshot, a copy or a prefab holds, and how code builds an entity to `put` — copying
        /// one is a `memcpy`, since components are plain data.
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
        /// What the file holds one of beside its entities. Kept by `clearRetainingCapacity`, as a
        /// scene's own, and never copied with entities (`insertCopies`).
        settings: Settings = default_settings,

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{ .allocator = allocator };
        }

        pub fn deinit(self: *Self) void {
            inline for (names) |name| @field(self.maps, name).deinit(self.allocator);
            self.entity_set.deinit(self.allocator);
        }

        /// Every entity gone, the memory kept: for a store refilled often, such as a view rebuilt
        /// every frame.
        pub fn clearRetainingCapacity(self: *Self) void {
            inline for (names) |name| @field(self.maps, name).clearRetainingCapacity();
            self.entity_set.clearRetainingCapacity();
        }

        /// Add an entity under a fresh uuid: an authored entity made at run time — spawned by a level
        /// generator, placed by a tool.
        pub fn create(self: *Self, random: std.Random, entity_value: Entity) PutError!EntityUuid {
            const uuid = EntityUuid.generate(random);
            try self.put(uuid, entity_value);
            return uuid;
        }

        /// Add an entity under an identity it already has, with the components `entity_value` holds.
        /// All or nothing: a failure part-way leaves no trace of it.
        pub fn put(self: *Self, uuid: EntityUuid, entity_value: Entity) PutError!void {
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
        /// scenes are small enough to afford on every edit (`src/engine/CLAUDE.md`, entities).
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
        /// removed — restoring a snapshot taken with `entity`.
        pub fn replace(self: *Self, uuid: EntityUuid, entity_value: Entity) ReplaceError!void {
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
        /// something is the app's question when it builds its live world, and an editor's when it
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
        pub fn add(self: *Self, uuid: EntityUuid, comptime component: Component, value: Type(component)) AddError!void {
            if (!self.contains(uuid)) return error.UnknownEntity;
            const entry = try self.map(component).getOrPut(self.allocator, uuid);
            if (entry.found_existing) return error.ComponentExists;
            entry.value_ptr.* = value;
            keepSorted(self.map(component));
        }

        /// Give an entity `component`, replacing the one it has.
        pub fn set(self: *Self, uuid: EntityUuid, comptime component: Component, value: Type(component)) ReplaceError!void {
            if (!self.contains(uuid)) return error.UnknownEntity;
            try self.map(component).put(self.allocator, uuid, value);
            keepSorted(self.map(component));
        }

        /// A pointer to the entity's `component`, or `null`. Valid until the next call that adds an
        /// entity or a component of that type.
        pub fn get(self: *Self, uuid: EntityUuid, comptime component: Component) ?*Type(component) {
            return self.map(component).getPtr(uuid);
        }

        /// `get` through a `*const Store`, as `constQuery` is `query`'s: one component of a scene
        /// nothing may change.
        pub fn constGet(self: *const Self, uuid: EntityUuid, comptime component: Component) ?*const Type(component) {
            return @field(self.maps, @tagName(component)).getPtr(uuid);
        }

        pub fn has(self: *const Self, uuid: EntityUuid, comptime component: Component) bool {
            return @field(self.maps, @tagName(component)).contains(uuid);
        }

        /// Whether `uuid` is an override entry — an entity holding the component stored under
        /// `asset.scene.override_component` — rather than an entity of its own. Never, in a set
        /// without that component.
        pub fn isOverrideEntry(self: *const Self, uuid: EntityUuid) bool {
            if (comptime !@hasField(Components, override_component)) return false;
            return self.has(uuid, @field(Component, override_component));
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
        /// Walks the first wanted component's map, in uuid order, and looks the rest up. Put the rarest
        /// first if it matters; for authored data, walked once at load, it seldom does. Adding to the
        /// store during the walk invalidates the pointers it handed out.
        pub fn query(self: *Self, comptime wanted: []const Component) Query(wanted) {
            return .{ .scene = self };
        }

        /// `query` through a `*const Store`, yielding `*const` components: the same walk for a reader
        /// that may not edit — an app building its live world from a scene it keeps nothing pointing
        /// into.
        pub fn constQuery(self: *const Self, comptime wanted: []const Component) ConstQuery(wanted) {
            return .{ .scene = self };
        }

        pub fn Query(comptime wanted: []const Component) type {
            return QueryThrough(*Self, wanted);
        }

        pub fn ConstQuery(comptime wanted: []const Component) type {
            return QueryThrough(*const Self, wanted);
        }

        /// One implementation for both, differing only in the pointer they hold and hand out.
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
        /// Entities are written **in uuid order**, the order the store keeps them in, not insertion
        /// order, and each entity's components **in `Components`' declaration order**, so an
        /// unchanged scene always saves to the same bytes: load-then-save is byte-identical, and a
        /// version-control diff shows only what an edit touched.
        pub fn save(self: *const Self, writer: *std.Io.Writer, diagnostics: ?*Diagnostics) SaveError!void {
            var jws: std.json.Stringify = .{ .writer = writer, .options = .{ .whitespace = .indent_2 } };
            try jws.beginObject();
            try jws.objectField("format");
            try jws.write(format.name());
            try jws.objectField("version");
            try jws.write(format_version);
            if (has_settings and !values.eql(Settings, self.settings, default_settings)) {
                try jws.objectField("settings");
                if (diagnostics) |d| d.entity = null;
                try serialize.writeValue(Settings, "settings", self.settings, &jws, diagnostics);
            }
            try jws.objectField("entities");
            try jws.beginArray();
            for (self.uuids()) |uuid| {
                try jws.beginObject();
                try jws.objectField("uuid");
                try jws.write(uuid);
                try jws.objectField("components");
                if (diagnostics) |d| d.entity = uuid;
                try jws.beginObject();
                inline for (names, types) |name, T| {
                    if (@field(self.maps, name).get(uuid)) |value| {
                        try refuseEmptyTag(name, value, diagnostics);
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

        /// Add a copy of every entity in `source`, each under a fresh uuid, and return those uuids in
        /// `source`'s order (caller owns the slice; `self.allocator`): instancing a prefab, a paste, a
        /// duplicate.
        ///
        /// References are remapped like the identities: an `EntityUuid` naming an entity *in* `source`
        /// names its copy, and one naming anything else is kept — a copied door still opens the switch
        /// it was wired to if the switch was not copied with it. All or nothing.
        pub fn insertCopies(self: *Self, random: std.Random, source: *const Self) PutError![]EntityUuid {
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

        /// `error.EmptyTag` when `value` is the component stored under `tag_component` and empty: where
        /// text becomes a tag, as a file is read, and where a tag becomes text, as one is written.
        fn refuseEmptyTag(comptime name: []const u8, value: anytype, diagnostics: ?*Diagnostics) error{EmptyTag}!void {
            if (comptime !std.mem.eql(u8, name, tag_component)) return;
            if (value.text().len != 0) return;
            if (diagnostics) |d| if (d.path.len == 0) {
                d.path = "components." ++ name;
            };
            return error.EmptyTag;
        }

        /// `load` over bytes already in memory — a scene asset's `Assets.sceneBytes`. The result
        /// borrows nothing from `bytes`.
        pub fn parse(allocator: std.mem.Allocator, bytes: []const u8, diagnostics: ?*Diagnostics) LoadError!Self {
            var reader: std.Io.Reader = .fixed(bytes);
            return load(allocator, &reader, diagnostics);
        }

        /// Read a scene file into a new `Store`. A failed load returns the error and nothing else;
        /// `diagnostics`, if given, says which entity and field.
        ///
        /// References are uuids and are read as themselves; nothing checks that they name an entity.
        /// A component key `Components` does not have is ignored, as an unknown field is, so removing a
        /// component type does not turn every file into a migration.
        ///
        /// Errors: the envelope's (`error.NotASceneFile`, `error.SceneOfAnotherKind` for a file of the
        /// other kind of scene, `error.UnsupportedSceneVersion`),
        /// `error.SceneMalformed`, `error.MissingField`, `error.InvalidEntityUuid`,
        /// `error.DuplicateEntityUuid`, `error.EmptyTag`, and a value's own parse errors.
        pub fn load(allocator: std.mem.Allocator, reader: *std.Io.Reader, diagnostics: ?*Diagnostics) LoadError!Self {
            var arena_state = std.heap.ArenaAllocator.init(allocator);
            defer arena_state.deinit();
            const arena = arena_state.allocator();

            var json_reader = std.json.Reader.init(arena, reader);
            // Numbers stay strings until `readValue` knows the field's type, so an `f32` is parsed as
            // an `f32` and a `u64` as a `u64` — never through an `f64`, which would round both.
            const root = try std.json.parseFromTokenSourceLeaky(std.json.Value, arena, &json_reader, .{ .parse_numbers = false });

            const items = try asset.scene.checkEnvelope(root, format);

            var result = Self.init(allocator);
            errdefer result.deinit();
            if (has_settings) if (root.object.get("settings")) |json| {
                result.settings = try serialize.readValue(Settings, "settings", arena, json, diagnostics);
            };
            try result.entity_set.ensureTotalCapacity(allocator, items.len);

            for (items) |item| {
                if (item != .object) return error.SceneMalformed;
                const uuid_json = item.object.get("uuid") orelse return error.MissingField;
                if (uuid_json != .string) return error.InvalidEntityUuid;
                const uuid = EntityUuid.parse(uuid_json.string) catch return error.InvalidEntityUuid;
                if (diagnostics) |d| d.entity = uuid;
                const components = switch (item.object.get("components") orelse return error.MissingField) {
                    .object => |object| object,
                    else => return error.SceneMalformed,
                };
                var value: Entity = .{};
                inline for (names, types) |name, T| {
                    if (components.get(name)) |json| {
                        @field(value, name) = try serialize.readValue(T, "components." ++ name, arena, json, diagnostics);
                        try refuseEmptyTag(name, @field(value, name).?, diagnostics);
                    }
                }
                try result.put(uuid, value);
            }
            return result;
        }
    };
}
