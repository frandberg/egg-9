//! The sandbox's game: a small platformer over a scene of components.
//!
//! A game, not a program (`engine.game`): it is handed services, input and an output, and never makes
//! a window or quits the process. `engine.game.Shell` runs it alone (`sandbox/src/root.zig`); the
//! editor runs the same type to play the scene it is editing.

const std = @import("std");
const engine = @import("egg-9");
const math = engine.math;
const asset_names = @import("asset_names");
const scene_types = @import("scene_types.zig");

/// The **authored** scene: components, in their own file so the editor can read them too.
const Level = engine.scene.Scene(scene_types.Components);
const Physics = engine.physics.World(engine.EntityHandle);

/// A **live** entity: what the frame works on. The engine never sees this type — `render` hands the
/// renderer a copy of `quad`.
const Sprite = struct {
    /// `null` for a tilemap, whose quads are in `tiles`.
    quad: ?engine.Renderer2D.Quad,
    /// A tilemap's quads: where in `tiles` they start, and how many. What the debug view tints when the
    /// tilemap is in a contact.
    tiles: ?struct { start: usize, len: usize } = null,
    /// The authored tint, restored every update before the debug view recolours contacts.
    tint: math.Color,
    spin_speed: f32,
    body: ?engine.physics.BodyHandle,
    role: ?scene_types.Role,
};

/// The player's movement state. Game code, not engine: how a character feels is the game's call, and
/// this is the part the physics deliberately leaves to it — the world answers where it can go
/// (`moveAndSlide`) and whether it is standing on something.
const Player = struct {
    entity: engine.EntityHandle,
    body: engine.physics.BodyHandle,
    spawn: math.Vec2f,
    velocity: math.Vec2f = .{ .x = 0, .y = 0 },
    on_floor: bool = false,
    /// Seconds left in which a jump still counts as from the ground — grace after walking off a
    /// ledge, so a jump pressed a frame late is not lost.
    coyote: f32 = 0,
    /// Seconds left in which a jump pressed before landing still fires on landing.
    jump_buffer: f32 = 0,
    /// Seconds left of falling through one-way platforms, after down + jump.
    drop: f32 = 0,
    /// 1 facing right, -1 left: the sprite's x scale.
    facing: f32 = 1,
};

const Pose = enum(u2) { idle, run, jump };

// Movement tuning, in tiles and seconds. A jump of 13 tiles/s against 30 tiles/s² peaks at
// 13²/(2·30) = 2.8 tiles — onto the floating platforms, not over the crate stack.
const gravity: f32 = 30;
const run_speed: f32 = 6;
const ground_acceleration: f32 = 60;
const air_acceleration: f32 = 30;
const jump_speed: f32 = 13;
const max_fall_speed: f32 = 20;
/// Releasing jump while rising keeps this fraction of the upward speed: a tap is a hop.
const jump_cut: f32 = 0.45;
const coyote_time: f32 = 0.1;
const jump_buffer_time: f32 = 0.1;
const drop_time: f32 = 0.2;

/// What a sprite in contact is tinted in the debug view.
const contact_tint = math.Color{ .r = 1, .g = 0.3, .b = 0.3, .a = 1 };

/// What shows above the sky layer: its own top colour (sRGB 74, 128, 214), in the scene's linear
/// space, so the sky has no edge to find.
const sky_colour = engine.rendering.RenderPass.ColorClearValue{ .float = .{ 0.0685, 0.2159, 0.6724, 1 } };

/// The background, back to front. The sky barely moves and stops at the horizon; the hills are bands
/// scrolling at a quarter and half the camera's speed — the parallax as the camera follows the player is the check. Tile
/// sizes keep the art at the sprites' density, 16 px to a world unit.
const backgrounds = [_]struct { texture: engine.asset.TextureHandle, layer: engine.Renderer2D.BackgroundLayer }{
    .{ .texture = asset_names.bg_sky, .layer = .{
        .texture = undefined,
        .tile_size = .{ .x = 1, .y = 8 },
        .parallax = .{ .x = 0.05, .y = 0.05 },
        .offset = .{ .x = 0, .y = -3 },
        .repeat_y = false,
    } },
    .{ .texture = asset_names.bg_hills_far, .layer = .{
        .texture = undefined,
        .tile_size = .{ .x = 8, .y = 3 },
        .parallax = .{ .x = 0.25, .y = 0.25 },
        .offset = .{ .x = 0, .y = -3 },
        .repeat_y = false,
    } },
    .{ .texture = asset_names.bg_hills_near, .layer = .{
        .texture = undefined,
        .tile_size = .{ .x = 8, .y = 3 },
        .parallax = .{ .x = 0.5, .y = 0.5 },
        .offset = .{ .x = 0, .y = -4.5 },
        .repeat_y = false,
    } },
};

/// The game, generic over the host's `Config` because the asset service is (`engine.game`).
pub fn Game(comptime config: engine.application.Config) type {
    return struct {
        const Self = @This();

        /// What this game's scenes hold — the editor reads them from here.
        pub const Components = scene_types.Components;

        services: engine.game.Services(config),
        /// The renderer, owned here and handed its output each frame: a window's surface under the
        /// shell, the editor's viewport while it plays. It knows nothing of windows.
        renderer: engine.Renderer2D,
        camera: engine.camera.Orthographic,
        /// The scroll wheel zooms; the camera otherwise follows the player.
        zoom: engine.camera.PanZoom,
        follow: engine.camera.Follow,
        /// Every atlas the scene names, one reference each, given back together in `deinit`.
        atlases: engine.AtlasSet(config),
        /// The live world: one `Sprite` per entity in the scene, built in `init`. `Renderer2D` keeps
        /// nothing between frames, so this is the single source of truth and `render` walks it.
        world: engine.EntityStore(Sprite),
        /// Every tilemap's quads, one per non-empty cell, built once in `init` and drawn every frame.
        /// Tiles never move, so they need no live entity each; the tilemap's one entity is what its bodies
        /// name in contacts.
        tiles: std.ArrayList(engine.Renderer2D.Quad),
        /// One body per sprite that has a collider. Physics owns the positions of what it moves — the player
        /// through `moveAndSlide`, crates through `step` — and `syncSprites` copies them back each update.
        physics: Physics,
        player: ?Player,
        /// The atlas rects of the player's three poses, swapped onto its quad by state.
        poses: [3]?math.Rectf,
        /// Below this the player has fallen out of the level and respawns.
        kill_y: f32,
        /// F1: tint sprites in contact and draw each contact's normal as a bar.
        debug: bool = false,
        /// This frame's contact normals, drawn as bars when `debug`. Rebuilt every update.
        contact_markers: std.ArrayList(engine.Renderer2D.Quad),
        /// The atlas sprite the markers are drawn with, stretched.
        marker: engine.Renderer2D.Quad,
        /// Coins touched this update, removed after the contact loop.
        collected: std.ArrayList(engine.EntityHandle),

        /// Build the live world from `level`, which is only lent: nothing here points into it.
        pub fn init(services: engine.game.Services(config), level: *const Level) !Self {
            const allocator = services.allocator;
            const assets = services.assets;

            var renderer = try engine.Renderer2D.init(allocator, services.gpu, .{ .filter = scene_types.filter, .clear_color = sky_colour });
            errdefer renderer.deinit();

            var atlases: engine.AtlasSet(config) = .init(allocator, assets);
            errdefer atlases.deinit();

            // One reference per layer, given back on failure only for the layers that took one: loads
            // are counted, so unloading one this game never loaded would free another owner's.
            var backgrounds_loaded: usize = 0;
            errdefer for (backgrounds[0..backgrounds_loaded]) |background| assets.unload(.{ .texture = background.texture });
            for (backgrounds) |background| {
                try assets.loadTexture(background.texture);
                backgrounds_loaded += 1;
            }
            for (backgrounds) |background| try assets.waitUntilResident(.{ .texture = background.texture });

            var world: engine.EntityStore(Sprite) = .init(allocator);
            errdefer world.deinit();

            var physics: Physics = .init(allocator);
            errdefer physics.deinit();
            physics.gravity = .{ .x = 0, .y = -gravity };
            var player: ?Player = null;
            var tiles: std.ArrayList(engine.Renderer2D.Quad) = .empty;
            errdefer tiles.deinit(allocator);
            var level_bounds = math.AABB2f{ .min = .{ .x = std.math.inf(f32), .y = std.math.inf(f32) }, .max = .{ .x = -std.math.inf(f32), .y = -std.math.inf(f32) } };

            // Building the live world is game code: what an authored entity becomes is this game's
            // decision. One pass, because no sprite refers to another — the two-pass recipe in
            // `src/engine/scene/scene_test.zig` is what to copy the day one does.
            //
            // Every drawn entity is a transform and a sprite; a body, a role and a spin are optional extras.
            var drawn = level.constQuery(&.{ .transform, .sprite });
            while (drawn.next()) |authored| {
                const transform = authored.transform.*;
                const extras = level.entity(authored.uuid).?;
                const quad = try atlases.resolve(authored.sprite.ref, authored.sprite.placement(transform, scene_types.world_per_pixel));
                const spin_speed = if (extras.spin) |spin| spin.speed else 0;
                const handle = try world.create(.{ .quad = quad, .tint = authored.sprite.tint, .spin_speed = spin_speed, .body = null, .role = extras.role });
                const position = transform.xy();
                level_bounds.min = .{ .x = @min(level_bounds.min.x, position.x - 0.5), .y = @min(level_bounds.min.y, position.y - 0.5) };
                level_bounds.max = .{ .x = @max(level_bounds.max.x, position.x + 0.5), .y = @max(level_bounds.max.y, position.y + 0.5) };
                if (extras.body) |desc| {
                    const body = try physics.addFromDesc(desc, position, transform.rotation, transform.scale, handle);
                    world.get(handle).?.body = body;
                    if (extras.role == .player and player == null) player = .{ .entity = handle, .body = body, .spawn = position };
                }
            }

            // The ground. Its quads join `tiles`; its bodies all name its one live entity.
            var maps = level.constQuery(&.{ .transform, .tilemap });
            while (maps.next()) |authored| {
                const transform = authored.transform.*;
                const component = authored.tilemap.*;
                try assets.loadTilemap(component.map);
                defer assets.unload(.{ .tilemap = component.map });
                const map = assets.tilemap(component.map).?;

                const quads = try engine.tilemap.buildQuads(config, allocator, &atlases, map, component, transform, scene_types.world_per_pixel);
                defer allocator.free(quads);
                try tiles.appendSlice(allocator, quads);

                const handle = try world.create(.{ .quad = null, .tiles = .{ .start = tiles.items.len - quads.len, .len = quads.len }, .tint = .white, .spin_speed = 0, .body = null, .role = null });
                const bodies = try engine.tilemap.addBodies(engine.EntityHandle, allocator, &physics, map, component, transform, handle);
                allocator.free(bodies);

                // The far corners of the first and last cells.
                for ([_][2]f32{ .{ -0.5, -0.5 }, .{ @as(f32, @floatFromInt(map.width)) - 0.5, @as(f32, @floatFromInt(map.height)) - 0.5 } }) |corner| {
                    const point = engine.tilemap.cellToWorld(transform, component.cell_size, corner[0], corner[1]);
                    level_bounds.min = .{ .x = @min(level_bounds.min.x, point.x), .y = @min(level_bounds.min.y, point.y) };
                    level_bounds.max = .{ .x = @max(level_bounds.max.x, point.x), .y = @max(level_bounds.max.y, point.y) };
                }
            }

            var poses: [3]?math.Rectf = undefined;
            for (&poses, [_][]const u8{ "player_idle", "player_run", "player_jump" }) |*pose, name| {
                pose.* = (try atlases.resolve(.{ .atlas = asset_names.platformer, .name = try .fromText(name) }, .{
                    .position = .{ .x = 0, .y = 0, .z = 0 },
                    .world_per_pixel = scene_types.world_per_pixel,
                })).source;
            }

            const marker = try atlases.resolve(.{ .atlas = asset_names.platformer, .name = try .fromText("pixel") }, .{
                .position = .{ .x = 0, .y = 0, .z = 0 },
                .world_per_pixel = scene_types.world_per_pixel,
            });

            var camera = engine.camera.Orthographic.init(.{ .projection = .{ .fixed_scale = scene_types.pixels_per_unit } });
            if (player) |p| camera.setTransform(.{ .translation = .{ .x = p.spawn.x, .y = p.spawn.y, .z = 0 }, .scale = .{ .x = 1, .y = 1 }, .rotation = 0 });

            return .{
                .services = services,
                .renderer = renderer,
                // `fixed_scale`, so a larger output reveals more of the level rather than rescaling it.
                .camera = camera,
                .zoom = .{ .zoom_range = .{ 12, 192 } },
                // Open sky above the level, so the camera may rise with a jump; nothing below the ground.
                .follow = .{ .dead_zone = .{ .x = 1.5, .y = 1 }, .bounds = .{
                    .min = level_bounds.min,
                    .max = .{ .x = level_bounds.max.x, .y = level_bounds.max.y + 6 },
                } },
                .atlases = atlases,
                .world = world,
                .tiles = tiles,
                .physics = physics,
                .player = player,
                .poses = poses,
                .kill_y = level_bounds.min.y - 4,
                .contact_markers = .empty,
                .marker = marker,
                .collected = .empty,
            };
        }

        pub fn deinit(self: *Self) void {
            const allocator = self.services.allocator;
            self.collected.deinit(allocator);
            self.contact_markers.deinit(allocator);
            self.physics.deinit();
            self.tiles.deinit(allocator);
            self.world.deinit();
            self.atlases.deinit();
            for (backgrounds) |background| self.services.assets.unload(.{ .texture = background.texture });
            self.renderer.deinit();
        }

        pub fn update(self: *Self, input: engine.Input, time_step: std.Io.Duration, view_size: math.Size2Du) !engine.game.Request {
            // Asked of the host rather than done: the shell quits the program, the editor stops playing.
            if (input.wasKeyPressed(.escape)) return .quit;

            const dt = engine.time.seconds(time_step);
            self.zoom.apply(&self.camera, .{ .scroll = input.scrollDelta().y }, dt);
            if (input.wasKeyPressed(.f1)) self.debug = !self.debug;
            // The physics accuracy knob, live: fewer sub-steps is cheaper and squishier, more is firmer.
            if (input.wasKeyPressed(.left_bracket) or input.wasKeyPressed(.right_bracket)) {
                const substeps = self.physics.substeps;
                self.physics.substeps = if (input.wasKeyPressed(.right_bracket)) @min(substeps * 2, 16) else @max(substeps / 2, 1);
                std.log.info("physics: {} sub-steps per step", .{self.physics.substeps});
            }

            // The player first, so the step's contacts see where it moved to; then everything the physics
            // moves; then what touching things means.
            try self.movePlayer(input, dt);
            self.spinSprites(dt);
            const contacts = try self.physics.step(dt);
            try self.handleContacts(contacts);
            self.syncSprites();

            if (self.player) |player| if (self.physics.get(player.body)) |body| {
                self.follow.update(&self.camera, body.position, view_size, dt);
            };
            return .none;
        }

        /// Platformer movement: run with acceleration, gravity, a jump with coyote time, a jump buffer and a
        /// variable height, and down + jump to drop through a one-way platform. All of it is game code over
        /// one engine call, `moveAndSlide`, which says where the player could go and whether it landed.
        fn movePlayer(self: *Self, input: engine.Input, dt: f32) !void {
            const player = if (self.player) |*p| p else return;

            var direction: f32 = 0;
            if (anyDown(input, &.{ .left, .a })) direction -= 1;
            if (anyDown(input, &.{ .right, .d })) direction += 1;
            if (direction != 0) player.facing = direction;
            const acceleration = if (player.on_floor) ground_acceleration else air_acceleration;
            player.velocity.x = approach(player.velocity.x, direction * run_speed, acceleration * dt);

            // Both timers count down from the last moment the thing was true, so each grants a few frames of
            // grace in its own direction: a jump slightly after leaving the ground, or slightly before landing.
            player.coyote = if (player.on_floor) coyote_time else @max(player.coyote - dt, 0);
            player.jump_buffer = if (anyPressed(input, &jump_keys)) jump_buffer_time else @max(player.jump_buffer - dt, 0);
            player.drop = @max(player.drop - dt, 0);

            if (player.jump_buffer > 0 and player.on_floor and anyDown(input, &.{ .down, .s })) {
                player.drop = drop_time;
                player.jump_buffer = 0;
            } else if (player.jump_buffer > 0 and player.coyote > 0) {
                player.velocity.y = jump_speed;
                player.jump_buffer = 0;
                player.coyote = 0;
            }
            if (anyReleased(input, &jump_keys) and player.velocity.y > 0) player.velocity.y *= jump_cut;

            // Gravity is the game's to apply: the player is kinematic, so `step` does not move it.
            player.velocity.y = @max(player.velocity.y - gravity * dt, -max_fall_speed);

            const slide = try self.physics.moveAndSlide(player.body, player.velocity, dt, .{ .pass_one_way = player.drop > 0 });
            player.velocity = slide.velocity;
            player.on_floor = slide.on_floor;

            if (self.physics.get(player.body).?.position.y < self.kill_y) self.respawn();
        }

        fn respawn(self: *Self) void {
            const player = if (self.player) |*p| p else return;
            const body = self.physics.get(player.body) orelse return;
            body.position = player.spawn;
            body.velocity = .{ .x = 0, .y = 0 };
            player.* = .{ .entity = player.entity, .body = player.body, .spawn = player.spawn };
        }

        /// Spinning sprites turn, and a spinning body turns with its sprite. Only the rotation: translation
        /// and scale came from the atlas sprite's untrimmed bounds. The bytes reaching the GPU differ every
        /// frame because of this, which is what keeps a per-frame-slot write race visible rather than masked
        /// by identical data.
        fn spinSprites(self: *Self, dt: f32) void {
            var it = self.world.iterator();
            while (it.next()) |entry| {
                const sprite = entry.entity;
                if (sprite.spin_speed == 0) continue;
                const quad = if (sprite.quad) |*quad| quad else continue;
                quad.transform.rotation = @mod(quad.transform.rotation + sprite.spin_speed * dt, std.math.tau);
                if (sprite.body) |body| if (self.physics.get(body)) |b| {
                    b.rotation = quad.transform.rotation;
                };
            }
        }

        /// What touching things means: coins are collected, hazards send the player back to the start. The
        /// physics reports sensors' contacts and resolves nothing for them; this is where they mean something.
        /// With the debug view on, every contact also tints its sprites and draws its normal.
        fn handleContacts(self: *Self, contacts: []const Physics.Contact) !void {
            const allocator = self.services.allocator;
            self.collected.clearRetainingCapacity();
            self.contact_markers.clearRetainingCapacity();
            var hit_hazard = false;

            var it = self.world.iterator();
            while (it.next()) |entry| if (entry.entity.quad) |*quad| {
                quad.tint = entry.entity.tint;
            };
            // A tile's tint is always white: palette entries have none of their own.
            for (self.tiles.items) |*tile| tile.tint = .white;

            for (contacts) |contact| {
                // Speculative contacts are near misses the solver constrained, not touches; the debug view
                // shows what actually overlaps.
                if (self.debug and contact.touching()) try self.markContact(contact);
                const player = self.player orelse continue;
                const other = if (contact.users[0].eql(player.entity))
                    contact.users[1]
                else if (contact.users[1].eql(player.entity))
                    contact.users[0]
                else
                    continue;
                const sprite = self.world.get(other) orelse continue;
                switch (sprite.role orelse continue) {
                    .coin => try self.collected.append(allocator, other),
                    .hazard => hit_hazard = true,
                    .player => {},
                }
            }

            // After the loop: removing a body mid-loop would leave later contacts naming it.
            for (self.collected.items) |coin| {
                const sprite = self.world.get(coin) orelse continue;
                if (sprite.body) |body| self.physics.remove(body);
                self.world.destroy(coin);
            }
            if (hit_hazard) self.respawn();
        }

        fn markContact(self: *Self, contact: Physics.Contact) !void {
            for (contact.users) |user| if (self.world.get(user)) |sprite| {
                if (sprite.quad) |*quad| quad.tint = contact_tint;
                // A tilemap is one entity, so the whole map shows the contact — the platforms light up
                // together, as the one body-owning entity they are.
                if (sprite.tiles) |range| for (self.tiles.items[range.start..][0..range.len]) |*tile| {
                    tile.tint = contact_tint;
                };
            };
            const b = self.physics.get(contact.b) orelse return;
            var bar = self.marker;
            bar.transform = .{
                .translation = .{ .x = b.position.x + contact.normal.x * 0.4, .y = b.position.y + contact.normal.y * 0.4, .z = 0.01 },
                .rotation = std.math.atan2(contact.normal.y, contact.normal.x),
                .scale = .{ .x = 0.8, .y = 0.08 },
            };
            try self.contact_markers.append(self.services.allocator, bar);
        }

        /// Copy positions back from the physics, which owns them for everything it moves, and dress the
        /// player for its state.
        fn syncSprites(self: *Self) void {
            var it = self.world.iterator();
            while (it.next()) |entry| {
                const sprite = entry.entity;
                const body = self.physics.get(sprite.body orelse continue) orelse continue;
                if (body.kind == .static) continue;
                const quad = if (sprite.quad) |*quad| quad else continue;
                quad.transform.translation.x = body.position.x;
                quad.transform.translation.y = body.position.y;
            }

            const player = self.player orelse return;
            const sprite = self.world.get(player.entity) orelse return;
            const quad = if (sprite.quad) |*quad| quad else return;
            const pose: Pose = if (!player.on_floor) .jump else if (@abs(player.velocity.x) > 0.5) .run else .idle;
            quad.source = self.poses[@intFromEnum(pose)];
            quad.transform.scale.x = @abs(quad.transform.scale.x) * player.facing;
        }

        pub fn render(self: *Self, frame: engine.Frame, output: engine.rendering.RenderTarget) !void {
            // Back to front. Resolved every frame, as assets are meant to be (see `Assets`); a layer that is
            // not resident is skipped rather than holding up the frame.
            for (backgrounds) |background| {
                var layer = background.layer;
                layer.texture = self.services.assets.texture(background.texture) orelse continue;
                try self.renderer.drawBackground(layer);
            }
            // `render` sorts by depth and culls against the camera, so the order quads are handed over in
            // matters only between equal depths, where the sort is stable: tiles go first, so a tilemap is
            // the backdrop to an entity at its own depth — a crate on the ground, both at 0.5.
            for (self.tiles.items) |tile| try self.renderer.draw(tile);
            var it = self.world.constIterator();
            while (it.next()) |entry| if (entry.entity.quad) |quad| try self.renderer.draw(quad);
            for (self.contact_markers.items) |bar| try self.renderer.draw(bar);
            try self.renderer.render(frame, self.camera, output);
        }
    };
}

fn anyDown(input: engine.Input, keys: []const engine.WindowSystem.Key) bool {
    for (keys) |key| if (input.isKeyDown(key)) return true;
    return false;
}

fn anyPressed(input: engine.Input, keys: []const engine.WindowSystem.Key) bool {
    for (keys) |key| if (input.wasKeyPressed(key)) return true;
    return false;
}

fn anyReleased(input: engine.Input, keys: []const engine.WindowSystem.Key) bool {
    for (keys) |key| if (input.wasKeyReleased(key)) return true;
    return false;
}

const jump_keys = [_]engine.WindowSystem.Key{ .space, .up, .w };

fn approach(value: f32, target: f32, max_change: f32) f32 {
    return value + std.math.clamp(target - value, -max_change, max_change);
}
