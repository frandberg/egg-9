//! The engine's live world, opt-in: a scene's entities, the systems they move in — physics and the
//! animators — and their drawables in a renderer it borrows, with what a scene has one of applied:
//! gravity, the starting camera, the environment, the clear color and the backdrops.
//!
//! An entity is its tag, its transform and its parent, and a handle into each system it is in
//! (`Instance`). **Its transform is the one value every system places it by**: each holds what it
//! needs of it, written by `place`. An app moves an entity through the world — `place`, or
//! `moveAndSlide` for a character — never through its body; what the physics step moves is carried
//! back to the entity, and on to its drawables, by `update`. What an entity means is the app's: it
//! finds the ones it names (`findByUuid`) and keeps what it knows of them itself.
//!
//! **The world carries every result between its systems**; no system calls another. A step is
//! `update`, which begins it, then the app's own logic; a frame is the steps it owes, then `render`.
//!
//! **A frame is drawn between steps**: `render` draws each entity that moved in the last step, and the
//! camera, `step_fraction` of the way from where it was when the step began to where it is
//! (`math.Transform2D.lerp`), so motion is smooth on a display faster than the step. An entity put
//! somewhere new — a respawn — is placed by `teleport`, which is drawn there at once. What an entity
//! draws itself is drawn offset from where it is by `setDrawOffset` — a jump, a shake — its body and
//! what is under it left where they are. What one system does stays that system's, reached as a
//! field: physics queries and settings (`physics`), the camera (`camera`), an animator's parameters
//! (`animators.setBool`), and for anything drawn, the renderer (`renderer.setString`, `renderer.lines`).
//!
//! **Its rigs play clips** (`rig2d`, `playRig`): each entity with a `rig` component is a skeleton in
//! the world's `rigs`, posed each step and drawn by the renderer as a figure placed by the entity —
//! clips on layers, each limited to a mask of its rig, weighted, replacing or adding, on a clock of its
//! own; the events playback passed are `rig_events` for the step, as the contacts are `contacts`, and the
//! game reads and drives its bones and parts through the world's rig calls, by the ids the build
//! generates.
//!
//! **An app spawns a prefab while the world runs** (`spawn`): its instance made whole as a scene's
//! would be, every entity it makes given an id and its instances, placed where the app says. Removed
//! as any entity is (`remove`).
//!
//! **A game's own components are on its entities too** (`World2D.With(GameComponents)`, `game`): each
//! entity's authored `game` component read into the game's types as it is spawned — from the scene or
//! a prefab — and dropped with the entity. `engine.World2D` is the world of a game declaring none.
//!
//! **Its entities' sources play into the bus of the `Audio` it is given** (`init`'s `audio`, a view
//! rooted at the bus the app chose for it — `Audio.viewAt`), each heard from its entity's x and y at z 0,
//! moved with it and stopped with it (`sources`). The listener is the app's to place on that view. A
//! world given none plays nothing and ignores its sources.
//!
//! **The renderer is borrowed, not owned**: a renderer can draw several worlds, each its own group.
//! It must outlive the world and stay where it is while the world keeps a pointer to it. An app with
//! a layout of its own uses the systems directly and needs no world.

const std = @import("std");
const math = @import("math");
const core = @import("core");
const asset = @import("asset");
const scenes = @import("../scene2d/scene2d.zig");
const AssetSet = @import("../assets/AssetSet.zig");
const Renderer2D = @import("../renderer2d/Renderer2D.zig");
const physics2d = @import("../physics2d/physics2d.zig");
const BodyHandle = physics2d.BodyHandle;
const TilemapColliderSet = physics2d.tilemap.TilemapColliderSet;
const animations = @import("../animation/animations.zig");
const rig2d = @import("../rig2d/rigs.zig");
const RigAssets = @import("RigAssets.zig");
const Sprite = @import("../renderer2d/sprite/Sprite.zig");
const screen = @import("../renderer2d/screen/screen.zig");
const background = @import("../renderer2d/background.zig");
const cameras = @import("../camera/cameras.zig");
const SourceSet = @import("../audio/SourceSet.zig");
const world_parts = @import("../world_parts/entities.zig");
const GameSets = @import("../world_parts/game_components.zig").GameSets;
const GameComponentsValue = @import("../scene/GameComponents.zig");
const utils = @import("utils");

const EntityUuid = asset.EntityUuid;
const Scene2D = scenes.Scene2D;
const Hierarchy = @import("../scene/hierarchy.zig").Hierarchy(Scene2D);
const rendering = core.rendering;

/// The world whose entities hold `GameComponents`, a game's own components, beside the engine's:
/// `engine.World2D` is `World(struct {})`, and `World2D.With(GameComponents)` names this.
pub fn World(comptime GameComponents: type) type {
    return struct {
        const World2D = @This();

        /// A world whose entities also hold `GameComponents`, a game's own components (`Game`): read typed
        /// from each entity's authored `game` component as it is spawned, and dropped with it.
        /// `engine.World2D` is the world of a game declaring none.
        pub const With = World;

        const log = std.log.scoped(.engine);

        /// An entity's identity: a generational handle, so one removed misses rather than reaching whichever
        /// entity took its slot. What the bodies name in a contact. The same type in every `With`.
        pub const Id = utils.SlotHandle(.entity_2d);
        /// The world's entities, each placed and drawn between steps as `world_parts.Entities` says, its
        /// instances made, placed and removed by the world's systems.
        const Entities = world_parts.Entities(Scene2D, .entity_2d, World2D, Instance, .{
            .place = placeInstance,
            .draw = drawInstanceAt,
            .is_dynamic = isDynamic,
            .remove = removeEntity,
        });
        /// An entity: its tag, its transform — what every instance is placed by, changed through `place` or
        /// `moveAndSlide`, and written by `update` for a body the step moved — its parent, and its `Instance`.
        pub const Entity = Entities.Entity;
        /// The physics simulation the world's bodies are in, each naming its entity.
        pub const Physics = physics2d.Simulation(Id);
        /// The game's own components on the world's entities, a store per component (`game`).
        pub const Game = GameSets(Id, GameComponents);

        /// What an entity is in the world's systems: a handle into each one it has an instance in, the rest
        /// `null`.
        pub const Instance = struct {
            body: ?BodyHandle = null,
            sprite: ?Renderer2D.SpriteHandle = null,
            animator: ?animations.AnimatorSet.Handle = null,
            light: ?Renderer2D.LightHandle = null,
            text: ?Renderer2D.TextHandle = null,
            shape: ?Renderer2D.ShapeHandle = null,
            tilemap: ?Renderer2D.TilemapHandle = null,
            tilemap_collider: ?TilemapColliderSet.Handle = null,
            source: ?SourceSet.Handle = null,
            rig: ?RigInstance = null,
        };

        /// An entity's rig: the asset, the rig playing in `rigs`, and its figure in the renderer.
        pub const RigInstance = struct {
            asset: asset.RigHandle,
            played: rig2d.RigSet.Handle,
            drawn: Renderer2D.RigHandle,
        };

        /// An event a rig's playback passed in the last step: the entity, the layer whose clip passed it, and
        /// which event of which clip.
        pub const RigEvent = struct {
            entity: Id,
            layer: u8,
            event: asset.RigEvent,
        };

        /// What a slot of a rig shows: a part of its rig's, or one the game added (`addRigPart`).
        pub const RigPart = union(enum) {
            rig: asset.RigAttachment,
            added: u16,
        };

        allocator: std.mem.Allocator,
        /// What the instances loaded, held while they are drawn and given back by `deinit`.
        assets: AssetSet,
        /// Draws the world's group. Borrowed: see the file's header.
        renderer: *Renderer2D,
        /// The world's drawables in `renderer`, and how they look.
        group: Renderer2D.Group,
        physics: Physics,
        animators: animations.AnimatorSet,
        tilemap_colliders: TilemapColliderSet,
        /// Its entities' rigs: playback, overrides and swapped parts, reached by an entity's
        /// `instance.rig.played` — or, by the generated ids, through the world's rig calls.
        rigs: rig2d.RigSet,
        /// The skeletons and clips its rigs run on.
        rig_assets: RigAssets,
        /// Which entity each rig is.
        rig_entities: std.AutoHashMapUnmanaged(rig2d.RigSet.Handle, Id) = .empty,
        /// The events rigs' playback passed in the last step (`update`), each naming its entity: valid until
        /// the next step.
        rig_events: []const RigEvent = &.{},
        rig_event_list: std.ArrayList(RigEvent) = .empty,
        /// Scratch for handing poses on, kept for its capacity.
        rig_draws: std.ArrayList(rig2d.RigSet.Draw) = .empty,
        rig_poses: std.ArrayList(Renderer2D.RigPartPose) = .empty,
        rig_silhouette_poses: std.ArrayList(Renderer2D.RigSilhouettePose) = .empty,
        /// Its entities' sources, playing into the root of the `Audio` it was given; `null` for a world
        /// given none. A source is reached by its entity's `instance.source` — `play`, `stop`, its voice.
        sources: ?SourceSet,
        /// The view: the starting camera's (`Settings.camera`), or with none an orthographic camera at the
        /// world's origin — the app's to move (an orthographic one through `camera.Follow2D`, `camera.PanZoom2D`),
        /// after `update` in its step.
        camera: cameras.Camera,
        /// The camera as the last step began: what a frame drawn between steps blends from.
        previous_camera: cameras.Camera,
        /// The box around everything the world draws, as spawned, the screen layer left out: what a camera
        /// keeping to the level keeps inside.
        bounds: math.AABB2f,
        /// The last step's contacts (`update`), each naming two of these entities: the simulation's memory,
        /// valid until the next step.
        contacts: []const Physics.Contact = &.{},
        entities: Entities,
        /// The game's own components on the entities, typed — `world.game.get(id, .health)`, `put`, `remove`,
        /// `query(&.{ .mob, .health })` — each read from its entity's authored `game` component as it is
        /// spawned, a field the file lacks taking its default and a component the game does not declare
        /// logged and skipped, and dropped with the entity. Empty for a world declaring none.
        game: Game,
        /// The prefabs `spawn` was asked for, each loaded once.
        prefabs: scenes.Prefabs,
        /// How many prefabs `spawn` has made: what each spawned instance's uuid is derived from.
        spawned: u128 = 0,

        /// What `init` fails with: placing the scene's entities, loading what they draw, are animated by,
        /// collide as and play, and each system's refusal of what it is given.
        pub const InitError = Hierarchy.BuildError || Renderer2D.GroupError || Renderer2D.AddSpriteError || Renderer2D.AddTextError || Renderer2D.AddTilemapError || Renderer2D.AddRigError || Physics.AddError || scenes.AnimatorLoadError || Game.SpawnError || SourceSet.AddError || RigAssets.FindClipError;
        /// What `update` fails with: out of memory.
        pub const UpdateError = std.mem.Allocator.Error;
        /// What `moveAndSlide` fails with: the simulation's refusals, an entity removed, and one with no body.
        pub const SlideError = Physics.SlideError || error{ EntityHandleStale, EntityWithoutBody };
        /// What `load` fails with: loading and checking the scene (`scene2d.LoadError`), and making its world.
        pub const LoadError = scenes.LoadError || InitError;
        /// What `spawn` fails with: the prefab's load, parse and check, and making its entities' instances.
        pub const SpawnError = scenes.ResolveError || InitError;
        /// What `render` fails with: the canvas's target, and drawing.
        pub const RenderError = core.WindowSystem.Canvas.Error || Renderer2D.RenderError;

        /// The scene asset `handle` loaded (`scene2d.load`) and spawned (`init`), drawn by `renderer`, its
        /// sources played through `audio`.
        pub fn load(allocator: std.mem.Allocator, assets: core.Assets, renderer: *Renderer2D, audio: ?core.Audio, handle: asset.SceneHandle) LoadError!World2D {
            var scene = try scenes.load(allocator, assets, handle);
            defer scene.deinit();
            return init(allocator, assets, renderer, audio, &scene);
        }

        /// `scene`'s settings applied — gravity, the starting camera, and its environment, clear color and
        /// backdrops on a group of its own in `renderer` — and every entity of it spawned: its instances made
        /// in the systems, in uuid order, so a level is the same world every time, and kept here with its
        /// parent as an `Id`. `scene` is read, not kept; `renderer` is borrowed (the file's header). Its
        /// sources play into the root of `audio`, the bus the app chose for this world, or are ignored
        /// with none. Errors: a backdrop or an instance that cannot be made — a sprite, map, font or sound
        /// that cannot be loaded through `assets`, a body the simulation refuses, a source the mixer will
        /// not play — and a parent naming nothing or a cycle.
        pub fn init(allocator: std.mem.Allocator, assets: core.Assets, renderer: *Renderer2D, audio: ?core.Audio, scene: *const Scene2D) InitError!World2D {
            const settings = &scene.settings;
            const group = try renderer.createGroup();
            var self: World2D = .{
                .allocator = allocator,
                .assets = .init(allocator, assets),
                .renderer = renderer,
                .group = group,
                .physics = .init(allocator),
                .animators = .init(allocator),
                .tilemap_colliders = .init(allocator),
                .rigs = .init(allocator),
                .rig_assets = .init(allocator),
                .sources = if (audio) |view| .init(allocator, view) else null,
                .camera = undefined,
                .previous_camera = undefined,
                .bounds = undefined,
                .entities = .init(allocator),
                .game = .init(allocator),
                .prefabs = .init(allocator, assets),
            };
            errdefer self.deinit();
            var placed = try Hierarchy.build(allocator, scene, .fail);
            defer placed.deinit();

            self.physics.gravity = settings.gravity;
            renderer.setEnvironment(group, settings.environment);
            renderer.setClearColor(group, settings.clear_color);
            for (settings.backdrops.constSlice()) |backdrop| {
                try renderer.addBackdrop(group, try background.resolve(&self.assets, backdrop.texture, backdrop.placement));
            }
            const default_camera: cameras.SceneCamera = .{};
            self.camera = default_camera.placeAt(.identity);
            if (settings.camera) |entity| if (scene.constGet(entity, .camera)) |camera| {
                self.camera = camera.placeAt(.fromTransform2D(placed.world(entity)));
            };
            self.previous_camera = self.camera;
            self.bounds = try scenes.measureDrawnBounds(scene, &placed, &self.assets);

            try self.spawnScene(scene, &placed);
            return self;
        }

        /// Every entity of `scene` given an id, placed by `placed`, its instances made and its game components
        /// read.
        fn spawnScene(self: *World2D, scene: *const Scene2D, placed: *const Hierarchy) InitError!void {
            try self.entities.spawn(self.allocator, scene, placed);
            for (scene.uuids()) |uuid| {
                const id = self.entities.findByUuid(uuid).?;
                const entity = self.entities.get(id).?;
                const components = scene.entity(uuid).?;
                entity.instance = try self.instantiate(components, entity.transform, scenes.findSpace(scene, placed, uuid), id);
                var label_buffer: [48]u8 = undefined;
                const label = if (components.tag) |tag| tag.text() else std.fmt.bufPrint(&label_buffer, "entity {f}", .{uuid}) catch unreachable;
                const none: GameComponentsValue = .{};
                try self.game.spawn(id, if (components.game) |*game| game else &none, label);
            }
        }

        /// What spawned instances' uuids are derived from, with a count: no scene's entity is one of them.
        const spawn_base: EntityUuid = .fromInt(0x7b3e9f40_5c1d_4a8e_9f26_0d4c8b1a6e53);

        /// An instance of `prefab` made in the world while it runs, at `transform`, as a scene's instance of it
        /// would be — its root's components, an entity under it for each of the prefab's others, nested
        /// prefabs in turn, each with its instances in the systems — and its root's id returned. Its uuid is
        /// derived from how many came before it (`spawned`), so the same spawns make the same uuids, and its
        /// entities' from it as any instance's are (`scene2d.deriveInstanceEntity`). It has no tag: a prefab's
        /// root has none. The prefab is loaded once, on the first spawn of it; `world.bounds` is the scene's
        /// and stays so. Removed with `remove`, as any entity is. On an error nothing of it is left.
        pub fn spawn(self: *World2D, prefab: asset.PrefabHandle, transform: math.Transform2D) SpawnError!Id {
            const uuid = EntityUuid.derive(spawn_base, EntityUuid{ .value = self.spawned });
            var authored: Scene2D = .init(self.allocator);
            defer authored.deinit();
            try authored.put(uuid, .{ .transform = transform, .prefab = prefab });
            var resolved: Scene2D = .init(self.allocator);
            defer resolved.deinit();
            try scenes.resolveInstances(&resolved, &authored, &self.prefabs, .fail, null);
            var placed = try Hierarchy.build(self.allocator, &resolved, .fail);
            defer placed.deinit();
            errdefer if (self.entities.findByUuid(uuid)) |id| {
                _ = self.entities.remove(self, id);
            };
            try self.spawnScene(&resolved, &placed);
            self.spawned += 1;
            return self.entities.findByUuid(uuid).?;
        }

        /// The entities and every system freed, the world's drawables taken out of its renderer, and what
        /// they loaded given back — the drawables first, so none outlives what it draws.
        pub fn deinit(self: *World2D) void {
            self.prefabs.deinit();
            self.game.deinit();
            self.renderer.destroyGroup(self.group);
            if (self.sources) |*sources| sources.deinit();
            self.entities.deinit(self.allocator);
            self.tilemap_colliders.deinit();
            self.rigs.deinit();
            self.rig_assets.deinit();
            self.rig_entities.deinit(self.allocator);
            self.rig_event_list.deinit(self.allocator);
            self.rig_draws.deinit(self.allocator);
            self.rig_poses.deinit(self.allocator);
            self.rig_silhouette_poses.deinit(self.allocator);
            self.animators.deinit();
            self.physics.deinit();
            self.assets.deinit();
        }

        /// An authored entity's instances made in the systems, its bodies naming `id`: a sprite and its
        /// animator, a light, a text, a shape, a tilemap and its collider, a body, a source — whichever it
        /// has, a source only where the world has audio, heard unplaced on the screen layer. An
        /// animation whose first state its atlas lacks, or on a sprite that is a whole texture, is logged, and
        /// the sprite stands still. On an error,
        /// what was made is removed again: a sprite, map or font that cannot be loaded, or a body
        /// `addFromDesc` refuses.
        fn instantiate(self: *World2D, components: Scene2D.Entity, transform: math.Transform2D, space: screen.Space, id: Id) !Instance {
            var instance: Instance = .{};
            errdefer self.removeInstance(instance);
            const placement = transform.mat4();
            const renderer = self.renderer;
            if (components.sprite) |sprite| {
                instance.sprite = try renderer.addSprite(self.group, &self.assets, sprite, placement, space);
                if (components.animation) |animation| {
                    instance.animator = self.addAnimator(sprite, animation, instance.sprite.?) catch |err| switch (err) {
                        error.AtlasAnimationUnknown => null,
                        error.AnimatedTextureSprite => animated: {
                            log.warn("{s}: an animator plays an atlas's frames, and its sprite is a whole texture; it stands still", .{if (components.tag) |tag| tag.text() else "an entity"});
                            break :animated null;
                        },
                        else => |e| return e,
                    };
                }
            }
            if (components.rig) |rig| instance.rig = try self.addRig(rig, placement, id);
            if (components.light) |light| instance.light = try renderer.addLight(self.group, light, placement);
            if (components.text) |text| instance.text = try renderer.addText(self.group, &self.assets, text, placement, space);
            if (components.shape) |shape| instance.shape = try renderer.addShape(self.group, shape, placement, space);
            if (components.tilemap) |tilemap| instance.tilemap = try renderer.addTilemap(self.group, &self.assets, tilemap, placement);
            if (components.body) |desc| instance.body = try self.physics.addFromDesc(desc, transform.xy(), transform.rotation, transform.scale, id);
            if (components.tilemap_collider) |collider| {
                const map = try self.assets.loadTilemap(collider.map);
                instance.tilemap_collider = try self.tilemap_colliders.add(Id, &self.physics, map, collider, .{ .placement = transform, .pitch = map.cell_size }, id);
            }
            if (components.source) |source| if (self.sources) |*sources| {
                instance.source = try sources.add(&self.assets, source, switch (space) {
                    .world => heardAt(transform),
                    .screen => null,
                });
            };
            return instance;
        }

        /// The animator `animation` names, run on `sprite` — its states' clips found in the atlas the sprite is
        /// drawn from, loaded and held by the world's assets. Errors: `error.AnimatedTextureSprite` for a
        /// sprite that is a whole texture, which has no frames to play; the animator's load, and
        /// `AnimatorSet.add`'s.
        fn addAnimator(self: *World2D, sprite: Sprite, animation: animations.Animation, drawn: Renderer2D.SpriteHandle) !animations.AnimatorSet.Handle {
            const ref = switch (sprite.source) {
                .atlas_sprite => |ref| ref,
                .texture => return error.AnimatedTextureSprite,
            };
            const animator = try scenes.loadAnimator(self.allocator, self.assets.assets, animation.animator);
            const atlas = try self.assets.loadAtlas(ref.atlas);
            return self.animators.add(atlas, &animator, animation.animator, animation.playing, drawn);
        }

        /// Every instance moved, turned or scaled — its body to `transform`, moved and turned, never
        /// rescaled (`Simulation.setTransform`), its source to where `transform` is heard from, its
        /// drawables to `drawn` by its matrix. A tilemap collider's bodies stay where they were made.
        fn placeInstance(self: *World2D, instance: Instance, transform: math.Transform2D, drawn: math.Transform2D) void {
            if (instance.body) |body| self.physics.setTransform(body, transform);
            if (instance.source) |source| self.sources.?.setPosition(source, heardAt(transform));
            // A rig the entity has is live: its handle is the world's own.
            if (instance.rig) |rig| {
                // Posed again when it reaches for a target in the world, which its new place moves it
                // relative to: the figure is handed the pose at once. Out of memory, the figure keeps the
                // step's pose until the next step hands it one.
                if (self.rigs.setPlacement(rig.played, transform.mat4()) catch unreachable) self.handPose(rig) catch {};
            }
            self.drawInstanceAt(instance, drawn);
        }

        /// Where an entity placed at `transform` is heard from: its x and y, at z 0 — a 2D position's z
        /// is its draw depth, not a place.
        fn heardAt(transform: math.Transform2D) math.Vec3f {
            return .{ .x = transform.position.x, .y = transform.position.y, .z = 0 };
        }

        /// Every drawable of `instance` drawn at `transform`.
        fn drawInstanceAt(self: *World2D, instance: Instance, transform: math.Transform2D) void {
            const placement = transform.mat4();
            if (instance.sprite) |sprite| self.renderer.setTransform(.{ .sprite = sprite }, placement);
            if (instance.light) |light| self.renderer.setTransform(.{ .light = light }, placement);
            if (instance.text) |text| self.renderer.setTransform(.{ .text = text }, placement);
            if (instance.shape) |shape| self.renderer.setTransform(.{ .shape = shape }, placement);
            if (instance.tilemap) |tilemap| self.renderer.setTransform(.{ .tilemap = tilemap }, placement);
            if (instance.rig) |rig| self.renderer.setTransform(.{ .rig = rig.drawn }, placement);
        }

        /// `rig` made in the rig system and drawn in the renderer at `placement`, its clip playing from now.
        fn addRig(self: *World2D, rig: rig2d.Rig, placement: math.Mat4f, id: Id) !RigInstance {
            const skeleton = try self.rig_assets.findSkeleton(&self.assets, rig.rig);
            const played = try self.rigs.add(skeleton);
            errdefer self.rigs.remove(played);
            _ = self.rigs.setPlacement(played, placement) catch unreachable; // made above; no target set yet
            const parts = try self.allocator.alloc(Renderer2D.RigPart, skeleton.attachments.len);
            defer self.allocator.free(parts);
            for (skeleton.attachments, parts) |attachment, *part| part.* = drawnPart(attachment);
            const silhouettes = try makeSilhouettes(self.allocator, skeleton);
            defer freeSilhouettes(self.allocator, silhouettes);
            const drawn = try self.renderer.addRig(self.group, &self.assets, parts, silhouettes, placement);
            errdefer self.renderer.remove(.{ .rig = drawn });
            try self.rig_entities.put(self.allocator, played, id);
            errdefer _ = self.rig_entities.remove(played);
            if (rig.clip) |clip| {
                const resolved = try self.rig_assets.findClip(&self.assets, rig.rig, clip);
                // A new rig and the default options, which `play` takes.
                self.rigs.play(played, resolved, .{}) catch unreachable;
            }
            return .{ .asset = rig.rig, .played = played, .drawn = drawn };
        }

        /// What the renderer draws of `attachment`, a part of a skeleton's or one the game added.
        fn drawnPart(attachment: rig2d.Skeleton.Attachment) Renderer2D.RigPart {
            return switch (attachment.source) {
                .sprite => |sprite| .{ .sprite = .{
                    .atlas = sprite.atlas,
                    .sprite = sprite.name,
                    .mesh = if (attachment.mesh) |mesh| .{ .uvs = mesh.uvs, .triangles = mesh.triangles } else null,
                } },
                .shape => |shape| .{ .shape = shape },
            };
        }

        /// The silhouettes `skeleton`'s groups are drawn as, their lengths in the rig's pixels made the
        /// figure's world units; what a pose sets of them each pose hands (`handPose`). Freed by
        /// `freeSilhouettes`.
        fn makeSilhouettes(allocator: std.mem.Allocator, skeleton: *const rig2d.Skeleton) std.mem.Allocator.Error![]Renderer2D.RigSilhouette {
            const Silhouette = Renderer2D.RigSilhouette;
            const groups = skeleton.rig.groups;
            const silhouettes = try allocator.alloc(Silhouette, groups.len);
            var made: usize = 0;
            errdefer {
                for (silhouettes[0..made]) |silhouette| allocator.free(silhouette.members);
                allocator.free(silhouettes);
            }
            for (groups, silhouettes) |group, *silhouette| {
                const scale: f32 = switch (group.unit) {
                    .rig_pixels => skeleton.scale,
                    .points => 1,
                };
                const members = try allocator.alloc(Silhouette.Member, group.slots.len);
                for (group.slots, members) |slot, *member| member.* = .{
                    .tone_distance = if (slot.tone_gradient) |gradient| gradient.distance * scale else null,
                    .edge_fade = if (slot.edge_fade) |fade| .{ .near = fade.near * scale, .far = fade.far * scale } else null,
                    .shadow = if (slot.shadow) |shadow| .{ .offset = shadow.offset * scale, .darkness = shadow.darkness } else null,
                };
                silhouette.* = .{
                    .unit = switch (group.unit) {
                        .rig_pixels => .figure,
                        .points => .points,
                    },
                    .light_space = switch (group.light_space) {
                        .world => .world,
                        .figure => .figure,
                    },
                    .outline = if (group.outline) |outline| .{ .width = outline.width * scale, .color = .{ .r = outline.color[0], .g = outline.color[1], .b = outline.color[2], .a = outline.color[3] } } else null,
                    .shade = if (group.shade) |shade| .{ .offset = shade.offset * scale, .darkness = shade.darkness } else null,
                    .inner_edge = if (group.inner_edge) |edge| .{ .width = edge.width * scale, .color = .{ .r = edge.color[0], .g = edge.color[1], .b = edge.color[2], .a = edge.color[3] } } else null,
                    .members = members,
                };
                made += 1;
            }
            return silhouettes;
        }

        fn freeSilhouettes(allocator: std.mem.Allocator, silhouettes: []Renderer2D.RigSilhouette) void {
            for (silhouettes) |silhouette| allocator.free(silhouette.members);
            allocator.free(silhouettes);
        }

        /// Whether `instance` has a body physics moves.
        fn isDynamic(self: *const World2D, instance: Instance) bool {
            const body = self.physics.constGet(instance.body orelse return false) orelse return false;
            return body.kind == .dynamic;
        }

        /// An entity gone: its game components, and its instances from the systems.
        fn removeEntity(self: *World2D, id: Id, instance: Instance) void {
            self.game.removeEntity(id);
            self.removeInstance(instance);
        }

        fn removeInstance(self: *World2D, instance: Instance) void {
            if (instance.body) |body| self.physics.remove(body);
            if (instance.animator) |animator| self.animators.remove(animator);
            if (instance.sprite) |sprite| self.renderer.remove(.{ .sprite = sprite });
            if (instance.light) |light| self.renderer.remove(.{ .light = light });
            if (instance.text) |text| self.renderer.remove(.{ .text = text });
            if (instance.shape) |shape| self.renderer.remove(.{ .shape = shape });
            if (instance.tilemap) |tilemap| self.renderer.remove(.{ .tilemap = tilemap });
            if (instance.tilemap_collider) |collider| self.tilemap_colliders.remove(Id, &self.physics, collider);
            if (instance.source) |source| self.sources.?.remove(source);
            if (instance.rig) |rig| {
                self.rigs.remove(rig.played);
                self.renderer.remove(.{ .rig = rig.drawn });
                _ = self.rig_entities.remove(rig.played);
            }
        }

        /// The entity `id` names, or `null` once it is removed. A read: an entity is moved through `place`.
        pub fn get(self: *const World2D, id: Id) ?*const Entity {
            return self.entities.get(id);
        }

        /// The entity spawned from the authored entity `uuid` — an `asset_names.<scene>_entities` constant —
        /// or `null` for one not spawned here, or removed since.
        pub fn findByUuid(self: *const World2D, uuid: EntityUuid) ?Id {
            return self.entities.findByUuid(uuid);
        }

        /// The entity drawn at `point` in the world — what a click selects, its point from
        /// `Camera.cursorToWorld` — or `null`: the nearest whose sprite, text or shape covers `point` as drawn
        /// (`Renderer2D.findDepthAt`: a sprite its whole frame rectangle, transparent texels too). At one depth
        /// a sprite is over a text and a text over a shape, as the renderer draws them; between two of a kind
        /// at one depth, the first found. Tilemaps, lights, the screen layer and hidden drawables are passed
        /// over, and `sort_order` is not read.
        pub fn pick(self: *const World2D, point: math.Vec2f) ?Id {
            var found: ?Id = null;
            var nearest: f32 = 0;
            var over: u2 = 0;
            var it = self.entities.entries.constIterator();
            while (it.next()) |entry| {
                const instance = entry.value.instance;
                // What each draws, ranked as one over another at one depth.
                const drawn = [_]struct { drawable: ?Renderer2D.Drawable, rank: u2 }{
                    .{ .drawable = if (instance.rig) |rig| .{ .rig = rig.drawn } else null, .rank = 3 },
                    .{ .drawable = if (instance.sprite) |sprite| .{ .sprite = sprite } else null, .rank = 2 },
                    .{ .drawable = if (instance.text) |text| .{ .text = text } else null, .rank = 1 },
                    .{ .drawable = if (instance.shape) |shape| .{ .shape = shape } else null, .rank = 0 },
                };
                for (drawn) |candidate| {
                    const depth = self.renderer.findDepthAt(candidate.drawable orelse continue, point) orelse continue;
                    if (found == null or depth < nearest or (depth == nearest and candidate.rank > over)) {
                        found = entry.handle;
                        nearest = depth;
                        over = candidate.rank;
                    }
                }
            }
            return found;
        }

        /// `id` moved, turned or scaled to `transform`, with everything under it, each keeping its place
        /// relative to its parent; every one's instances follow — except an entity under it with a dynamic
        /// body, which is physics' to move: it stays where it is, its place relative to `id` taken anew, and
        /// what is under it with it. A frame drawn before the next step draws each between where it was when
        /// this step began and where it is now. Nothing for a removed entity.
        pub fn place(self: *World2D, id: Id, transform: math.Transform2D) void {
            self.entities.place(self, id, transform, .blended);
        }

        /// `id` put at `transform` as `place` puts it, and drawn there from the next frame, with what moved
        /// under it, never between where it was and there: a respawn, a level's start, a door's other side.
        /// A draw offset set before it in the step arrives at once with it; one set after it is drawn
        /// from its value as the entity arrived, as a `place` after it is drawn from where it arrived — so
        /// a respawn clears a jump's offset before it teleports.
        pub fn teleport(self: *World2D, id: Id, transform: math.Transform2D) void {
            self.entities.place(self, id, transform, .at_once);
        }

        /// What `id` itself draws — its sprite, shape, text, light and tilemap — drawn at `offset` in its
        /// own frame, composed after its transform (`math.Transform2D.compose`): its position moves the
        /// drawables in the entity's turned and scaled axes, its rotation turns them, in radians, about
        /// where they are drawn — the entity's position moved by the offset's — its scale squashes and
        /// stretches them. A jump, a hit's shake, a bob. Its body, the entities under it — a shadow on
        /// the ground — and its transform stay where they are, and what `place` and `update` move it by
        /// carries the offset along. **Its depth stays the
        /// entity's**: `offset.position.z` is not read, so a jump never draws it behind what it rises
        /// past. A frame drawn before the next step draws it between its offset when this step began and
        /// `offset`, as `place` blends a move; `teleport` takes it at once. `.identity` draws it exactly
        /// where it is, and is where every entity starts. Nothing for a removed entity.
        pub fn setDrawOffset(self: *World2D, id: Id, offset: math.Transform2D) void {
            var flat = offset;
            // Depth adds through `compose`: none added, none changed.
            flat.position.z = 0;
            self.entities.setDrawOffset(self, id, flat);
        }

        /// `id`'s body slid by `velocity` for `dt` seconds (`Simulation.moveAndSlide`: where it can go, what
        /// blocks it, whether it landed), then the entity placed where its body went, with everything under
        /// it — so what it draws is there at once, and its transform is current for the rest of the frame.
        /// The body must be kinematic. Errors: `error.EntityHandleStale` for an entity removed,
        /// `error.EntityWithoutBody`, and the slide's own.
        pub fn moveAndSlide(self: *World2D, id: Id, velocity: math.Vec2f, dt: f32, options: Physics.SlideOptions) SlideError!Physics.Slide {
            const entity = self.entities.get(id) orelse return error.EntityHandleStale;
            const handle = entity.instance.body orelse return error.EntityWithoutBody;
            const slide = try self.physics.moveAndSlide(handle, velocity, dt, options);
            const body = self.physics.get(handle).?;
            var moved = entity.transform;
            moved.position.x = body.position.x;
            moved.position.y = body.position.y;
            self.place(id, moved);
            return slide;
        }

        /// One step of `dt` seconds, which this begins — the first call of an app's step, before what the step
        /// places and the camera's move, so a frame drawn between steps draws them from where they were:
        /// physics stepped, every entity whose body moved or turned placed where the body now is, with
        /// everything under it, so what it draws follows; then every animator moved on, each frame it now
        /// shows handed to the renderer. The step's contacts are `contacts`. After a reload, each source
        /// that was playing a sound it replaced plays again from the new one (`SourceSet.refreshSounds`).
        pub fn update(self: *World2D, dt: f32) UpdateError!void {
            self.entities.beginStep();
            if (self.sources) |*sources| sources.refreshSounds(&self.assets);
            self.previous_camera = self.camera;
            self.contacts = try self.physics.step(dt);
            self.syncBodies();
            for (try self.animators.update(dt)) |change| self.renderer.setFrame(change.sprite, change.frame, change.mirrored);
            try self.updateRigs(dt);
        }

        /// Every rig stepped and posed, its events kept with their entities, and its figure handed the pose.
        fn updateRigs(self: *World2D, dt: f32) std.mem.Allocator.Error!void {
            self.rig_event_list.clearRetainingCapacity();
            self.rig_events = &.{};
            for (try self.rigs.update(dt)) |event| {
                const id = self.rig_entities.get(event.rig) orelse continue;
                try self.rig_event_list.append(self.allocator, .{ .entity = id, .layer = event.layer, .event = .{ .clip = RigAssets.findClipHandle(event.clip), .index = event.id } });
            }
            self.rig_events = self.rig_event_list.items;
            var it = self.entities.entries.iterator();
            while (it.next()) |entry| try self.handPose(entry.value.instance.rig orelse continue);
        }

        /// `rig`'s figure handed the pose its rig was last given.
        fn handPose(self: *World2D, rig: RigInstance) std.mem.Allocator.Error!void {
            {
                self.rig_draws.clearRetainingCapacity();
                self.rigs.listDraws(rig.played, self.allocator, &self.rig_draws) catch |err| switch (err) {
                    error.OutOfMemory => |e| return e,
                    // The entity's rig is live.
                    error.HandleStale, error.HandleInvalid => unreachable,
                };
                self.rig_poses.clearRetainingCapacity();
                try self.rig_poses.ensureTotalCapacity(self.allocator, self.rig_draws.items.len);
                const skeleton = self.rig_assets.skeletons.get(rig.asset).?; // made when the rig spawned
                for (self.rig_draws.items) |draw| self.rig_poses.appendAssumeCapacity(.{
                    .part = draw.attachment,
                    .tint = draw.color,
                    .shape = switch (draw.shape) {
                        .matrix => |matrix| .{ .matrix = matrix },
                        .vertices => |vertices| .{ .vertices = vertices },
                    },
                    // A grouped slot's fades measured from its bones where this pose put them, and its look
                    // as posed.
                    .silhouette = if (skeleton.slots[draw.slot].group) |group| .{
                        .silhouette = group.group,
                        .member = group.member,
                        .tone = draw.look.tone,
                        .edge = draw.look.edge,
                        .edge_fade = draw.look.edge_fade,
                        .shadow = draw.look.shadow,
                        .tone_from = if (group.tone_bone) |bone| self.rigs.boneOrigin(rig.played, bone) catch unreachable else .{ .x = 0, .y = 0 },
                        .edge_from = if (group.edge_bone) |bone| self.rigs.boneOrigin(rig.played, bone) catch unreachable else .{ .x = 0, .y = 0 },
                    } else null,
                });
                // Each group's light as posed, a direction in its space.
                self.rig_silhouette_poses.clearRetainingCapacity();
                try self.rig_silhouette_poses.ensureTotalCapacity(self.allocator, skeleton.rig.groups.len);
                for (0..skeleton.rig.groups.len) |group| {
                    const light = std.math.degreesToRadians(self.rigs.groupLight(rig.played, @intCast(group)) catch unreachable);
                    self.rig_silhouette_poses.appendAssumeCapacity(.{ .toward_light = .{ .x = @cos(light), .y = @sin(light) } });
                }
                try self.renderer.poseRig(rig.drawn, self.rig_poses.items, self.rig_silhouette_poses.items);
            }
        }

        /// What a call on an entity's rig fails with: an entity removed, one with no rig, an id — a bone, a
        /// slot, a part, a constraint or a mask — of another rig than the entity's, and one past what the
        /// entity's rig has.
        pub const RigError = error{ EntityHandleStale, EntityWithoutRig, RigIdOfAnotherRig, RigIdOutOfRange };

        /// An id of `rig`'s — its asset `of` and its index among the rig's bones, slots, parts, constraints
        /// or masks — checked: one of another rig, and one past what this rig has — an id generated from a
        /// newer build of the rig than the one the world made its skeleton from — refused by name.
        fn checkId(self: *const World2D, rig: RigInstance, of: asset.RigHandle, index: u16, kind: enum { bone, slot, attachment, constraint, mask }) RigError!void {
            if (!of.eql(rig.asset)) return error.RigIdOfAnotherRig;
            const skeleton = self.rig_assets.skeletons.get(rig.asset).?; // made when the rig spawned
            const count = switch (kind) {
                .bone => skeleton.bones.len,
                .slot => skeleton.slots.len,
                .attachment => skeleton.attachments.len,
                .constraint => skeleton.constraints.len,
                .mask => skeleton.masks.len,
            };
            if (index >= count) return error.RigIdOutOfRange;
        }

        fn findRig(self: *const World2D, id: Id) RigError!RigInstance {
            const entity = self.entities.get(id) orelse return error.EntityHandleStale;
            return entity.instance.rig orelse error.EntityWithoutRig;
        }

        /// What `playRig` fails with: the entity, a mask of another rig or past this one's, loading the
        /// clip and its rig's skeleton (`RigAssets.FindClipError`), a clip of another rig, one naming what
        /// the rig lacks or deforming a part that is no mesh, or of another count of vertices, and an option
        /// `RigSet.play` refuses.
        pub const PlayRigError = RigError || RigAssets.FindClipError || error{ RigLayerOutOfRange, RigLayerWeightInvalid, PlaySpeedInvalid, PlayDurationInvalid, PlayFadeInvalid, PlayStartOutOfRange };

        /// `id`'s rig playing `clip` from the next step, as `options` say — on a layer, limited to a mask of
        /// its rig by the id the build generates, counting for a weight, replacing or adding, looped or once,
        /// at a speed or fitted to a duration, from a time, faded in over what the layer played
        /// (`rig2d.RigSet.PlayOptions`). The clip is loaded the first time and kept. A clip of another rig is
        /// `error.RigClipOfAnotherRig`.
        pub fn playRig(self: *World2D, id: Id, clip: asset.RigClipHandle, options: rig2d.RigSet.PlayOptions(asset.RigMask)) PlayRigError!void {
            const rig = try self.findRig(id);
            if (options.mask) |mask| try self.checkId(rig, mask.rig, mask.index, .mask);
            const resolved = try self.rig_assets.findClip(&self.assets, rig.asset, clip);
            var by_index: rig2d.RigSet.PlayOptions(u16) = undefined;
            inline for (@typeInfo(@TypeOf(options)).@"struct".field_names) |name| {
                @field(by_index, name) = if (comptime std.mem.eql(u8, name, "mask")) if (options.mask) |mask| mask.index else null else @field(options, name);
            }
            self.rigs.play(rig.played, resolved, by_index) catch |err| switch (err) {
                error.HandleStale, error.HandleInvalid => unreachable,
                else => |e| return e,
            };
        }

        /// What `setRigSpeed`, `setRigTime` and `advanceRig` refuse beside `RigError`: a layer from
        /// `rig2d.RigSet.max_layers` on, and one playing no clip.
        pub const RigPlaybackError = RigError || error{ RigLayerOutOfRange, PlaybackMissing };

        /// The clip on `id`'s rig's `layer` played at `speed` from now on — 1 its own pace, in place of a
        /// speed fitted to a duration — with no restart and any fade kept, the clip fading in the one changed
        /// (`rig2d.RigSet.setSpeed`), every other layer's clock its own. Not finite or below 0 is
        /// `error.PlaySpeedInvalid`.
        pub fn setRigSpeed(self: *World2D, id: Id, layer: u8, speed: f32) (RigPlaybackError || error{PlaySpeedInvalid})!void {
            const rig = try self.findRig(id);
            self.rigs.setSpeed(rig.played, layer, speed) catch |err| switch (err) {
                error.HandleStale, error.HandleInvalid => unreachable,
                else => |e| return e,
            };
        }

        /// Where the clip on `id`'s rig's `layer` is, in its seconds — the clip fading in, during a fade —
        /// or `null` with none playing.
        pub fn rigTime(self: *const World2D, id: Id, layer: u8) (RigError || error{RigLayerOutOfRange})!?f32 {
            const rig = try self.findRig(id);
            const playback = self.rigs.playback(rig.played, layer) catch |err| switch (err) {
                error.HandleStale, error.HandleInvalid => unreachable,
                else => |e| return e,
            } orelse return null;
            return playback.time;
        }

        /// The clip on `id`'s rig's `layer` moved to `seconds` of it from the next step, with no restart and
        /// any fade kept, passing no event (`rig2d.RigSet.setTime`): wrapped into a looped clip's length, a
        /// time outside 0 to its duration refused for a clip played once, as not finite is
        /// (`error.PlayStartOutOfRange`).
        pub fn setRigTime(self: *World2D, id: Id, layer: u8, seconds: f32) (RigPlaybackError || error{PlayStartOutOfRange})!void {
            const rig = try self.findRig(id);
            self.rigs.setTime(rig.played, layer, seconds) catch |err| switch (err) {
                error.HandleStale, error.HandleInvalid => unreachable,
                else => |e| return e,
            };
        }

        /// The clip on `id`'s rig's `layer` moved on by `seconds` of its own time, not its speed's — a walk
        /// by the distance moved over its stride — while the other layers keep their clocks, its events
        /// reported in the next step's `rig_events` as a step's are, its fade kept to the steps' time
        /// (`rig2d.RigSet.advance`). Not finite or below 0 is `error.PlayAdvanceInvalid`.
        pub fn advanceRig(self: *World2D, id: Id, layer: u8, seconds: f32) (RigPlaybackError || std.mem.Allocator.Error || error{PlayAdvanceInvalid})!void {
            const rig = try self.findRig(id);
            self.rigs.advance(rig.played, layer, seconds) catch |err| switch (err) {
                error.HandleStale, error.HandleInvalid => unreachable,
                else => |e| return e,
            };
        }

        /// What `id`'s rig's layer plays stopped from the next step, at once or fading out over what is under
        /// it (`rig2d.RigSet.stop`): with every layer stopped it stands at rest, its overrides and swaps
        /// kept. A layer from `rig2d.RigSet.max_layers` on is `error.RigLayerOutOfRange`, a fade not finite or
        /// below 0 `error.PlayFadeInvalid`.
        pub fn stopRig(self: *World2D, id: Id, options: rig2d.RigSet.StopOptions) (RigError || error{ RigLayerOutOfRange, PlayFadeInvalid })!void {
            const rig = try self.findRig(id);
            self.rigs.stop(rig.played, options) catch |err| switch (err) {
                error.HandleStale, error.HandleInvalid => unreachable,
                else => |e| return e,
            };
        }

        /// How much `id`'s rig's `layer` counts from the next step, from 0 to 1, whatever it plays then or
        /// later (`rig2d.RigSet.setLayerWeight`): a layer from `rig2d.RigSet.max_layers` on is
        /// `error.RigLayerOutOfRange`, a weight outside 0 to 1 `error.RigLayerWeightInvalid`.
        pub fn setRigLayerWeight(self: *World2D, id: Id, layer: u8, weight: f32) (RigError || error{ RigLayerOutOfRange, RigLayerWeightInvalid })!void {
            const rig = try self.findRig(id);
            self.rigs.setLayerWeight(rig.played, layer, weight) catch |err| switch (err) {
                error.HandleStale, error.HandleInvalid => unreachable,
                else => |e| return e,
            };
        }

        /// Where `bone` of `id`'s rig is in the world, as the last step posed it: its origin where the bone
        /// starts, its x axis along it.
        pub fn findBoneTransform(self: *const World2D, id: Id, bone: asset.RigBone) RigError!math.Mat4f {
            const rig = try self.findRig(id);
            try self.checkId(rig, bone.rig, bone.index, .bone);
            return self.rigs.boneTransform(rig.played, bone.index) catch unreachable;
        }

        /// `bone` of `id`'s rig held at `local` — relative to its parent, in the rig's pixels and degrees —
        /// over whatever its clips say, from the next step until set again or to `null`: aiming, a cloak's
        /// spring.
        pub fn setBoneOverride(self: *World2D, id: Id, bone: asset.RigBone, local: ?rig2d.Skeleton.Local) RigError!void {
            const rig = try self.findRig(id);
            try self.checkId(rig, bone.rig, bone.index, .bone);
            self.rigs.setOverride(rig.played, bone.index, local) catch unreachable;
        }

        /// What `slot` of `id`'s rig shows under its clips from the next step: a part of its rig's, one the
        /// game added (`addRigPart`), or nothing. A clip keying the slot still shows its own while it says so.
        pub fn setRigPart(self: *World2D, id: Id, slot: asset.RigSlot, part: ?RigPart) RigError!void {
            const rig = try self.findRig(id);
            try self.checkId(rig, slot.rig, slot.index, .slot);
            const index: ?u16 = if (part) |shown| switch (shown) {
                .rig => |own| own: {
                    try self.checkId(rig, own.rig, own.index, .attachment);
                    break :own own.index;
                },
                .added => |added| added: {
                    if (added >= self.rigs.countAttachments(rig.played) catch unreachable) return error.RigIdOutOfRange;
                    break :added added;
                },
            } else null;
            self.rigs.setAttachment(rig.played, slot.index, index) catch unreachable;
        }

        /// What `addRigPart` fails with: the entity, and the renderer's resolving of the part — a shape that
        /// is not whole (`asset.Rig.ShapeError`) among it.
        pub const AddRigPartError = RigError || Renderer2D.AddRigError;

        /// A part added to `id`'s rig alone — a weapon its rig file does not name, or a shape standing in for
        /// art not yet drawn — drawn from `source`, a sprite of an atlas or a shape in one color, placed on
        /// the bone of the slot showing it, with named points; its index, which `setRigPart` takes as
        /// `.added`. Its names, color and points are copied. A shape is checked whole as a rig file's are.
        pub fn addRigPart(self: *World2D, id: Id, source: rig2d.Skeleton.Attachment.Source, placement: rig2d.Skeleton.Local, points: []const asset.Rig.Point) AddRigPartError!u16 {
            const rig = try self.findRig(id);
            // Checked before its copy is kept, which a refused shape would leave in the world's memory.
            switch (source) {
                .sprite => {},
                .shape => |shape| try shape.validate(),
            }
            const kept = try self.rig_assets.keepPart(.{ .placement = placement, .source = source, .points = points });
            // The rig's room first, so neither the renderer nor the rig holds the part without the other:
            // what fails after it — the renderer's resolving — leaves both as they were.
            self.rigs.reserveAttachment(rig.played) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                error.HandleStale, error.HandleInvalid => unreachable,
            };
            const drawn = try self.renderer.addRigPart(rig.drawn, &self.assets, drawnPart(kept));
            // Reserved above, on the entity's live rig.
            const played = self.rigs.addAttachment(rig.played, kept) catch unreachable;
            // The renderer and the rig count the rig's parts alike.
            std.debug.assert(drawn == played);
            return played;
        }

        /// What `setRigIkTarget` fails with: the entity, an id of another rig, and a constraint that is no ik.
        pub const SetIkTargetError = RigError || error{RigConstraintNotIk};

        /// The ik constraint `constraint` of `id`'s rig reaching for `target`, a point in the world, from the
        /// next step until set again or to `null` — in place of the target bone its rig names, or giving one
        /// to a constraint that names none. Kept in the world as the rig moves. A target in another rig, or on
        /// a part, is read each step (`findBoneTransform`, `findRigPoint`) and handed here: a planted foot,
        /// an off hand on a second rig's spear. `error.RigConstraintNotIk` for a transform constraint.
        pub fn setRigIkTarget(self: *World2D, id: Id, constraint: asset.RigConstraint, target: ?math.Vec2f) SetIkTargetError!void {
            const rig = try self.findRig(id);
            try self.checkId(rig, constraint.rig, constraint.index, .constraint);
            if (self.rig_assets.skeletons.get(rig.asset).?.constraints[constraint.index].kind != .ik) return error.RigConstraintNotIk;
            self.rigs.setIkTarget(rig.played, constraint.index, target) catch unreachable;
        }

        /// The point named `name` on the part `slot` of `id`'s rig shows, in the world — a blade's tip — or
        /// `null` when it shows nothing or its part has no such point.
        pub fn findRigPoint(self: *const World2D, id: Id, slot: asset.RigSlot, name: []const u8) RigError!?math.Mat4f {
            const rig = try self.findRig(id);
            try self.checkId(rig, slot.rig, slot.index, .slot);
            return self.rigs.findPoint(rig.played, slot.index, name) catch unreachable;
        }

        /// Every entity whose body is not where it is placed, placed there. Static bodies never move, and are
        /// skipped.
        fn syncBodies(self: *World2D) void {
            var it = self.entities.entries.iterator();
            while (it.next()) |entry| {
                const entity = entry.value;
                const body = self.physics.get(entity.instance.body orelse continue) orelse continue;
                if (body.kind == .static) continue;
                if (body.position.x == entity.transform.position.x and body.position.y == entity.transform.position.y and body.rotation == entity.transform.rotation) continue;
                var moved = entity.transform;
                moved.position.x = body.position.x;
                moved.position.y = body.position.y;
                moved.rotation = body.rotation;
                self.place(entry.handle, moved);
            }
        }

        /// `id` removed, with everything under it, their instances from the systems. Returns whether anything
        /// was: `false` for an entity already gone — a coin two contacts both name.
        pub fn remove(self: *World2D, id: Id) bool {
            return self.entities.remove(self, id);
        }

        /// The world's physics drawn for this frame through its renderer's lines, at `lines`' width and depth
        /// (`physics2d.Simulation.drawDebug`): every collider outlined, those touching in the last step again,
        /// and an arrow along each touching contact's normal.
        pub fn drawDebug(self: *World2D, style: physics2d.DebugStyle, lines: Renderer2D.Lines.Style) std.mem.Allocator.Error!void {
            var drawer: LinesDrawer = .{ .lines = self.renderer.lines(lines) };
            try self.physics.drawDebug(self.contacts, drawer.drawer(), style);
        }

        /// The renderer's lines as physics' `DebugDrawer`: the world, which knows both, fills the interface
        /// physics declares.
        const LinesDrawer = struct {
            lines: Renderer2D.Lines,

            fn drawer(self: *LinesDrawer) physics2d.DebugDrawer {
                return .{ .ctx = self, .vtab = &.{ .drawPolyline = drawPolyline, .drawArrow = drawArrow } };
            }

            fn drawPolyline(ctx: *anyopaque, points: []const math.Vec2f, closed: bool, color: math.Color) physics2d.DebugDrawer.Error!void {
                const self: *LinesDrawer = @ptrCast(@alignCast(ctx));
                try self.lines.drawPolyline(points, closed, color);
            }

            fn drawArrow(ctx: *anyopaque, from: math.Vec2f, to: math.Vec2f, color: math.Color) physics2d.DebugDrawer.Error!void {
                const self: *LinesDrawer = @ptrCast(@alignCast(ctx));
                try self.lines.drawArrow(from, to, color);
            }
        };

        /// The world rendered onto `canvas` — its group, and whatever was drawn into the renderer for this
        /// frame — `step_fraction` of a step past the last (`onRender`'s): each entity that moved in the last
        /// step drawn that far from where it was when the step began to where it is, and through the camera
        /// blended the same way (`cameras.Camera.lerp`). Then every source moved since the last frame handed
        /// to the mixer where its entity is (`SourceSet.flush`), not blended: what is heard is where things
        /// are. The last world call of the frame.
        pub fn render(self: *World2D, frame: rendering.Frame, canvas: core.WindowSystem.Canvas, step_fraction: f32) RenderError!void {
            self.entities.drawBetweenSteps(self, step_fraction);
            const camera = cameras.Camera.lerp(self.previous_camera, self.camera, step_fraction);
            try self.renderer.render(frame, self.group, camera, try canvas.target(), (try canvas.contentScale()).y);
            if (self.sources) |*sources| sources.flush();
        }
    };
}
