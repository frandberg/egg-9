//! What the editor edits, and what changes it as a whole: the scene, the selection, the history, the
//! tilemaps being painted — and the clipboard, undo and redo, saving, reverting, a brush stroke.
//!
//! **Of either kind of scene** (`Document(format)`, by the file's format): what every kind has — the
//! scene, its selection, history, collections, clipboard, tags and parents, opening, saving and
//! reverting — is written once; what is a 2D scene's alone — prefab instances and prefab documents,
//! the tilemaps painted, the animators edited, fitted bodies — is held by the 2D document only, its
//! fields `void` in a 3D one, so reaching for one there is a compile error.
//!
//! **A scene, or, in 2D, one prefab** (`kind`): a prefab's file is a scene file of entities under one root,
//! edited the same way — drawn at the world's origin, since it has no place of its own, and saved by a
//! prefab's rules.
//!
//! **An owner, not a namespace**: this is the state those operations are about, so a panel that edits
//! the scene takes a `*Document` and nothing else of the editor's.

const std = @import("std");
const engine = @import("egg-9");
const utils = @import("utils");
const asset_module = @import("asset");
const tags = @import("tags.zig");
const Selection = @import("Selection.zig");
const history_file = @import("history.zig");
const clipboard = @import("clipboard.zig");
const parenting = @import("parenting.zig");
const instances = @import("instances.zig");
const RegistryIndex = @import("../assets/RegistryIndex.zig");
const TileEdits = @import("TileEdits.zig");
const AnimatorEdits = @import("AnimatorEdits.zig");
const Collections = @import("Collections.zig");
const Authoring = @import("Authoring.zig");
const fitting = @import("fitting.zig");
const registering = @import("../assets/registering.zig");
const Status = @import("../ui/Status.zig");

const math = engine.math;
const log = std.log.scoped(.editor);

const Scene2D = engine.scene2d.Scene2D;
const EntityUuid = engine.asset.EntityUuid;
const PrefabEntityUuid = engine.asset.PrefabEntityUuid;
const TilemapHandle = engine.asset.TilemapHandle;

/// The document of a scene of the kind `format` names: `.scene2d`, a 2D scene (`scene2d.Scene2D`), or
/// `.scene3d` (`scene3d.Scene3D`).
pub fn Document(comptime format: asset_module.scene.Format) type {
    return struct {
        const Self = @This();
        const is_2d = format == .scene2d;
        /// The scene this document edits: a store of its kind's components.
        pub const Scene = switch (format) {
            .scene2d => engine.scene2d.Scene2D,
            .scene3d => engine.scene3d.Scene3D,
        };
        const Entity = Scene.Entity;
        const Hierarchy = engine.scene.Hierarchy(Scene);
        const History = history_file.History(Scene);
        /// Where an entity is: `math.Transform2D` or `math.Transform3D`.
        pub const Transform = Scene.Type(.transform);

        /// `T` in a 2D document, nothing in a 3D one.
        fn Only2D(comptime T: type) type {
            return if (is_2d) T else void;
        }

        allocator: std.mem.Allocator,
        io: std.Io,
        /// The system clipboard, which copied entities go through.
        system_clipboard: engine.WindowSystem.Clipboard,
        /// Where each tilemap's source is: the game's registry.
        registry_index: *const RegistryIndex,
        /// The game's registry file, which a scene's first save with collections records their file in.
        /// Borrowed from the project, which outlives the document.
        registry_path: []const u8,
        status: *Status,
        /// What the document is: a scene, or, in 2D, the prefab it is the file of.
        kind: Kind,
        /// The scene's source file, or the prefab's: what was opened, what Save writes and Revert reads.
        /// Owned. The editor starts on the last scene opened or the project's first, and opens any other
        /// (`open`).
        scene_path: [:0]u8,
        /// The scene being edited — the single source of truth, each prefab instance as authored: its prefab,
        /// its place, its overrides. What is saved, diffed for undo and copied. Every frame redraws from it, so
        /// an edit in the inspector is on screen the same frame with nothing to keep in step.
        scene: Scene,
        /// In 2D, `scene` as drawn: every instance made whole from its prefab
        /// (`engine.scene2d.resolveInstances`), rebuilt by `refreshView` once a frame, before any panel reads
        /// it. Never edited — an edit to it would be lost at the next rebuild — and never saved. What is drawn
        /// is `drawn()`, which is the scene itself in 3D.
        resolved: Only2D(Scene),
        /// Where each entity of `drawn()` is in the world, and which are whose — rebuilt with it by
        /// `refreshView`. A parent naming nothing, or a cycle, is drawn as a root and listed in `broken`.
        hierarchy: Hierarchy,
        /// The prefabs the scene's instances name, parsed once each; one that cannot be had is logged once.
        prefabs: Only2D(engine.scene2d.Prefabs),
        /// Where each entity of `resolved` a prefab gave values to came from — its instance, its path, what
        /// its prefabs give it, its override entry — rebuilt with it: what `instances` overrides, reverts and
        /// applies by.
        resolution: Only2D(engine.scene2d.Resolution) = if (is_2d) .{} else {},
        /// The override entries that name no entity, each warned of once.
        warned_stale: Only2D(std.AutoHashMapUnmanaged(EntityUuid, void)) = if (is_2d) .empty else {},
        selection: Selection = .{},
        /// The scene's collections, from the file its registry entry names, saved with it — empty for a
        /// prefab, which has none (`Collections`).
        collections: Collections,
        /// What the editor keeps of how the scene or prefab is authored that its game never reads — which
        /// bodies are fitted to what they draw — from `<stem>.editor.json` beside its file, saved with it
        /// (`Authoring`).
        authoring: Authoring,
        /// Every change to the scene, its collections, its authoring and the animators edited, for undo and
        /// redo, and whether it differs from what was saved.
        history: History,
        /// Each tilemap drawn, as read from its source and painted since — and served, as painted, to
        /// whatever is handed `tile_edits.assets()`.
        tile_edits: Only2D(TileEdits),
        /// Each animator a scene's sprites are drawn by, as read from its source and edited since — served, as
        /// edited, under the tile edits (`tile_edits.assets()` passes it on). A scene's alone: a prefab's
        /// document edits none, and is drawn through the scene's.
        animator_edits: Only2D(AnimatorEdits),
        /// The brush stroke under way: the map's cells when it began, until the button comes up and it joins
        /// the history as one step.
        stroke: Only2D(?Stroke) = if (is_2d) null else {},
        prng: std.Random.DefaultPrng,

        const Stroke = struct { map: TilemapHandle, before: []u16 };

        pub const Kind = if (is_2d) union(enum) {
            scene,
            /// One prefab's file: its root, with no tag, place or parent — what an instance's own components
            /// override — and the entities under it.
            prefab: engine.asset.PrefabHandle,
        } else enum { scene };

        /// Where a pasted or duplicated entity lands relative to its original: off to one side, so the copy
        /// is seen rather than hidden exactly on top — right and down in 2D, along +x and +z on the ground in
        /// 3D.
        pub const copy_offset: math.Vec3f = if (is_2d) .{ .x = 0.5, .y = -0.5, .z = 0 } else .{ .x = 0.5, .y = 0, .z = 0.5 };

        /// What rebuilding the view fails with: in 2D, resolving the scene's instances — their prefabs loaded
        /// and checked — and their placements; in 3D, the placements; and out of memory.
        pub const ViewError = if (is_2d) engine.scene2d.ResolveError || engine.scene.storage.ReplaceError else Hierarchy.BuildError;
        /// What `init` fails with: the file read and parsed — a scene of the other kind refused by name,
        /// `error.SceneOfAnotherKind` — and the view made.
        pub const InitError = ViewError || std.Io.Dir.ReadFileAllocError || engine.scene.storage.LoadError;
        /// What making a prefab's file of an entity fails with: its tree, an entity with nothing to make a
        /// prefab of, and out of memory.
        pub const PrefabFileError = Hierarchy.BuildError || engine.scene.storage.PutError || engine.scene.storage.ReplaceError || error{PrefabEmpty};
        /// What a gesture over the selection and its descendants fails with: their placements, and out of
        /// memory.
        pub const TreeError = Hierarchy.BuildError || engine.scene.storage.ReplaceError;

        /// Read the scene source at `scene_path` — or, for a prefab, its file — and start editing it. `assets`
        /// is what a 2D document's prefabs, animator and tile edits are served over: the runtime's. In place:
        /// the tile edits are served over this document's animator edits.
        pub fn init(
            self: *Self,
            allocator: std.mem.Allocator,
            io: std.Io,
            system_clipboard: engine.WindowSystem.Clipboard,
            assets: engine.Assets,
            registry_index: *const RegistryIndex,
            registry_path: []const u8,
            status: *Status,
            scene_path: []const u8,
            kind: Kind,
        ) InitError!void {
            const path = try allocator.dupeSentinel(u8, scene_path, 0);
            var scene = readScene(allocator, io, path) catch |err| {
                allocator.free(path);
                return err;
            };
            const collections = if (kind == .scene) readCollections(allocator, io, registry_index, path, &scene) catch |err| {
                scene.deinit();
                allocator.free(path);
                return err;
            } else Collections.init(allocator);
            const authoring = readAuthoring(allocator, io, path) catch |err| {
                var held = collections;
                held.deinit();
                scene.deinit();
                allocator.free(path);
                return err;
            };
            var seed: [8]u8 = undefined;
            io.random(&seed);
            self.* = .{
                .allocator = allocator,
                .io = io,
                .system_clipboard = system_clipboard,
                .registry_index = registry_index,
                .registry_path = registry_path,
                .status = status,
                .kind = kind,
                .scene_path = path,
                .scene = scene,
                .collections = collections,
                .authoring = authoring,
                .resolved = if (is_2d) .init(allocator) else {},
                .hierarchy = .init(allocator),
                .prefabs = if (is_2d) .init(allocator, assets) else {},
                .history = .init(allocator),
                .tile_edits = undefined,
                .animator_edits = if (is_2d) .init(allocator, assets) else {},
                .prng = .init(std.mem.readInt(u64, &seed, .little)),
            };
            if (is_2d) self.tile_edits = .init(allocator, self.animator_edits.assets()) else {
                self.tile_edits = {};
            }
            // From here the document owns the path and the scene.
            errdefer self.deinit();
            try self.refreshView();
        }

        /// What is drawn, picked, outlined and listed: in 2D the scene with its instances made whole
        /// (`resolved`), in 3D the scene itself.
        pub fn drawn(self: *const Self) *const Scene {
            return if (is_2d) &self.resolved else &self.scene;
        }

        /// `resolved` and the `hierarchy`, rebuilt from `scene` as it is now: by the application once a frame,
        /// before any panel, so what is drawn, picked and outlined is never older than the frame. An edit later
        /// in the frame shows in the next.
        pub fn refreshView(self: *Self) ViewError!void {
            if (is_2d) try self.resolveView();
            const hierarchy = try Hierarchy.build(self.allocator, self.drawn(), .as_root);
            self.hierarchy.deinit();
            self.hierarchy = hierarchy;
            // What the scene lost — a delete, an undo, a revert — goes from the selection; an instance's
            // entity stays while its instance makes it.
            self.selection.prune(Scene, self.drawn());
        }

        /// `resolved` made from `scene`: every instance whole, the stale override entries warned of once, and a
        /// prefab's entities placed at the origin.
        fn resolveView(self: *Self) !void {
            try engine.scene2d.resolveInstances(&self.resolved, &self.scene, &self.prefabs, .keep_own, &self.resolution);
            for (self.resolution.stale.items) |stale| {
                if ((try self.warned_stale.fetchPut(self.allocator, stale.entry, {})) != null) continue;
                log.warn("override entry {f} names no entity of its instance — its prefab changed since; it is kept, and does nothing", .{stale.entry});
            }
            // A prefab has no place: it is drawn, framed and picked at the world's origin, which is never saved.
            if (self.kind == .prefab) for (self.resolved.uuids()) |uuid| {
                if (!self.resolved.has(uuid, .transform)) try self.resolved.set(uuid, .transform, .{ .position = .{ .x = 0, .y = 0, .z = 0 } });
            };
        }

        pub fn deinit(self: *Self) void {
            if (is_2d) {
                if (self.stroke) |stroke| self.allocator.free(stroke.before);
                self.tile_edits.deinit();
                self.animator_edits.deinit();
                self.resolved.deinit();
                self.resolution.deinit(self.allocator);
                self.warned_stale.deinit(self.allocator);
                self.prefabs.deinit();
            }
            self.selection.deinit(self.allocator);
            self.authoring.deinit();
            self.collections.deinit();
            self.history.deinit();
            self.hierarchy.deinit();
            self.scene.deinit();
            self.allocator.free(self.scene_path);
        }

        /// A new entity, selected, tagged after what it came from — `label`, numbered past any entity already
        /// tagged that (`tags.free`), since a tag is one entity's. In a prefab, one of its entities: under the root
        /// when it names no parent, since a prefab has one.
        pub fn add(self: *Self, entity: Entity, label: []const u8) engine.scene.storage.PutError!void {
            if (entity.parent) |parent| if (try self.refuseInstanceEntity(parent, "add an entity under")) return;
            if (is_2d) if (entity.prefab) |prefab| if (try self.refuseIncluding(prefab)) return;
            var tagged = entity;
            if (tagged.parent == null) tagged.parent = self.findPrefabRoot();
            tagged.tag = tags.free(Scene, &self.scene, label, null);
            const uuid = try self.scene.create(self.prng.random(), tagged);
            try self.selection.set(self.allocator, uuid);
            self.status.set("placed {s}", .{tagged.tag.?.text()});
        }

        /// What the document is called: a prefab's registry name, or its file's name.
        pub fn findName(self: *const Self) []const u8 {
            if (!is_2d) return std.fs.path.basename(self.scene_path);
            return switch (self.kind) {
                .scene => std.fs.path.basename(self.scene_path),
                .prefab => |handle| if (RegistryIndex.find(RegistryIndex.Prefab, self.registry_index.prefabs, handle)) |entry| entry.name else std.fs.path.basename(self.scene_path),
            };
        }

        /// Whether this is a prefab's document, which only a 2D one may be.
        pub fn isPrefab(self: *const Self) bool {
            if (!is_2d) return false;
            return self.kind == .prefab;
        }

        /// A prefab's root (`engine.scene2d.findPrefabRoot`). `null` in a scene, or in a prefab being edited
        /// into another shape.
        pub fn findPrefabRoot(self: *const Self) ?EntityUuid {
            if (!is_2d) return null;
            if (self.kind == .scene) return null;
            return engine.scene2d.findPrefabRoot(&self.scene) catch null;
        }

        /// Whether the selection holds a prefab's root, which is the prefab: not copied, deleted or renamed.
        pub fn hasPrefabRootSelected(self: *const Self) bool {
            const root = self.findPrefabRoot() orelse return false;
            return self.selection.contains(root);
        }

        /// Whether an instance of `prefab` is refused here because it would include this prefab — a prefab
        /// that includes itself — saying so in the status line.
        fn refuseIncluding(self: *Self, prefab: engine.asset.PrefabHandle) !bool {
            const editing = switch (self.kind) {
                .scene => return false,
                .prefab => |handle| handle,
            };
            if (!try engine.scene2d.includesPrefab(&self.prefabs, prefab, editing)) return false;
            self.status.set("cannot place it here: it would make a prefab that includes itself", .{});
            return true;
        }

        /// Whether `action` on `uuid` is refused because an instance made it, saying so in the status line:
        /// where an instance's entity is, and whether it exists, is its prefab's. Commands that would are off
        /// on one already; this is for a drag or a drop, which are not commands.
        fn refuseInstanceEntity(self: *Self, uuid: EntityUuid, comptime action: []const u8) !bool {
            if (!is_2d) return false;
            if (!instances.isInstanceEntity(&self.scene, &self.resolution, uuid)) return false;
            self.status.set("cannot " ++ action ++ " an entity its prefab makes: edit the prefab", .{});
            return true;
        }

        /// Whether any selected entity is one an instance made — not the scene's to copy, delete or move.
        pub fn hasInstanceEntitySelected(self: *const Self) bool {
            if (!is_2d) return false;
            for (self.selection.uuids()) |uuid| if (instances.isInstanceEntity(&self.scene, &self.resolution, uuid)) return true;
            return false;
        }

        /// The selected entities the scene holds, with every descendant of each and the override entries of
        /// every instance among them: what a copy carries and a delete takes, since a child goes where its
        /// parent goes and an instance's overrides go with it. An instance's own entities are its prefab's,
        /// never the scene's to take. Caller owns it.
        fn collectSelectedWithDescendants(self: *Self) ![]EntityUuid {
            var authored: std.ArrayList(EntityUuid) = .empty;
            defer authored.deinit(self.allocator);
            for (self.selection.uuids()) |uuid| if (self.scene.contains(uuid)) try authored.append(self.allocator, uuid);
            const taken = try parenting.collectWithDescendants(Scene, self.allocator, &self.scene, authored.items);
            defer self.allocator.free(taken);
            var all: std.ArrayList(EntityUuid) = .empty;
            errdefer all.deinit(self.allocator);
            try all.appendSlice(self.allocator, taken);
            if (is_2d) try instances.appendEntriesOf(self.allocator, &self.scene, taken, &all);
            return all.toOwnedSlice(self.allocator);
        }

        /// What saving `uuid` as a prefab makes: the prefab file — the entity as its root, without its tag,
        /// place or parent, which stay the instance's; everything under it as the prefab's entities, their tags their
        /// names and their places relative as before; an instance among them a nested instance with its
        /// override entries — under fresh uuids, its parent links kept (`insertCopies`); and how many entities
        /// under it become the prefab's (`countEntitiesUnder`). `error.PrefabEmpty` for an entity with nothing
        /// under it and nothing but a tag, a place and a parent, which would make a prefab of nothing. Caller
        /// owns the file.
        pub fn makePrefabFile(self: *Self, uuid: EntityUuid) PrefabFileError!struct { file: Scene, under: usize } {
            const taken = try parenting.collectWithDescendants(Scene, self.allocator, &self.scene, &.{uuid});
            defer self.allocator.free(taken);
            var fragment: Scene = .init(self.allocator);
            defer fragment.deinit();
            for (taken) |each| {
                var entity = self.scene.entity(each) orelse return error.EntityUnknown;
                if (each.eql(uuid)) {
                    entity.tag = null;
                    entity.parent = null;
                    entity.transform = null;
                    if (taken.len == 1 and engine.scene.storage.eql(Entity, entity, .{})) return error.PrefabEmpty;
                }
                try fragment.put(each, entity);
            }
            var entries: std.ArrayList(EntityUuid) = .empty;
            defer entries.deinit(self.allocator);
            try instances.appendEntriesOf(self.allocator, &self.scene, taken, &entries);
            for (entries.items) |entry| try fragment.put(entry, self.scene.entity(entry).?);
            var file: Scene = .init(self.allocator);
            errdefer file.deinit();
            self.allocator.free(try file.insertCopies(self.prng.random(), &fragment));
            return .{ .file = file, .under = taken.len - 1 };
        }

        /// How many entities of the scene's own are under `uuid`, at any depth: what saving it as a prefab
        /// makes the prefab's (`makePrefabFile`). Not those its instances make, which their prefabs keep.
        pub fn countEntitiesUnder(self: *const Self, uuid: EntityUuid) usize {
            var count: usize = 0;
            for (self.hierarchy.descendants(uuid)) |below| {
                if (self.scene.contains(below)) count += 1;
            }
            return count;
        }

        /// `uuid` made an instance of `prefab`, which was made from it (`makePrefabFile`): its own tag, parent
        /// and place kept, everything else the prefab's, and what was under it — and the override entries of
        /// the instances among them — gone, now the prefab's entities. One undo step.
        pub fn replaceWithInstance(self: *Self, uuid: EntityUuid, prefab: engine.asset.PrefabHandle) TreeError!void {
            const entity = self.scene.entity(uuid) orelse return;
            const taken = try parenting.collectWithDescendants(Scene, self.allocator, &self.scene, &.{uuid});
            defer self.allocator.free(taken);
            var doomed: std.ArrayList(EntityUuid) = .empty;
            defer doomed.deinit(self.allocator);
            try instances.appendEntriesOf(self.allocator, &self.scene, taken, &doomed);
            for (taken) |each| if (!each.eql(uuid)) try doomed.append(self.allocator, each);
            for (doomed.items) |each| _ = self.scene.destroy(each);
            try self.scene.replace(uuid, .{ .tag = entity.tag, .parent = entity.parent, .transform = entity.transform, .prefab = prefab });
            self.prefabs.forget(prefab);
        }

        /// What a click on `hit` selects: an entity an instance made selects its instance — the scene's
        /// outermost — unless that instance, or one of its entities, is selected already, when it is the entity
        /// itself: a first click takes the whole, a second the part, as in other editors.
        pub fn findPicked(self: *const Self, hit: EntityUuid) EntityUuid {
            const origin = self.resolution.origins.get(hit) orelse return hit;
            if (!instances.isInstanceEntity(&self.scene, &self.resolution, hit)) return hit;
            for (self.selection.uuids()) |selected| {
                if (selected.eql(origin.instance)) return hit;
                if (self.resolution.origins.get(selected)) |other| if (other.instance.eql(origin.instance)) return hit;
            }
            return origin.instance;
        }

        /// `uuid`'s own transform, to move it by: an entity's own, or an instance's entity's override of its
        /// transform — made from what its prefab gives the first time it is moved. `null` for an entity with
        /// none, such as a prefab's root.
        pub fn ensureOwnTransform(self: *Self, uuid: EntityUuid) (engine.scene.storage.AddError || engine.scene.storage.PutError)!?*Transform {
            if (!is_2d) return self.scene.get(uuid, .transform);
            if (instances.isInstanceEntity(&self.scene, &self.resolution, uuid)) {
                if (instances.isFromPrefab(&self.scene, &self.resolution, uuid, .transform)) {
                    try instances.override(&self.scene, &self.resolution, self.prng.random(), &.{uuid}, .transform);
                }
            }
            return self.scene.get(instances.findOwn(&self.scene, &self.resolution, uuid) orelse return null, .transform);
        }

        /// What an entity an instance made is called: its prefab entity's name in the prefab that has it.
        /// `null` for any other, or one whose prefab cannot be had.
        pub fn findInstanceEntityName(self: *Self, uuid: EntityUuid) ?[]const u8 {
            // The prefab that has it is where its own values would be applied (`findApplyTargets`).
            for (self.findApplyTargets(uuid).constSlice()) |target| switch (target.place) {
                .entity => |entity| {
                    const prefab = self.prefabs.get(target.prefab) catch return null;
                    return if (prefab.file.constGet(entity.as(EntityUuid), .tag)) |tag| tag.text() else null;
                },
                .root, .entry => {},
            };
            return null;
        }

        /// What `uuid` is called: its tag; for an entity an instance made, its prefab entity's name; for a
        /// prefab's root, the prefab. `null` for an entity with none.
        pub fn findLabel(self: *Self, uuid: EntityUuid) ?[]const u8 {
            if (self.scene.get(uuid, .tag)) |tag| return tag.text();
            if (!is_2d) return null;
            if (instances.isInstanceEntity(&self.scene, &self.resolution, uuid)) return self.findInstanceEntityName(uuid);
            if (self.findPrefabRoot()) |root| if (root.eql(uuid)) return self.findName();
            return null;
        }

        /// An asset an entity is made from: what is dropped from the Assets panel — of the kinds this kind
        /// of scene draws.
        pub const Asset = if (is_2d) union(enum) {
            sprite: engine.renderer2d.sprite.SpriteRef,
            texture: engine.asset.TextureHandle,
            tilemap: TilemapHandle,
            prefab: engine.asset.PrefabHandle,
            font: engine.asset.FontHandle,
        } else union(enum) {
            mesh: engine.asset.MeshHandle,
        };

        /// A new entity made from `asset`, placed by `transform` — relative to `parent`, when it has one —
        /// tagged after `label` and selected (`add`). A texture is a sprite of the whole texture. A tilemap
        /// gets both its components, naming the one map:
        /// a map is usually drawn and collided, and taking the collider off scenery is one click. A prefab
        /// makes an instance, its place its own and everything else the prefab's until overridden; a font,
        /// words to edit. In 3D, a mesh drawn and casting shadows.
        pub fn addAsset(self: *Self, asset: Asset, label: []const u8, transform: Transform, parent: ?EntityUuid) engine.scene.storage.PutError!void {
            var entity: Entity = .{ .transform = transform, .parent = parent };
            if (!is_2d) {
                switch (asset) {
                    .mesh => |mesh| entity.mesh = .{ .mesh = mesh },
                }
                return self.add(entity, label);
            }
            switch (asset) {
                .sprite => |ref| entity.sprite = .{ .source = .{ .atlas_sprite = ref } },
                .texture => |texture| entity.sprite = .{ .source = .{ .texture = texture } },
                .tilemap => |map| {
                    entity.tilemap = .{ .map = map };
                    entity.tilemap_collider = .{ .map = map };
                },
                .prefab => |prefab| entity.prefab = prefab,
                .font => |font| entity.text = .{
                    .font = font,
                    // Four bytes always fit a text's string.
                    .string = @FieldType(engine.renderer2d.text.Text, "string").fromText("Text") catch unreachable,
                },
            }
            try self.add(entity, label);
        }

        pub fn copySelection(self: *Self) (Hierarchy.BuildError || clipboard.WriteError)!void {
            const copied = try self.putSelectionOnClipboard();
            if (copied > 0) self.status.set("copied {d} {s}", .{ copied, Status.pluralize(copied, "entity", "entities") });
        }

        pub fn cutSelection(self: *Self) (Hierarchy.BuildError || clipboard.WriteError)!void {
            if (self.hasPrefabRootSelected()) return self.status.set("the prefab's root is the prefab: it is not cut", .{});
            const cut = try self.putSelectionOnClipboard();
            if (cut == 0) return;
            _ = try self.destroySelection();
            self.status.set("cut {d} {s}", .{ cut, Status.pluralize(cut, "entity", "entities") });
        }

        /// The selection and its descendants, as a scene fragment on the system clipboard: how many.
        fn putSelectionOnClipboard(self: *Self) (Hierarchy.BuildError || clipboard.WriteError)!usize {
            if (self.selection.count() == 0) return 0;
            const copied = try self.collectSelectedWithDescendants();
            defer self.allocator.free(copied);
            if (copied.len == 0) return 0;
            const text = try clipboard.writeFragment(Scene, self.allocator, &self.scene, copied);
            defer self.allocator.free(text);
            self.system_clipboard.setText(text);
            return copied.len;
        }

        pub fn pasteClipboard(self: *Self) TreeError!void {
            // Valid until the next clipboard call, so used before anything else touches it.
            const text = self.system_clipboard.text() orelse return;
            // From the clipboard — perhaps another scene's — so the copies join no collection.
            try self.insertFragment(text, "pasted", .stay_out);
        }

        /// Copies of the selection beside it, without going through — or disturbing — the system clipboard.
        pub fn duplicateSelection(self: *Self) (TreeError || clipboard.WriteError)!void {
            if (self.selection.count() == 0) return;
            const copied = try self.collectSelectedWithDescendants();
            defer self.allocator.free(copied);
            const text = try clipboard.writeFragment(Scene, self.allocator, &self.scene, copied);
            defer self.allocator.free(text);
            try self.insertFragment(text, "duplicated", .join_originals);
        }

        /// Add a fragment's entities as copies, offset beside their originals, and select them.
        ///
        /// A copy's parent copied with it is its copy (`insertCopies`); one left behind is kept, so a child
        /// copied alone lands beside its original under the same parent. One the scene does not hold — the
        /// fragment came from another scene — is dropped, and the copy is a root (`parenting.settleCopies`).
        fn insertFragment(self: *Self, text: []const u8, comptime verb: []const u8, collections: enum { join_originals, stay_out }) !void {
            var diagnostics: engine.scene.storage.Diagnostics = .{};
            const pasted = clipboard.paste(Scene, &self.scene, self.prng.random(), text, &diagnostics) catch |err| {
                self.status.set("cannot paste: {t} {f}", .{ err, diagnostics });
                return;
            };
            defer pasted.deinit(self.allocator);
            const copies = pasted.copies;
            // Each copy after its original in every collection the original is in: a duplicated coin is a
            // coin. An override entry is in none, and its copy joins none.
            if (collections == .join_originals) try self.collections.joinCopies(pasted.originals, copies);
            // A copy of a fitted body is fitted as its original — pasted too, since a fit names an entity of
            // this document only, and another scene's originals are in none.
            try self.authoring.joinCopies(pasted.originals, copies);
            // A copy is tagged as its original, so numbered past it: a tag is one entity's.
            tags.freeCopies(Scene, &self.scene, copies);
            try parenting.settleCopies(Scene, self.allocator, &self.scene, copies, copy_offset);
            // In a prefab, a copy with no parent goes under the root, which a prefab has one of.
            if (self.findPrefabRoot()) |root| for (copies) |uuid| {
                if (!self.scene.has(uuid, .parent) and !self.scene.isOverrideEntry(uuid) and !uuid.eql(root)) try self.scene.set(uuid, .parent, root);
            };
            // The copies' override entries came with their instances, and are not entities to select.
            var entities: std.ArrayList(EntityUuid) = .empty;
            defer entities.deinit(self.allocator);
            for (copies) |uuid| if (!self.scene.isOverrideEntry(uuid)) try entities.append(self.allocator, uuid);
            try self.selection.setMany(self.allocator, entities.items, false);
            self.status.set(verb ++ " {d} entities", .{entities.items.len});
        }

        /// Make `parent` the parent of each of `uuids` — `null`, the world — each kept where it is in the
        /// world (`parenting.reparent`). A parent below one of them is refused, with the reason in the status.
        pub fn reparent(self: *Self, uuids: []const EntityUuid, parent: ?EntityUuid) TreeError!void {
            if (parent) |above| if (try self.refuseInstanceEntity(above, "move anything under")) return;
            for (uuids) |uuid| if (try self.refuseInstanceEntity(uuid, "move")) return;
            // A prefab has one root: nothing moves beside it, and it moves nowhere.
            if (self.findPrefabRoot()) |root| {
                if (parent == null) return self.status.set("a prefab has one root: move it under another of its entities", .{});
                for (uuids) |uuid| if (uuid.eql(root)) return self.status.set("the prefab's root stays its root", .{});
            }
            const moved = parenting.reparent(Scene, self.allocator, &self.scene, uuids, parent) catch |err| switch (err) {
                error.ParentCycle => {
                    self.status.set("cannot parent an entity under itself or its own child", .{});
                    return;
                },
                else => return err,
            };
            if (parent) |above| {
                const tag = if (self.scene.get(above, .tag)) |t| t.text() else "an entity";
                self.status.set("moved {d} under {s}", .{ moved, tag });
            } else self.status.set("moved {d} to the top", .{moved});
        }

        /// Every entity the scene holds — not its override entries, which are not entities.
        pub fn selectAll(self: *Self) std.mem.Allocator.Error!void {
            var entities: std.ArrayList(EntityUuid) = .empty;
            defer entities.deinit(self.allocator);
            for (self.scene.uuids()) |uuid| if (!self.scene.isOverrideEntry(uuid)) try entities.append(self.allocator, uuid);
            try self.selection.setMany(self.allocator, entities.items, false);
        }

        /// Every selected entity and its descendants: a child goes with its parent. Never a prefab's root,
        /// which is the prefab.
        pub fn deleteSelection(self: *Self) Hierarchy.BuildError!void {
            if (self.hasPrefabRootSelected()) return self.status.set("the prefab's root is the prefab: it is not deleted", .{});
            const deleted = try self.destroySelection();
            if (deleted > 0) self.status.set("deleted {d} {s}", .{ deleted, Status.pluralize(deleted, "entity", "entities") });
        }

        /// The selection and its descendants out of the scene, its collections and its fits: how many.
        fn destroySelection(self: *Self) Hierarchy.BuildError!usize {
            const doomed = try self.collectSelectedWithDescendants();
            defer self.allocator.free(doomed);
            for (doomed) |uuid| _ = self.scene.destroy(uuid);
            // Out of every collection too: a list names what the scene has. And fitted to nothing.
            self.collections.removeEntities(doomed);
            self.authoring.removeEntities(doomed);
            self.selection.clear();
            return doomed.len;
        }

        pub fn undo(self: *Self) History.RestoreError!void {
            try self.endStroke();
            try self.history.undo(self.subject());
        }

        pub fn redo(self: *Self) History.RestoreError!void {
            try self.endStroke();
            try self.history.redo(self.subject());
        }

        /// A new collection named `name`, the selection its first members, in order. A name that is no
        /// identifier or another collection's is refused, with the reason in the status.
        pub fn collectSelection(self: *Self, name: []const u8) std.mem.Allocator.Error!void {
            const index = self.collections.add(name) catch |err| switch (err) {
                error.CollectionNameInvalid => return self.status.set("'{s}' cannot name a collection: it is the name of a constant, so letters, digits and _", .{name}),
                error.CollectionNameTaken => return self.status.set("a collection is already named '{s}'", .{name}),
                error.OutOfMemory => |e| return e,
            };
            try self.addSelectionTo(index);
        }

        /// Every selected entity last in collection `index`, those already in it left where they are.
        pub fn addSelectionTo(self: *Self, index: usize) std.mem.Allocator.Error!void {
            for (self.selection.uuids()) |uuid| try self.collections.addMember(index, uuid);
            const members = self.collections.list.items[index].members.items.len;
            self.status.set("collection '{s}' has {d} {s}", .{ self.collections.list.items[index].name.text(), members, Status.pluralize(members, "entity", "entities") });
        }

        /// Every selected entity out of collection `index`.
        pub fn removeSelectionFrom(self: *Self, index: usize) void {
            for (self.selection.uuids()) |uuid| self.collections.removeMember(index, uuid);
        }

        /// Every fitted body refitted to what its entity draws as the scene now has it — a shape or a
        /// sprite, or a mesh (`fitting.refitBodies`, `refitBodies3D`): by the application once a frame,
        /// inside the frame's session and after whatever edited the scene, so a body follows the edit that
        /// changed what it fits in the same undo step.
        pub fn refitBodies(self: *Self, owned: *const engine.AssetSet) void {
            if (is_2d) fitting.refitBodies(&self.scene, &self.resolution, &self.authoring, owned) else fitting.refitBodies3D(&self.scene, &self.authoring, owned);
        }

        /// A history session opened over what the document edits: the scene, its authoring, and a scene's
        /// collections and animators.
        pub fn beginEdit(self: *Self) std.mem.Allocator.Error!void {
            try self.history.begin(self.subject());
        }

        /// The open history session closed: what it changed, one undo step.
        pub fn commitEdit(self: *Self) std.mem.Allocator.Error!void {
            try self.history.commit(self.subject());
        }

        /// What the history diffs and writes back: the scene, its painted maps and its authoring, and a
        /// scene's collections and animators — none for a prefab; in 3D, the scene, its authoring and its
        /// collections.
        fn subject(self: *Self) History.Subject {
            if (!is_2d) return .{ .scene = &self.scene, .authoring = &self.authoring, .collections = &self.collections };
            const is_scene = self.kind == .scene;
            return .{
                .scene = &self.scene,
                .tiles = &self.tile_edits,
                .authoring = &self.authoring,
                .collections = if (is_scene) &self.collections else null,
                .animators = if (is_scene) &self.animator_edits else null,
            };
        }

        pub fn save(self: *Self) std.mem.Allocator.Error!void {
            // An edit still in progress is part of what is saved, and of the save point.
            try self.commitEdit();
            if (is_2d) if (self.isPrefab()) return self.savePrefab();
            // Two entities tagged alike, or one untagged, are a scene the build refuses, and a parent naming
            // nothing or a cycle one a game's load does, so none is written. An empty tag is refused by the
            // save itself, below.
            if (try self.refuseTagConflicts()) return;
            if (engine.scene.findUntagged(Scene, &self.scene)) |uuid| {
                self.status.set("save refused: entity {f} has no tag", .{uuid});
                return;
            }
            if (engine.scene.findUntransformed(Scene, &self.scene)) |uuid| {
                self.status.set("save refused: entity {f} has no transform", .{uuid});
                return;
            }
            var placed = Hierarchy.build(self.allocator, &self.scene, .fail) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                error.ParentUnknown, error.ParentCycle => {
                    self.status.set("save refused: {t}", .{err});
                    return;
                },
            };
            placed.deinit();
            // What else a 3D scene's load refuses: a starting camera that is none, two suns, a stretched turn.
            var culprit: ?EntityUuid = null;
            if (!is_2d) engine.scene3d.check(self.allocator, &self.scene, &culprit) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => {
                    if (culprit) |uuid| {
                        self.status.set("save refused: '{s}': {t}", .{ self.findLabel(uuid) orelse "(untagged)", err });
                    } else self.status.set("save refused: {t}", .{err});
                    return;
                },
            };
            var out: std.Io.Writer.Allocating = .init(self.allocator);
            defer out.deinit();
            var diagnostics: engine.scene.storage.Diagnostics = .{};
            self.scene.save(&out.writer, &diagnostics) catch |err| switch (err) {
                // Written into memory: a write that fails is out of memory.
                error.WriteFailed => return error.OutOfMemory,
                else => {
                    self.status.set("save failed: {t} {f}", .{ err, diagnostics });
                    return;
                },
            };
            utils.file.writeAtomically(self.io, self.scene_path, out.written()) catch |err| {
                self.status.set("save failed: {t}", .{err});
                return;
            };
            // The collections after the scene: a crash between the two leaves a list naming what the saved
            // scene may lack, which the build names and the next open drops.
            if (!try self.saveCollections()) return;
            if (!try self.saveAuthoring()) return;
            if (!is_2d) {
                self.history.markSaved();
                self.status.set("saved {d} {s}", .{ self.scene.count(), Status.pluralize(self.scene.count(), "entity", "entities") });
                return;
            }
            // Every painted map to its source, which the next build turns into the artifact the game ships.
            var maps_saved: usize = 0;
            for (self.tile_edits.maps.values()) |held| {
                const map = held orelse continue;
                if (!map.isModified()) continue;
                var map_out: std.Io.Writer.Allocating = .init(self.allocator);
                defer map_out.deinit();
                map.current().write(&map_out.writer) catch return error.OutOfMemory;
                utils.file.writeAtomically(self.io, map.source_path, map_out.written()) catch |err| {
                    self.status.set("save failed: {s}: {t}", .{ map.source_path, err });
                    return;
                };
                map.markSaved();
                maps_saved += 1;
            }
            // And every edited animator to its source, as a map is.
            var animators_saved: usize = 0;
            for (self.animator_edits.animators.values()) |held| {
                const edited_animator = held orelse continue;
                if (!edited_animator.isModified()) continue;
                var animator_out: std.Io.Writer.Allocating = .init(self.allocator);
                defer animator_out.deinit();
                var animator_diagnostics: engine.scene.storage.Diagnostics = .{};
                engine.scene2d.saveAnimator(edited_animator.animator, &animator_out.writer, &animator_diagnostics) catch |err| switch (err) {
                    error.WriteFailed => return error.OutOfMemory,
                    else => {
                        self.status.set("save failed: {s}: {t} {f}", .{ edited_animator.source_path, err, animator_diagnostics });
                        return;
                    },
                };
                utils.file.writeAtomically(self.io, edited_animator.source_path, animator_out.written()) catch |err| {
                    self.status.set("save failed: {s}: {t}", .{ edited_animator.source_path, err });
                    return;
                };
                edited_animator.markSaved();
                animators_saved += 1;
            }
            self.history.markSaved();
            self.status.set("saved {d} {s}, {d} {s} and {d} {s}", .{ self.scene.count(), Status.pluralize(self.scene.count(), "entity", "entities"), maps_saved, Status.pluralize(maps_saved, "tilemap", "tilemaps"), animators_saved, Status.pluralize(animators_saved, "animator", "animators") });
        }

        /// A prefab document's entities to its file, by a prefab's rules (`writePrefab`). A root alone is a
        /// prefab, as File → New prefab makes one.
        fn savePrefab(self: *Self) !void {
            if (!try self.writePrefab(self.scene_path, &self.scene)) return;
            if (!try self.saveAuthoring()) return;
            self.history.markSaved();
            self.status.set("saved {s}", .{self.findName()});
        }

        /// Where in which prefab an override can be applied: what defines the entity at that level.
        pub const ApplyTarget = struct {
            prefab: engine.asset.PrefabHandle,
            place: union(enum) {
                /// The prefab's root: what an instance's own components override.
                root,
                /// An entity of the prefab: what makes the entity.
                entity: PrefabEntityUuid,
                /// An override entry of the prefab, over an entity of one of its nested instances.
                entry: engine.scene2d.OverrideEntry,
            },
        };

        pub const ApplyTargets = engine.utils.BoundedArray(ApplyTarget, engine.scene2d.OverrideEntry.max_depth + 1);

        /// Every prefab `uuid`'s values come from, outermost first, with where in each an override of it would
        /// go: an instance's own prefab's root; for an entity under an instance, an override entry in each
        /// prefab on its way down that nests the next, then its prefab entity in the prefab that has it — and,
        /// for an entity that is itself a nested instance, that prefab's root. Empty for an entity no prefab
        /// gave values to, and cut short at a prefab that cannot be had.
        pub fn findApplyTargets(self: *Self, uuid: EntityUuid) ApplyTargets {
            var targets: ApplyTargets = .{};
            const origin = self.resolution.origins.get(uuid) orelse return targets;
            var handle = (self.scene.constGet(origin.instance, .prefab) orelse return targets).*;
            const path = origin.path.constSlice();
            if (path.len == 0) {
                targets.append(.{ .prefab = handle, .place = .root }) catch {};
                return targets;
            }
            for (path, 0..) |entity, depth| {
                const prefab = self.prefabs.get(handle) catch return targets;
                const key = entity.as(EntityUuid);
                if (depth == path.len - 1) {
                    targets.append(.{ .prefab = handle, .place = .{ .entity = entity } }) catch return targets;
                    if (prefab.file.constGet(key, .prefab)) |inner| targets.append(.{ .prefab = inner.*, .place = .root }) catch {};
                    return targets;
                }
                const below = engine.scene2d.OverrideEntry.Path.fromSlice(path[depth + 1 ..]) catch return targets;
                targets.append(.{ .prefab = handle, .place = .{ .entry = .{ .instance = key, .path = below } } }) catch return targets;
                handle = (prefab.file.constGet(key, .prefab) orelse return targets).*;
            }
            return targets;
        }

        /// `uuid`'s own `component` written into the prefab `target` names, where it defines the entity, and
        /// the override dropped, now equal to what it inherits: everything made from that prefab that does not
        /// override `component` follows, with no build (`SourceAssets` serves the file). The file keeps its
        /// uuids and every other component, so its diff is this one. Dropping the override is a scene edit,
        /// one undo step; the file is not the history's, so an undo brings the override back and the prefab
        /// keeps what was applied. A prefab that cannot be read or written is a sentence in the status line,
        /// and nothing changes.
        pub fn applyToPrefab(self: *Self, uuid: EntityUuid, comptime component: Scene.Component, target: ApplyTarget) (engine.scene.storage.PutError || engine.scene.storage.ReplaceError)!void {
            const own = instances.findOwn(&self.scene, &self.resolution, uuid) orelse return;
            const value = (self.scene.get(own, component) orelse return).*;
            const entry = RegistryIndex.find(RegistryIndex.Prefab, self.registry_index.prefabs, target.prefab) orelse {
                self.status.set("cannot apply: the registry has no prefab {f}", .{target.prefab});
                return;
            };
            const path = try self.registry_index.makeSourcePath(self.allocator, entry.source_path);
            defer self.allocator.free(path);
            var file = readScene(self.allocator, self.io, path) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => {
                    self.status.set("cannot apply to {s}: {t}", .{ entry.name, err });
                    return;
                },
            };
            defer file.deinit();
            const root = engine.scene2d.checkPrefab(self.allocator, &file) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => {
                    self.status.set("cannot apply to {s}: {t}", .{ entry.name, err });
                    return;
                },
            };
            switch (target.place) {
                .root => try file.set(root, component, value),
                .entity => |entity| {
                    const key = entity.as(EntityUuid);
                    if (!file.contains(key)) {
                        self.status.set("cannot apply to {s}: it no longer has this entity", .{entry.name});
                        return;
                    }
                    try file.set(key, component, value);
                },
                .entry => |overridden| {
                    const existing = findEntry(&file, overridden);
                    if (existing) |found| try file.set(found, component, value) else {
                        var made: Entity = .{ .override_entry = overridden };
                        @field(made, @tagName(component)) = value;
                        _ = try file.create(self.prng.random(), made);
                    }
                },
            }
            if (!try self.writePrefab(path, &file)) return;
            self.prefabs.forget(target.prefab);
            instances.revert(&self.scene, &self.resolution, &.{uuid}, component);

            if (target.place != .root) return self.status.set("applied {t} to {s}", .{ component, entry.name });
            var following: usize = 0;
            var keeping: usize = 0;
            var others = engine.scene2d.findInstances(&self.scene, target.prefab);
            while (others.next()) |other| {
                if (other.eql(uuid)) continue;
                if (self.scene.has(other, component)) keeping += 1 else following += 1;
            }
            self.status.set("applied {t} to {s}: {d} other {s}, {d} {s}", .{ component, entry.name, following, Status.pluralize(following, "instance follows", "instances follow"), keeping, Status.pluralize(keeping, "keeps its own", "keep their own") });
        }

        /// `file`'s override entry over the same entity as `overridden`, if it has one.
        fn findEntry(file: *const Scene, overridden: engine.scene2d.OverrideEntry) ?EntityUuid {
            var entries = file.constQuery(&.{.override_entry});
            while (entries.next()) |entry| {
                const named = entry.override_entry.*;
                if (named.instance.eql(overridden.instance) and isSamePath(named.path.constSlice(), overridden.path.constSlice())) return entry.uuid;
            }
            return null;
        }

        fn isSamePath(a: []const PrefabEntityUuid, b: []const PrefabEntityUuid) bool {
            if (a.len != b.len) return false;
            for (a, b) |left, right| if (!left.eql(right)) return false;
            return true;
        }

        /// `file`, a prefab's entities, written to `path` — checked first by the rules a prefab's load
        /// applies (`engine.scene2d.parsePrefab`), so nothing a load would refuse is written. Whether it was; the
        /// reason it was not is in the status line.
        fn writePrefab(self: *Self, path: []const u8, file: *const Scene) !bool {
            var out: std.Io.Writer.Allocating = .init(self.allocator);
            defer out.deinit();
            var diagnostics: engine.scene.storage.Diagnostics = .{};
            file.save(&out.writer, &diagnostics) catch |err| switch (err) {
                // Written into memory: a write that fails is out of memory.
                error.WriteFailed => return error.OutOfMemory,
                else => {
                    self.status.set("cannot write {s}: {t} {f}", .{ std.fs.path.basename(path), err, diagnostics });
                    return false;
                },
            };
            var checked = engine.scene2d.parsePrefab(self.allocator, out.written(), null) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => {
                    self.status.set("cannot write {s}: {t}", .{ std.fs.path.basename(path), err });
                    return false;
                },
            };
            checked.deinit();
            utils.file.writeAtomically(self.io, path, out.written()) catch |err| {
                self.status.set("cannot write {s}: {t}", .{ std.fs.path.basename(path), err });
                return false;
            };
            return true;
        }

        /// Whether the scene has tags two entities share, saying which in the status line and the log.
        fn refuseTagConflicts(self: *Self) !bool {
            var arena: std.heap.ArenaAllocator = .init(self.allocator);
            defer arena.deinit();
            const conflicts = try engine.scene.findTagConflicts(Scene, arena.allocator(), &self.scene);
            if (conflicts.len == 0) return false;
            for (conflicts) |conflict| {
                var entities: std.Io.Writer.Allocating = .init(arena.allocator());
                for (conflict.entities) |uuid| entities.writer.print(" {f}", .{uuid}) catch return error.OutOfMemory;
                log.warn("'{s}' is the tag of {d} entities:{s}", .{ conflict.tag, conflict.entities.len, entities.written() });
            }
            const first = conflicts[0];
            self.status.set("save refused: '{s}' is the tag of {d} entities{s}", .{
                first.tag,
                first.entities.len,
                if (conflicts.len > 1) ", and other tags are shared (see the log)" else "",
            });
            return true;
        }

        pub fn revert(self: *Self) std.mem.Allocator.Error!void {
            var reloaded = readScene(self.allocator, self.io, self.scene_path) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => {
                    self.status.set("revert failed: {t}", .{err});
                    return;
                },
            };
            const collections = if (!self.isPrefab()) readCollections(self.allocator, self.io, self.registry_index, self.scene_path, &reloaded) catch |err| {
                reloaded.deinit();
                return err;
            } else Collections.init(self.allocator);
            const authoring = readAuthoring(self.allocator, self.io, self.scene_path) catch |err| {
                var held = collections;
                held.deinit();
                reloaded.deinit();
                return err;
            };
            self.scene.deinit();
            self.scene = reloaded;
            self.collections.deinit();
            self.collections = collections;
            self.authoring.deinit();
            self.authoring = authoring;
            if (is_2d) {
                // The painted maps back to their sources, too: a revert is of everything unsaved.
                try self.endStroke();
                for (self.tile_edits.maps.keys()) |handle| try self.seedTiles(handle);
                // And the animators.
                for (self.animator_edits.animators.keys()) |handle| try self.seedAnimator(handle);
            }
            // A scene reloaded from disk starts a history of its own: undoing into the discarded edits would
            // apply them to a scene they were not made against.
            self.history.reset();
            self.status.set("reverted to {s}", .{std.fs.path.basename(self.scene_path)});
        }

        /// Edit the scene at `path` instead: what was being edited is dropped, unsaved or not — asking first
        /// is the caller's — with its history and selection, which were about it. The painted maps and the
        /// edited animators stay, being theirs and not the scene's. A file that cannot be read or parsed leaves everything as it was,
        /// the reason in the status line.
        pub fn open(self: *Self, path: []const u8) ViewError!void {
            try self.endStroke();
            const opened, const owned, const collections, const authoring = read: {
                var scene = readScene(self.allocator, self.io, path) catch |err| switch (err) {
                    error.OutOfMemory => |e| return e,
                    else => {
                        self.status.set("cannot open {s}: {t}", .{ std.fs.path.basename(path), err });
                        return;
                    },
                };
                errdefer scene.deinit();
                var collections = try readCollections(self.allocator, self.io, self.registry_index, path, &scene);
                errdefer collections.deinit();
                var authoring = try readAuthoring(self.allocator, self.io, path);
                errdefer authoring.deinit();
                break :read .{ scene, try self.allocator.dupeSentinel(u8, path, 0), collections, authoring };
            };
            // From here the document owns all four.
            self.scene.deinit();
            self.scene = opened;
            self.collections.deinit();
            self.collections = collections;
            self.authoring.deinit();
            self.authoring = authoring;
            self.allocator.free(self.scene_path);
            self.scene_path = owned;
            self.selection.clear();
            self.history.reset();
            try self.refreshView();
            self.status.set("opened {s}", .{std.fs.path.basename(self.scene_path)});
        }

        /// Read each tilemap's source the first time the scene names it: what is shown, painted, played and
        /// saved is then the committed file, whatever the last build made of it (`TileEdits.assets`).
        pub fn seedTilemaps(self: *Self) std.mem.Allocator.Error!void {
            try self.seedMapsOf(.tilemap);
            try self.seedMapsOf(.tilemap_collider);
        }

        /// The maps named by every `component` in the scene as drawn — a drawn tilemap's, or a colliding one's,
        /// an instance's from its prefab included.
        fn seedMapsOf(self: *Self, comptime component: Scene.Component) !void {
            var maps = self.resolved.constQuery(&.{component});
            while (maps.next()) |item| {
                const map = @field(item, @tagName(component)).map;
                if (!self.tile_edits.isKnown(map)) try self.seedTiles(map);
            }
        }

        /// Read `handle`'s source into `tile_edits`. A map whose source cannot be read is drawn from its
        /// artifact and cannot be painted, with a warning saying why; out of memory, it is read next time.
        fn seedTiles(self: *Self, handle: TilemapHandle) !void {
            self.readTiles(handle) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => {
                    log.warn("tilemap {f}: cannot read its source ({t}); it is drawn as built and cannot be painted", .{ handle, err });
                    try self.tile_edits.markUnreadable(handle);
                },
            };
        }

        fn readTiles(self: *Self, handle: TilemapHandle) (std.Io.Dir.ReadFileAllocError || engine.asset.Tilemap.ParseError || error{AssetUnregistered})!void {
            const entry = RegistryIndex.find(RegistryIndex.Tilemap, self.registry_index.tilemaps, handle) orelse return error.AssetUnregistered;
            const path = try self.registry_index.makeSourcePath(self.allocator, entry.source_path);
            defer self.allocator.free(path);
            const bytes = try std.Io.Dir.cwd().readFileAlloc(self.io, path, self.allocator, .limited(asset_module.max_source_bytes));
            defer self.allocator.free(bytes);
            try self.tile_edits.seed(handle, path, bytes);
        }

        /// Read each animator's source the first time a scene's sprite is drawn by it: what is shown, edited,
        /// played and saved is then the committed file (`AnimatorEdits.assets`). Before a frame's history
        /// session begins, so an edit to one is never the session that read it. A prefab's document edits none.
        pub fn seedAnimators(self: *Self) std.mem.Allocator.Error!void {
            if (self.kind != .scene) return;
            var animated = self.resolved.constQuery(&.{.animation});
            while (animated.next()) |item| {
                if (!self.animator_edits.isKnown(item.animation.animator)) try self.seedAnimator(item.animation.animator);
            }
        }

        /// Read `handle`'s source into `animator_edits`. One whose source cannot be read is drawn from what the
        /// assets serve and cannot be edited, with a warning saying why; out of memory, it is read next time.
        fn seedAnimator(self: *Self, handle: engine.asset.AnimatorHandle) !void {
            self.readAnimator(handle) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => {
                    log.warn("animator {f}: cannot read its source ({t}); it is drawn as built and cannot be edited", .{ handle, err });
                    try self.animator_edits.markUnreadable(handle);
                },
            };
        }

        fn readAnimator(self: *Self, handle: engine.asset.AnimatorHandle) (std.Io.Dir.ReadFileAllocError || engine.scene2d.AnimatorParseError || error{AssetUnregistered})!void {
            const entry = RegistryIndex.find(RegistryIndex.Animator, self.registry_index.animators, handle) orelse return error.AssetUnregistered;
            const path = try self.registry_index.makeSourcePath(self.allocator, entry.source_path);
            defer self.allocator.free(path);
            const bytes = try std.Io.Dir.cwd().readFileAlloc(self.io, path, self.allocator, .limited(asset_module.max_source_bytes));
            defer self.allocator.free(bytes);
            try self.animator_edits.seed(handle, path, bytes);
        }

        /// A brush stroke on `map` begins: a press. Press to release is one undo step (`endStroke`).
        pub fn beginStroke(self: *Self, map: TilemapHandle) std.mem.Allocator.Error!void {
            if (self.stroke != null) return;
            const edited = self.tile_edits.get(map) orelse return;
            self.stroke = .{ .map = map, .before = try self.allocator.dupe(u16, edited.cells) };
        }

        /// Paint cell `(x, y)` of the stroke's map with `value` — 0 erases. Nothing without a stroke.
        pub fn paint(self: *Self, x: u32, y: u32, value: u16) void {
            const stroke = self.stroke orelse return;
            _ = self.tile_edits.paint(stroke.map, x, y, value);
        }

        /// The stroke under way is over: what it painted joins the open session as one change.
        pub fn endStroke(self: *Self) std.mem.Allocator.Error!void {
            if (!is_2d) return;
            const stroke = self.stroke orelse return;
            self.stroke = null;
            defer self.allocator.free(stroke.before);
            const map = self.tile_edits.get(stroke.map) orelse return;
            if (std.mem.eql(u16, stroke.before, map.cells)) return;
            try self.history.recordTiles(stroke.map, stroke.before, map.cells);
        }

        /// The collections of the scene at `scene_path`, read from the file its registry entry names: none for
        /// a scene with no such file or not registered, and none, with a warning, for a file that cannot be
        /// read. What the file holds that the scene lacks is dropped, with a warning, so the next save writes
        /// lists the build accepts.
        fn readCollections(allocator: std.mem.Allocator, io: std.Io, registry_index: *const RegistryIndex, scene_path: []const u8, scene: *const Scene) !Collections {
            const entry = (try registry_index.findBySource(RegistryIndex.Scene, allocator, registry_index.scenes, scene_path)) orelse return .init(allocator);
            const relative = entry.collections orelse return .init(allocator);
            const path = try registry_index.makeSourcePath(allocator, relative);
            defer allocator.free(path);
            const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(asset_module.max_source_bytes)) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => {
                    log.warn("{s}: cannot read the scene's collections ({t}); it has none until they are saved", .{ path, err });
                    return .init(allocator);
                },
            };
            defer allocator.free(bytes);
            var arena: std.heap.ArenaAllocator = .init(allocator);
            defer arena.deinit();
            const file = asset_module.Collections.parse(arena.allocator(), bytes) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => {
                    log.warn("{s}: {t}; the scene has no collections until they are saved", .{ path, err });
                    return .init(allocator);
                },
            };
            var collections = try Collections.fromFile(allocator, file);
            const dropped = collections.dropMissing(Scene, scene);
            if (dropped > 0) log.warn("{s}: {d} listed entities are not in the scene, and are dropped", .{ path, dropped });
            return collections;
        }

        /// The scene's collections to their file — beside the scene, `<stem>.collections.json`, the first
        /// time, recorded in its registry entry. Nothing to write for a scene with none and no file. Whether
        /// the save may go on; the reason in the status when not.
        fn saveCollections(self: *Self) !bool {
            const entry = (try self.registry_index.findBySource(RegistryIndex.Scene, self.allocator, self.registry_index.scenes, self.scene_path)) orelse {
                if (self.collections.list.items.len > 0) self.status.set("the scene is not registered, so its collections are not saved", .{});
                return self.collections.list.items.len == 0;
            };
            if (entry.collections == null and self.collections.list.items.len == 0) return true;
            var relative_buffer: [512]u8 = undefined;
            const relative = entry.collections orelse findCollectionsPath(&relative_buffer, entry.source_path) orelse {
                self.status.set("save failed: the collections' file name for {s} is too long", .{entry.source_path});
                return false;
            };
            const path = try self.registry_index.makeSourcePath(self.allocator, relative);
            defer self.allocator.free(path);
            var out: std.Io.Writer.Allocating = .init(self.allocator);
            defer out.deinit();
            // Written into memory: a write that fails is out of memory.
            self.collections.write(&out.writer) catch return error.OutOfMemory;
            utils.file.writeAtomically(self.io, path, out.written()) catch |err| {
                self.status.set("save failed: {s}: {t}", .{ relative, err });
                return false;
            };
            if (entry.collections == null) {
                return registering.setSceneCollections(self.allocator, self.io, self.status, self.registry_path, entry.name, relative);
            }
            return true;
        }

        /// Where a scene's collections file goes, beside it: `scenes/level.json` → `scenes/level.collections.json`.
        fn findCollectionsPath(buffer: []u8, scene_source: []const u8) ?[]const u8 {
            const stem = if (std.mem.endsWith(u8, scene_source, ".json")) scene_source[0 .. scene_source.len - ".json".len] else scene_source;
            return std.fmt.bufPrint(buffer, "{s}.collections.json", .{stem}) catch null;
        }

        /// What the editor kept of how the scene or prefab at `scene_path` is authored, from the file beside
        /// it (`findAuthoringPath`): nothing for one with no such file, and nothing, with a warning, for a file
        /// that cannot be read or parsed — which the next save then writes over.
        fn readAuthoring(allocator: std.mem.Allocator, io: std.Io, scene_path: []const u8) !Authoring {
            const path = try findAuthoringPath(allocator, scene_path);
            defer allocator.free(path);
            const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(asset_module.max_source_bytes)) catch |err| switch (err) {
                error.FileNotFound => return .init(allocator),
                error.OutOfMemory => |e| return e,
                else => {
                    log.warn("{s}: cannot read it ({t}); nothing is fitted until it is saved", .{ path, err });
                    return .init(allocator);
                },
            };
            defer allocator.free(bytes);
            return Authoring.parse(allocator, bytes) catch |err| switch (err) {
                error.OutOfMemory => |e| e,
                else => {
                    log.warn("{s}: {t}; nothing is fitted until it is saved", .{ path, err });
                    return .init(allocator);
                },
            };
        }

        /// The authoring to its file beside the scene or prefab: written while it holds anything, or once it
        /// has a file, and never made empty. Whether the save may go on; the reason in the status when not.
        fn saveAuthoring(self: *Self) !bool {
            const path = try findAuthoringPath(self.allocator, self.scene_path);
            defer self.allocator.free(path);
            if (self.authoring.isEmpty()) {
                std.Io.Dir.cwd().access(self.io, path, .{}) catch return true;
            }
            var out: std.Io.Writer.Allocating = .init(self.allocator);
            defer out.deinit();
            // Written into memory: a write that fails is out of memory.
            self.authoring.write(&out.writer) catch return error.OutOfMemory;
            utils.file.writeAtomically(self.io, path, out.written()) catch |err| {
                self.status.set("save failed: {s}: {t}", .{ std.fs.path.basename(path), err });
                return false;
            };
            return true;
        }

        /// Where a scene's or prefab's authoring file goes, beside it: `scenes/level.json` →
        /// `scenes/level.editor.json`. Owned by `allocator`.
        fn findAuthoringPath(allocator: std.mem.Allocator, scene_path: []const u8) ![]u8 {
            const stem = if (std.mem.endsWith(u8, scene_path, ".json")) scene_path[0 .. scene_path.len - ".json".len] else scene_path;
            return std.fmt.allocPrint(allocator, "{s}.editor.json", .{stem});
        }

        /// The scene *source* file, not its built artifact: the editor edits what is committed, and the next
        /// `zig build` turns it into the artifact the game loads.
        fn readScene(allocator: std.mem.Allocator, io: std.Io, path: []const u8) !Scene {
            const bytes = try std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(asset_module.max_source_bytes));
            defer allocator.free(bytes);
            var diagnostics: engine.scene.storage.Diagnostics = .{};
            return Scene.parse(allocator, bytes, &diagnostics) catch |err| {
                if (err != error.OutOfMemory) log.warn("{s}: {t} {f}", .{ path, err, diagnostics });
                return err;
            };
        }
    };
}

const Document2D = Document(.scene2d);

/// A document opened on `first`, a stroke under way on a map, and `second` opened over it, all
/// through `allocator`.
fn openTwice(allocator: std.mem.Allocator, first: []const u8, second: []const u8) !void {
    var status: Status = .{};
    var registry_index: RegistryIndex = .empty(allocator);
    defer registry_index.deinit();
    var document: Document2D = undefined;
    try document.init(allocator, std.testing.io, undefined, undefined, &registry_index, "registry.json", &status, first, .scene);
    defer document.deinit();
    const map = TileEdits.testing.handle;
    try document.tile_edits.seed(map, "/nowhere/ground.json", TileEdits.testing.source);
    try document.beginStroke(map);
    document.paint(1, 0, 1);
    try document.open(second);
    // A scene that cannot be read is said in the status line and the old one kept: under a failed
    // allocation, that is this run's failure.
    if (!std.mem.eql(u8, document.scene_path, second)) return error.OutOfMemory;
}

test "a document that cannot be opened, or open another scene, frees what it holds, once" {
    // Every allocation made to fail in turn, through `init` and `open`: freeing the scene or its path
    // twice, or leaking the path read while a stroke cannot be ended, fails here.
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var scene = Scene2D.init(std.testing.allocator);
    defer scene.deinit();
    try scene.put(.fromInt(0x00000000_0000_4000_8000_000000000001), .{ .tag = try .fromText("crate"), .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } } });
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try scene.save(&out.writer, null);
    for ([_][]const u8{ "first.json", "second.json" }) |name| try tmp.dir.writeFile(std.testing.io, .{ .sub_path = name, .data = out.written() });
    const first = try std.fs.path.join(std.testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path, "first.json" });
    defer std.testing.allocator.free(first);
    const second = try std.fs.path.join(std.testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path, "second.json" });
    defer std.testing.allocator.free(second);
    // Not `checkAllAllocationFailures`: a list's growth is a remap in place or a new allocation as the
    // backing allocator finds room, so the count of allocations differs by one between runs.
    var unlimited = std.testing.FailingAllocator.init(std.testing.allocator, .{});
    try openTwice(unlimited.allocator(), first, second);
    for (0..unlimited.alloc_index + 1) |fail_index| {
        var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = fail_index });
        if (openTwice(failing.allocator(), first, second)) |_| {
            try std.testing.expect(!failing.has_induced_failure);
        } else |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            try std.testing.expectEqual(failing.allocated_bytes, failing.freed_bytes);
        }
    }
}

test "a 3D scene is refused by name, and the scene open stays as it was" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var scene = Scene2D.init(std.testing.allocator);
    defer scene.deinit();
    try scene.put(.fromInt(0x00000000_0000_4000_8000_000000000001), .{ .tag = try .fromText("crate"), .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } } });
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try scene.save(&out.writer, null);
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "flat.json", .data = out.written() });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "deep.json", .data =
        \\{"format":"egg9.scene3d","version":2,"entities":[]}
    });
    const flat = try std.fs.path.join(std.testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path, "flat.json" });
    defer std.testing.allocator.free(flat);
    const deep = try std.fs.path.join(std.testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path, "deep.json" });
    defer std.testing.allocator.free(deep);

    var status: Status = .{};
    var registry_index: RegistryIndex = .empty(std.testing.allocator);
    defer registry_index.deinit();
    var document: Document2D = undefined;
    try document.init(std.testing.allocator, std.testing.io, undefined, undefined, &registry_index, "registry.json", &status, flat, .scene);
    defer document.deinit();
    {
        const level = std.testing.log_level;
        std.testing.log_level = .err;
        defer std.testing.log_level = level;
        try document.open(deep);
    }
    try std.testing.expectEqualStrings(flat, document.scene_path);
    try std.testing.expectEqual(@as(usize, 1), document.scene.count());
    try std.testing.expect(std.mem.indexOf(u8, status.message.text(), "SceneOfAnotherKind") != null);
}

/// The editor's scenes and prefabs served from their source files, for the fixtures below.
const SourceAssets = @import("../assets/SourceAssets.zig");

/// A project in a temporary directory: a registry naming one prefab, `lamp.json` — a light and a
/// shape — and a scene of three of its instances, the first and third overriding its light. Served
/// as the editor serves them (`SourceAssets`), so a test goes through the files.
const PrefabFixture = struct {
    tmp: std.testing.TmpDir,
    directory: []u8,
    prefab_path: []u8,
    registry_index: RegistryIndex,
    sources: SourceAssets,
    status: Status,
    document: Document2D,

    const prefab: engine.asset.PrefabHandle = .fromInt(0x00000000_0000_4000_8000_0000000000c1);
    const root_key: EntityUuid = .fromInt(0x00000000_0000_4000_8000_0000000000d1);
    const inner = @import("../assets/assets_overlay.zig").fake(struct {});

    fn init(self: *PrefabFixture, prefab_file: *const Scene2D) !void {
        const allocator = std.testing.allocator;
        const io = std.testing.io;
        self.tmp = std.testing.tmpDir(.{});
        errdefer self.tmp.cleanup();
        self.directory = try std.fs.path.join(allocator, &.{ ".zig-cache", "tmp", &self.tmp.sub_path });
        errdefer allocator.free(self.directory);
        self.prefab_path = try std.fs.path.join(allocator, &.{ self.directory, "lamp.json" });
        errdefer allocator.free(self.prefab_path);
        try writeTestScene(self.tmp.dir, "lamp.json", prefab_file);
        var scene: Scene2D = .init(allocator);
        defer scene.deinit();
        for ([_]u8{ 1, 2, 3 }, [_]?f32{ 3, null, 5 }) |n, intensity| {
            var tag: [8]u8 = undefined;
            try scene.put(testUuid(n), .{
                .tag = try .fromText(try std.fmt.bufPrint(&tag, "lamp_{d}", .{n})),
                .transform = .{ .position = .{ .x = @floatFromInt(n), .y = 0, .z = 0 } },
                .prefab = prefab,
                .light = if (intensity) |value| .{ .intensity = value } else null,
            });
        }
        try writeTestScene(self.tmp.dir, "level.json", &scene);
        self.registry_index = try .parse(allocator, self.directory,
            \\[{"name": "lamp", "uuid": "00000000-0000-4000-8000-0000000000c1", "source_path": "lamp.json", "metadata": {"prefab": {}}}]
        );
        errdefer self.registry_index.deinit();
        self.sources = .init(allocator, io, .{ .ctx = undefined, .vtab = &inner }, &self.registry_index);
        errdefer self.sources.deinit();
        self.status = .{};
        const level = try std.fs.path.join(allocator, &.{ self.directory, "level.json" });
        defer allocator.free(level);
        try self.document.init(allocator, io, undefined, self.sources.assets(), &self.registry_index, "registry.json", &self.status, level, .scene);
    }

    fn deinit(self: *PrefabFixture) void {
        self.document.deinit();
        self.sources.deinit();
        self.registry_index.deinit();
        std.testing.allocator.free(self.prefab_path);
        std.testing.allocator.free(self.directory);
        self.tmp.cleanup();
    }

    /// A document of the prefab's own file, as Edit prefab opens it.
    fn openPrefab(self: *PrefabFixture, document: *Document2D) !void {
        try document.init(std.testing.allocator, std.testing.io, undefined, self.sources.assets(), &self.registry_index, "registry.json", &self.status, self.prefab_path, .{ .prefab = prefab });
    }

    /// The prefab file's bytes as they are on disk now.
    fn readPrefabBytes(self: *const PrefabFixture) ![]u8 {
        return std.Io.Dir.cwd().readFileAlloc(std.testing.io, self.prefab_path, std.testing.allocator, .unlimited);
    }

    /// The prefab file as it is on disk now.
    fn readPrefab(self: *const PrefabFixture) !Scene2D {
        return Document2D.readScene(std.testing.allocator, std.testing.io, self.prefab_path);
    }

    /// The lamp: a light of intensity 1 and a shape.
    fn lamp() !Scene2D {
        var file: Scene2D = .init(std.testing.allocator);
        errdefer file.deinit();
        try file.put(root_key, .{ .light = .{ .intensity = 1 }, .shape = .{} });
        return file;
    }
};

fn writeTestScene(dir: std.Io.Dir, name: []const u8, scene: *const Scene2D) !void {
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try scene.save(&out.writer, null);
    try dir.writeFile(std.testing.io, .{ .sub_path = name, .data = out.written() });
}

fn testUuid(n: u8) EntityUuid {
    return .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

test "a component applied to its prefab is written there, and every instance but one overriding it follows" {
    var lamp = try PrefabFixture.lamp();
    defer lamp.deinit();
    var fixture: PrefabFixture = undefined;
    try fixture.init(&lamp);
    defer fixture.deinit();
    const document = &fixture.document;

    try document.beginEdit();
    try document.applyToPrefab(testUuid(1), .light, .{ .prefab = PrefabFixture.prefab, .place = .root });
    try document.commitEdit();

    // The file: the applied light, the shape as it was, the same uuid.
    {
        var file = try fixture.readPrefab();
        defer file.deinit();
        try std.testing.expectEqual(1, file.count());
        try std.testing.expect(file.uuids()[0].eql(PrefabFixture.root_key));
        try std.testing.expectEqual(@as(f32, 3), file.get(PrefabFixture.root_key, .light).?.intensity);
        try std.testing.expect(file.has(PrefabFixture.root_key, .shape));
    }
    // The override gone, now what it inherits; the instance that had none follows; the one with its own
    // keeps it.
    try std.testing.expect(!document.scene.has(testUuid(1), .light));
    try document.refreshView();
    try std.testing.expectEqual(@as(f32, 3), document.resolved.get(testUuid(1), .light).?.intensity);
    try std.testing.expectEqual(@as(f32, 3), document.resolved.get(testUuid(2), .light).?.intensity);
    try std.testing.expectEqual(@as(f32, 5), document.resolved.get(testUuid(3), .light).?.intensity);
    try std.testing.expect(std.mem.find(u8, fixture.status.message.text(), "1 other instance follows, 1 keeps its own") != null);

    // Undo brings the override back; the file keeps what was applied.
    try document.undo();
    try std.testing.expectEqual(@as(f32, 3), document.scene.get(testUuid(1), .light).?.intensity);
    var file = try fixture.readPrefab();
    defer file.deinit();
    try std.testing.expectEqual(@as(f32, 3), file.get(PrefabFixture.root_key, .light).?.intensity);
}

test "a prefab file that breaks a prefab's rules is not applied to, and nothing changes" {
    var two = try PrefabFixture.lamp();
    defer two.deinit();
    try two.put(testUuid(9), .{ .shape = .{} });
    var fixture: PrefabFixture = undefined;
    {
        // Two roots: its instance is resolved as its own components, with a warning.
        const log_level = std.testing.log_level;
        std.testing.log_level = .err;
        defer std.testing.log_level = log_level;
        try fixture.init(&two);
    }
    defer fixture.deinit();
    const before = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, fixture.prefab_path, std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(before);

    try fixture.document.applyToPrefab(testUuid(1), .light, .{ .prefab = PrefabFixture.prefab, .place = .root });
    try std.testing.expect(std.mem.startsWith(u8, fixture.status.message.text(), "cannot apply to lamp"));
    try std.testing.expectEqual(@as(f32, 3), fixture.document.scene.get(testUuid(1), .light).?.intensity);
    const after = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, fixture.prefab_path, std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(after);
    try std.testing.expectEqualStrings(before, after);
}

test "a prefab document is drawn at the world's origin, saved as its file with no place, and followed once forgotten" {
    var lamp = try PrefabFixture.lamp();
    defer lamp.deinit();
    var fixture: PrefabFixture = undefined;
    try fixture.init(&lamp);
    defer fixture.deinit();
    var prefab: Document2D = undefined;
    try fixture.openPrefab(&prefab);
    defer prefab.deinit();

    // Drawn, framed and picked where it can be: at the origin, which only `resolved` holds.
    try std.testing.expect(!prefab.scene.has(PrefabFixture.root_key, .transform));
    const placed = prefab.resolved.get(PrefabFixture.root_key, .transform).?;
    try std.testing.expectEqual(engine.math.Vec3f{ .x = 0, .y = 0, .z = 0 }, placed.position);
    try std.testing.expectEqualStrings("lamp", prefab.findName());

    // Saved untouched, it is the file byte for byte.
    const before = try fixture.readPrefabBytes();
    defer std.testing.allocator.free(before);
    try prefab.save();
    const unchanged = try fixture.readPrefabBytes();
    defer std.testing.allocator.free(unchanged);
    try std.testing.expectEqualStrings(before, unchanged);

    // An edit is written, the uuid kept and no place added; and it is saved.
    try prefab.beginEdit();
    prefab.scene.get(PrefabFixture.root_key, .light).?.intensity = 7;
    try prefab.save();
    try std.testing.expect(!prefab.history.isDirty());
    var file = try fixture.readPrefab();
    defer file.deinit();
    try std.testing.expect(file.uuids()[0].eql(PrefabFixture.root_key));
    try std.testing.expectEqual(@as(f32, 7), file.get(PrefabFixture.root_key, .light).?.intensity);
    try std.testing.expect(!file.has(PrefabFixture.root_key, .transform));

    // The scene's instances follow once the scene's cache forgets the prefab, as leaving it does.
    try fixture.document.refreshView();
    try std.testing.expectEqual(@as(f32, 1), fixture.document.resolved.get(testUuid(2), .light).?.intensity);
    fixture.document.prefabs.forget(PrefabFixture.prefab);
    try fixture.document.refreshView();
    try std.testing.expectEqual(@as(f32, 7), fixture.document.resolved.get(testUuid(2), .light).?.intensity);
}

test "a prefab's entities hang from its root: one added goes under it, one including the prefab is refused, and a root alone saves" {
    var lamp = try PrefabFixture.lamp();
    defer lamp.deinit();
    var fixture: PrefabFixture = undefined;
    try fixture.init(&lamp);
    defer fixture.deinit();
    var prefab: Document2D = undefined;
    try fixture.openPrefab(&prefab);
    defer prefab.deinit();
    const root = prefab.findPrefabRoot().?;
    try std.testing.expect(root.eql(PrefabFixture.root_key));

    // A new entity is one of the prefab's, under the root, named.
    try prefab.add(.{ .transform = .{ .position = .{ .x = 0, .y = 1, .z = 0 } }, .shape = .{} }, "glow");
    try std.testing.expectEqual(2, prefab.scene.count());
    const glow = prefab.selection.primary.?;
    try std.testing.expect(prefab.scene.get(glow, .parent).?.eql(root));
    // Nothing moves beside the root, and the root is the prefab: not moved, not deleted.
    try prefab.reparent(&.{glow}, null);
    try std.testing.expect(prefab.scene.get(glow, .parent).?.eql(root));
    try prefab.selection.set(prefab.allocator, root);
    try std.testing.expect(prefab.hasPrefabRootSelected());
    try prefab.deleteSelection();
    try std.testing.expect(prefab.scene.contains(root));
    // An instance of the prefab itself would include it.
    try prefab.addAsset(.{ .prefab = PrefabFixture.prefab }, "lamp", .{ .position = .{ .x = 0, .y = 0, .z = 0 } }, null);
    try std.testing.expectEqual(2, prefab.scene.count());
    try std.testing.expect(std.mem.startsWith(u8, fixture.status.message.text(), "cannot place it here"));

    // Saved, the file holds both, the new one named.
    try prefab.save();
    var file = try fixture.readPrefab();
    defer file.deinit();
    try std.testing.expectEqual(2, file.count());
    try std.testing.expectEqualStrings("glow", file.get(glow, .tag).?.text());

    // A root alone, nothing on it, is still a prefab — what File → New prefab makes — and saves.
    _ = prefab.scene.destroy(glow);
    _ = prefab.scene.remove(root, .light);
    _ = prefab.scene.remove(root, .shape);
    try prefab.save();
    try std.testing.expect(!prefab.history.isDirty());
    var emptied = try fixture.readPrefab();
    defer emptied.deinit();
    try std.testing.expectEqual(1, emptied.count());
}

/// A project in a temporary directory of a lamp prefab — a root, a `light` under it, and a `torch`
/// under it that is the torch prefab, whose root has a shape and a `flame` under it — and a scene of one
/// lamp, served as the editor serves them.
const TreeFixture = struct {
    tmp: std.testing.TmpDir,
    directory: []u8,
    registry_index: RegistryIndex,
    sources: SourceAssets,
    status: Status,
    document: Document2D,

    const lamp: engine.asset.PrefabHandle = .fromInt(0x00000000_0000_4000_8000_0000000000c1);
    const torch: engine.asset.PrefabHandle = .fromInt(0x00000000_0000_4000_8000_0000000000c2);
    // Each as its file keys it, and as its prefab's entity.
    const light_key: EntityUuid = .fromInt(0x00000000_0000_4000_8000_0000000000d2);
    const torch_key: EntityUuid = .fromInt(0x00000000_0000_4000_8000_0000000000d3);
    const flame_key: EntityUuid = .fromInt(0x00000000_0000_4000_8000_0000000000e2);
    const light: engine.asset.PrefabEntity = .{ .prefab = lamp, .uuid = light_key.as(PrefabEntityUuid) };
    const torch_in_lamp: engine.asset.PrefabEntity = .{ .prefab = lamp, .uuid = torch_key.as(PrefabEntityUuid) };
    const flame: engine.asset.PrefabEntity = .{ .prefab = torch, .uuid = flame_key.as(PrefabEntityUuid) };
    const instance = testUuid(1);

    fn init(self: *TreeFixture) !void {
        const allocator = std.testing.allocator;
        self.tmp = std.testing.tmpDir(.{});
        errdefer self.tmp.cleanup();
        self.directory = try std.fs.path.join(allocator, &.{ ".zig-cache", "tmp", &self.tmp.sub_path });
        errdefer allocator.free(self.directory);
        {
            var file: Scene2D = .init(allocator);
            defer file.deinit();
            try file.put(testUuid(0xd1), .{});
            try file.put(light_key, .{ .tag = try .fromText("light"), .parent = testUuid(0xd1), .transform = .{ .position = .{ .x = 0, .y = 1, .z = 0 } }, .light = .{ .intensity = 1 } });
            try file.put(torch_key, .{ .tag = try .fromText("torch"), .parent = testUuid(0xd1), .transform = .{ .position = .{ .x = 1, .y = 0, .z = 0 } }, .prefab = torch });
            try writeTestScene(self.tmp.dir, "lamp.json", &file);
        }
        {
            var file: Scene2D = .init(allocator);
            defer file.deinit();
            try file.put(testUuid(0xe1), .{ .shape = .{} });
            try file.put(flame_key, .{ .tag = try .fromText("flame"), .parent = testUuid(0xe1), .transform = .{ .position = .{ .x = 0, .y = 0.5, .z = 0 } }, .light = .{ .intensity = 2 } });
            try writeTestScene(self.tmp.dir, "torch.json", &file);
        }
        {
            var file: Scene2D = .init(allocator);
            defer file.deinit();
            try file.put(instance, .{ .tag = try .fromText("lamp_1"), .transform = .{ .position = .{ .x = 10, .y = 0, .z = 0 } }, .prefab = lamp });
            try writeTestScene(self.tmp.dir, "level.json", &file);
        }
        self.registry_index = try .parse(allocator, self.directory,
            \\[{"name": "lamp", "uuid": "00000000-0000-4000-8000-0000000000c1", "source_path": "lamp.json", "metadata": {"prefab": {}}},
            \\ {"name": "torch", "uuid": "00000000-0000-4000-8000-0000000000c2", "source_path": "torch.json", "metadata": {"prefab": {}}}]
        );
        errdefer self.registry_index.deinit();
        self.sources = .init(allocator, std.testing.io, .{ .ctx = undefined, .vtab = &PrefabFixture.inner }, &self.registry_index);
        errdefer self.sources.deinit();
        self.status = .{};
        const level = try std.fs.path.join(allocator, &.{ self.directory, "level.json" });
        defer allocator.free(level);
        try self.document.init(allocator, std.testing.io, undefined, self.sources.assets(), &self.registry_index, "registry.json", &self.status, level, .scene);
    }

    fn deinit(self: *TreeFixture) void {
        self.document.deinit();
        self.sources.deinit();
        self.registry_index.deinit();
        std.testing.allocator.free(self.directory);
        self.tmp.cleanup();
    }

    fn readFile(self: *const TreeFixture, name: []const u8) !Scene2D {
        const path = try std.fs.path.join(std.testing.allocator, &.{ self.directory, name });
        defer std.testing.allocator.free(path);
        return Document2D.readScene(std.testing.allocator, std.testing.io, path);
    }

    fn countEntries(self: *const TreeFixture) usize {
        var count: usize = 0;
        var entries = self.document.scene.constQuery(&.{.override_entry});
        while (entries.next()) |_| count += 1;
        return count;
    }
};

test "an instance's entity is moved through an override entry, made once, carried with its instance and gone with it" {
    var fixture: TreeFixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const document = &fixture.document;
    const light = engine.scene2d.deriveInstanceEntity(TreeFixture.instance, TreeFixture.light);
    try std.testing.expectEqualStrings("light", document.findInstanceEntityName(light).?);

    (try document.ensureOwnTransform(light)).?.position.x = 5;
    // Asked again, the same entry, not a second.
    _ = try document.ensureOwnTransform(light);
    try std.testing.expectEqual(1, fixture.countEntries());
    try document.refreshView();
    try std.testing.expectEqual(@as(f32, 5), document.resolved.get(light, .transform).?.position.x);
    // Only what was moved is overridden: the light's light is still its prefab's.
    try std.testing.expect(instances.isFromPrefab(&document.scene, &document.resolution, light, .light));

    // Duplicated, the copy's light is moved alike.
    try document.selection.set(document.allocator, TreeFixture.instance);
    try document.duplicateSelection();
    try std.testing.expectEqual(2, fixture.countEntries());
    try document.refreshView();
    var lamps = engine.scene2d.findInstances(&document.scene, TreeFixture.lamp);
    while (lamps.next()) |lamp| {
        try std.testing.expectEqual(@as(f32, 5), document.resolved.get(engine.scene2d.deriveInstanceEntity(lamp, TreeFixture.light), .transform).?.position.x);
    }
    // The selection is the copy, not its entry.
    try std.testing.expectEqual(1, document.selection.count());

    // Deleted, the original takes its entry with it.
    try document.selection.set(document.allocator, TreeFixture.instance);
    try document.deleteSelection();
    try std.testing.expectEqual(1, fixture.countEntries());
}

test "select all takes the scene's entities and never an override entry" {
    var fixture: TreeFixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const document = &fixture.document;
    const light = engine.scene2d.deriveInstanceEntity(TreeFixture.instance, TreeFixture.light);
    _ = try document.ensureOwnTransform(light);
    try std.testing.expectEqual(1, fixture.countEntries());
    try document.selectAll();
    try std.testing.expectEqual(document.scene.count() - 1, document.selection.count());
    for (document.selection.uuids()) |uuid| try std.testing.expect(!document.scene.isOverrideEntry(uuid));
}

test "a click takes an instance first and its entity second, and nothing is moved or added under an instance's entity" {
    var fixture: TreeFixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const document = &fixture.document;
    const light = engine.scene2d.deriveInstanceEntity(TreeFixture.instance, TreeFixture.light);
    try std.testing.expect(document.findPicked(light).eql(TreeFixture.instance));
    try document.selection.set(document.allocator, TreeFixture.instance);
    try std.testing.expect(document.findPicked(light).eql(light));

    try document.selection.set(document.allocator, light);
    try std.testing.expect(document.hasInstanceEntitySelected());
    try document.reparent(&.{light}, null);
    try std.testing.expect(std.mem.startsWith(u8, fixture.status.message.text(), "cannot move"));
    try document.addAsset(.{ .prefab = TreeFixture.torch }, "torch", .{ .position = .{ .x = 0, .y = 0, .z = 0 } }, light);
    try std.testing.expectEqual(1, document.scene.count());
}

test "Apply offers every prefab on an entity's way down, and writes each where it defines the entity" {
    var fixture: TreeFixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const document = &fixture.document;
    const torch = engine.scene2d.deriveInstanceEntity(TreeFixture.instance, TreeFixture.torch_in_lamp);
    const flame = engine.scene2d.deriveInstanceEntity(torch, TreeFixture.flame);

    // The flame: an entry in the lamp, over its torch's flame, or the flame itself in the torch.
    const targets = document.findApplyTargets(flame);
    try std.testing.expectEqual(2, targets.len);
    try std.testing.expect(targets.constSlice()[0].prefab.eql(TreeFixture.lamp));
    try std.testing.expect(targets.constSlice()[0].place == .entry);
    try std.testing.expect(targets.constSlice()[1].prefab.eql(TreeFixture.torch));
    try std.testing.expect(targets.constSlice()[1].place.entity.eql(TreeFixture.flame.uuid));
    // The torch itself: the lamp's torch entity, or the torch's root.
    const torch_targets = document.findApplyTargets(torch);
    try std.testing.expectEqual(2, torch_targets.len);
    try std.testing.expect(torch_targets.constSlice()[1].place == .root);

    try instances.override(&document.scene, &document.resolution, document.prng.random(), &.{flame}, .light);
    document.scene.get(instances.findOwn(&document.scene, &document.resolution, flame).?, .light).?.intensity = 9;
    try document.applyToPrefab(flame, .light, targets.constSlice()[0]);
    // The lamp holds it, as an override entry of its torch's flame; the scene's override is gone.
    var lamp = try fixture.readFile("lamp.json");
    defer lamp.deinit();
    var lamp_entries = lamp.constQuery(&.{.override_entry});
    const written = lamp_entries.next().?;
    try std.testing.expect(written.override_entry.instance.eql(TreeFixture.torch_key));
    try std.testing.expectEqual(@as(f32, 9), lamp.get(written.uuid, .light).?.intensity);
    try std.testing.expectEqual(0, fixture.countEntries());
    try document.refreshView();
    try std.testing.expectEqual(@as(f32, 9), document.resolved.get(flame, .light).?.intensity);
    // The torch's own flame is untouched.
    var torch_file = try fixture.readFile("torch.json");
    defer torch_file.deinit();
    try std.testing.expectEqual(@as(f32, 2), torch_file.get(TreeFixture.flame_key, .light).?.intensity);
}

test "an entity saved as a prefab takes what is under it as its entities, a nested instance with its overrides, and leaves an instance in their place" {
    var fixture: TreeFixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const document = &fixture.document;
    // A post with a bulb under it and a torch — an instance — beside the bulb, its flame overridden.
    const post = testUuid(2);
    const bulb = testUuid(3);
    const torch = testUuid(4);
    try document.scene.put(post, .{ .tag = try .fromText("post"), .transform = .{ .position = .{ .x = 3, .y = 0, .z = 0 } }, .shape = .{} });
    try document.scene.put(bulb, .{ .tag = try .fromText("bulb"), .parent = post, .transform = .{ .position = .{ .x = 0, .y = 2, .z = 0 } }, .light = .{} });
    try document.scene.put(torch, .{ .tag = try .fromText("torch"), .parent = post, .transform = .{ .position = .{ .x = 1, .y = 0, .z = 0 } }, .prefab = TreeFixture.torch });
    try document.scene.put(testUuid(5), .{ .override_entry = .{ .instance = torch, .path = try .fromSlice(&.{TreeFixture.flame.uuid}) }, .light = .{ .intensity = 6 } });

    try document.refreshView();
    var made = try document.makePrefabFile(post);
    defer made.file.deinit();
    try std.testing.expectEqual(2, made.under);
    // What the naming dialog says before it: the scene's own under it, not the torch's flame.
    try std.testing.expectEqual(made.under, document.countEntitiesUnder(post));
    const root = try engine.scene2d.checkPrefab(std.testing.allocator, &made.file);
    const root_entity = made.file.entity(root).?;
    try std.testing.expect(root_entity.shape != null and root_entity.tag == null and root_entity.transform == null);
    // Under fresh uuids, linked as before; the torch's override goes with it.
    try std.testing.expect(!made.file.contains(bulb));
    var named_torch: ?EntityUuid = null;
    for (made.file.uuids()) |uuid| if (made.file.get(uuid, .tag)) |tag| if (std.mem.eql(u8, tag.text(), "torch")) {
        named_torch = uuid;
    };
    try std.testing.expect(made.file.get(named_torch.?, .parent).?.eql(root));
    var entries = made.file.constQuery(&.{.override_entry});
    try std.testing.expect(entries.next().?.override_entry.instance.eql(named_torch.?));

    try document.replaceWithInstance(post, TreeFixture.lamp);
    // The post is an instance, its own tag and place kept; what was under it, and the entry, gone.
    try std.testing.expect(document.scene.get(post, .prefab).?.eql(TreeFixture.lamp));
    try std.testing.expectEqual(@as(f32, 3), document.scene.get(post, .transform).?.position.x);
    try std.testing.expect(!document.scene.has(post, .shape));
    try std.testing.expect(!document.scene.contains(bulb) and !document.scene.contains(torch));
    try std.testing.expectEqual(0, fixture.countEntries());
}

test "an entity with nothing to make a prefab of, and a map or an animator the registry lacks, are refused by name" {
    var fixture: TreeFixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const document = &fixture.document;
    // A tag and a place, which stay the instance's, and nothing under it.
    const bare = testUuid(2);
    try document.scene.put(bare, .{ .tag = try .fromText("bare"), .transform = .{ .position = .{ .x = 3, .y = 0, .z = 0 } } });
    try std.testing.expectError(error.PrefabEmpty, document.makePrefabFile(bare));
    // The fixture's registry holds two prefabs and nothing else.
    try std.testing.expectError(error.AssetUnregistered, document.readTiles(.fromInt(0x00000000_0000_4000_8000_0000000000f1)));
    try std.testing.expectError(error.AssetUnregistered, document.readAnimator(.fromInt(0x00000000_0000_4000_8000_0000000000f2)));
}

/// A project in a temporary directory with one scene, `level` — `coin_1`, `coin_2` and `saw` — and,
/// when `with_collections`, its collections file listing `coins`: both coins and an entity the scene
/// lacks. A document opened on it, through the files, as the editor opens one.
const CollectionsFixture = struct {
    tmp: std.testing.TmpDir,
    directory: []u8,
    registry_path: []u8,
    registry_index: RegistryIndex,
    status: Status = .{},
    document: Document2D,

    const coin_1: EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000001);
    const coin_2: EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000002);
    const saw: EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000003);
    const missing: EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000009);

    fn init(self: *CollectionsFixture, with_collections: bool) !void {
        const allocator = std.testing.allocator;
        const io = std.testing.io;
        self.tmp = std.testing.tmpDir(.{});
        errdefer self.tmp.cleanup();
        self.directory = try std.fs.path.join(allocator, &.{ ".zig-cache", "tmp", &self.tmp.sub_path });
        errdefer allocator.free(self.directory);
        try self.tmp.dir.createDirPath(io, "scenes");
        var scene = Scene2D.init(allocator);
        defer scene.deinit();
        for ([_]EntityUuid{ coin_1, coin_2, saw }, [_][]const u8{ "coin_1", "coin_2", "saw" }) |uuid, tag| {
            try scene.put(uuid, .{ .tag = try .fromText(tag), .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } } });
        }
        var out: std.Io.Writer.Allocating = .init(allocator);
        defer out.deinit();
        try scene.save(&out.writer, null);
        try self.tmp.dir.writeFile(io, .{ .sub_path = "scenes/level.json", .data = out.written() });
        try self.tmp.dir.writeFile(io, .{ .sub_path = "registry.json", .data = if (with_collections)
            \\[{"name": "level", "uuid": "03a49888-439c-43af-a4ce-9197ceb51870", "source_path": "scenes/level.json",
            \\  "metadata": {"scene": {"collections": "scenes/level.collections.json"}}}]
        else
            \\[{"name": "level", "uuid": "03a49888-439c-43af-a4ce-9197ceb51870", "source_path": "scenes/level.json",
            \\  "metadata": {"scene": {}}}]
        });
        if (with_collections) try self.tmp.dir.writeFile(io, .{ .sub_path = "scenes/level.collections.json", .data =
            \\{"format": "egg9.collections", "version": 1, "collections": [{"name": "coins", "entities": [
            \\  "00000000-0000-4000-8000-000000000001", "00000000-0000-4000-8000-000000000009", "00000000-0000-4000-8000-000000000002"]}]}
        });
        self.registry_path = try std.fs.path.join(allocator, &.{ self.directory, "registry.json" });
        errdefer allocator.free(self.registry_path);
        self.registry_index = try RegistryIndex.read(allocator, io, self.registry_path);
        errdefer self.registry_index.deinit();
        self.status = .{};
        const level = try std.fs.path.join(allocator, &.{ self.directory, "scenes", "level.json" });
        defer allocator.free(level);
        // Its collections list an entity the scene lacks, dropped with a warning on opening.
        const log_level = std.testing.log_level;
        std.testing.log_level = .err;
        defer std.testing.log_level = log_level;
        try self.document.init(allocator, io, undefined, undefined, &self.registry_index, self.registry_path, &self.status, level, .scene);
    }

    fn deinit(self: *CollectionsFixture) void {
        self.document.deinit();
        self.registry_index.deinit();
        std.testing.allocator.free(self.registry_path);
        std.testing.allocator.free(self.directory);
        self.tmp.cleanup();
    }

    fn coins(self: *const CollectionsFixture) []const EntityUuid {
        return self.document.collections.list.items[self.document.collections.find("coins").?].members.items;
    }
};

test "a scene opens with its collections, what they list that the scene lacks dropped" {
    var fixture: CollectionsFixture = undefined;
    try fixture.init(true);
    defer fixture.deinit();
    try std.testing.expectEqualSlices(EntityUuid, &.{ CollectionsFixture.coin_1, CollectionsFixture.coin_2 }, fixture.coins());
}

test "collections that cannot be read for want of memory are an error, never a scene with none" {
    // Each allocation of the read made to fail in turn. Read as none instead, the scene would open with
    // none, and its next save would write none over the file the registry names.
    var fixture: CollectionsFixture = undefined;
    try fixture.init(true);
    defer fixture.deinit();
    const level = try std.fs.path.join(std.testing.allocator, &.{ fixture.directory, "scenes", "level.json" });
    defer std.testing.allocator.free(level);
    // The file lists an entity the scene lacks, dropped with a warning by the read that succeeds.
    const log_level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = log_level;
    var fail_index: usize = 0;
    while (true) : (fail_index += 1) {
        var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = fail_index });
        var collections = Document2D.readCollections(failing.allocator(), std.testing.io, &fixture.registry_index, level, &fixture.document.scene) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        defer collections.deinit();
        try std.testing.expect(!failing.has_induced_failure);
        try std.testing.expectEqual(@as(usize, 1), collections.list.items.len);
        break;
    }
}

test "a deleted entity leaves its collections, and undo puts it back where it was" {
    var fixture: CollectionsFixture = undefined;
    try fixture.init(true);
    defer fixture.deinit();
    const document = &fixture.document;
    try document.beginEdit();
    try document.selection.set(std.testing.allocator, CollectionsFixture.coin_1);
    try document.deleteSelection();
    try document.commitEdit();
    try std.testing.expectEqualSlices(EntityUuid, &.{CollectionsFixture.coin_2}, fixture.coins());
    try std.testing.expect(document.history.isDirty());
    try document.undo();
    try std.testing.expectEqualSlices(EntityUuid, &.{ CollectionsFixture.coin_1, CollectionsFixture.coin_2 }, fixture.coins());
    try document.redo();
    try std.testing.expectEqualSlices(EntityUuid, &.{CollectionsFixture.coin_2}, fixture.coins());
}

test "a duplicate joins its original's collections right after it, and a paste joins none" {
    var fixture: CollectionsFixture = undefined;
    try fixture.init(true);
    defer fixture.deinit();
    const document = &fixture.document;
    try document.selection.set(std.testing.allocator, CollectionsFixture.coin_1);
    try document.duplicateSelection();
    const copy = document.selection.primary.?;
    try std.testing.expectEqualSlices(EntityUuid, &.{ CollectionsFixture.coin_1, copy, CollectionsFixture.coin_2 }, fixture.coins());

    // Pasted from the clipboard, as from another scene: a copy that joins nothing.
    const text = try clipboard.writeFragment(Scene2D, std.testing.allocator, &document.scene, &.{CollectionsFixture.coin_2});
    defer std.testing.allocator.free(text);
    try document.insertFragment(text, "pasted", .stay_out);
    try std.testing.expectEqual(@as(usize, 3), fixture.coins().len);
}

test "a scene's first save with collections writes them beside it and records their file in its registry entry" {
    var fixture: CollectionsFixture = undefined;
    try fixture.init(false);
    defer fixture.deinit();
    const document = &fixture.document;
    try std.testing.expectEqual(@as(usize, 0), document.collections.list.items.len);
    try document.beginEdit();
    const coins = try document.collections.add("coins");
    try document.collections.addMember(coins, CollectionsFixture.saw);
    try document.save();
    try std.testing.expect(!document.history.isDirty());

    const io = std.testing.io;
    const written = try fixture.tmp.dir.readFileAlloc(io, "scenes/level.collections.json", std.testing.allocator, .limited(1 << 16));
    defer std.testing.allocator.free(written);
    try std.testing.expect(std.mem.indexOf(u8, written, "00000000-0000-4000-8000-000000000003") != null);
    const registry = try fixture.tmp.dir.readFileAlloc(io, "registry.json", std.testing.allocator, .limited(1 << 16));
    defer std.testing.allocator.free(registry);
    try std.testing.expect(std.mem.indexOf(u8, registry, "\"collections\": \"scenes/level.collections.json\"") != null);
}

test "an animator a scene's sprite is drawn by is read, edited, undone, saved to its file and reverted" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const directory = try std.fs.path.join(allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer allocator.free(directory);
    try tmp.dir.createDirPath(io, "scenes");
    try tmp.dir.createDirPath(io, "animators");
    const handle: engine.asset.AnimatorHandle = .fromInt(0x4b2e9d10_6c3a_4f7e_9b85_1a2d3c4e5f60);
    var scene = Scene2D.init(allocator);
    defer scene.deinit();
    try scene.put(.fromInt(0x00000000_0000_4000_8000_000000000001), .{ .tag = try .fromText("coin"), .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } }, .animation = .{ .animator = handle } });
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    try scene.save(&out.writer, null);
    try tmp.dir.writeFile(io, .{ .sub_path = "scenes/level.json", .data = out.written() });
    try tmp.dir.writeFile(io, .{ .sub_path = "animators/spin.json", .data = AnimatorEdits.testing.source });
    try tmp.dir.writeFile(io, .{ .sub_path = "registry.json", .data =
        \\[{"name": "level", "uuid": "03a49888-439c-43af-a4ce-9197ceb51870", "source_path": "scenes/level.json", "metadata": {"scene": {}}},
        \\ {"name": "spin", "uuid": "4b2e9d10-6c3a-4f7e-9b85-1a2d3c4e5f60", "source_path": "animators/spin.json", "metadata": {"animator": {}}}]
    });
    const registry_path = try std.fs.path.join(allocator, &.{ directory, "registry.json" });
    defer allocator.free(registry_path);
    var registry_index = try RegistryIndex.read(allocator, io, registry_path);
    defer registry_index.deinit();
    var status: Status = .{};
    const level = try std.fs.path.join(allocator, &.{ directory, "scenes", "level.json" });
    defer allocator.free(level);
    var document: Document2D = undefined;
    try document.init(allocator, io, undefined, undefined, &registry_index, registry_path, &status, level, .scene);
    defer document.deinit();

    try document.seedAnimators();
    const edited = document.animator_edits.get(handle).?;
    const speed = &edited.animator.states.slice()[0].speed;
    // An edit is a change the history sees, with nothing reporting it.
    try document.beginEdit();
    speed.* = 2;
    edited.touch();
    try document.commitEdit();
    try std.testing.expect(document.history.isDirty());
    try document.undo();
    try std.testing.expectEqual(@as(f32, 1), speed.*);
    try document.redo();
    try std.testing.expectEqual(@as(f32, 2), speed.*);

    try document.save();
    try std.testing.expect(!document.history.isDirty());
    try std.testing.expect(!edited.isModified());
    const written = try tmp.dir.readFileAlloc(io, "animators/spin.json", allocator, .limited(1 << 16));
    defer allocator.free(written);
    try std.testing.expectEqual(@as(f32, 2), (try engine.scene2d.parseAnimator(allocator, written, null)).states.constSlice()[0].speed);

    // Edited again and reverted: the file's, as saved.
    try document.beginEdit();
    speed.* = 5;
    try document.commitEdit();
    try document.revert();
    try std.testing.expectEqual(@as(f32, 2), speed.*);
}

test "a scene saved with its animator unchanged leaves the animator's file as it was" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const directory = try std.fs.path.join(allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer allocator.free(directory);
    try tmp.dir.createDirPath(io, "scenes");
    try tmp.dir.createDirPath(io, "animators");
    var scene = Scene2D.init(allocator);
    defer scene.deinit();
    try scene.put(.fromInt(0x00000000_0000_4000_8000_000000000001), .{ .tag = try .fromText("coin"), .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } }, .animation = .{ .animator = .fromInt(0x4b2e9d10_6c3a_4f7e_9b85_1a2d3c4e5f60) } });
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    try scene.save(&out.writer, null);
    try tmp.dir.writeFile(io, .{ .sub_path = "scenes/level.json", .data = out.written() });
    // Not in the writer's form: written over, it would show.
    const hand_written = "{\"format\": \"egg9.animator\", \"version\": 1, \"states\": [{\"name\": \"spin\"}]}";
    try tmp.dir.writeFile(io, .{ .sub_path = "animators/spin.json", .data = hand_written });
    try tmp.dir.writeFile(io, .{ .sub_path = "registry.json", .data =
        \\[{"name": "level", "uuid": "03a49888-439c-43af-a4ce-9197ceb51870", "source_path": "scenes/level.json", "metadata": {"scene": {}}},
        \\ {"name": "spin", "uuid": "4b2e9d10-6c3a-4f7e-9b85-1a2d3c4e5f60", "source_path": "animators/spin.json", "metadata": {"animator": {}}}]
    });
    const registry_path = try std.fs.path.join(allocator, &.{ directory, "registry.json" });
    defer allocator.free(registry_path);
    var registry_index = try RegistryIndex.read(allocator, io, registry_path);
    defer registry_index.deinit();
    var status: Status = .{};
    const level = try std.fs.path.join(allocator, &.{ directory, "scenes", "level.json" });
    defer allocator.free(level);
    var document: Document2D = undefined;
    try document.init(allocator, io, undefined, undefined, &registry_index, registry_path, &status, level, .scene);
    defer document.deinit();

    try document.seedAnimators();
    try std.testing.expect(document.animator_edits.get(.fromInt(0x4b2e9d10_6c3a_4f7e_9b85_1a2d3c4e5f60)) != null);
    try document.save();
    const written = try tmp.dir.readFileAlloc(io, "animators/spin.json", allocator, .limited(1 << 16));
    defer allocator.free(written);
    try std.testing.expectEqualStrings(hand_written, written);
}

test "what the editor fits is saved beside its scene, read back by a revert, and a scene fitting nothing writes no file" {
    var fixture: CollectionsFixture = undefined;
    try fixture.init(false);
    defer fixture.deinit();
    const document = &fixture.document;
    const io = std.testing.io;
    try document.save();
    if (fixture.tmp.dir.access(io, "scenes/level.editor.json", .{})) |_| return error.TestUnexpectedFile else |_| {}

    try document.beginEdit();
    try document.scene.set(CollectionsFixture.saw, .shape, .{});
    try document.scene.set(CollectionsFixture.saw, .body, .{ .collider = .{ .shape = .{ .circle = .{ .radius = 2 } } } });
    try document.authoring.setFit(CollectionsFixture.saw, .shape);
    try document.save();
    const written = try fixture.tmp.dir.readFileAlloc(io, "scenes/level.editor.json", std.testing.allocator, .limited(1 << 16));
    defer std.testing.allocator.free(written);
    try std.testing.expect(std.mem.find(u8, written, "{ \"entity\": \"00000000-0000-4000-8000-000000000003\", \"to\": \"shape\" }") != null);

    try document.beginEdit();
    try document.authoring.setFit(CollectionsFixture.saw, null);
    try document.commitEdit();
    try document.revert();
    try std.testing.expectEqual(@as(?Authoring.Fit, .shape), document.authoring.findFit(CollectionsFixture.saw));
}

test "a prefab document saves what it fits beside the prefab's file" {
    var lamp = try PrefabFixture.lamp();
    defer lamp.deinit();
    var fixture: PrefabFixture = undefined;
    try fixture.init(&lamp);
    defer fixture.deinit();
    var prefab: Document2D = undefined;
    try fixture.openPrefab(&prefab);
    defer prefab.deinit();
    try prefab.beginEdit();
    try prefab.scene.set(PrefabFixture.root_key, .body, .{ .collider = .{ .shape = .{ .circle = .{ .radius = 2 } } } });
    try prefab.authoring.setFit(PrefabFixture.root_key, .shape);
    try prefab.save();
    const written = try fixture.tmp.dir.readFileAlloc(std.testing.io, "lamp.editor.json", std.testing.allocator, .limited(1 << 16));
    defer std.testing.allocator.free(written);
    try std.testing.expect(std.mem.find(u8, written, "00000000-0000-4000-8000-0000000000d1") != null);
}

test "a duplicate of a fitted body is fitted as its original, and a deleted one is fitted to nothing" {
    var fixture: CollectionsFixture = undefined;
    try fixture.init(false);
    defer fixture.deinit();
    const document = &fixture.document;
    try document.authoring.setFit(CollectionsFixture.saw, .sprite);
    try document.selection.set(std.testing.allocator, CollectionsFixture.saw);
    try document.duplicateSelection();
    const copy = document.selection.primary.?;
    try std.testing.expectEqual(@as(?Authoring.Fit, .sprite), document.authoring.findFit(copy));
    try document.deleteSelection();
    try std.testing.expectEqual(@as(?Authoring.Fit, null), document.authoring.findFit(copy));
    try std.testing.expectEqual(@as(?Authoring.Fit, .sprite), document.authoring.findFit(CollectionsFixture.saw));
}

const Document3D = Document(.scene3d);

/// A 3D scene written to a file of its own and opened: a ground with a mesh, a sun, and the camera it
/// starts on.
const Scene3DFixture = struct {
    tmp: std.testing.TmpDir,
    path: []u8,
    status: Status = .{},
    registry_index: RegistryIndex,
    document: Document3D,
    /// The file as written, which an unchanged save writes again.
    bytes: []u8,

    const ground: EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000001);
    const sun: EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000002);
    const eye: EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000003);
    const mesh: engine.asset.MeshHandle = .fromInt(0x00000000_0000_4000_8000_0000000000aa);

    fn init(self: *Scene3DFixture) !void {
        const allocator = std.testing.allocator;
        self.tmp = std.testing.tmpDir(.{});
        errdefer self.tmp.cleanup();
        var scene = engine.scene3d.Scene3D.init(allocator);
        defer scene.deinit();
        try scene.put(ground, .{ .tag = try .fromText("ground"), .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .scale = .{ .x = 20, .y = 1, .z = 20 } }, .mesh = .{ .mesh = mesh } });
        try scene.put(sun, .{ .tag = try .fromText("sun"), .transform = .{ .position = .{ .x = 0, .y = 10, .z = 0 }, .rotation = math.Quat.fromEuler(.{ .x = 1, .y = 0.5, .z = 0 }) }, .light = .{ .kind = .{ .directional = .{} } } });
        try scene.put(eye, .{ .tag = try .fromText("eye"), .transform = .{ .position = .{ .x = 0, .y = 2, .z = -8 } }, .camera = .{ .projection = .{ .perspective = .{ .fov_y = 1 } } } });
        scene.settings.camera = eye;
        var out: std.Io.Writer.Allocating = .init(allocator);
        defer out.deinit();
        try scene.save(&out.writer, null);
        self.bytes = try allocator.dupe(u8, out.written());
        errdefer allocator.free(self.bytes);
        try self.tmp.dir.writeFile(std.testing.io, .{ .sub_path = "courtyard.json", .data = self.bytes });
        self.path = try std.fs.path.join(allocator, &.{ ".zig-cache", "tmp", &self.tmp.sub_path, "courtyard.json" });
        errdefer allocator.free(self.path);
        self.status = .{};
        self.registry_index = .empty(allocator);
        errdefer self.registry_index.deinit();
        try self.document.init(allocator, std.testing.io, undefined, undefined, &self.registry_index, "registry.json", &self.status, self.path, .scene);
    }

    fn deinit(self: *Scene3DFixture) void {
        self.document.deinit();
        self.registry_index.deinit();
        std.testing.allocator.free(self.path);
        std.testing.allocator.free(self.bytes);
        self.tmp.cleanup();
    }

    /// The file as it is on disk now.
    fn readBack(self: *Scene3DFixture) ![]u8 {
        return self.tmp.dir.readFileAlloc(std.testing.io, "courtyard.json", std.testing.allocator, .limited(1 << 20));
    }
};

test "a 3D scene's fitted body is undone with its edit, saved beside it and copied with a duplicate" {
    var fixture: Scene3DFixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const document = &fixture.document;
    const io = std.testing.io;
    try document.beginEdit();
    try document.scene.set(Scene3DFixture.ground, .body, .{ .collider = .{ .shape = .{ .box = .{ .size = .{ .x = 1, .y = 1, .z = 1 } } } } });
    try document.authoring.setFit(Scene3DFixture.ground, .mesh);
    try document.commitEdit();
    try document.undo();
    try std.testing.expectEqual(@as(?Authoring.Fit, null), document.authoring.findFit(Scene3DFixture.ground));
    try document.redo();
    try std.testing.expectEqual(@as(?Authoring.Fit, .mesh), document.authoring.findFit(Scene3DFixture.ground));

    try document.save();
    const written = try fixture.tmp.dir.readFileAlloc(io, "courtyard.editor.json", std.testing.allocator, .limited(1 << 16));
    defer std.testing.allocator.free(written);
    try std.testing.expect(std.mem.find(u8, written, "{ \"entity\": \"00000000-0000-4000-8000-000000000001\", \"to\": \"mesh\" }") != null);

    try document.selection.set(std.testing.allocator, Scene3DFixture.ground);
    try document.beginEdit();
    try document.duplicateSelection();
    try document.commitEdit();
    const copy = document.selection.primary.?;
    try std.testing.expectEqual(@as(?Authoring.Fit, .mesh), document.authoring.findFit(copy));
}

test "a 3D scene is edited, undone, duplicated beside itself and saved, an unchanged save the same bytes" {
    var fixture: Scene3DFixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const document = &fixture.document;
    try std.testing.expectEqual(@as(usize, 3), document.drawn().count());

    try document.save();
    const unchanged = try fixture.readBack();
    defer std.testing.allocator.free(unchanged);
    try std.testing.expectEqualStrings(fixture.bytes, unchanged);

    // A move, undone and redone.
    try document.beginEdit();
    document.scene.get(Scene3DFixture.ground, .transform).?.position.y = -1;
    try document.commitEdit();
    try std.testing.expect(document.history.isDirty());
    try document.undo();
    try std.testing.expectEqual(@as(f32, 0), document.scene.constGet(Scene3DFixture.ground, .transform).?.position.y);
    try document.redo();
    try std.testing.expectEqual(@as(f32, -1), document.scene.constGet(Scene3DFixture.ground, .transform).?.position.y);

    // A duplicate lands beside its original on the ground's plane, tagged past it.
    try document.selection.set(std.testing.allocator, Scene3DFixture.ground);
    try document.duplicateSelection();
    const copy = document.selection.primary.?;
    try std.testing.expect(!copy.eql(Scene3DFixture.ground));
    try std.testing.expectEqualStrings("ground_2", document.scene.constGet(copy, .tag).?.text());
    try std.testing.expectEqual(math.Vec3f{ .x = 0.5, .y = -1, .z = 0.5 }, document.scene.constGet(copy, .transform).?.position);

    // A mesh dropped in is drawn and tagged after it.
    try document.addAsset(.{ .mesh = Scene3DFixture.mesh }, "crate", .{ .position = .{ .x = 3, .y = 0, .z = 1 } }, null);
    const crate = document.selection.primary.?;
    try std.testing.expect(document.scene.constGet(crate, .mesh).?.mesh.eql(Scene3DFixture.mesh));
    try std.testing.expectEqualStrings("crate", document.scene.constGet(crate, .tag).?.text());

    try document.save();
    try std.testing.expect(!document.history.isDirty());
    const saved = try fixture.readBack();
    defer std.testing.allocator.free(saved);
    var read = try engine.scene3d.Scene3D.parse(std.testing.allocator, saved, null);
    defer read.deinit();
    try std.testing.expectEqual(@as(usize, 5), read.count());
    try std.testing.expect(engine.scene.storage.eql(engine.scene3d.Scene3D.Entity, document.scene.entity(crate).?, read.entity(crate).?));
}

test "a 3D save refuses what a 3D scene's load would, keeping the file and the edits" {
    var fixture: Scene3DFixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const document = &fixture.document;
    const refusals = [_]struct { name: []const u8, edit: *const fn (*Document3D) anyerror!void }{
        .{ .name = "DirectionalLightRepeated", .edit = struct {
            fn edit(doc: *Document3D) !void {
                try doc.add(.{ .transform = .identity, .light = .{ .kind = .{ .directional = .{} } } }, "moon");
            }
        }.edit },
        .{ .name = "RotationNotUnit", .edit = struct {
            fn edit(doc: *Document3D) !void {
                doc.scene.get(Scene3DFixture.ground, .transform).?.rotation = .{ .x = 0, .y = 0, .z = 0, .w = 2 };
            }
        }.edit },
        .{ .name = "CameraUnknown", .edit = struct {
            fn edit(doc: *Document3D) !void {
                doc.scene.settings.camera = Scene3DFixture.ground;
            }
        }.edit },
    };
    for (refusals) |refusal| {
        try document.revert();
        try document.beginEdit();
        try refusal.edit(document);
        try document.save();
        if (std.mem.indexOf(u8, fixture.status.message.text(), refusal.name) == null) {
            std.debug.print("expected the save refused for {s}; the status says '{s}'\n", .{ refusal.name, fixture.status.message.text() });
            return error.TestExpectedRefusal;
        }
        try std.testing.expect(document.history.isDirty());
        const on_disk = try fixture.readBack();
        defer std.testing.allocator.free(on_disk);
        try std.testing.expectEqualStrings(fixture.bytes, on_disk);
    }
}

test "each kind's document refuses the other kind's file by name" {
    var fixture: Scene3DFixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    var flat = Scene2D.init(std.testing.allocator);
    defer flat.deinit();
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try flat.save(&out.writer, null);
    try fixture.tmp.dir.writeFile(std.testing.io, .{ .sub_path = "flat.json", .data = out.written() });
    const flat_path = try std.fs.path.join(std.testing.allocator, &.{ ".zig-cache", "tmp", &fixture.tmp.sub_path, "flat.json" });
    defer std.testing.allocator.free(flat_path);
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    var status: Status = .{};
    var deep: Document3D = undefined;
    try std.testing.expectError(error.SceneOfAnotherKind, deep.init(std.testing.allocator, std.testing.io, undefined, undefined, &fixture.registry_index, "registry.json", &status, flat_path, .scene));
    var two: Document2D = undefined;
    try std.testing.expectError(error.SceneOfAnotherKind, two.init(std.testing.allocator, std.testing.io, undefined, undefined, &fixture.registry_index, "registry.json", &status, fixture.path, .scene));
}

/// A 3D document opened on `path`, edited and saved, all through `allocator`.
fn openAndSave3D(allocator: std.mem.Allocator, path: []const u8) !void {
    var status: Status = .{};
    var registry_index: RegistryIndex = .empty(allocator);
    defer registry_index.deinit();
    var document: Document3D = undefined;
    try document.init(allocator, std.testing.io, undefined, undefined, &registry_index, "registry.json", &status, path, .scene);
    defer document.deinit();
    try document.beginEdit();
    try document.addAsset(.{ .mesh = Scene3DFixture.mesh }, "crate", .identity, null);
    try document.commitEdit();
    try document.save();
    // A save that could not be made is said in the status line: under a failed allocation, that is
    // this run's failure.
    if (document.history.isDirty()) return error.OutOfMemory;
}

test "a 3D document that runs out of memory opening or saving frees what it holds, once" {
    var fixture: Scene3DFixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    var unlimited = std.testing.FailingAllocator.init(std.testing.allocator, .{});
    try openAndSave3D(unlimited.allocator(), fixture.path);
    for (0..unlimited.alloc_index + 1) |fail_index| {
        try fixture.tmp.dir.writeFile(std.testing.io, .{ .sub_path = "courtyard.json", .data = fixture.bytes });
        var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = fail_index });
        if (openAndSave3D(failing.allocator(), fixture.path)) |_| {
            try std.testing.expect(!failing.has_induced_failure);
        } else |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            try std.testing.expectEqual(failing.allocated_bytes, failing.freed_bytes);
        }
    }
}
