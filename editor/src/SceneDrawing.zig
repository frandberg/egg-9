//! The editor's view of the scene it edits: what each entity draws, the rectangle it covers, what it
//! collides with, and which one is under a point — read from the authored components every frame,
//! since the editor shows the scene without running its game.
//!
//! **The editor's, not the engine's.** It lived in the engine as `engine.SceneDrawing`, on the argument
//! that anything showing a scene without its game would want it. But what it does is interpret the
//! scene a second time, imitating the game's interpretation, and the picking, outlining and caching on
//! top are editor choices; nothing a game does needs it. It is built on the per-component engine
//! functions every host shares — `sprite` resolution, `tilemap.buildQuads`/`bodies`/`bounds`,
//! `BodyDesc.placed`.
//!
//! **In the order a game draws, so the two agree.** Tilemaps first, then sprites, each in scene
//! order — uuid order, which every `Scene` is kept in. The sprite pass sorts farthest first and keeps
//! submission order between equal depths, so this is what decides which of two equal-depth things is
//! on top; the sandbox's game submits tiles before entities in the same way (`sandbox/CLAUDE.md`).
//!
//! The engine's components are found by type (`components.zig`): a `Transform` is required; `Sprite`,
//! `Tilemap` and `physics.BodyDesc` are drawn, outlined and collided when the game has them. Assets come
//! from an `AssetSet` the caller passes in on each call.

const std = @import("std");
const engine = @import("egg-9");
const components = @import("components.zig");

const math = engine.math;
const asset = engine.asset;
const scene = engine.scene;
const AssetSet = engine.AssetSet;
const Renderer2D = engine.Renderer2D;
const Sprite = engine.Sprite;
const tilemaps = engine.tilemap;
const physics = engine.physics;

const EntityUuid = scene.EntityUuid;
const Tilemap = tilemaps.Tilemap;

pub fn SceneDrawing(comptime Components: type) type {
    const Scene = scene.Scene(Components);
    const transform_component = components.componentOfType(Components, scene.Transform) orelse
        @compileError("SceneDrawing: the Components need an engine.scene.Transform component");
    const sprite_component = components.componentOfType(Components, Sprite);
    const tilemap_component = components.componentOfType(Components, Tilemap);
    const body_component = components.componentOfType(Components, physics.BodyDesc);

    const TileQuery = if (tilemap_component) |component| Scene.ConstQuery(&.{ transform_component, component }) else void;
    const SpriteQuery = if (sprite_component) |component| Scene.ConstQuery(&.{ transform_component, component }) else void;

    return struct {
        const Self = @This();

        allocator: std.mem.Allocator,
        /// The game's art scale (`engine.game.Art.world_per_pixel`).
        world_per_pixel: f32,
        /// Each tilemap entity's quads, bodies and bounds, rebuilt when its component or transform
        /// changes, or when `invalidate` says its map's cells did. A failure is kept too, with nothing
        /// built, so it is reported once rather than every frame.
        tiles: std.AutoHashMapUnmanaged(EntityUuid, Tiles) = .empty,

        pub const Tiles = struct {
            component: Tilemap,
            transform: scene.Transform,
            quads: []Renderer2D.Quad = &.{},
            /// Where the bodies the game would make for it collide (`tilemap.bodies`).
            bodies: []physics.Placed = &.{},
            bounds: math.Transform2D = undefined,
            failure: ?anyerror = null,
            /// The map's cells changed since this was built (`invalidate`).
            stale: bool = false,
        };

        pub const Kind = enum { tilemap, sprite };
        pub const Item = struct { uuid: EntityUuid, kind: Kind };

        pub fn init(allocator: std.mem.Allocator, world_per_pixel: f32) Self {
            return .{ .allocator = allocator, .world_per_pixel = world_per_pixel };
        }

        pub fn deinit(self: *Self) void {
            var cached = self.tiles.valueIterator();
            while (cached.next()) |tiles| self.free(tiles.*);
            self.tiles.deinit(self.allocator);
        }

        /// The entities that draw, in the order they are drawn: tilemaps, then sprites, each in scene
        /// order. An entity with both is visited for each.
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
                .sprite => try renderer.draw(self.sprite(of, assets, item.uuid) catch continue),
            };
        }

        /// The quad an entity's sprite draws. It must have a transform and a sprite.
        pub fn sprite(self: *Self, of: *const Scene, assets: *AssetSet, uuid: EntityUuid) !Renderer2D.Quad {
            const component = sprite_component orelse return error.NoSpriteComponent;
            const entity = of.entity(uuid) orelse return error.UnknownEntity;
            const transform = @field(entity, @tagName(transform_component)) orelse return error.NoTransform;
            const authored = @field(entity, @tagName(component)) orelse return error.NoSprite;
            return assets.resolveSprite(authored.ref, authored.placement(transform, self.world_per_pixel));
        }

        /// A tilemap entity's quads, bodies and bounds, cached. Its map is loaded into `assets` the
        /// first time.
        pub fn tilesOf(self: *Self, of: *const Scene, assets: *AssetSet, uuid: EntityUuid) !*const Tiles {
            const component_kind = tilemap_component orelse return error.NoTilemapComponent;
            const entity = of.entity(uuid) orelse return error.UnknownEntity;
            const transform = @field(entity, @tagName(transform_component)) orelse return error.NoTransform;
            const component = @field(entity, @tagName(component_kind)) orelse return error.NoTilemap;
            const slot = try self.tiles.getOrPut(self.allocator, uuid);
            if (slot.found_existing) {
                const cached = slot.value_ptr;
                if (!cached.stale and scene.eql(Tilemap, cached.component, component) and scene.eql(scene.Transform, cached.transform, transform)) return cached;
                self.free(cached.*);
            }
            slot.value_ptr.* = .{ .component = component, .transform = transform };
            self.build(slot.value_ptr, assets) catch |err| {
                slot.value_ptr.failure = err;
            };
            return slot.value_ptr;
        }

        fn build(self: *Self, tiles: *Tiles, assets: *AssetSet) !void {
            const map = try assets.loadTilemap(tiles.component.map);
            tiles.quads = try tilemaps.buildQuads(self.allocator, assets, map, tiles.component, tiles.transform, self.world_per_pixel);
            errdefer self.allocator.free(tiles.quads);
            const bodies = try tilemaps.bodies(self.allocator, map, tiles.component, tiles.transform);
            defer self.allocator.free(bodies);
            tiles.bodies = try self.allocator.alloc(physics.Placed, bodies.len);
            for (tiles.bodies, bodies) |*placed, body| placed.* = body.desc.placed(body.position, tiles.transform.rotation, tiles.transform.scale);
            tiles.bounds = tilemaps.bounds(map, tiles.component, tiles.transform);
        }

        /// Why a tilemap entity drew nothing, if it did not.
        pub fn failure(self: *const Self, uuid: EntityUuid) ?anyerror {
            const tiles = self.tiles.get(uuid) orelse return null;
            return tiles.failure;
        }

        /// `map`'s cells changed — a tile brush, a reload — so every entity drawing it is rebuilt next
        /// time.
        pub fn invalidate(self: *Self, map: asset.TilemapHandle) void {
            var it = self.tiles.iterator();
            while (it.next()) |entry| {
                if (!entry.value_ptr.component.map.eql(map)) continue;
                self.free(entry.value_ptr.*);
                entry.value_ptr.* = .{ .component = entry.value_ptr.component, .transform = entry.value_ptr.transform, .stale = true };
            }
        }

        /// The rectangle an entity draws over, as the transform of a unit quad: its sprite's quad, or
        /// the whole of its tilemap, empty cells included. `null` if it draws nothing that resolves.
        pub fn bounds(self: *Self, of: *const Scene, assets: *AssetSet, uuid: EntityUuid) ?math.Transform2D {
            if (sprite_component) |component| if (of.has(uuid, component)) {
                if (self.sprite(of, assets, uuid)) |quad| return quad.transform else |_| {}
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
                const covered = switch (item.kind) {
                    .sprite => (self.sprite(of, assets, item.uuid) catch continue).transform,
                    .tilemap => blk: {
                        const tiles = self.tilesOf(of, assets, item.uuid) catch continue;
                        if (tiles.failure != null) continue;
                        break :blk tiles.bounds;
                    },
                };
                topmost.consider(item.uuid, covered, point);
            }
            return topmost.best;
        }

        /// Where an entity collides, as the shapes the game's bodies would have: its `body`, and its
        /// tilemap's merged boxes. Appended to `out`.
        pub fn colliders(self: *Self, of: *const Scene, assets: *AssetSet, uuid: EntityUuid, out: *std.ArrayList(physics.Placed)) !void {
            const entity = of.entity(uuid) orelse return;
            const transform = @field(entity, @tagName(transform_component)) orelse return;
            if (body_component) |component| if (@field(entity, @tagName(component))) |desc| {
                try out.append(self.allocator, desc.placed(transform.xy(), transform.rotation, transform.scale));
            };
            if (tilemap_component) |component| if (@field(entity, @tagName(component)) != null) {
                const tiles = self.tilesOf(of, assets, uuid) catch return;
                try out.appendSlice(self.allocator, tiles.bodies);
            };
        }

        fn free(self: *Self, tiles: Tiles) void {
            self.allocator.free(tiles.quads);
            self.allocator.free(tiles.bodies);
        }
    };
}

/// The topmost of what is considered, in draw order: the nearest — smallest `z`, since the renderer
/// draws farthest first — and of two at the same depth the later, which the sort's stability draws
/// over the earlier.
pub const Topmost = struct {
    best: ?EntityUuid = null,
    best_z: f32 = std.math.inf(f32),

    pub fn consider(self: *Topmost, uuid: EntityUuid, covered: math.Transform2D, point: math.Vec2f) void {
        if (!covered.contains(point)) return;
        if (covered.translation.z <= self.best_z) {
            self.best = uuid;
            self.best_z = covered.translation.z;
        }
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
    topmost.consider(testUuid(1), at(0.5), .{ .x = 0, .y = 0 });
    topmost.consider(testUuid(2), at(0.5), .{ .x = 0, .y = 0 });
    topmost.consider(testUuid(3), at(0.6), .{ .x = 0, .y = 0 });
    topmost.consider(testUuid(4), at(0.1), .{ .x = 5, .y = 5 });
    try std.testing.expect(topmost.best.?.eql(testUuid(2)));
}

test "tilemaps are walked before sprites, each in uuid order" {
    const Components = struct { transform: scene.Transform, sprite: Sprite, tilemap: Tilemap };
    const TestScene = scene.Scene(Components);
    var authored = TestScene.init(std.testing.allocator);
    defer authored.deinit();
    const transform: scene.Transform = .{ .position = .{ .x = 0, .y = 0, .z = 0.5 } };
    const sprite: Sprite = .{ .ref = .{ .atlas = .fromInt(0x00000000_0000_4000_8000_0000000000a1), .name = .{} } };
    try authored.put(testUuid(3), .{ .transform = transform, .tilemap = .{ .map = .fromInt(0x00000000_0000_4000_8000_0000000000a2) } });
    try authored.put(testUuid(2), .{ .transform = transform, .sprite = sprite });
    try authored.put(testUuid(1), .{ .transform = transform, .sprite = sprite });

    var order: [3]u8 = undefined;
    var kinds: [3]SceneDrawing(Components).Kind = undefined;
    var n: usize = 0;
    var entities = SceneDrawing(Components).walk(&authored);
    while (entities.next()) |item| : (n += 1) {
        order[n] = @intCast(item.uuid.value & 0xff);
        kinds[n] = item.kind;
    }
    try std.testing.expectEqualSlices(u8, &.{ 3, 1, 2 }, order[0..n]);
    try std.testing.expectEqual(.tilemap, kinds[0]);
}
