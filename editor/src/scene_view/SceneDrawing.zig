//! The editor's view of the scene it edits: what each entity draws, the rectangle it covers, what it
//! collides with, and which one is under a point — read from the authored components every frame,
//! since the editor shows the scene without running its applet.
//!
//! **The editor's, not the engine's.** It lived in the engine as `engine.SceneDrawing`, on the argument
//! that anything showing a scene without its applet would want it. But what it does is interpret the
//! scene a second time, imitating the applet's interpretation, and the picking, outlining and caching on
//! top are editor choices; nothing an applet does needs it. It is built on the per-component engine
//! functions every host shares — `renderer2d.sprite` resolution, `renderer2d.tilemap.buildQuads`,
//! `physics.tilemap.bodies`, `math.Grid`, `BodyDesc.placed`.
//!
//! **Stacked as an applet stacks them, with nothing to imitate.** Which of two things at one depth is on
//! top is the renderer's key (`Renderer2D.Quad.sort_order`: a tilemap's tiles are the backdrop, below
//! a sprite), then submission order, and each kind is walked in scene order — uuid order, which every
//! `Scene` is kept in, as an applet walking its scene does. It used to be a convention instead: tilemaps
//! handed over before sprites, here and in an applet alike, kept in step by hand.
//!
//! The engine's components are found by type (`components.zig`): a `Transform` is required; `Sprite`
//! and `Tilemap` are drawn, and `physics.BodyDesc` and `TilemapCollider` outlined and collided, when the
//! applet has them. Assets come from an `AssetSet` the caller passes in on each call.

const std = @import("std");
const engine = @import("egg-9");
const components = @import("../components.zig");
const TileEdits = @import("../document/TileEdits.zig");

const math = engine.math;
const scene = engine.scene;
const AssetSet = engine.AssetSet;
const Renderer2D = engine.renderer2d.Renderer2D;
const Sprite = engine.renderer2d.sprite.Sprite;
const tilemaps = engine.renderer2d.tilemap;
const physics = engine.physics;

const EntityUuid = scene.EntityUuid;
const Tilemap = tilemaps.Tilemap;
const TilemapCollider = physics.tilemap.TilemapCollider;

pub fn SceneDrawing(comptime Components: type) type {
    const Scene = scene.Scene(Components);
    const transform_component = components.componentOfType(Components, scene.Transform) orelse
        @compileError("SceneDrawing: the Components need an engine.scene.Transform component");
    const sprite_component = components.componentOfType(Components, Sprite);
    const tilemap_component = components.componentOfType(Components, Tilemap);
    const body_component = components.componentOfType(Components, physics.BodyDesc);
    const collider_component = components.componentOfType(Components, TilemapCollider);

    const TileQuery = if (tilemap_component) |component| Scene.ConstQuery(&.{ transform_component, component }) else void;
    const SpriteQuery = if (sprite_component) |component| Scene.ConstQuery(&.{ transform_component, component }) else void;

    return struct {
        const Self = @This();

        allocator: std.mem.Allocator,
        /// The maps being painted, whose revisions say when a map's cells changed.
        edits: *const TileEdits,
        /// Each drawn tilemap's quads and bounds, and each colliding one's bodies, rebuilt when its
        /// component or transform changes, or its map's revision (`TileEdits.revision`). A failure is
        /// kept too, with nothing built, so it is reported once rather than every frame.
        tiles: std.AutoHashMapUnmanaged(EntityUuid, Tiles) = .empty,
        tile_bodies: std.AutoHashMapUnmanaged(EntityUuid, TileBodies) = .empty,

        pub const Tiles = struct {
            component: Tilemap,
            transform: scene.Transform,
            quads: []Renderer2D.Quad = &.{},
            bounds: math.Transform2D = undefined,
            failure: ?anyerror = null,
            /// The map's revision this was built from.
            revision: u32,
        };

        pub const TileBodies = struct {
            component: TilemapCollider,
            transform: scene.Transform,
            /// Where the bodies the applet would make for it collide (`physics.tilemap.bodies`).
            bodies: []physics.Placed = &.{},
            failure: ?anyerror = null,
            revision: u32,
        };

        pub const Kind = enum { tilemap, sprite };
        pub const Item = struct { uuid: EntityUuid, kind: Kind };

        pub fn init(allocator: std.mem.Allocator, edits: *const TileEdits) Self {
            return .{ .allocator = allocator, .edits = edits };
        }

        pub fn deinit(self: *Self) void {
            var cached = self.tiles.valueIterator();
            while (cached.next()) |tiles| self.allocator.free(tiles.quads);
            self.tiles.deinit(self.allocator);
            var cached_bodies = self.tile_bodies.valueIterator();
            while (cached_bodies.next()) |tile_bodies| self.allocator.free(tile_bodies.bodies);
            self.tile_bodies.deinit(self.allocator);
        }

        /// The entities that draw, each kind in scene order: tilemaps, then sprites, though which kind
        /// comes first decides nothing (`Quad.sort_order` does). An entity with both is visited for
        /// each.
        pub fn walk(of: *const Scene) Walk {
            return .{
                .tilemaps = if (TileQuery != void) of.constQuery(&.{ transform_component, tilemap_component.? }) else {},
                .sprites = if (SpriteQuery != void) of.constQuery(&.{ transform_component, sprite_component.? }) else {},
            };
        }

        pub const Walk = struct {
            tilemaps: TileQuery,
            sprites: SpriteQuery,

            pub fn next(self: *Walk) ?Item {
                if (TileQuery != void) if (self.tilemaps.next()) |item| return .{ .uuid = item.uuid, .kind = .tilemap };
                if (SpriteQuery != void) if (self.sprites.next()) |item| return .{ .uuid = item.uuid, .kind = .sprite };
                return null;
            }
        };

        /// Submit everything `of` draws to `renderer`, in `walk`'s order. An entity that cannot be
        /// resolved — a sprite name its atlas lacks — is skipped; `sprite` and `failure` say why.
        pub fn draw(self: *Self, of: *const Scene, assets: *AssetSet, renderer: *Renderer2D) !void {
            var entities = walk(of);
            while (entities.next()) |item| switch (item.kind) {
                .tilemap => {
                    const tiles = try self.tilesOf(of, assets, item.uuid);
                    for (tiles.quads) |quad| try renderer.draw(quad);
                },
                .sprite => try renderer.draw(sprite(of, assets, item.uuid) catch continue),
            };
        }

        /// The quad an entity's sprite draws. It must have a transform and a sprite.
        pub fn sprite(of: *const Scene, assets: *AssetSet, uuid: EntityUuid) !Renderer2D.Quad {
            const component = sprite_component orelse return error.NoSpriteComponent;
            const entity = of.entity(uuid) orelse return error.UnknownEntity;
            const transform = @field(entity, @tagName(transform_component)) orelse return error.NoTransform;
            const authored = @field(entity, @tagName(component)) orelse return error.NoSprite;
            return engine.renderer2d.sprite.resolve(assets, authored.ref, authored.placement(transform));
        }

        /// A drawn tilemap's quads and bounds, cached. Its map is loaded into `assets` the first time.
        pub fn tilesOf(self: *Self, of: *const Scene, assets: *AssetSet, uuid: EntityUuid) !*const Tiles {
            const component_kind = tilemap_component orelse return error.NoTilemapComponent;
            const entity = of.entity(uuid) orelse return error.UnknownEntity;
            const transform = @field(entity, @tagName(transform_component)) orelse return error.NoTransform;
            const component = @field(entity, @tagName(component_kind)) orelse return error.NoTilemap;
            const revision = self.edits.revision(component.map);
            const slot = try self.tiles.getOrPut(self.allocator, uuid);
            if (slot.found_existing) {
                const cached = slot.value_ptr;
                if (cached.revision == revision and scene.eql(Tilemap, cached.component, component) and scene.eql(scene.Transform, cached.transform, transform)) return cached;
                self.allocator.free(cached.quads);
            }
            slot.value_ptr.* = .{ .component = component, .transform = transform, .revision = revision };
            self.build(slot.value_ptr, assets) catch |err| {
                slot.value_ptr.failure = err;
            };
            return slot.value_ptr;
        }

        fn build(self: *Self, tiles: *Tiles, assets: *AssetSet) !void {
            const map = try assets.loadTilemap(tiles.component.map);
            const cells = tiles.transform.grid(map.cell_size);
            tiles.quads = try tilemaps.buildQuads(self.allocator, assets, map, cells);
            tiles.bounds = cells.bounds(map.width, map.height);
        }

        /// A colliding tilemap's bodies, placed, cached as `tilesOf` caches what one draws.
        fn bodiesOf(self: *Self, of: *const Scene, assets: *AssetSet, uuid: EntityUuid) !*const TileBodies {
            const component_kind = collider_component orelse return error.NoTilemapColliderComponent;
            const entity = of.entity(uuid) orelse return error.UnknownEntity;
            const transform = @field(entity, @tagName(transform_component)) orelse return error.NoTransform;
            const component = @field(entity, @tagName(component_kind)) orelse return error.NoTilemapCollider;
            const revision = self.edits.revision(component.map);
            const slot = try self.tile_bodies.getOrPut(self.allocator, uuid);
            if (slot.found_existing) {
                const cached = slot.value_ptr;
                if (cached.revision == revision and scene.eql(TilemapCollider, cached.component, component) and scene.eql(scene.Transform, cached.transform, transform)) return cached;
                self.allocator.free(cached.bodies);
            }
            slot.value_ptr.* = .{ .component = component, .transform = transform, .revision = revision };
            self.buildBodies(slot.value_ptr, assets) catch |err| {
                slot.value_ptr.failure = err;
            };
            return slot.value_ptr;
        }

        fn buildBodies(self: *Self, tile_bodies: *TileBodies, assets: *AssetSet) !void {
            const map = try assets.loadTilemap(tile_bodies.component.map);
            const bodies = try physics.tilemap.bodies(self.allocator, map, tile_bodies.component, tile_bodies.transform.grid(map.cell_size));
            defer self.allocator.free(bodies);
            tile_bodies.bodies = try self.allocator.alloc(physics.Placed, bodies.len);
            for (tile_bodies.bodies, bodies) |*placed, body| placed.* = body.desc.placed(body.position, tile_bodies.transform.rotation, tile_bodies.transform.scale);
        }

        /// Why a tilemap entity drew nothing, if it did not.
        pub fn failure(self: *const Self, uuid: EntityUuid) ?anyerror {
            const tiles = self.tiles.get(uuid) orelse return null;
            return tiles.failure;
        }

        /// The rectangle an entity draws over, as the transform of a unit quad: its sprite's quad, or
        /// the whole of its tilemap, empty cells included. `null` if it draws nothing that resolves.
        pub fn bounds(self: *Self, of: *const Scene, assets: *AssetSet, uuid: EntityUuid) ?math.Transform2D {
            if (sprite_component) |component| if (of.has(uuid, component)) {
                if (sprite(of, assets, uuid)) |quad| return quad.transform else |_| {}
            };
            if (tilemap_component) |component| if (of.has(uuid, component)) {
                const tiles = self.tilesOf(of, assets, uuid) catch return null;
                if (tiles.failure == null) return tiles.bounds;
            };
            return null;
        }

        /// The entity drawn on top at `point`, or `null` over empty space — by drawn rectangle, since
        /// every entity is drawn and not every one collides.
        pub fn pick(self: *Self, of: *const Scene, assets: *AssetSet, point: math.Vec2f) ?EntityUuid {
            var topmost: Topmost = .{};
            var entities = walk(of);
            while (entities.next()) |item| {
                switch (item.kind) {
                    .sprite => {
                        const quad = sprite(of, assets, item.uuid) catch continue;
                        topmost.consider(item.uuid, quad.transform, quad.sort_order, point);
                    },
                    .tilemap => {
                        const tiles = self.tilesOf(of, assets, item.uuid) catch continue;
                        if (tiles.failure != null) continue;
                        topmost.consider(item.uuid, tiles.bounds, tilemaps.backdrop_sort_order, point);
                    },
                }
            }
            return topmost.best;
        }

        /// Where an entity collides, as the shapes the applet's bodies would have: its `body`, and its
        /// tilemap collider's merged boxes. Appended to `out`.
        pub fn colliders(self: *Self, of: *const Scene, assets: *AssetSet, uuid: EntityUuid, out: *std.ArrayList(physics.Placed)) !void {
            const entity = of.entity(uuid) orelse return;
            const transform = @field(entity, @tagName(transform_component)) orelse return;
            if (body_component) |component| if (@field(entity, @tagName(component))) |desc| {
                try out.append(self.allocator, desc.placed(transform.xy(), transform.rotation, transform.scale));
            };
            if (collider_component) |component| if (@field(entity, @tagName(component)) != null) {
                const tile_bodies = self.bodiesOf(of, assets, uuid) catch return;
                try out.appendSlice(self.allocator, tile_bodies.bodies);
            };
        }
    };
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
        const z = covered.translation.z;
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
            return .{ .translation = .{ .x = 0, .y = 0, .z = z }, .rotation = 0, .scale = .{ .x = 2, .y = 2 } };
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
    const at = math.Transform2D{ .translation = .{ .x = 0, .y = 0, .z = 0.5 }, .rotation = 0, .scale = .{ .x = 2, .y = 2 } };
    const sprite = (Renderer2D.Quad{ .transform = at, .texture = .next() }).sort_order;
    var topmost: Topmost = .{};
    topmost.consider(testUuid(1), at, sprite, .{ .x = 0, .y = 0 });
    topmost.consider(testUuid(2), at, tilemaps.backdrop_sort_order, .{ .x = 0, .y = 0 });
    try std.testing.expect(topmost.best.?.eql(testUuid(1)));
}

test "each kind is walked in uuid order" {
    const Components = struct { transform: scene.Transform, sprite: Sprite, tilemap: Tilemap };
    const TestScene = scene.Scene(Components);
    var authored = TestScene.init(std.testing.allocator);
    defer authored.deinit();
    const transform: scene.Transform = .{ .position = .{ .x = 0, .y = 0, .z = 0.5 } };
    const sprite: Sprite = .{ .ref = .{ .atlas = .fromInt(0x00000000_0000_4000_8000_0000000000a1), .name = .{} } };
    const tilemap: Tilemap = .{ .map = .fromInt(0x00000000_0000_4000_8000_0000000000a2) };
    try authored.put(testUuid(5), .{ .transform = transform, .tilemap = tilemap });
    try authored.put(testUuid(3), .{ .transform = transform, .sprite = sprite });
    try authored.put(testUuid(4), .{ .transform = transform, .tilemap = tilemap });
    try authored.put(testUuid(2), .{ .transform = transform, .sprite = sprite });
    try authored.put(testUuid(1), .{ .transform = transform, .sprite = sprite });

    // Submission order is the tie-break left after depth and `sort_order`, which only ever falls
    // between two of a kind: so each kind must come in the order an applet walking the scene meets it.
    var sprites: std.ArrayList(u8) = .empty;
    defer sprites.deinit(std.testing.allocator);
    var maps: std.ArrayList(u8) = .empty;
    defer maps.deinit(std.testing.allocator);
    var entities = SceneDrawing(Components).walk(&authored);
    while (entities.next()) |item| {
        const list = switch (item.kind) {
            .sprite => &sprites,
            .tilemap => &maps,
        };
        try list.append(std.testing.allocator, @intCast(item.uuid.value & 0xff));
    }
    try std.testing.expectEqualSlices(u8, &.{ 1, 2, 3 }, sprites.items);
    try std.testing.expectEqualSlices(u8, &.{ 4, 5 }, maps.items);
}
