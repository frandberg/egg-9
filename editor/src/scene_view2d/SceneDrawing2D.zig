//! The editor's view of the scene it edits: what each entity draws, the rectangle it covers, what it
//! collides with, and which one is under a point — read from the authored components every frame,
//! since the editor shows the scene without running its game.
//!
//! **The editor's, not the engine's** (`editor/CLAUDE.md`, drawing): it interprets the scene a second
//! time, beside the game's own interpretation, and the picking, outlining and caching on top are
//! editor choices. It is built on the per-component engine functions every host shares —
//! `renderer2d.sprite` resolution, `renderer2d.tilemap.buildQuads`, `renderer2d.text.buildQuads`,
//! `physics2d.tilemap.describeBodies`, `math.Grid`, `BodyDesc.placeAt`.
//!
//! **Stacked as a game stacks them.** Which of two things at one depth is on top is the renderer's key
//! (`Renderer2D.Quad.sort_order`: a tilemap's tiles are the backdrop, below a sprite), then submission
//! order, and each kind is walked in scene order — uuid order, which every `Scene2D` is kept in, as a
//! game walking its scene does.
//!
//! Over the engine's scene (`engine.scene2d.Scene2D`): `Sprite`, `Tilemap`, `Text` and `Shape` are drawn,
//! `Light`s cast, a `Source`'s reach found, `BodyDesc` and `TilemapCollider` outlined and collided, each
//! placed where its hierarchy puts it in the world (`Drawn`). Assets come from an `AssetSet` the caller passes in on each call.
//!
//! **What is on the screen layer is drawn there**, as the game draws it — at the view's corners and
//! scale, whatever the camera does — and is picked, outlined and moved where it shows: its placement
//! in the output's pixels, seen through the camera (`findPlacement`), so every rectangle here is the
//! world's.

const std = @import("std");
const engine = @import("egg-9");
const TileEdits = @import("../document/TileEdits.zig");
const AnimatorEdits = @import("../document/AnimatorEdits.zig");

const math = engine.math;
const storage = engine.scene.storage;
const AssetSet = engine.AssetSet;
const Renderer2D = engine.renderer2d.Renderer2D;
const Sprite = engine.renderer2d.sprite.Sprite;
const Animation = engine.animation.Animation;
const Animator = engine.animation.Animator;
const tilemaps = engine.renderer2d.tilemap;
const texts = engine.renderer2d.text;
const shapes = engine.renderer2d.shape;
const screen = engine.renderer2d.screen;
const physics2d = engine.physics2d;

const EntityUuid = engine.asset.EntityUuid;
const Tilemap = tilemaps.Tilemap;
const TilemapCollider = physics2d.tilemap.TilemapCollider;
const Text = texts.Text;
const PointLight = Renderer2D.PointLight;

const Scene2D = engine.scene2d.Scene2D;
const Hierarchy = engine.scene.Hierarchy(engine.scene2d.Scene2D);
const TileQuery = Scene2D.ConstQuery(&.{ .transform, .tilemap });
const SpriteQuery = Scene2D.ConstQuery(&.{ .transform, .sprite });
const TextQuery = Scene2D.ConstQuery(&.{ .transform, .text });
const ShapeQuery = Scene2D.ConstQuery(&.{ .transform, .shape });
const LightQuery = Scene2D.ConstQuery(&.{ .transform, .light });
const SourceQuery = Scene2D.ConstQuery(&.{ .transform, .source });

const SceneDrawing2D = @This();

const log = std.log.scoped(.editor);

allocator: std.mem.Allocator,
/// Seconds the edit view has shown: the time its animations play at, so a scene being edited moves as
/// it will in play. Advanced by the view each frame.
clock: f32 = 0,
/// Each drawn tilemap's quads and bounds, and each colliding one's bodies, rebuilt when its
/// component or its world placement changes — its own transform's or an ancestor's — or its map's
/// revision (`TileEdits.revision`). A failure is kept too, with nothing built, so it is reported once
/// rather than every frame. Pruned each `draw` of entities that no longer have the component, so a
/// deleted map's quads go with it.
tiles: std.AutoHashMapUnmanaged(EntityUuid, Tiles) = .empty,
tile_bodies: std.AutoHashMapUnmanaged(EntityUuid, TileBodies) = .empty,
/// Each text's glyph quads and the rectangle it covers, rebuilt when its component or world placement
/// changes — a string being typed is a rebuild per keystroke, a few dozen quads — and pruned as tiles
/// are.
writing: std.AutoHashMapUnmanaged(EntityUuid, Writing) = .empty,
/// Each sprite that could not be resolved as authored, with the components it failed with: asked
/// again only once either changes or the assets are reloaded, so a name its atlas lacks is logged
/// once rather than every frame. Pruned as tiles are.
refused: std.AutoHashMapUnmanaged(EntityUuid, Refused) = .empty,
/// Each backdrop texture that could not be loaded, with why: asked again only once the assets are
/// reloaded, so a texture that cannot be decoded is read and logged once rather than every frame.
refused_backdrops: std.AutoHashMapUnmanaged(engine.asset.TextureHandle, engine.Assets.Error) = .empty,
/// Each animator a sprite is drawn by that is not being edited, read once from its file — `null` for one
/// that could not be, logged once — until the assets are reloaded.
animators: std.AutoHashMapUnmanaged(engine.asset.AnimatorHandle, ?Animator) = .empty,

/// Why a sprite draws nothing: no entity, transform, sprite or place to show it; what its atlas or
/// texture refuses, a frame its atlas lacks; and out of memory.
pub const SpriteError = engine.renderer2d.sprite.LookupError || std.mem.Allocator.Error || error{ EntityUnknown, TransformMissing, SpriteMissing, EntityNotShown };
/// Why a tilemap draws nothing: what its map, atlas or sprites refuse.
pub const TilesError = engine.renderer2d.tilemap.BuildError;
/// Why a text draws nothing: what its font refuses, and a string that is no UTF-8.
pub const WritingError = engine.Assets.Error || engine.renderer2d.text.Layout.Error;
/// Why an entity's tilemap or text drew nothing (`findFailure`).
pub const Failure = TilesError || WritingError;

pub const Tiles = struct {
    component: Tilemap,
    /// Where the map is in the world: a parent moving rebuilds it as the map's own move does.
    transform: math.Transform2D,
    quads: []Renderer2D.Quad = &.{},
    bounds: math.Transform2D = undefined,
    failure: ?TilesError = null,
    /// The map's revision this was built from.
    revision: u32,
};

pub const TileBodies = struct {
    component: TilemapCollider,
    transform: math.Transform2D,
    /// Where the bodies the game would make for it collide (`physics2d.tilemap.describeBodies`).
    bodies: []physics2d.Placed = &.{},
    failure: ?engine.Assets.Error = null,
    revision: u32,
};

pub const Writing = struct {
    component: Text,
    transform: math.Transform2D,
    quads: []Renderer2D.Quad = &.{},
    /// The rectangle it covers (`text.measureBounds`): `null` when it draws nothing.
    bounds: ?math.Transform2D = null,
    failure: ?WritingError = null,
};

pub const Refused = struct {
    sprite: Sprite,
    animation: ?Animation,
    /// The revision of the animation's animator (`AnimatorEdits.revision`): an edit to it may fix it.
    animator_revision: u32,
    /// Why the sprite draws nothing; `null` when it draws standing, its animation the atlas's to lack.
    failure: ?SpriteError,

    fn isFor(self: Refused, sprite: Sprite, animation: ?Animation, animator_revision: u32) bool {
        return storage.eql(Sprite, self.sprite, sprite) and storage.eql(?Animation, self.animation, animation) and
            self.animator_revision == animator_revision;
    }
};

/// A scene as drawn: its entities, each where its hierarchy places it in the world — the scene as
/// the game will load it (`Parts2D.resolved`) and that scene's `Document.hierarchy` — and the screen
/// its screen layer is on, if it is shown on one.
pub const Drawn = struct {
    scene: *const Scene2D,
    hierarchy: *const Hierarchy,
    /// The maps being painted, whose revisions say when a map's cells changed.
    edits: *const TileEdits,
    /// The animators being edited: a sprite is drawn by one as edited, and its revision says when it
    /// changed.
    animator_edits: *const AnimatorEdits,
    shown: ?Shown = null,
};

/// The output a scene is shown on, and the camera it is seen through.
pub const Shown = struct {
    view: screen.View,
    camera: engine.camera.Camera,

    /// The output's pixels — from its bottom-left corner, y up — as the camera shows them in the
    /// world: a pixel placement composed with this is where it shows.
    pub fn findPixelPlacement(self: Shown) math.Transform2D {
        const size = self.view.size;
        const height: f32 = @floatFromInt(size.height);
        const origin = self.camera.pixelToWorld(.{ .x = 0, .y = height }, size);
        const right = self.camera.pixelToWorld(.{ .x = 1, .y = height }, size);
        const up = self.camera.pixelToWorld(.{ .x = 0, .y = height - 1 }, size);
        const x_axis: math.Vec2f = .{ .x = right.x - origin.x, .y = right.y - origin.y };
        const y_axis: math.Vec2f = .{ .x = up.x - origin.x, .y = up.y - origin.y };
        return .{
            .position = .{ .x = origin.x, .y = origin.y, .z = 0 },
            .rotation = std.math.atan2(x_axis.y, x_axis.x),
            .scale = .{ .x = std.math.hypot(x_axis.x, x_axis.y), .y = std.math.hypot(y_axis.x, y_axis.y) },
        };
    }
};

/// Where an entity shows in the world: where its hierarchy places it or — on the screen layer — its
/// placement in the output's pixels as the camera shows them. What it is picked, outlined, framed and
/// dragged by. `null` for a screen entity of a scene shown on no screen, or one with no area yet.
pub fn findPlacement(of: Drawn, uuid: EntityUuid) ?math.Transform2D {
    if (!isOnScreen(of, uuid)) return of.hierarchy.world(uuid);
    const pixels = findPixels(of, uuid) orelse return null;
    return of.shown.?.findPixelPlacement().compose(pixels);
}

/// An entity's placement in the output's pixels, as the screen layer draws it; `null` for one in the
/// world, and for a screen entity with no screen to be on.
pub fn findPixels(of: Drawn, uuid: EntityUuid) ?math.Transform2D {
    const anchor = switch (engine.scene2d.findSpace(of.scene, of.hierarchy, uuid)) {
        .world => return null,
        .screen => |anchor| anchor,
    };
    const shown = of.shown orelse return null;
    if (shown.view.size.width == 0 or shown.view.size.height == 0) return null;
    return screen.place(of.hierarchy.world(uuid), anchor, shown.view);
}

/// Where `seen` — a placement where an entity shows, as `findPlacement` gives one — is in that entity's
/// own space: the world, or points from its anchor on the screen. What a drag writes back.
pub fn findOwnPlacement(of: Drawn, uuid: EntityUuid, seen: math.Transform2D) math.Transform2D {
    const anchor = switch (engine.scene2d.findSpace(of.scene, of.hierarchy, uuid)) {
        .world => return seen,
        .screen => |anchor| anchor,
    };
    const shown = of.shown orelse return seen;
    const pixels = shown.findPixelPlacement().localize(seen);
    return screen.convertToPoints(pixels, anchor, shown.view);
}

/// Whether an entity is on the screen layer: its own anchor's, or an ancestor's.
pub fn isOnScreen(of: Drawn, uuid: EntityUuid) bool {
    return engine.scene2d.findSpace(of.scene, of.hierarchy, uuid) != .world;
}

pub const Kind = enum { tilemap, sprite, text, shape, light, source };
pub const Item = struct { uuid: EntityUuid, kind: Kind };

pub fn init(allocator: std.mem.Allocator) SceneDrawing2D {
    return .{ .allocator = allocator };
}

pub fn deinit(self: *SceneDrawing2D) void {
    self.forgetBuilt();
    self.tiles.deinit(self.allocator);
    self.tile_bodies.deinit(self.allocator);
    self.writing.deinit(self.allocator);
    self.refused.deinit(self.allocator);
    self.refused_backdrops.deinit(self.allocator);
    self.animators.deinit(self.allocator);
}

/// Drop everything built from assets — maps' and texts' quads, maps' bodies, the sprites and backdrops
/// refused — so the next `draw` builds them again: the assets were reloaded, a quad names a page that
/// is gone, and what was refused may be there now.
pub fn forgetBuilt(self: *SceneDrawing2D) void {
    self.refused.clearRetainingCapacity();
    self.refused_backdrops.clearRetainingCapacity();
    self.animators.clearRetainingCapacity();
    var cached = self.tiles.valueIterator();
    while (cached.next()) |tiles| self.allocator.free(tiles.quads);
    self.tiles.clearRetainingCapacity();
    var cached_bodies = self.tile_bodies.valueIterator();
    while (cached_bodies.next()) |tile_bodies| self.allocator.free(tile_bodies.bodies);
    self.tile_bodies.clearRetainingCapacity();
    var cached_writing = self.writing.valueIterator();
    while (cached_writing.next()) |writing| self.allocator.free(writing.quads);
    self.writing.clearRetainingCapacity();
}

/// The entities that draw, each kind in scene order: tilemaps, then sprites, texts, shapes, lights and
/// sources — which draw nothing of the renderer's, and are the view's to show — though which kind comes
/// first decides nothing (`Quad.sort_order` does, and lights add up in any order). An entity with
/// several is visited for each.
pub fn walk(of: Drawn) Walk {
    return .{
        .tilemaps = of.scene.constQuery(&.{ .transform, .tilemap }),
        .sprites = of.scene.constQuery(&.{ .transform, .sprite }),
        .texts = of.scene.constQuery(&.{ .transform, .text }),
        .shapes = of.scene.constQuery(&.{ .transform, .shape }),
        .lights = of.scene.constQuery(&.{ .transform, .light }),
        .sources = of.scene.constQuery(&.{ .transform, .source }),
    };
}

pub const Walk = struct {
    tilemaps: TileQuery,
    sprites: SpriteQuery,
    texts: TextQuery,
    shapes: ShapeQuery,
    lights: LightQuery,
    sources: SourceQuery,

    pub fn next(self: *Walk) ?Item {
        if (self.tilemaps.next()) |item| return .{ .uuid = item.uuid, .kind = .tilemap };
        if (self.sprites.next()) |item| return .{ .uuid = item.uuid, .kind = .sprite };
        if (self.texts.next()) |item| return .{ .uuid = item.uuid, .kind = .text };
        if (self.shapes.next()) |item| return .{ .uuid = item.uuid, .kind = .shape };
        if (self.lights.next()) |item| return .{ .uuid = item.uuid, .kind = .light };
        if (self.sources.next()) |item| return .{ .uuid = item.uuid, .kind = .source };
        return null;
    }
};

/// Submit everything `of` draws to `renderer`, in `walk`'s order. An entity that cannot be
/// resolved — a sprite name its atlas lacks — is skipped; `resolveSprite` and `findFailure` say why.
/// Fails only for memory.
pub fn draw(self: *SceneDrawing2D, of: Drawn, assets: *AssetSet, renderer: *Renderer2D) std.mem.Allocator.Error!void {
    try self.prune(of);
    var walking = walk(of);
    while (walking.next()) |item| if (isOnScreen(of, item.uuid)) {
        try self.drawOnScreen(of, assets, renderer, item);
    } else switch (item.kind) {
        .tilemap => {
            // The walk finds entities with a transform and the component it names, in the world here.
            const tiles = self.resolveTiles(of, assets, item.uuid) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                error.EntityUnknown, error.TransformMissing, error.TilemapMissing => unreachable,
            };
            for (tiles.quads) |quad| try renderer.draw(quad);
        },
        .sprite => try renderer.draw(self.resolveSprite(of, assets, item.uuid) catch |err| switch (err) {
            error.OutOfMemory => |e| return e,
            else => continue,
        }),
        .text => {
            const writing = self.resolveWriting(of, assets, item.uuid) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                error.EntityUnknown, error.TransformMissing, error.EntityNotShown, error.TextMissing => unreachable,
            };
            for (writing.quads) |quad| try renderer.draw(quad);
        },
        .shape => try shapes.draw(renderer, placeShape(of, item.uuid).?),
        // Cast whether or not the view is lit: an unlit frame drops them (`Renderer2D.setEnvironment`).
        .light => try renderer.drawLight(placeLight(of, item.uuid).?),
        // Heard, not seen: the view shows its handle and reach (`findSourceReach`).
        .source => {},
    };
}

/// An entity of the screen layer drawn there, as the game draws it: its sprite, text and shape — what
/// else it has, the screen layer has not. Nothing on a scene shown on no screen.
fn drawOnScreen(self: *SceneDrawing2D, of: Drawn, assets: *AssetSet, renderer: *Renderer2D, item: Item) std.mem.Allocator.Error!void {
    const pixels = findPixels(of, item.uuid) orelse return;
    const entity = of.scene.entity(item.uuid) orelse return;
    switch (item.kind) {
        .sprite => try renderer.drawScreen(self.resolveSpriteAt(of, assets, item.uuid, pixels) catch |err| switch (err) {
            error.OutOfMemory => |e| return e,
            else => return,
        }),
        .text => {
            // Resolved where it shows, for its font, bounds and failure; written where the game writes it.
            // Its pixels were found, so it shows.
            const writing = self.resolveWriting(of, assets, item.uuid) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                error.EntityUnknown, error.TransformMissing, error.EntityNotShown, error.TextMissing => unreachable,
            };
            if (writing.failure != null) return;
            const font = assets.font(writing.component.font) orelse return;
            var placement = writing.component.placeAt(pixels);
            placement.layer = .screen;
            // Laid out already, when it was resolved.
            _ = texts.draw(renderer, font, writing.component.string.text(), placement) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                error.InvalidUtf8 => unreachable,
            };
        },
        .shape => {
            var buffer: [shapes.max_quads]Renderer2D.Quad = undefined;
            for (shapes.makeQuads(entity.shape.?.placeAt(pixels), &buffer)) |quad| try renderer.drawScreen(quad);
        },
        .tilemap, .light, .source => {},
    }
}

/// The light an entity casts, placed where it is in the world (`Light.placeAt`); `null` without both a
/// transform and a light.
pub fn placeLight(of: Drawn, uuid: EntityUuid) ?PointLight {
    const entity = of.scene.entity(uuid) orelse return null;
    const light = entity.light orelse return null;
    if (entity.transform == null) return null;
    return light.placeAt(of.hierarchy.world(uuid));
}

/// Where a source is heard from and how far: its entity's x and y in the world, as a world plays it, and
/// its spatial distances, in world units however its entity is scaled.
pub const SourceReach = struct {
    center: math.Vec2f,
    /// Within this, heard at its whole volume.
    min_distance: f32,
    /// Past this, heard no quieter.
    max_distance: f32,
};

/// The reach of an entity's source (`SourceReach`); `null` without both a transform and a source, and
/// for one on the screen layer, which a world plays unplaced, heard the same everywhere.
pub fn findSourceReach(of: Drawn, uuid: EntityUuid) ?SourceReach {
    const entity = of.scene.entity(uuid) orelse return null;
    const source = entity.source orelse return null;
    if (entity.transform == null or isOnScreen(of, uuid)) return null;
    return .{
        .center = of.hierarchy.world(uuid).xy(),
        .min_distance = source.spatial.min_distance,
        .max_distance = source.spatial.max_distance,
    };
}

/// Where an entity's shape is drawn, placed where it is in the world (`Shape.placeAt`); `null` without
/// both a transform and a shape. Four quads at most, so made afresh each frame rather than cached.
pub fn placeShape(of: Drawn, uuid: EntityUuid) ?shapes.Placement {
    const entity = of.scene.entity(uuid) orelse return null;
    const shape = entity.shape orelse return null;
    if (entity.transform == null) return null;
    return shape.placeAt(findPlacement(of, uuid) orelse return null);
}

/// Drop every cached tilemap, collider and text whose entity no longer has it — deleted, undone, its
/// component removed — freeing what was built for it.
fn prune(self: *SceneDrawing2D, of: Drawn) !void {
    var gone: std.ArrayList(EntityUuid) = .empty;
    defer gone.deinit(self.allocator);
    var drawn = self.tiles.iterator();
    while (drawn.next()) |cached| if (!of.scene.has(cached.key_ptr.*, .tilemap)) try gone.append(self.allocator, cached.key_ptr.*);
    for (gone.items) |uuid| self.allocator.free(self.tiles.fetchRemove(uuid).?.value.quads);
    gone.clearRetainingCapacity();
    var colliding = self.tile_bodies.iterator();
    while (colliding.next()) |cached| if (!of.scene.has(cached.key_ptr.*, .tilemap_collider)) try gone.append(self.allocator, cached.key_ptr.*);
    for (gone.items) |uuid| self.allocator.free(self.tile_bodies.fetchRemove(uuid).?.value.bodies);
    gone.clearRetainingCapacity();
    var written = self.writing.iterator();
    while (written.next()) |cached| if (!of.scene.has(cached.key_ptr.*, .text)) try gone.append(self.allocator, cached.key_ptr.*);
    for (gone.items) |uuid| self.allocator.free(self.writing.fetchRemove(uuid).?.value.quads);
    gone.clearRetainingCapacity();
    var refused = self.refused.keyIterator();
    while (refused.next()) |uuid| if (!of.scene.has(uuid.*, .sprite)) try gone.append(self.allocator, uuid.*);
    for (gone.items) |uuid| _ = self.refused.remove(uuid);
}

/// The quad an entity's sprite draws — as its animator's first state shows at `clock`, if it has one,
/// with no live state kept. An animator that cannot be read, or whose first state its atlas lacks, is
/// logged, and the sprite drawn standing. A sprite that cannot be resolved fails as it did the first
/// time, logged once, until its components change or `forgetBuilt`. It must have a transform and a
/// sprite.
pub fn resolveSprite(self: *SceneDrawing2D, of: Drawn, assets: *AssetSet, uuid: EntityUuid) SpriteError!Renderer2D.Quad {
    return self.resolveSpriteAt(of, assets, uuid, findPlacement(of, uuid) orelse return error.EntityNotShown);
}

/// `resolveSprite`, the sprite drawn at `transform`: where it shows, or its pixels on the screen layer.
fn resolveSpriteAt(self: *SceneDrawing2D, of: Drawn, assets: *AssetSet, uuid: EntityUuid, transform: math.Transform2D) SpriteError!Renderer2D.Quad {
    const sprites = engine.renderer2d.sprite;
    const entity = of.scene.entity(uuid) orelse return error.EntityUnknown;
    if (entity.transform == null) return error.TransformMissing;
    const authored = entity.sprite orelse return error.SpriteMissing;
    const placement = authored.placeAt(transform);
    const animator_revision = if (entity.animation) |animation| of.animator_edits.revision(animation.animator) else 0;
    const known = if (self.refused.get(uuid)) |refused| (if (refused.isFor(authored, entity.animation, animator_revision)) refused else null) else null;
    if (known) |refused| if (refused.failure) |failure| return failure;
    // An animator plays an atlas's frames: a whole texture stands, as the game's world leaves it.
    const standing = known != null or entity.animation == null or authored.source == .texture;
    if (standing) return sprites.resolve(assets, authored.source, placement) catch |err| return self.refuse(of, uuid, entity, err);
    const animation = entity.animation.?;
    const atlas = assets.loadAtlas(authored.source.atlas_sprite.atlas) catch |err| return self.refuse(of, uuid, entity, err);
    const animator = try self.findAnimator(of, assets, animation.animator);
    const frame = if (animator) |found| found.findStartFrame(atlas, if (animation.playing) self.clock else 0) else null;
    if (frame == null) {
        if (animator != null) log.warn("animator {f}: its atlas has no frame tag for its first state; the sprite is drawn standing", .{animation.animator});
        try self.refused.put(self.allocator, uuid, .{ .sprite = authored, .animation = entity.animation, .animator_revision = animator_revision, .failure = null });
        return sprites.resolve(assets, authored.source, placement) catch |failure| return self.refuse(of, uuid, entity, failure);
    }
    // Mirrored in the sprite's own frame: its x scale turned over before the placement's turn.
    var shown = placement;
    if (frame.?.mirrored) shown.scale.x = -shown.scale.x;
    return sprites.resolveFrame(atlas, frame.?.index, shown) orelse error.AtlasSpriteUnknown;
}

/// The animator `handle`: as edited, while it is, else read from its file through `assets` the first
/// time it is asked for; `null` for one that cannot be read, logged once.
fn findAnimator(self: *SceneDrawing2D, of: Drawn, assets: *AssetSet, handle: engine.asset.AnimatorHandle) std.mem.Allocator.Error!?*const Animator {
    if (of.animator_edits.get(handle)) |edited| return &edited.animator;
    const entry = try self.animators.getOrPut(self.allocator, handle);
    if (!entry.found_existing) entry.value_ptr.* = engine.scene2d.loadAnimator(self.allocator, assets.assets, handle) catch |err| switch (err) {
        error.OutOfMemory => {
            _ = self.animators.remove(handle);
            return error.OutOfMemory;
        },
        else => null,
    };
    return if (entry.value_ptr.*) |*animator| animator else null;
}

/// `failure`, kept as `entity`'s sprite's answer until its components or its animator change.
fn refuse(self: *SceneDrawing2D, of: Drawn, uuid: EntityUuid, entity: Scene2D.Entity, failure: SpriteError) SpriteError {
    // Out of memory is no answer about the sprite: kept, it would stay refused until its components changed.
    if (failure == error.OutOfMemory) return failure;
    const animator_revision = if (entity.animation) |animation| of.animator_edits.revision(animation.animator) else 0;
    self.refused.put(self.allocator, uuid, .{ .sprite = entity.sprite.?, .animation = entity.animation, .animator_revision = animator_revision, .failure = failure }) catch return error.OutOfMemory;
    return failure;
}

/// A drawn tilemap's quads and bounds, cached. Its map is loaded into `assets` the first time.
pub fn resolveTiles(self: *SceneDrawing2D, of: Drawn, assets: *AssetSet, uuid: EntityUuid) (std.mem.Allocator.Error || error{ EntityUnknown, TransformMissing, TilemapMissing })!*const Tiles {
    const entity = of.scene.entity(uuid) orelse return error.EntityUnknown;
    if (entity.transform == null) return error.TransformMissing;
    const transform = of.hierarchy.world(uuid);
    const component = entity.tilemap orelse return error.TilemapMissing;
    const revision = of.edits.revision(component.map);
    const slot = try self.tiles.getOrPut(self.allocator, uuid);
    if (slot.found_existing) {
        const cached = slot.value_ptr;
        if (cached.revision == revision and storage.eql(Tilemap, cached.component, component) and storage.eql(math.Transform2D, cached.transform, transform)) return cached;
        self.allocator.free(cached.quads);
    }
    slot.value_ptr.* = .{ .component = component, .transform = transform, .revision = revision };
    self.build(slot.value_ptr, assets) catch |err| {
        // Out of memory is not kept as the entity's failure: the next call builds it again.
        if (err == error.OutOfMemory) {
            _ = self.tiles.remove(uuid);
            return error.OutOfMemory;
        }
        slot.value_ptr.failure = err;
    };
    return slot.value_ptr;
}

fn build(self: *SceneDrawing2D, tiles: *Tiles, assets: *AssetSet) TilesError!void {
    const map = try assets.loadTilemap(tiles.component.map);
    const cells: math.Grid = .{ .placement = tiles.transform, .pitch = map.cell_size };
    tiles.quads = try tilemaps.buildQuads(self.allocator, assets, map, cells);
    tiles.bounds = cells.bounds(map.width, map.height);
}

/// A text's quads and the rectangle it covers, cached as `resolveTiles` caches a map's. Its font is
/// loaded into `assets` the first time.
pub fn resolveWriting(self: *SceneDrawing2D, of: Drawn, assets: *AssetSet, uuid: EntityUuid) (std.mem.Allocator.Error || error{ EntityUnknown, TransformMissing, EntityNotShown, TextMissing })!*const Writing {
    const entity = of.scene.entity(uuid) orelse return error.EntityUnknown;
    if (entity.transform == null) return error.TransformMissing;
    const transform = findPlacement(of, uuid) orelse return error.EntityNotShown;
    const component = entity.text orelse return error.TextMissing;
    const slot = try self.writing.getOrPut(self.allocator, uuid);
    if (slot.found_existing) {
        const cached = slot.value_ptr;
        if (storage.eql(Text, cached.component, component) and storage.eql(math.Transform2D, cached.transform, transform)) return cached;
        self.allocator.free(cached.quads);
    }
    slot.value_ptr.* = .{ .component = component, .transform = transform };
    self.buildWriting(slot.value_ptr, assets) catch |err| {
        // Out of memory is not kept as the entity's failure: the next call builds it again.
        if (err == error.OutOfMemory) {
            _ = self.writing.remove(uuid);
            return error.OutOfMemory;
        }
        slot.value_ptr.failure = err;
    };
    return slot.value_ptr;
}

fn buildWriting(self: *SceneDrawing2D, writing: *Writing, assets: *AssetSet) WritingError!void {
    const font = try assets.loadFont(writing.component.font);
    const placement = writing.component.placeAt(writing.transform);
    writing.bounds = try texts.measureBounds(font, writing.component.string.text(), placement);
    writing.quads = try texts.buildQuads(self.allocator, assets, writing.component, writing.transform);
}

/// A colliding tilemap's bodies, placed, cached as `resolveTiles` caches what one draws.
fn resolveTileBodies(self: *SceneDrawing2D, of: Drawn, assets: *AssetSet, uuid: EntityUuid) !*const TileBodies {
    const entity = of.scene.entity(uuid) orelse return error.EntityUnknown;
    if (entity.transform == null) return error.TransformMissing;
    const transform = of.hierarchy.world(uuid);
    const component = entity.tilemap_collider orelse return error.NoTilemapCollider;
    const revision = of.edits.revision(component.map);
    const slot = try self.tile_bodies.getOrPut(self.allocator, uuid);
    if (slot.found_existing) {
        const cached = slot.value_ptr;
        if (cached.revision == revision and storage.eql(TilemapCollider, cached.component, component) and storage.eql(math.Transform2D, cached.transform, transform)) return cached;
        self.allocator.free(cached.bodies);
    }
    slot.value_ptr.* = .{ .component = component, .transform = transform, .revision = revision };
    self.buildBodies(slot.value_ptr, assets) catch |err| {
        // Out of memory is not kept as the entity's failure: the next call builds it again.
        if (err == error.OutOfMemory) {
            _ = self.tile_bodies.remove(uuid);
            return error.OutOfMemory;
        }
        slot.value_ptr.failure = err;
    };
    return slot.value_ptr;
}

fn buildBodies(self: *SceneDrawing2D, tile_bodies: *TileBodies, assets: *AssetSet) !void {
    const map = try assets.loadTilemap(tile_bodies.component.map);
    const bodies = try physics2d.tilemap.describeBodies(self.allocator, map, tile_bodies.component, .{ .placement = tile_bodies.transform, .pitch = map.cell_size });
    defer self.allocator.free(bodies);
    tile_bodies.bodies = try self.allocator.alloc(physics2d.Placed, bodies.len);
    for (tile_bodies.bodies, bodies) |*placed, body| placed.* = body.desc.placeAt(body.position, tile_bodies.transform.rotation, tile_bodies.transform.scale);
}

/// The layer `backdrop` draws, its texture loaded through `assets` — or the error its texture was
/// refused with, kept until the assets reload (`forgetBuilt`) rather than loaded again each frame.
pub fn resolveBackdrop(self: *SceneDrawing2D, assets: *AssetSet, backdrop: engine.renderer2d.background.Backdrop) engine.Assets.Error!Renderer2D.BackgroundLayer {
    if (self.refused_backdrops.get(backdrop.texture)) |failure| return failure;
    return engine.renderer2d.background.resolve(assets, backdrop.texture, backdrop.placement) catch |failure| {
        if (failure != error.OutOfMemory) try self.refused_backdrops.put(self.allocator, backdrop.texture, failure);
        return failure;
    };
}

/// Why a backdrop of `texture` is not drawn, or `null` if it is or has not been tried.
pub fn findBackdropFailure(self: *const SceneDrawing2D, texture: engine.asset.TextureHandle) ?engine.Assets.Error {
    return self.refused_backdrops.get(texture);
}

/// Why an entity's tilemap or text drew nothing, if it did not. A sprite is resolved each frame
/// (`resolveSprite`), so its failure is that call's.
pub fn findFailure(self: *const SceneDrawing2D, uuid: EntityUuid, kind: Kind) ?Failure {
    return switch (kind) {
        .tilemap => (self.tiles.get(uuid) orelse return null).failure,
        .text => (self.writing.get(uuid) orelse return null).failure,
        .sprite, .shape, .light, .source => null,
    };
}

/// The rectangle an entity draws over, as the transform of a unit quad: its sprite's quad, the whole
/// of its tilemap, empty cells included, what its text covers, its shape's rectangle — a circle's
/// square — the square its light reaches, or the square its source is heard at whole volume in — a point
/// where it shows for a source on the screen layer. `null` if it draws nothing that resolves.
pub fn measureBounds(self: *SceneDrawing2D, of: Drawn, assets: *AssetSet, uuid: EntityUuid) ?math.Transform2D {
    if (of.scene.has(uuid, .sprite)) {
        if (self.resolveSprite(of, assets, uuid)) |quad| return quad.transform else |_| {}
    }
    if (of.scene.has(uuid, .tilemap)) {
        const tiles = self.resolveTiles(of, assets, uuid) catch return null;
        if (tiles.failure == null) return tiles.bounds;
    }
    if (of.scene.has(uuid, .text)) {
        const writing = self.resolveWriting(of, assets, uuid) catch return null;
        if (writing.bounds) |covered| return covered;
    }
    if (placeShape(of, uuid)) |placement| return placement.transform;
    if (placeLight(of, uuid)) |light| {
        const reach = light.measureBounds();
        return .{
            .position = .{ .x = light.position.x, .y = light.position.y, .z = of.hierarchy.world(uuid).position.z },
            .rotation = 0,
            .scale = .{ .x = reach.max.x - reach.min.x, .y = reach.max.y - reach.min.y },
        };
    }
    if (findSourceReach(of, uuid)) |reach| return .{
        .position = .{ .x = reach.center.x, .y = reach.center.y, .z = of.hierarchy.world(uuid).position.z },
        .rotation = 0,
        .scale = .{ .x = 2 * reach.min_distance, .y = 2 * reach.min_distance },
    };
    if (of.scene.has(uuid, .source)) if (findPlacement(of, uuid)) |shows| return .{
        .position = shows.position,
        .rotation = 0,
        .scale = .{ .x = 0, .y = 0 },
    };
    return null;
}

/// The entity drawn on top at `point`, or `null` over empty space — by drawn rectangle, since
/// every entity is drawn and not every one collides. A light's or a source's handle, `handle` world
/// units across, is picked first (`pickHandle`).
pub fn pick(self: *SceneDrawing2D, of: Drawn, assets: *AssetSet, point: math.Vec2f, handle: f32) ?EntityUuid {
    if (pickHandle(of, point, handle)) |uuid| return uuid;
    // The screen layer is over everything the world draws, so what is on it is picked first.
    var on_screen: Topmost = .{};
    var in_world: Topmost = .{};
    var walking = walk(of);
    while (walking.next()) |item| {
        const topmost = if (isOnScreen(of, item.uuid)) &on_screen else &in_world;
        switch (item.kind) {
            .sprite => {
                const quad = self.resolveSprite(of, assets, item.uuid) catch continue;
                topmost.consider(item.uuid, quad.transform, quad.sort_order, point);
            },
            .tilemap => {
                const tiles = self.resolveTiles(of, assets, item.uuid) catch continue;
                if (tiles.failure != null) continue;
                topmost.consider(item.uuid, tiles.bounds, tilemaps.backdrop_sort_order, point);
            },
            // Anywhere in the rectangle the text covers, between its letters too: one entity, not a
            // hunt for a stroke.
            .text => {
                const writing = self.resolveWriting(of, assets, item.uuid) catch continue;
                const covered = writing.bounds orelse continue;
                topmost.consider(item.uuid, covered, (texts.Placement{}).sort_order, point);
            },
            // Anywhere in its rectangle — a circle's square, an outline's hole — as a text is.
            .shape => {
                const placement = placeShape(of, item.uuid) orelse continue;
                topmost.consider(item.uuid, placement.transform, placement.sort_order, point);
            },
            // By its handle alone: what it reaches is most of the screen around it.
            .light, .source => {},
        }
    }
    return on_screen.best orelse in_world.best;
}

/// The light or source whose handle — a square `handle` world units across at its center, a light's in
/// the world, a source's where its entity shows — is under `point`, the nearest of two that overlap.
/// Handles are the view's, drawn over the scene, so one is picked ahead of anything drawn: a light
/// inside a sprite is still reachable, and one with nothing else to show has only its handle to be
/// picked by.
pub fn pickHandle(of: Drawn, point: math.Vec2f, handle: f32) ?EntityUuid {
    var topmost: Topmost = .{};
    const size: math.Vec2f = .{ .x = handle, .y = handle };
    var lights = of.scene.constQuery(&.{ .transform, .light });
    while (lights.next()) |item| topmost.consider(item.uuid, .{ .position = of.hierarchy.world(item.uuid).position, .rotation = 0, .scale = size }, 0, point);
    var sources = of.scene.constQuery(&.{ .transform, .source });
    while (sources.next()) |item| {
        const shows = findPlacement(of, item.uuid) orelse continue;
        topmost.consider(item.uuid, .{ .position = shows.position, .rotation = 0, .scale = size }, 0, point);
    }
    return topmost.best;
}

/// Where an entity collides, as the shapes the game's bodies would have: its `body`, and its
/// tilemap collider's merged boxes. Appended to `out`.
pub fn appendColliders(self: *SceneDrawing2D, of: Drawn, assets: *AssetSet, uuid: EntityUuid, out: *std.ArrayList(physics2d.Placed)) std.mem.Allocator.Error!void {
    const entity = of.scene.entity(uuid) orelse return;
    if (entity.transform == null) return;
    if (entity.body) |desc| {
        const world = of.hierarchy.world(uuid);
        try out.append(self.allocator, desc.placeAt(world.xy(), world.rotation, world.scale));
    }
    if (entity.tilemap_collider != null) {
        const tile_bodies = self.resolveTileBodies(of, assets, uuid) catch |err| switch (err) {
            error.OutOfMemory => |e| return e,
            else => return,
        };
        try out.appendSlice(self.allocator, tile_bodies.bodies);
    }
}

/// The topmost of what is considered, ranked as the renderer stacks: the nearest — smallest `z`, since
/// it draws farthest first — then the higher `sort_order`, then the later in walk order, which the
/// sort's stability draws over the earlier.
pub const Topmost = struct {
    best: ?EntityUuid = null,
    best_z: f32 = std.math.inf(f32),
    best_order: i16 = std.math.minInt(i16),

    pub fn consider(self: *Topmost, uuid: EntityUuid, covered: math.Transform2D, sort_order: i16, point: math.Vec2f) void {
        if (!covered.contains(point)) return;
        const z = covered.position.z;
        const on_top = z < self.best_z or (z == self.best_z and sort_order >= self.best_order);
        if (!on_top) return;
        self.best = uuid;
        self.best_z = z;
        self.best_order = sort_order;
    }
};

fn testUuid(n: u8) EntityUuid {
    return EntityUuid.fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

test "the topmost is the nearest, and the later of two at one depth" {
    const at = struct {
        fn quad(z: f32) math.Transform2D {
            return .{ .position = .{ .x = 0, .y = 0, .z = z }, .rotation = 0, .scale = .{ .x = 2, .y = 2 } };
        }
    }.quad;
    var topmost: Topmost = .{};
    // In draw order: a and b at one depth, b after; c farther; d nearer but elsewhere.
    topmost.consider(testUuid(1), at(0.5), 0, .{ .x = 0, .y = 0 });
    topmost.consider(testUuid(2), at(0.5), 0, .{ .x = 0, .y = 0 });
    topmost.consider(testUuid(3), at(0.6), 0, .{ .x = 0, .y = 0 });
    topmost.consider(testUuid(4), at(0.1), 0, .{ .x = 5, .y = 5 });
    try std.testing.expect(topmost.best.?.eql(testUuid(2)));
}

test "a sprite is picked over a tilemap at its depth, whichever is walked later" {
    const at = math.Transform2D{ .position = .{ .x = 0, .y = 0, .z = 0.5 }, .rotation = 0, .scale = .{ .x = 2, .y = 2 } };
    const sprite_order = (Renderer2D.Quad{ .transform = at, .texture = .next() }).sort_order;
    var topmost: Topmost = .{};
    topmost.consider(testUuid(1), at, sprite_order, .{ .x = 0, .y = 0 });
    topmost.consider(testUuid(2), at, tilemaps.backdrop_sort_order, .{ .x = 0, .y = 0 });
    try std.testing.expect(topmost.best.?.eql(testUuid(1)));
}

test "each kind is walked in uuid order" {
    var authored = Scene2D.init(std.testing.allocator);
    defer authored.deinit();
    const transform: math.Transform2D = .{ .position = .{ .x = 0, .y = 0, .z = 0.5 } };
    const drawn: Sprite = .{ .source = .{ .atlas_sprite = .{ .atlas = .fromInt(0x00000000_0000_4000_8000_0000000000a1), .name = .{} } } };
    const tilemap: Tilemap = .{ .map = .fromInt(0x00000000_0000_4000_8000_0000000000a2) };
    try authored.put(testUuid(5), .{ .transform = transform, .tilemap = tilemap });
    try authored.put(testUuid(3), .{ .transform = transform, .sprite = drawn });
    try authored.put(testUuid(4), .{ .transform = transform, .tilemap = tilemap });
    try authored.put(testUuid(2), .{ .transform = transform, .sprite = drawn });
    try authored.put(testUuid(1), .{ .transform = transform, .sprite = drawn });
    const written: Text = .{ .font = .fromInt(0x00000000_0000_4000_8000_0000000000a3), .string = try .fromText("sign") };
    try authored.put(testUuid(7), .{ .transform = transform, .text = written });
    try authored.put(testUuid(6), .{ .transform = transform, .text = written });
    try authored.put(testUuid(9), .{ .transform = transform, .light = .{} });
    try authored.put(testUuid(8), .{ .transform = transform, .light = .{} });
    try authored.put(testUuid(11), .{ .transform = transform, .shape = .{} });
    try authored.put(testUuid(10), .{ .transform = transform, .shape = .{} });
    try authored.put(testUuid(13), .{ .transform = transform, .source = .{ .sound = .fromInt(0x00000000_0000_4000_8000_0000000000c1) } });
    try authored.put(testUuid(12), .{ .transform = transform, .source = .{ .sound = .fromInt(0x00000000_0000_4000_8000_0000000000c1) } });

    // Submission order is the tie-break left after depth and `sort_order`, which only ever falls
    // between two of a kind: so each kind must come in the order a game walking the scene meets it.
    var sprites: std.ArrayList(u8) = .empty;
    defer sprites.deinit(std.testing.allocator);
    var maps: std.ArrayList(u8) = .empty;
    defer maps.deinit(std.testing.allocator);
    var words: std.ArrayList(u8) = .empty;
    defer words.deinit(std.testing.allocator);
    var glows: std.ArrayList(u8) = .empty;
    defer glows.deinit(std.testing.allocator);
    var figures: std.ArrayList(u8) = .empty;
    defer figures.deinit(std.testing.allocator);
    var speakers: std.ArrayList(u8) = .empty;
    defer speakers.deinit(std.testing.allocator);
    var placed = try Hierarchy.build(std.testing.allocator, &authored, .fail);
    defer placed.deinit();
    // A walk reads no edits.
    var walking = SceneDrawing2D.walk(.{ .scene = &authored, .hierarchy = &placed, .edits = undefined, .animator_edits = undefined });
    while (walking.next()) |item| {
        const list = switch (item.kind) {
            .sprite => &sprites,
            .tilemap => &maps,
            .text => &words,
            .shape => &figures,
            .light => &glows,
            .source => &speakers,
        };
        try list.append(std.testing.allocator, @intCast(item.uuid.value & 0xff));
    }
    try std.testing.expectEqualSlices(u8, &.{ 1, 2, 3 }, sprites.items);
    try std.testing.expectEqualSlices(u8, &.{ 4, 5 }, maps.items);
    try std.testing.expectEqualSlices(u8, &.{ 6, 7 }, words.items);
    try std.testing.expectEqualSlices(u8, &.{ 8, 9 }, glows.items);
    try std.testing.expectEqualSlices(u8, &.{ 10, 11 }, figures.items);
    try std.testing.expectEqualSlices(u8, &.{ 12, 13 }, speakers.items);
}

test "a shape is picked and bounded by its rectangle, where its parent puts it, and the nearer of two" {
    // Nothing to load: a shape needs no asset.
    const vtab = comptime @import("../assets/assets_overlay.zig").fake(struct {});
    var owned = AssetSet.init(std.testing.allocator, .{ .ctx = undefined, .vtab = &vtab });
    defer owned.deinit();
    var authored = Scene2D.init(std.testing.allocator);
    defer authored.deinit();
    // A circle of radius 1 at (3, 0), by a parent scaled 2 there: radius 2, its square 4 across.
    try authored.put(testUuid(1), .{ .transform = .{ .position = .{ .x = 3, .y = 0, .z = 0.5 }, .scale = .{ .x = 2, .y = 2 } } });
    try authored.put(testUuid(2), .{ .parent = testUuid(1), .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } }, .shape = .{ .kind = .{ .circle = .{ .radius = 1 } } } });
    // An outlined rectangle 4 by 2 at (-4, 0), and a small one nearer, overlapping its left side.
    try authored.put(testUuid(3), .{ .transform = .{ .position = .{ .x = -4, .y = 0, .z = 0.5 } }, .shape = .{ .kind = .{ .rectangle = .{ .size = .{ .x = 4, .y = 2 } } }, .outline = .{} } });
    try authored.put(testUuid(4), .{ .transform = .{ .position = .{ .x = -5.5, .y = 0, .z = 0.25 } }, .shape = .{ .kind = .{ .rectangle = .{ .size = .{ .x = 0.5, .y = 0.5 } } } } });
    var placed = try Hierarchy.build(std.testing.allocator, &authored, .fail);
    defer placed.deinit();
    var edits: TileEdits = .init(std.testing.allocator, undefined);
    defer edits.deinit();
    var animator_edits: AnimatorEdits = .init(std.testing.allocator, undefined);
    defer animator_edits.deinit();
    var drawing: SceneDrawing2D = .init(std.testing.allocator);
    defer drawing.deinit();
    const of: Drawn = .{ .scene = &authored, .hierarchy = &placed, .edits = &edits, .animator_edits = &animator_edits };

    const square = drawing.measureBounds(of, &owned, testUuid(2)).?;
    try std.testing.expectEqual(math.Vec2f{ .x = 4, .y = 4 }, square.scale);
    try std.testing.expectEqual(@as(f32, 3), square.position.x);
    // Its square's corner, outside the circle itself: still the circle.
    try std.testing.expect(drawing.pick(of, &owned, .{ .x = 4.8, .y = 1.8 }, 0.1).?.eql(testUuid(2)));
    try std.testing.expectEqual(@as(?EntityUuid, null), drawing.pick(of, &owned, .{ .x = 5.2, .y = 0 }, 0.1));
    // The outline's hole is the rectangle's.
    try std.testing.expect(drawing.pick(of, &owned, .{ .x = -4, .y = 0 }, 0.1).?.eql(testUuid(3)));
    try std.testing.expect(drawing.pick(of, &owned, .{ .x = -5.5, .y = 0 }, 0.1).?.eql(testUuid(4)));
}

test "a screen entity shows at the output's corner whatever the camera, is picked over the world, and a drag there is points" {
    const vtab = comptime @import("../assets/assets_overlay.zig").fake(struct {});
    var owned = AssetSet.init(std.testing.allocator, .{ .ctx = undefined, .vtab = &vtab });
    defer owned.deinit();
    var authored = Scene2D.init(std.testing.allocator);
    defer authored.deinit();
    // A wide floor through the world's origin, and a 40-point square 50 points in from the top-left.
    try authored.put(testUuid(1), .{ .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0.5 } }, .shape = .{ .kind = .{ .rectangle = .{ .size = .{ .x = 20, .y = 20 } } } } });
    const hud: math.Transform2D = .{ .position = .{ .x = 50, .y = -50, .z = 0 } };
    try authored.put(testUuid(2), .{ .transform = hud, .shape = .{ .kind = .{ .rectangle = .{ .size = .{ .x = 40, .y = 40 } } } }, .screen_anchor = .{ .anchor = .top_left } });
    var placed = try Hierarchy.build(std.testing.allocator, &authored, .fail);
    defer placed.deinit();
    var edits: TileEdits = .init(std.testing.allocator, undefined);
    defer edits.deinit();
    var animator_edits: AnimatorEdits = .init(std.testing.allocator, undefined);
    defer animator_edits.deinit();
    var drawing: SceneDrawing2D = .init(std.testing.allocator);
    defer drawing.deinit();
    // An 800 by 600 output at two pixels a point, seen at 100 pixels a unit, centered on the origin.
    const camera: engine.camera.Camera = .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 100 } }) };
    const of: Drawn = .{ .scene = &authored, .hierarchy = &placed, .edits = &edits, .animator_edits = &animator_edits, .shown = .{ .view = .{ .size = .{ .width = 800, .height = 600 }, .content_scale = 2 }, .camera = camera } };

    // 100 pixels in and 100 down from the top: 300 left of the center and 200 above it, 3 and 2 units.
    const shows = findPlacement(of, testUuid(2)).?;
    try std.testing.expectApproxEqAbs(@as(f32, -3), shows.position.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 2), shows.position.y, 1e-5);
    // 80 pixels across: 0.8 units, wherever the floor is under it.
    try std.testing.expectApproxEqAbs(@as(f32, 0.8), drawing.measureBounds(of, &owned, testUuid(2)).?.scale.x, 1e-5);
    try std.testing.expect(drawing.pick(of, &owned, .{ .x = -3, .y = 2 }, 0.1).?.eql(testUuid(2)));
    try std.testing.expect(drawing.pick(of, &owned, .{ .x = -3.5, .y = 2 }, 0.1).?.eql(testUuid(1)));
    // Dragged one unit right where it shows: 100 pixels, 50 points.
    var dragged = shows;
    dragged.position.x += 1;
    const own = findOwnPlacement(of, testUuid(2), dragged);
    try std.testing.expectApproxEqAbs(@as(f32, 100), own.position.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, -50), own.position.y, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 1), own.scale.x, 1e-5);
}

test "a light is picked by its handle where it is in the world, over what is drawn, and the nearest of two" {
    var authored = Scene2D.init(std.testing.allocator);
    defer authored.deinit();
    // The nearer first in walk order, so the later one would win a tie.
    try authored.put(testUuid(1), .{ .transform = .{ .position = .{ .x = 0.1, .y = 0, .z = 0.2 } }, .light = .{} });
    try authored.put(testUuid(2), .{ .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0.5 } }, .light = .{ .kind = .{ .point = .{ .radius = 4 } } } });
    // At (3, 0) by its parent: its own transform puts it at the parent's origin.
    try authored.put(testUuid(4), .{ .transform = .{ .position = .{ .x = 3, .y = 0, .z = 0.25 } } });
    try authored.put(testUuid(3), .{ .parent = testUuid(4), .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0.25 } }, .light = .{} });
    var placed = try Hierarchy.build(std.testing.allocator, &authored, .fail);
    defer placed.deinit();
    // Picking a light reads no edits.
    const of: Drawn = .{ .scene = &authored, .hierarchy = &placed, .edits = undefined, .animator_edits = undefined };
    // Inside the big light's reach, outside every handle: nothing.
    try std.testing.expectEqual(@as(?EntityUuid, null), pickHandle(of, .{ .x = 1.5, .y = 0 }, 0.5));
    try std.testing.expect(pickHandle(of, .{ .x = 3.15, .y = 0.15 }, 0.5).?.eql(testUuid(3)));
    try std.testing.expect(pickHandle(of, .{ .x = 0.05, .y = 0 }, 0.5).?.eql(testUuid(1)));
    // A smaller handle reaches less far.
    try std.testing.expectEqual(@as(?EntityUuid, null), pickHandle(of, .{ .x = 3.15, .y = 0.15 }, 0.2));
}

test "a source is picked by its handle where its entity shows, over what is drawn, and heard across its reach where its entity is" {
    const vtab = comptime @import("../assets/assets_overlay.zig").fake(struct {});
    var owned = AssetSet.init(std.testing.allocator, .{ .ctx = undefined, .vtab = &vtab });
    defer owned.deinit();
    var authored = Scene2D.init(std.testing.allocator);
    defer authored.deinit();
    const hum: engine.asset.SoundHandle = .fromInt(0x00000000_0000_4000_8000_0000000000c1);
    // At (4, 1) by a parent stretched three times: its reach is in world units all the same.
    try authored.put(testUuid(1), .{ .transform = .{ .position = .{ .x = 4, .y = 1, .z = 0.5 }, .scale = .{ .x = 3, .y = 3 } } });
    try authored.put(testUuid(2), .{ .parent = testUuid(1), .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } }, .source = .{ .sound = hum, .spatial = .{ .min_distance = 2, .max_distance = 9 } } });
    // A floor nearer than it, under its handle.
    try authored.put(testUuid(3), .{ .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0.1 } }, .shape = .{ .kind = .{ .rectangle = .{ .size = .{ .x = 20, .y = 20 } } } } });
    // A source on the screen layer, 50 points in from the top-left: heard unplaced.
    try authored.put(testUuid(4), .{ .transform = .{ .position = .{ .x = 50, .y = -50, .z = 0 } }, .source = .{ .sound = hum }, .screen_anchor = .{ .anchor = .top_left } });
    var placed = try Hierarchy.build(std.testing.allocator, &authored, .fail);
    defer placed.deinit();
    var edits: TileEdits = .init(std.testing.allocator, undefined);
    defer edits.deinit();
    var animator_edits: AnimatorEdits = .init(std.testing.allocator, undefined);
    defer animator_edits.deinit();
    var drawing: SceneDrawing2D = .init(std.testing.allocator);
    defer drawing.deinit();
    // As the screen-layer test sees it: 800 by 600 at two pixels a point, 100 pixels a unit, so the
    // screen source shows at (-3, 2).
    const camera: engine.camera.Camera = .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 100 } }) };
    const of: Drawn = .{ .scene = &authored, .hierarchy = &placed, .edits = &edits, .animator_edits = &animator_edits, .shown = .{ .view = .{ .size = .{ .width = 800, .height = 600 }, .content_scale = 2 }, .camera = camera } };

    const reach = findSourceReach(of, testUuid(2)).?;
    try std.testing.expectEqual(math.Vec2f{ .x = 4, .y = 1 }, reach.center);
    try std.testing.expectEqual(@as(f32, 2), reach.min_distance);
    try std.testing.expectEqual(@as(f32, 9), reach.max_distance);
    // Framed and boxed by where it is heard whole.
    const bounds = drawing.measureBounds(of, &owned, testUuid(2)).?;
    try std.testing.expectEqual(math.Vec2f{ .x = 4, .y = 4 }, bounds.scale);
    try std.testing.expectEqual(@as(f32, 4), bounds.position.x);
    // Its handle over the floor in front of it; beside the handle, inside its reach, the floor.
    try std.testing.expect(drawing.pick(of, &owned, .{ .x = 4.1, .y = 1.1 }, 0.5).?.eql(testUuid(2)));
    try std.testing.expect(drawing.pick(of, &owned, .{ .x = 5, .y = 1 }, 0.5).?.eql(testUuid(3)));

    // On the screen layer: no reach, and its handle where it shows.
    try std.testing.expectEqual(@as(?SourceReach, null), findSourceReach(of, testUuid(4)));
    try std.testing.expect(pickHandle(of, .{ .x = -3.1, .y = 2.1 }, 0.5).?.eql(testUuid(4)));
    try std.testing.expectEqual(@as(?EntityUuid, null), pickHandle(of, .{ .x = 0.5, .y = -0.5 }, 0.5));
}

test "a text's cache goes when its entity or component does, and only then" {
    var authored = Scene2D.init(std.testing.allocator);
    defer authored.deinit();
    const written: Text = .{ .font = .fromInt(0x00000000_0000_4000_8000_0000000000a3), .string = try .fromText("sign") };
    const transform: math.Transform2D = .{ .position = .{ .x = 0, .y = 0, .z = 0 } };
    for ([_]u8{ 1, 2, 3 }) |n| try authored.put(testUuid(n), .{ .transform = transform, .text = written });
    var edits: TileEdits = .init(std.testing.allocator, undefined);
    defer edits.deinit();
    var animator_edits: AnimatorEdits = .init(std.testing.allocator, undefined);
    defer animator_edits.deinit();
    var drawing: SceneDrawing2D = .init(std.testing.allocator);
    defer drawing.deinit();
    // Pruning reads only which entities have what.
    var unplaced: Hierarchy = .init(std.testing.allocator);
    defer unplaced.deinit();
    for ([_]u8{ 1, 2, 3 }) |n| {
        try drawing.writing.put(std.testing.allocator, testUuid(n), .{ .component = written, .transform = transform, .quads = try std.testing.allocator.alloc(Renderer2D.Quad, 1) });
    }

    try drawing.prune(.{ .scene = &authored, .hierarchy = &unplaced, .edits = &edits, .animator_edits = &animator_edits });
    try std.testing.expectEqual(@as(u32, 3), drawing.writing.count());
    _ = authored.destroy(testUuid(1));
    _ = authored.remove(testUuid(2), .text);
    try drawing.prune(.{ .scene = &authored, .hierarchy = &unplaced, .edits = &edits, .animator_edits = &animator_edits });
    try std.testing.expect(!drawing.writing.contains(testUuid(1)) and !drawing.writing.contains(testUuid(2)) and drawing.writing.contains(testUuid(3)));
}

test "an entity is refused by name what it lacks to be drawn, and a screen entity with no screen to be on" {
    const vtab = comptime @import("../assets/assets_overlay.zig").fake(struct {});
    var owned = AssetSet.init(std.testing.allocator, .{ .ctx = undefined, .vtab = &vtab });
    defer owned.deinit();
    var authored = Scene2D.init(std.testing.allocator);
    defer authored.deinit();
    const sprite: Sprite = .{ .source = .{ .atlas_sprite = .{ .atlas = .fromInt(0x00000000_0000_4000_8000_0000000000a1), .name = try .fromText("crate") } } };
    // Placed and nothing else; a sprite and a map with no transform; a sprite on the screen layer.
    try authored.put(testUuid(1), .{ .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } } });
    try authored.put(testUuid(2), .{ .sprite = sprite, .tilemap = .{ .map = .fromInt(0x00000000_0000_4000_8000_0000000000a2) } });
    try authored.put(testUuid(3), .{ .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } }, .sprite = sprite, .screen_anchor = .{ .anchor = .top_left } });
    var placed = try Hierarchy.build(std.testing.allocator, &authored, .fail);
    defer placed.deinit();
    var edits: TileEdits = .init(std.testing.allocator, undefined);
    defer edits.deinit();
    var animator_edits: AnimatorEdits = .init(std.testing.allocator, undefined);
    defer animator_edits.deinit();
    var drawing: SceneDrawing2D = .init(std.testing.allocator);
    defer drawing.deinit();
    // Shown on no output: the screen layer has nowhere to be.
    const of: Drawn = .{ .scene = &authored, .hierarchy = &placed, .edits = &edits, .animator_edits = &animator_edits };

    try std.testing.expectError(error.SpriteMissing, drawing.resolveSprite(of, &owned, testUuid(1)));
    try std.testing.expectError(error.TilemapMissing, drawing.resolveTiles(of, &owned, testUuid(1)));
    try std.testing.expectError(error.TextMissing, drawing.resolveWriting(of, &owned, testUuid(1)));
    try std.testing.expectError(error.NoTilemapCollider, drawing.resolveTileBodies(of, &owned, testUuid(1)));
    try std.testing.expectError(error.TransformMissing, drawing.resolveSprite(of, &owned, testUuid(2)));
    try std.testing.expectError(error.TransformMissing, drawing.resolveTiles(of, &owned, testUuid(2)));
    try std.testing.expectError(error.EntityNotShown, drawing.resolveSprite(of, &owned, testUuid(3)));
}

test "a sprite that cannot be resolved is asked again only once it changes or the assets are reloaded" {
    // An atlas that is never there, its loads counted: each load is a resolution the engine logs,
    // so a sprite asked about every frame — drawn, picked, outlined, inspected — would flood the Log.
    const Missing = struct {
        loads: u32 = 0,
        fn loadAtlas(ctx: *anyopaque, _: engine.asset.AtlasHandle) anyerror!void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            self.loads += 1;
            return error.AssetNotFound;
        }
    };
    const vtab = comptime @import("../assets/assets_overlay.zig").fake(struct {
        pub const loadAtlas = Missing.loadAtlas;
    });
    var missing: Missing = .{};
    var owned = AssetSet.init(std.testing.allocator, .{ .ctx = &missing, .vtab = &vtab });
    defer owned.deinit();
    var authored = Scene2D.init(std.testing.allocator);
    defer authored.deinit();
    const sprite: Sprite = .{ .source = .{ .atlas_sprite = .{ .atlas = .fromInt(0x00000000_0000_4000_8000_0000000000a1), .name = try .fromText("crate") } } };
    try authored.put(testUuid(1), .{ .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } }, .sprite = sprite });
    var placed = try Hierarchy.build(std.testing.allocator, &authored, .fail);
    defer placed.deinit();
    var edits: TileEdits = .init(std.testing.allocator, undefined);
    defer edits.deinit();
    var animator_edits: AnimatorEdits = .init(std.testing.allocator, undefined);
    defer animator_edits.deinit();
    var drawing: SceneDrawing2D = .init(std.testing.allocator);
    defer drawing.deinit();
    const of: Drawn = .{ .scene = &authored, .hierarchy = &placed, .edits = &edits, .animator_edits = &animator_edits };

    for (0..3) |_| try std.testing.expectError(error.AssetNotFound, drawing.resolveSprite(of, &owned, testUuid(1)));
    try std.testing.expectEqual(@as(u32, 1), missing.loads);
    // Another name is another question.
    try authored.get(testUuid(1), .sprite).?.source.atlas_sprite.name.set("barrel");
    try std.testing.expectError(error.AssetNotFound, drawing.resolveSprite(of, &owned, testUuid(1)));
    try std.testing.expectEqual(@as(u32, 2), missing.loads);
    // A reload may have brought the atlas.
    drawing.forgetBuilt();
    try std.testing.expectError(error.AssetNotFound, drawing.resolveSprite(of, &owned, testUuid(1)));
    try std.testing.expectEqual(@as(u32, 3), missing.loads);
}

test "a backdrop whose texture cannot be loaded is asked again only once the assets are reloaded" {
    // A texture that never loads, its loads counted: a backdrop is resolved every frame, and a texture
    // that cannot be decoded would otherwise be read from disk and decoded again each time.
    const Undecodable = struct {
        loads: u32 = 0,
        fn loadTexture(ctx: *anyopaque, _: engine.asset.TextureHandle) anyerror!void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            self.loads += 1;
            return error.TextureImageUnrecognized;
        }
    };
    const vtab = comptime @import("../assets/assets_overlay.zig").fake(struct {
        pub const loadTexture = Undecodable.loadTexture;
    });
    var undecodable: Undecodable = .{};
    var owned = AssetSet.init(std.testing.allocator, .{ .ctx = &undecodable, .vtab = &vtab });
    defer owned.deinit();
    var edits: TileEdits = .init(std.testing.allocator, undefined);
    defer edits.deinit();
    var animator_edits: AnimatorEdits = .init(std.testing.allocator, undefined);
    defer animator_edits.deinit();
    var drawing: SceneDrawing2D = .init(std.testing.allocator);
    defer drawing.deinit();
    const backdrop: engine.renderer2d.background.Backdrop = .{ .texture = .fromInt(0x00000000_0000_4000_8000_0000000000a4) };

    try std.testing.expectEqual(@as(?anyerror, null), drawing.findBackdropFailure(backdrop.texture));
    for (0..3) |_| try std.testing.expectError(error.TextureImageUnrecognized, drawing.resolveBackdrop(&owned, backdrop));
    try std.testing.expectEqual(@as(u32, 1), undecodable.loads);
    try std.testing.expectEqual(@as(?anyerror, error.TextureImageUnrecognized), drawing.findBackdropFailure(backdrop.texture));
    // A reload may have brought a texture that decodes.
    drawing.forgetBuilt();
    try std.testing.expectEqual(@as(?anyerror, null), drawing.findBackdropFailure(backdrop.texture));
    try std.testing.expectError(error.TextureImageUnrecognized, drawing.resolveBackdrop(&owned, backdrop));
    try std.testing.expectEqual(@as(u32, 2), undecodable.loads);
}

test "a tilemap's cache goes when its entity or component does, and only then" {
    var authored = Scene2D.init(std.testing.allocator);
    defer authored.deinit();
    const map: Tilemap = .{ .map = .fromInt(0x00000000_0000_4000_8000_0000000000a2) };
    const collider: TilemapCollider = .{ .map = map.map };
    try authored.put(testUuid(1), .{ .tilemap = map, .tilemap_collider = collider });
    try authored.put(testUuid(2), .{ .tilemap = map, .tilemap_collider = collider });
    var edits: TileEdits = .init(std.testing.allocator, undefined);
    defer edits.deinit();
    var animator_edits: AnimatorEdits = .init(std.testing.allocator, undefined);
    defer animator_edits.deinit();
    var drawing: SceneDrawing2D = .init(std.testing.allocator);
    defer drawing.deinit();
    // Pruning reads only which entities have what.
    var unplaced: Hierarchy = .init(std.testing.allocator);
    defer unplaced.deinit();
    for ([_]u8{ 1, 2 }) |n| {
        try drawing.tiles.put(std.testing.allocator, testUuid(n), .{ .component = map, .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } }, .quads = try std.testing.allocator.alloc(Renderer2D.Quad, 1), .revision = 0 });
        try drawing.tile_bodies.put(std.testing.allocator, testUuid(n), .{ .component = collider, .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } }, .bodies = try std.testing.allocator.alloc(physics2d.Placed, 1), .revision = 0 });
    }

    try drawing.prune(.{ .scene = &authored, .hierarchy = &unplaced, .edits = &edits, .animator_edits = &animator_edits });
    try std.testing.expectEqual(@as(u32, 2), drawing.tiles.count());
    _ = authored.destroy(testUuid(1));
    _ = authored.remove(testUuid(2), .tilemap_collider);
    try drawing.prune(.{ .scene = &authored, .hierarchy = &unplaced, .edits = &edits, .animator_edits = &animator_edits });
    // The testing allocator reports the freed slices' owners if they leak.
    try std.testing.expect(!drawing.tiles.contains(testUuid(1)) and drawing.tiles.contains(testUuid(2)));
    try std.testing.expect(!drawing.tile_bodies.contains(testUuid(1)) and !drawing.tile_bodies.contains(testUuid(2)));
}

test "a texture sprite is drawn as the whole texture at its own size, and an animator leaves it standing" {
    // An `Assets` holding one texture, 64 by 32 pixels at 16 a unit; asked for an atlas or an animator,
    // it would not answer, which a sprite drawn standing never asks for.
    const OneTexture = struct {
        var texture: engine.Assets.Texture = undefined;
        fn loadTexture(_: *anyopaque, _: engine.asset.TextureHandle) anyerror!void {}
        fn wait(_: *anyopaque, _: engine.asset.Handle) anyerror!void {}
        fn get(_: *anyopaque, _: engine.asset.TextureHandle) ?engine.Assets.Texture {
            return texture;
        }
        fn unload(_: *anyopaque, _: engine.asset.Handle) void {}
    };
    const vtab = comptime @import("../assets/assets_overlay.zig").fake(struct {
        pub const loadTexture = OneTexture.loadTexture;
        pub const wait = OneTexture.wait;
        pub const texture = OneTexture.get;
        pub const unload = OneTexture.unload;
    });
    OneTexture.texture = .{ .handle = .next(), .size = .{ .width = 64, .height = 32 }, .pixels_per_unit = 16, .filter = .nearest };
    var context: u8 = 0;
    var owned = AssetSet.init(std.testing.allocator, .{ .ctx = &context, .vtab = &vtab });
    defer owned.deinit();
    var authored = Scene2D.init(std.testing.allocator);
    defer authored.deinit();
    const photo: Sprite = .{ .source = .{ .texture = .fromInt(0x00000000_0000_4000_8000_0000000000b1) } };
    try authored.put(testUuid(1), .{ .transform = .{ .position = .{ .x = 1, .y = 2, .z = 0 }, .scale = .{ .x = -1, .y = 1 } }, .sprite = photo });
    try authored.put(testUuid(2), .{ .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } }, .sprite = photo, .animation = .{ .animator = .fromInt(0x00000000_0000_4000_8000_0000000000c1) } });
    var placed = try Hierarchy.build(std.testing.allocator, &authored, .fail);
    defer placed.deinit();
    var edits: TileEdits = .init(std.testing.allocator, undefined);
    defer edits.deinit();
    var animator_edits: AnimatorEdits = .init(std.testing.allocator, undefined);
    defer animator_edits.deinit();
    var drawing: SceneDrawing2D = .init(std.testing.allocator);
    defer drawing.deinit();
    const of: Drawn = .{ .scene = &authored, .hierarchy = &placed, .edits = &edits, .animator_edits = &animator_edits };

    const quad = try drawing.resolveSprite(of, &owned, testUuid(1));
    try std.testing.expectEqual(@as(f32, -4), quad.transform.scale.x);
    try std.testing.expectEqual(@as(f32, 2), quad.transform.scale.y);
    try std.testing.expectEqual(OneTexture.texture.handle, quad.texture.?);
    const animated = try drawing.resolveSprite(of, &owned, testUuid(2));
    try std.testing.expectEqual(@as(f32, 4), animated.transform.scale.x);
}
