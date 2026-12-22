//! The engine's live world (`engine.World2D`) on a real headless device: `zig build test-gpu`. A world
//! draws through a `Renderer2D` it borrows, which needs a device, so its tests sit here rather than
//! beside it; what each checks is the world's own work — entities spawned and found, placements
//! carried from the physics to the entities and on to their drawables, removals.

const std = @import("std");
const engine = @import("egg-9");
const gpu_backend = @import("gpu_backend");
const asset_manager = @import("asset_manager");
const asset = @import("asset");
const pipeline_fixtures = @import("fixtures");
const OffscreenCanvas = @import("canvas.zig");
const Mixer = @import("mixer").Mixer;

const math = engine.math;
const World2D = engine.World2D;
const Scene2D = engine.scene2d.Scene2D;
const Renderer2D = engine.renderer2d.Renderer2D;
const EntityUuid = engine.asset.EntityUuid;

fn testUuid(n: u8) EntityUuid {
    return .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

fn at(x: f32, y: f32) math.Transform2D {
    return .{ .position = .{ .x = x, .y = y, .z = 0 } };
}

const unit_box: engine.physics2d.Collider = .{ .shape = .{ .box = .{ .size = .{ .x = 1, .y = 1 } } } };

/// An `Assets` no test reaches: the scenes here have no sprite, map, text or backdrop, so nothing is
/// loaded.
var no_assets_context: u8 = 0;
const no_assets: engine.Assets = .{ .ctx = &no_assets_context, .vtab = undefined };

/// A renderer on the shared headless device, and a world spawned from a scene into it.
const Fixture = struct {
    renderer: Renderer2D,
    world: World2D,

    /// Made where it lives: the world keeps a pointer to the renderer.
    fn init(self: *Fixture, scene: *const Scene2D) !void {
        try self.initWith(no_assets, scene);
    }

    fn initWith(self: *Fixture, assets: engine.Assets, scene: *const Scene2D) !void {
        const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
        self.renderer = try .init(std.testing.allocator, backend.gpuContext(), .{});
        errdefer self.renderer.deinit();
        self.world = try .init(std.testing.allocator, assets, &self.renderer, null, scene);
    }

    fn deinit(self: *Fixture) void {
        self.world.deinit();
        self.renderer.deinit();
    }

    /// The world rendered `step_fraction` of a step past its last, onto an offscreen canvas.
    fn renderAt(self: *Fixture, step_fraction: f32) !void {
        const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
        var canvas: OffscreenCanvas = try .init(backend.gpuContext(), .{ .width = 16, .height = 16 });
        defer canvas.deinit();
        {
            const frame = try backend.beginRendering();
            errdefer gpu_backend.testing.abandonFrame(backend);
            try self.world.render(frame, canvas.canvas(), step_fraction);
            try backend.endRendering();
        }
        try backend.submit();
    }

    /// Where the light of the entity spawned from `uuid` is drawn: what the renderer was last handed.
    fn findLight(self: *const Fixture, uuid: EntityUuid) math.Vec3f {
        const entity = self.world.get(self.world.findByUuid(uuid).?).?;
        const matrix = self.renderer.transform(.{ .light = entity.instance.light.? }).?;
        return .{ .x = matrix[3][0], .y = matrix[3][1], .z = matrix[3][2] };
    }
};

/// A kinematic box turning by itself with a light under it, a crate under that, and a light under the
/// crate; and a lamp on its own with a wick under it.
fn initTurningScene() !Scene2D {
    var scene: Scene2D = .init(std.testing.allocator);
    errdefer scene.deinit();
    const box: engine.physics2d.BodyDesc = .{ .collider = unit_box, .kind = .kinematic, .angular_velocity = std.math.pi / 2.0 };
    try scene.put(testUuid(1), .{ .tag = try .fromText("spinner"), .transform = at(0, 0), .body = box });
    try scene.put(testUuid(2), .{ .tag = try .fromText("glow"), .parent = testUuid(1), .transform = at(1, 0), .light = .{} });
    var crate = box;
    crate.angular_velocity = 0;
    try scene.put(testUuid(3), .{ .tag = try .fromText("crate"), .parent = testUuid(1), .transform = at(0, 2), .body = crate });
    try scene.put(testUuid(4), .{ .tag = try .fromText("crate_glow"), .parent = testUuid(3), .transform = at(0, 1), .light = .{} });
    try scene.put(testUuid(5), .{ .tag = try .fromText("lamp"), .transform = at(5, 0), .light = .{} });
    // Before its parent in uuid order, so its parent's id must exist before the lamp is spawned.
    try scene.put(testUuid(0), .{ .tag = try .fromText("wick"), .parent = testUuid(5), .transform = at(0, 1), .light = .{} });
    return scene;
}

test "spawned entities keep their parents as ids, their bodies name them, and their drawables are placed" {
    var scene = try initTurningScene();
    defer scene.deinit();
    var fixture: Fixture = undefined;
    try fixture.init(&scene);
    defer fixture.deinit();
    const world = &fixture.world;
    const spinner = world.findByUuid(testUuid(1)).?;
    try std.testing.expect(world.get(world.findByUuid(testUuid(2)).?).?.parent.?.eql(spinner));
    const body = world.physics.get(world.get(spinner).?.instance.body.?).?;
    try std.testing.expect(body.user.eql(spinner));
    // A parent later in uuid order is an id too, and its child is placed under it.
    const wick = world.get(world.findByUuid(testUuid(0)).?).?;
    try std.testing.expect(wick.parent.?.eql(world.findByUuid(testUuid(5)).?));
    try std.testing.expectEqual(@as(f32, 1), fixture.findLight(testUuid(0)).y);
}

test "a turning body turns what is under it about it, and a child with a body of its own moves once" {
    var scene = try initTurningScene();
    defer scene.deinit();
    var fixture: Fixture = undefined;
    try fixture.init(&scene);
    defer fixture.deinit();
    // A quarter turn in one second: the glow a unit to the right goes a unit up.
    for (0..60) |_| try fixture.world.update(1.0 / 60.0);
    const glow = fixture.findLight(testUuid(2));
    try std.testing.expectApproxEqAbs(@as(f32, 0), glow.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 1), glow.y, 1e-3);
    // The crate, two up, is carried round to two left, as a kinematic body placed by its parent; the
    // light a unit above it is under it, so a unit left of it: three left, not carried a second time.
    const crate_glow = fixture.findLight(testUuid(4));
    try std.testing.expectApproxEqAbs(@as(f32, -3), crate_glow.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 0), crate_glow.y, 1e-3);
    // The lamp, under nothing, stays.
    try std.testing.expectEqual(@as(f32, 5), fixture.findLight(testUuid(5)).x);
}

test "a dynamic body under a moved parent stays where physics put it, and what is under it with it" {
    var scene: Scene2D = .init(std.testing.allocator);
    defer scene.deinit();
    try scene.put(testUuid(1), .{ .tag = try .fromText("platform"), .transform = at(0, 0), .body = .{ .collider = unit_box, .kind = .kinematic } });
    try scene.put(testUuid(2), .{ .tag = try .fromText("crate"), .parent = testUuid(1), .transform = at(0, 2), .body = .{ .collider = unit_box, .kind = .dynamic } });
    try scene.put(testUuid(3), .{ .tag = try .fromText("crate_glow"), .parent = testUuid(2), .transform = at(0, 1), .light = .{} });
    var fixture: Fixture = undefined;
    try fixture.init(&scene);
    defer fixture.deinit();
    const world = &fixture.world;
    const crate = world.get(world.findByUuid(testUuid(2)).?).?;

    // The platform moved five right: the crate, physics', stays at x = 0 — its body and its light —
    // and is now five left of its parent.
    world.place(world.findByUuid(testUuid(1)).?, at(5, 0));
    try std.testing.expectEqual(@as(f32, 0), world.physics.get(crate.instance.body.?).?.position.x);
    try std.testing.expectEqual(@as(f32, 0), crate.transform.position.x);
    try std.testing.expectEqual(@as(f32, -5), crate.local.position.x);
    try std.testing.expectEqual(@as(f32, 0), fixture.findLight(testUuid(3)).x);
    // Physics moves it — it falls — and its light follows it, a unit above.
    try world.update(1.0 / 60.0);
    const fallen = world.physics.get(crate.instance.body.?).?.position;
    try std.testing.expect(fallen.y < 2);
    try std.testing.expectApproxEqAbs(fallen.y + 1, fixture.findLight(testUuid(3)).y, 1e-5);
}

test "an entity removed takes what is under it and its drawables, and a second removal is nothing" {
    var scene = try initTurningScene();
    defer scene.deinit();
    var fixture: Fixture = undefined;
    try fixture.init(&scene);
    defer fixture.deinit();
    const world = &fixture.world;
    const spinner = world.findByUuid(testUuid(1)).?;
    const crate_glow = world.get(world.findByUuid(testUuid(4)).?).?.instance.light.?;
    try std.testing.expect(world.remove(spinner));
    try std.testing.expect(!world.remove(spinner));
    try std.testing.expectEqual(@as(?World2D.Id, null), world.findByUuid(testUuid(4)));
    try std.testing.expectEqual(@as(?math.Mat4f, null), fixture.renderer.transform(.{ .light = crate_glow }));
    // The lamp and its wick are left.
    try std.testing.expectEqual(@as(u32, 2), world.entities.entries.count());
    try std.testing.expectEqual(@as(u32, 0), world.physics.count());
}

/// Shapes to pick among: a 4 by 4 board at depth 1, a 1 by 1 crate on it at depth 0.5, a ring of
/// radius 1 (its hole half that) beside them, and a square on the screen layer over the origin.
fn initPickScene() !Scene2D {
    var scene: Scene2D = .init(std.testing.allocator);
    errdefer scene.deinit();
    const deep: math.Transform2D = .{ .position = .{ .x = 0, .y = 0, .z = 1 } };
    try scene.put(testUuid(1), .{ .tag = try .fromText("board"), .transform = deep, .shape = .{ .kind = .{ .rectangle = .{ .size = .{ .x = 4, .y = 4 } } } } });
    const nearer: math.Transform2D = .{ .position = .{ .x = 1, .y = 1, .z = 0.5 } };
    try scene.put(testUuid(2), .{ .tag = try .fromText("crate"), .transform = nearer, .shape = .{} });
    try scene.put(testUuid(3), .{ .tag = try .fromText("ring"), .transform = at(10, 0), .shape = .{ .kind = .{ .circle = .{ .radius = 1 } }, .outline = .{ .width = 0.5 } } });
    try scene.put(testUuid(4), .{ .tag = try .fromText("hud"), .transform = at(0, 0), .shape = .{ .kind = .{ .rectangle = .{ .size = .{ .x = 100, .y = 100 } } } }, .screen_anchor = .{ .anchor = .bottom_left } });
    return scene;
}

test "a pick finds the nearest entity drawn at a point of the world, and none where nothing is" {
    var scene = try initPickScene();
    defer scene.deinit();
    var fixture: Fixture = undefined;
    try fixture.init(&scene);
    defer fixture.deinit();
    const world = &fixture.world;
    const board = world.findByUuid(testUuid(1)).?;
    const crate = world.findByUuid(testUuid(2)).?;
    const ring = world.findByUuid(testUuid(3)).?;
    // The crate is nearer than the board it stands on; beside it, the board. The screen-layer square
    // over the origin is passed over.
    try std.testing.expect(world.pick(.{ .x = 1.2, .y = 0.8 }).?.eql(crate));
    try std.testing.expect(world.pick(.{ .x = -1, .y = -1 }).?.eql(board));
    // The ring is picked on its band, not in its hole or past it.
    try std.testing.expect(world.pick(.{ .x = 10.75, .y = 0 }).?.eql(ring));
    try std.testing.expectEqual(@as(?World2D.Id, null), world.pick(.{ .x = 10.2, .y = 0 }));
    try std.testing.expectEqual(@as(?World2D.Id, null), world.pick(.{ .x = 20, .y = 20 }));
    // Moved away, the crate leaves the board under the point; removed, the board is gone too.
    world.place(crate, at(-10, -10));
    try std.testing.expect(world.pick(.{ .x = 1.2, .y = 0.8 }).?.eql(board));
    try std.testing.expect(world.remove(board));
    try std.testing.expectEqual(@as(?World2D.Id, null), world.pick(.{ .x = 1.2, .y = 0.8 }));
}

// A child removed from the middle of its parent's children, then from the front, leaves the rest
// following the parent: a sibling left linked to a removed entity would be reached and panic.
test "a removed child leaves its siblings under their parent" {
    var scene = try initTurningScene();
    defer scene.deinit();
    var fixture: Fixture = undefined;
    try fixture.init(&scene);
    defer fixture.deinit();
    const world = &fixture.world;
    const spinner = world.findByUuid(testUuid(1)).?;
    // The spinner's children, in uuid order: the glow, then the crate.
    try std.testing.expect(world.remove(world.findByUuid(testUuid(3)).?));
    world.place(spinner, at(3, 0));
    try std.testing.expectEqual(@as(f32, 4), fixture.findLight(testUuid(2)).x);
    try std.testing.expect(world.remove(world.findByUuid(testUuid(2)).?));
    world.place(spinner, at(-3, 0));
    try std.testing.expectEqual(@as(?World2D.Id, null), world.get(spinner).?.first_child);
}

test "a world's drawables go with it, and another world's in the same renderer stay" {
    var scene = try initTurningScene();
    defer scene.deinit();
    var fixture: Fixture = undefined;
    try fixture.init(&scene);
    defer fixture.deinit();
    var other: World2D = try .init(std.testing.allocator, no_assets, &fixture.renderer, null, &scene);
    const theirs = other.get(other.findByUuid(testUuid(5)).?).?.instance.light.?;
    other.deinit();
    try std.testing.expectEqual(@as(?math.Mat4f, null), fixture.renderer.transform(.{ .light = theirs }));
    try std.testing.expectEqual(@as(f32, 5), fixture.findLight(testUuid(5)).x);
}

/// A crate that falls, a light under it, a lamp, a turning saw and two cameras, with a starting camera
/// and a gravity of its own.
fn initSettledScene() !Scene2D {
    var scene: Scene2D = .init(std.testing.allocator);
    errdefer scene.deinit();
    try scene.put(testUuid(1), .{ .tag = try .fromText("crate"), .transform = at(0, 5), .body = .{ .collider = unit_box, .kind = .dynamic } });
    try scene.put(testUuid(2), .{ .tag = try .fromText("glow"), .parent = testUuid(1), .transform = at(0, 1), .light = .{} });
    try scene.put(testUuid(3), .{ .tag = try .fromText("lamp"), .transform = at(3, 0), .light = .{} });
    try scene.put(testUuid(4), .{ .tag = try .fromText("view"), .transform = at(2, 2), .camera = .{ .projection = .{ .orthographic = .{ .fixed_scale = 48 } } } });
    try scene.put(testUuid(5), .{ .tag = try .fromText("saw"), .transform = at(-4, 0), .body = .{ .collider = unit_box, .kind = .kinematic, .angular_velocity = 2 } });
    scene.settings.camera = testUuid(4);
    scene.settings.gravity = .{ .x = 0, .y = -10 };
    return scene;
}

test "a world takes its scene's settings, and spawns each entity where its hierarchy places it" {
    var scene = try initSettledScene();
    defer scene.deinit();
    var fixture: Fixture = undefined;
    try fixture.init(&scene);
    defer fixture.deinit();
    const world = &fixture.world;
    try std.testing.expectEqual(@as(f32, 2), world.camera.transform().position.x);
    try std.testing.expectEqual(@as(f32, 48), world.camera.orthographic.projection.fixed_scale);
    try std.testing.expectEqual(@as(f32, -10), world.physics.gravity.y);
    try std.testing.expectEqual(@as(u32, 2), world.physics.count());
    // The glow, a unit above the crate, is spawned there.
    try std.testing.expectEqual(@as(f32, 6), fixture.findLight(testUuid(2)).y);
}

test "a step moves the bodies and turns the turning ones, their entities and their drawables with them" {
    var scene = try initSettledScene();
    defer scene.deinit();
    var fixture: Fixture = undefined;
    try fixture.init(&scene);
    defer fixture.deinit();
    const world = &fixture.world;
    try world.update(0.1);
    const crate = world.get(world.findByUuid(testUuid(1)).?).?;
    const fallen = world.physics.get(crate.instance.body.?).?.position.y;
    try std.testing.expect(fallen < 5);
    try std.testing.expectEqual(fallen, crate.transform.position.y);
    try std.testing.expectApproxEqAbs(fallen + 1, fixture.findLight(testUuid(2)).y, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0.2), world.get(world.findByUuid(testUuid(5)).?).?.transform.rotation, 1e-5);
}

test "an entity slid is placed where its body went, with what is under it, before any step" {
    var scene: Scene2D = .init(std.testing.allocator);
    defer scene.deinit();
    try scene.put(testUuid(1), .{ .tag = try .fromText("runner"), .transform = at(0, 0), .body = .{ .collider = unit_box, .kind = .kinematic } });
    try scene.put(testUuid(2), .{ .tag = try .fromText("lamp"), .parent = testUuid(1), .transform = at(1, 0), .light = .{} });
    var fixture: Fixture = undefined;
    try fixture.init(&scene);
    defer fixture.deinit();
    const world = &fixture.world;
    const runner = world.findByUuid(testUuid(1)).?;

    _ = try world.moveAndSlide(runner, .{ .x = 2, .y = 0 }, 1, .{});
    const entity = world.get(runner).?;
    try std.testing.expectApproxEqAbs(@as(f32, 2), entity.transform.position.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 3), fixture.findLight(testUuid(2)).x, 1e-4);
    // Turned to face left from its transform, it stays where it slid to: the body is not put back.
    var faced = entity.transform;
    faced.scale.x = -1;
    world.place(runner, faced);
    try std.testing.expectApproxEqAbs(@as(f32, 2), world.physics.get(entity.instance.body.?).?.position.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 1), fixture.findLight(testUuid(2)).x, 1e-4);
    try std.testing.expectError(error.EntityWithoutBody, world.moveAndSlide(world.findByUuid(testUuid(2)).?, .{ .x = 1, .y = 0 }, 1, .{}));
    // Removed, it is no entity to slide.
    try std.testing.expect(world.remove(runner));
    try std.testing.expectError(error.EntityHandleStale, world.moveAndSlide(runner, .{ .x = 1, .y = 0 }, 1, .{}));
}

/// A runner with a lamp a unit to its right under it, and a post that never moves.
fn initRunnerScene() !Scene2D {
    var scene: Scene2D = .init(std.testing.allocator);
    errdefer scene.deinit();
    try scene.put(testUuid(1), .{ .tag = try .fromText("runner"), .transform = at(0, 0), .light = .{} });
    try scene.put(testUuid(2), .{ .tag = try .fromText("lamp"), .parent = testUuid(1), .transform = at(1, 0), .light = .{} });
    try scene.put(testUuid(3), .{ .tag = try .fromText("post"), .transform = at(-3, 0), .light = .{} });
    return scene;
}

test "a frame between steps draws what the last step moved between where it was and where it is" {
    var scene = try initRunnerScene();
    defer scene.deinit();
    var fixture: Fixture = undefined;
    try fixture.init(&scene);
    defer fixture.deinit();
    const world = &fixture.world;
    const runner = world.findByUuid(testUuid(1)).?;

    // A step moves the runner from 0 to 4, its lamp from 1 to 5 with it.
    try world.update(1.0 / 60.0);
    world.place(runner, at(4, 0));
    try fixture.renderAt(0.5);
    try std.testing.expectEqual(@as(f32, 2), fixture.findLight(testUuid(1)).x);
    try std.testing.expectEqual(@as(f32, 3), fixture.findLight(testUuid(2)).x);
    try std.testing.expectEqual(@as(f32, -3), fixture.findLight(testUuid(3)).x);
    try fixture.renderAt(0);
    try std.testing.expectEqual(@as(f32, 0), fixture.findLight(testUuid(1)).x);
    try fixture.renderAt(0.75);
    try std.testing.expectEqual(@as(f32, 3), fixture.findLight(testUuid(1)).x);

    // The next step leaves it still: drawn where it is, whatever the fraction.
    try world.update(1.0 / 60.0);
    try fixture.renderAt(0.5);
    try std.testing.expectEqual(@as(f32, 4), fixture.findLight(testUuid(1)).x);
    try std.testing.expectEqual(@as(f32, 5), fixture.findLight(testUuid(2)).x);
}

test "two steps in one frame are drawn from where the last of them began" {
    var scene = try initRunnerScene();
    defer scene.deinit();
    var fixture: Fixture = undefined;
    try fixture.init(&scene);
    defer fixture.deinit();
    const world = &fixture.world;
    const runner = world.findByUuid(testUuid(1)).?;
    try world.update(1.0 / 60.0);
    world.place(runner, at(2, 0));
    // Placed twice in the second step: from where it began, 2, not from where it was between, 3.
    try world.update(1.0 / 60.0);
    world.place(runner, at(3, 0));
    world.place(runner, at(4, 0));
    try fixture.renderAt(0.5);
    try std.testing.expectEqual(@as(f32, 3), fixture.findLight(testUuid(1)).x);
}

test "a teleport is drawn where it went at once, with what is under it" {
    var scene = try initRunnerScene();
    defer scene.deinit();
    var fixture: Fixture = undefined;
    try fixture.init(&scene);
    defer fixture.deinit();
    const world = &fixture.world;
    const runner = world.findByUuid(testUuid(1)).?;
    try world.update(1.0 / 60.0);
    world.teleport(runner, at(10, 0));
    try fixture.renderAt(0.5);
    try std.testing.expectEqual(@as(f32, 10), fixture.findLight(testUuid(1)).x);
    try std.testing.expectEqual(@as(f32, 11), fixture.findLight(testUuid(2)).x);
    // Moved on in the same step, it is drawn from where it arrived.
    world.place(runner, at(12, 0));
    try fixture.renderAt(0.5);
    try std.testing.expectEqual(@as(f32, 11), fixture.findLight(testUuid(1)).x);
}

test "a body the first step moves is drawn from where it spawned, and one removed is drawn no more" {
    var scene = try initSettledScene();
    defer scene.deinit();
    var fixture: Fixture = undefined;
    try fixture.init(&scene);
    defer fixture.deinit();
    const world = &fixture.world;
    // Before any step, the glow a unit above the crate is drawn where it spawned.
    try fixture.renderAt(0.5);
    try std.testing.expectEqual(@as(f32, 6), fixture.findLight(testUuid(2)).y);
    try world.update(0.1);
    const fallen = world.get(world.findByUuid(testUuid(1)).?).?.transform.position.y;
    try fixture.renderAt(0.5);
    try std.testing.expectApproxEqAbs((5 + fallen) / 2 + 1, fixture.findLight(testUuid(2)).y, 1e-5);
    // Removed after the step moved it, its drawables went with it: the frame draws the rest.
    const glow = world.get(world.findByUuid(testUuid(2)).?).?.instance.light.?;
    try std.testing.expect(world.remove(world.findByUuid(testUuid(1)).?));
    try fixture.renderAt(0.5);
    try std.testing.expectEqual(@as(?math.Mat4f, null), fixture.renderer.transform(.{ .light = glow }));
    try std.testing.expectEqual(@as(f32, 3), fixture.findLight(testUuid(3)).x);
}

test "the camera as each step began is what a frame between steps blends from" {
    var scene = try initRunnerScene();
    defer scene.deinit();
    var fixture: Fixture = undefined;
    try fixture.init(&scene);
    defer fixture.deinit();
    const world = &fixture.world;
    var moved = world.camera.transform();
    moved.position.x = 6;
    try world.update(1.0 / 60.0);
    world.camera.setTransform(moved);
    try std.testing.expectEqual(@as(f32, 0), world.previous_camera.transform().position.x);
    // The next step begins where the last left it.
    try world.update(1.0 / 60.0);
    try std.testing.expectEqual(@as(f32, 6), world.previous_camera.transform().position.x);
}

test "a scene's prefab instances spawn as authored, and the map their colliders were built from is the world's" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const fixtures = asset_manager.testing;
    const root = try fixtures.makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try asset_manager.Manager(.{}).init(std.testing.allocator, std.testing.io, {}, null, root);
    defer manager.deinit();
    var level = try engine.scene2d.load(std.testing.allocator, manager.assets(), fixtures.placed);
    defer level.deinit();

    var fixture: Fixture = undefined;
    try fixture.initWith(manager.assets(), &level);
    errdefer fixture.deinit();
    // Each instance casts its own light, the overriding one its own intensity, and the map's cells
    // collide once per instance.
    const second = try engine.asset.EntityUuid.parse("00000000-0000-4000-8000-000000000012");
    try std.testing.expect(fixture.renderer.transform(.{ .light = fixture.world.get(fixture.world.findByUuid(second).?).?.instance.light.? }) != null);
    try std.testing.expectEqual(@as(u32, 2), fixture.world.tilemap_colliders.count());
    try std.testing.expect(manager.tilemap(fixtures.ground) != null);
    // Given back with the world.
    fixture.deinit();
    try std.testing.expectEqual(null, manager.tilemap(fixtures.ground));
}

test "a prefab spawned while the world runs is made as an instance would be, and removed whole" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const fixtures = asset_manager.testing;
    const root = try fixtures.makeNestedArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try asset_manager.Manager(.{}).init(std.testing.allocator, std.testing.io, {}, null, root);
    defer manager.deinit();
    var level = try engine.scene2d.load(std.testing.allocator, manager.assets(), fixtures.lamps);
    defer level.deinit();
    var fixture: Fixture = undefined;
    try fixture.initWith(manager.assets(), &level);
    defer fixture.deinit();

    // Two lamps, each nesting a torch with its flame: the flame a light where the lamp, the torch and
    // the flame's offsets put it, at the lamp's override of its intensity.
    const first = try fixture.world.spawn(fixtures.lamp, at(3, 0));
    const second = try fixture.world.spawn(fixtures.lamp, at(-2, 1));
    try std.testing.expect(!first.eql(second));
    const flame_path = [_]engine.asset.PrefabEntityUuid{
        try .parse("00000000-0000-4000-8000-0000000000e1"),
        try .parse("00000000-0000-4000-8000-0000000000f1"),
    };
    const first_uuid = fixture.world.get(first).?.uuid.?;
    const second_uuid = fixture.world.get(second).?.uuid.?;
    try std.testing.expect(!first_uuid.eql(second_uuid));
    const first_flame = engine.scene2d.deriveNestedInstanceEntity(first_uuid, &flame_path);
    const second_flame = engine.scene2d.deriveNestedInstanceEntity(second_uuid, &flame_path);
    try std.testing.expectEqual(math.Vec3f{ .x = 4, .y = 0.5, .z = 0 }, fixture.findLight(first_flame));
    try std.testing.expectEqual(math.Vec3f{ .x = -1, .y = 1.5, .z = 0 }, fixture.findLight(second_flame));
    const flame_light = fixture.world.get(fixture.world.findByUuid(first_flame).?).?.instance.light.?;
    try std.testing.expectEqual(@as(f32, 5), fixture.renderer.lights.entries.get(flame_light).?.light.intensity);

    // Moving a spawned root moves what is under it.
    fixture.world.place(first, at(0, 0));
    try std.testing.expectEqual(math.Vec3f{ .x = 1, .y = 0.5, .z = 0 }, fixture.findLight(first_flame));

    // Removed with everything under it and its drawables; the other lamp stays.
    try std.testing.expect(fixture.world.remove(first));
    try std.testing.expectEqual(null, fixture.world.findByUuid(first_flame));
    try std.testing.expectEqual(null, fixture.renderer.transform(.{ .light = flame_light }));
    try std.testing.expect(fixture.world.findByUuid(second_flame) != null);
    try std.testing.expectEqual(math.Vec3f{ .x = -1, .y = 1.5, .z = 0 }, fixture.findLight(second_flame));
}

test "a prefab the assets lack is refused, and the world is left as it was" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const fixtures = asset_manager.testing;
    const root = try fixtures.makeNestedArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try asset_manager.Manager(.{}).init(std.testing.allocator, std.testing.io, {}, null, root);
    defer manager.deinit();
    var level = try engine.scene2d.load(std.testing.allocator, manager.assets(), fixtures.lamps);
    defer level.deinit();
    var fixture: Fixture = undefined;
    try fixture.initWith(manager.assets(), &level);
    defer fixture.deinit();

    const before = fixture.world.entities.entries.count();
    {
        // The missing prefab is logged where it is found missing.
        std.testing.log_level = .err;
        defer std.testing.log_level = .warn;
        try std.testing.expectError(error.AssetNotFound, fixture.world.spawn(fixtures.coin, at(0, 0)));
    }
    try std.testing.expectEqual(before, fixture.world.entities.entries.count());
    // The count is not spent on a failure: the next spawn is the first.
    try std.testing.expectEqual(@as(u128, 0), fixture.world.spawned);
}

/// A game's own components: a lantern's fuel and a wick's glow.
const LanternComponents = struct {
    fuel: Fuel,
    glow: Glow,

    const Fuel = struct { left: u8 = 1 };
    const Glow = struct { level: u8 = 0, lit: bool = true };
};
const LanternWorld = World2D.With(LanternComponents);

comptime {
    // An entity's id is one type whatever the game declares, so what names one is shared.
    std.debug.assert(LanternWorld.Id == World2D.Id);
}

/// A prefab: a lantern of fuel 3, and a wick under it glowing at 2 with fuel 1.
const lantern_bytes =
    \\{"format":"egg9.scene2d","version":2,"entities":[
    \\  {"uuid":"00000000-0000-4000-8000-0000000000a0","components":{"game":{"fuel":{"left":3}}}},
    \\  {"uuid":"00000000-0000-4000-8000-0000000000a1","components":{"tag":"wick","parent":"00000000-0000-4000-8000-0000000000a0","transform":{"position":{"x":0,"y":0,"z":0}},
    \\    "game":{"glow":{"level":2},"fuel":{"left":1}}}}
    \\]}
;

/// A keeper of fuel 7, and a lantern whose wick's glow is overridden to 9 — its fuel left the prefab's.
const keepers_bytes =
    \\{"format":"egg9.scene2d","version":2,"entities":[
    \\  {"uuid":"00000000-0000-4000-8000-000000000031","components":{"tag":"keeper","transform":{"position":{"x":0,"y":0,"z":0}},"game":{"fuel":{"left":7}}}},
    \\  {"uuid":"00000000-0000-4000-8000-000000000032","components":{"tag":"lantern","transform":{"position":{"x":0,"y":0,"z":0}},"prefab":"7b8c9d0e-1f2a-4b3c-8d4e-5f6a7b8c9d0e"}},
    \\  {"uuid":"00000000-0000-4000-8000-000000000033","components":{
    \\    "override_entry":{"instance":"00000000-0000-4000-8000-000000000032","path":["00000000-0000-4000-8000-0000000000a1"]},
    \\    "game":{"glow":{"level":9}}}}
    \\]}
;

const lantern: asset.PrefabHandle = .fromInt(0x7b8c9d0e_1f2a_4b3c_8d4e_5f6a7b8c9d0e);
const keepers: asset.SceneHandle = .fromInt(0x8c9d0e1f_2a3b_4c4d_9e5f_6a7b8c9d0e1f);

test "a game's own components are read typed from its scene and its spawned prefabs, and go with their entities" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const registry = try asset.Registry.parse(arena,
        \\[{"name":"lantern","uuid":"7b8c9d0e-1f2a-4b3c-8d4e-5f6a7b8c9d0e","source_path":"prefabs/lantern.json","metadata":{"prefab":{}}},
        \\ {"name":"keepers","uuid":"8c9d0e1f-2a3b-4c4d-9e5f-6a7b8c9d0e1f","source_path":"scenes/keepers.json","metadata":{"scene":{}}}]
    );
    const manifest = try asset.Manifest.fromRegistry(arena, registry, null);
    var manifest_out: std.Io.Writer.Allocating = .init(arena);
    try manifest.write(&manifest_out.writer);
    const io = std.testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = asset.manifest_file_name, .data = manifest_out.written() });
    try tmp.dir.createDirPath(io, "prefabs");
    try tmp.dir.writeFile(io, .{ .sub_path = "prefabs/lantern.json", .data = lantern_bytes });
    try tmp.dir.createDirPath(io, "scenes");
    try tmp.dir.writeFile(io, .{ .sub_path = "scenes/keepers.json", .data = keepers_bytes });
    const root = try std.fs.path.join(arena, &.{ ".zig-cache", "tmp", &tmp.sub_path });

    var manager = try asset_manager.Manager(.{}).init(std.testing.allocator, io, {}, null, root);
    defer manager.deinit();
    var scene = try engine.scene2d.load(std.testing.allocator, manager.assets(), keepers);
    defer scene.deinit();
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var renderer: Renderer2D = try .init(std.testing.allocator, backend.gpuContext(), .{});
    defer renderer.deinit();
    var world: LanternWorld = try .init(std.testing.allocator, manager.assets(), &renderer, null, &scene);
    defer world.deinit();
    const game = &world.game;

    const keeper = world.findByUuid(try .parse("00000000-0000-4000-8000-000000000031")).?;
    try std.testing.expectEqual(@as(u8, 7), game.get(keeper, .fuel).?.left);
    try std.testing.expect(!game.has(keeper, .glow));
    // The instance's root takes the prefab's; its wick the scene's glow over the prefab's, its fuel
    // still the prefab's, and what the file leaves out its type's default.
    const placed_lantern = try EntityUuid.parse("00000000-0000-4000-8000-000000000032");
    const wick_path = [_]engine.asset.PrefabEntityUuid{try .parse("00000000-0000-4000-8000-0000000000a1")};
    try std.testing.expectEqual(@as(u8, 3), game.get(world.findByUuid(placed_lantern).?, .fuel).?.left);
    const placed_wick = world.findByUuid(engine.scene2d.deriveNestedInstanceEntity(placed_lantern, &wick_path)).?;
    try std.testing.expectEqual(LanternComponents.Glow{ .level = 9, .lit = true }, game.get(placed_wick, .glow).?.*);
    try std.testing.expectEqual(@as(u8, 1), game.get(placed_wick, .fuel).?.left);

    // A lantern spawned while the world runs is the prefab's exactly.
    const spawned = try world.spawn(lantern, at(4, 0));
    const spawned_wick = world.findByUuid(engine.scene2d.deriveNestedInstanceEntity(world.get(spawned).?.uuid.?, &wick_path)).?;
    try std.testing.expectEqual(@as(u8, 3), game.get(spawned, .fuel).?.left);
    try std.testing.expectEqual(@as(u8, 2), game.get(spawned_wick, .glow).?.level);

    // Both wicks, and nothing else, have fuel and a glow.
    var wicks: u32 = 0;
    var it = game.query(&.{ .glow, .fuel });
    while (it.next()) |entity| {
        try std.testing.expect(entity.id.eql(placed_wick) or entity.id.eql(spawned_wick));
        wicks += 1;
    }
    try std.testing.expectEqual(@as(u32, 2), wicks);

    // The game gives and takes them as it plays.
    try game.put(keeper, .glow, .{ .level = 1 });
    try std.testing.expect(game.remove(keeper, .glow));

    // Removed with the entity and what is under it; a removed entity is given nothing.
    try std.testing.expect(world.remove(spawned));
    try std.testing.expect(game.get(spawned, .fuel) == null);
    try std.testing.expect(game.get(spawned_wick, .glow) == null);
    try std.testing.expectEqual(@as(usize, 1), game.count(.glow));
    try std.testing.expectEqual(@as(usize, 3), game.count(.fuel));
    try std.testing.expectError(error.EntityHandleStale, game.put(spawned_wick, .glow, .{}));
}

test "a world whose game declares none of a scene's game components logs and spawns the rest" {
    var scene: Scene2D = .init(std.testing.allocator);
    defer scene.deinit();
    var game: engine.scene.GameComponents = .{};
    try game.put("glow", "{\"level\":\"bright\"}");
    try scene.put(testUuid(1), .{ .tag = try .fromText("wick"), .transform = at(0, 0), .light = .{}, .game = game });
    var fixture: Fixture = undefined;
    std.testing.log_level = .err;
    defer std.testing.log_level = .warn;
    try fixture.init(&scene);
    defer fixture.deinit();
    try std.testing.expect(fixture.world.findByUuid(testUuid(1)) != null);
}

test "a game component its type refuses fails the world's making by name" {
    var scene: Scene2D = .init(std.testing.allocator);
    defer scene.deinit();
    var game: engine.scene.GameComponents = .{};
    try game.put("glow", "{\"level\":\"bright\"}");
    try scene.put(testUuid(1), .{ .tag = try .fromText("wick"), .transform = at(0, 0), .light = .{}, .game = game });
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var renderer: Renderer2D = try .init(std.testing.allocator, backend.gpuContext(), .{});
    defer renderer.deinit();
    std.testing.log_level = .err;
    defer std.testing.log_level = .warn;
    try std.testing.expectError(error.UnexpectedToken, LanternWorld.init(std.testing.allocator, no_assets, &renderer, null, &scene));
    // Nothing of it is left in the renderer.
    try std.testing.expectEqual(@as(u32, 0), renderer.lights.entries.count());
}

test "the world's physics view is drawn through its renderer's lines, one outline a body" {
    var scene = try initTurningScene();
    defer scene.deinit();
    var fixture: Fixture = undefined;
    try fixture.init(&scene);
    defer fixture.deinit();
    try fixture.world.drawDebug(.{}, .{});
    // Two boxes, each outlined as four line quads recorded for the next frame; no step, no contacts.
    try std.testing.expectEqual(@as(usize, 8), fixture.renderer.sprite_pass.draws.len);
}

/// The asset manager on the device, which an atlas, a texture and a font need.
const GpuManager = asset_manager.Manager(.{ .gpu = .{} });

// The pipeline's fixtures (`tests/assets/registry.json`), by their uuids.
const bumps: asset.AtlasHandle = .fromInt(0xebd99c00_80c8_4b0c_8f81_0795db67ffff);
const inter: asset.FontHandle = .fromInt(0xacdf4690_2b73_4a2d_9b77_de5bce45d1dc);
const test_texture: asset.TextureHandle = .fromInt(0x59872d1c_8aad_4abd_8757_748038857e51);
const quad: asset.MeshHandle = .fromInt(0x1d46a4d2_623e_4ad6_985a_76f811d32b10);

/// An artifact root in `tmp` holding the pipeline's fixtures — their manifest copied, naming the
/// artifacts the build made — with `replaced`'s artifact, if any, moved to `artifact` under the root:
/// a file a test has written there to break it. The root's path, in `arena`.
fn makeFixtureRoot(arena: std.mem.Allocator, tmp: *std.testing.TmpDir, replaced: ?asset.Handle, artifact: []const u8) ![]const u8 {
    const io = std.testing.io;
    var manifest = try asset.Manifest.parse(arena, try std.Io.Dir.cwd().readFileAlloc(io, pipeline_fixtures.manifest, arena, .limited(1 << 20)));
    if (replaced) |handle| manifest.entries.getPtr(handle).?.artifact_path = artifact;
    var out: std.Io.Writer.Allocating = .init(arena);
    try manifest.write(&out.writer);
    try tmp.dir.writeFile(io, .{ .sub_path = "manifest.json", .data = out.written() });
    return std.fs.path.join(arena, &.{ ".zig-cache", "tmp", &tmp.sub_path });
}

/// Where the build put `handle`'s artifact, as the fixtures' manifest names it.
fn findFixtureArtifact(arena: std.mem.Allocator, handle: asset.Handle) ![]const u8 {
    const manifest = try asset.Manifest.parse(arena, try std.Io.Dir.cwd().readFileAlloc(std.testing.io, pipeline_fixtures.manifest, arena, .limited(1 << 20)));
    return manifest.entries.get(handle).?.artifact_path;
}

test "an atlas sprite its atlas lacks is refused by name, and one it has is found" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var manager = try GpuManager.init(std.testing.allocator, std.testing.io, backend.gpuContext(), null, try makeFixtureRoot(arena_state.allocator(), &tmp, null, ""));
    defer manager.deinit();
    var set: engine.AssetSet = .init(std.testing.allocator, manager.assets());
    defer set.deinit();

    _ = try engine.renderer2d.sprite.lookup(&set, .{ .atlas = bumps, .name = try .fromText("flat") });
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    try std.testing.expectError(error.AtlasSpriteUnknown, engine.renderer2d.sprite.lookup(&set, .{ .atlas = bumps, .name = try .fromText("missing") }));
}

test "waiting on an asset nothing loaded is refused by name" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var manager = try GpuManager.init(std.testing.allocator, std.testing.io, backend.gpuContext(), null, try makeFixtureRoot(arena_state.allocator(), &tmp, null, ""));
    defer manager.deinit();

    try std.testing.expectError(error.AssetNotLoaded, manager.wait(.{ .texture = test_texture }));
    _ = try manager.loadTexture(test_texture);
    try manager.wait(.{ .texture = test_texture });
}

test "a mesh is ready once waited for, its buffers and textures on the device, and its unload frees them" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    var manager = try GpuManager.init(std.testing.allocator, std.testing.io, gpu, null, try makeFixtureRoot(arena_state.allocator(), &tmp, null, ""));
    defer manager.deinit();

    try manager.loadMesh(quad);
    try manager.wait(.{ .mesh = quad });
    const mesh = manager.mesh(quad).?;
    try std.testing.expectEqual(@as(u32, 4), mesh.layout.vertex_count);
    // Its vertices addressable, as a shader reads them, and a texture per page.
    _ = try gpu.gpuAddress(mesh.vertices);
    try std.testing.expectEqual(@as(usize, 2), mesh.textures.len);
    for (mesh.textures) |texture| _ = try gpu.textureIndex(texture);

    // The list is the manager's, borrowed until the unload.
    const textures = mesh.textures[0..2].*;
    manager.unload(.{ .mesh = quad });
    try std.testing.expectEqual(null, manager.mesh(quad));
    try std.testing.expectError(error.BufferNotFound, gpu.gpuAddress(mesh.vertices));
    try std.testing.expectError(error.BufferNotFound, gpu.gpuAddress(mesh.indices));
    for (textures) |texture| try std.testing.expectError(error.TextureNotFound, gpu.textureIndex(texture));
}

/// The fixture quad given a cluster: its vertices as more indices, one cluster over them, and the
/// cluster's two triangles — the quad's — its layout and buffer written into `dir` beside its pages.
/// `straying` makes the cluster stray more than its parent, which the format refuses.
fn writeClusteredQuad(arena: std.mem.Allocator, dir: std.Io.Dir, straying: bool) !void {
    const io = std.testing.io;
    const built = std.fs.path.dirname(try findFixtureArtifact(arena, .{ .mesh = quad })).?;
    try dir.createDirPath(io, "mesh");
    for ([_][]const u8{ "quad_0.texture", "quad_1.texture" }) |name| {
        const bytes = try std.Io.Dir.cwd().readFileAlloc(io, try std.fs.path.join(arena, &.{ built, name }), arena, .limited(1 << 20));
        try dir.writeFile(io, .{ .sub_path = try std.fs.path.join(arena, &.{ "mesh", name }), .data = bytes });
    }
    const json = try std.Io.Dir.cwd().readFileAlloc(io, try std.fs.path.join(arena, &.{ built, "quad.json" }), arena, .limited(1 << 20));
    var layout = try asset.MeshLayout.parse(arena, json);
    const whole = try std.Io.Dir.cwd().readFileAlloc(io, try std.fs.path.join(arena, &.{ built, "quad.bin" }), arena, .limited(1 << 20));
    const vertex_bytes = layout.vertex_count * @sizeOf(asset.MeshLayout.Vertex);
    const indices = std.mem.bytesAsSlice(u32, whole[vertex_bytes..][0 .. layout.index_count * 4]);
    // Its vertices in order, so each triangle's corners are the quad's own indices.
    const vertices = try arena.alloc(u32, layout.vertex_count);
    for (vertices, 0..) |*vertex, place| vertex.* = @intCast(place);
    const triangles = try arena.alloc(asset.MeshLayout.ClusterTriangle, indices.len / 3);
    for (triangles, 0..) |*triangle, place| triangle.* = .{ @intCast(indices[place * 3]), @intCast(indices[place * 3 + 1]), @intCast(indices[place * 3 + 2]), 0 };
    const cluster: asset.MeshLayout.Cluster = .{
        .bounds = .{ 0, 0, 0, 2 },
        .sphere = .{ 0, 0, 0, 2 },
        .parent_sphere = .{ 0, 0, 0, 2 },
        .deviation = if (straying) 1 else 0,
        .parent_deviation = if (straying) 0.5 else std.math.floatMax(f32),
        .first_index = layout.index_count,
        .vertex_count = layout.vertex_count,
        .first_triangle = 0,
        .triangle_count = @intCast(triangles.len),
    };
    const submeshes = try arena.dupe(asset.MeshLayout.Submesh, layout.submeshes);
    submeshes[0].clusters = .{ .first = 0, .count = 1 };
    layout.submeshes = submeshes;
    layout.cluster_count = 1;
    layout.cluster_triangle_count = @intCast(triangles.len);
    layout.index_count += layout.vertex_count;
    try dir.writeFile(io, .{ .sub_path = "mesh/quad.bin", .data = try std.mem.concat(arena, u8, &.{ whole, std.mem.sliceAsBytes(vertices), std.mem.asBytes(&cluster), std.mem.sliceAsBytes(triangles) }) });
    var out: std.Io.Writer.Allocating = .init(arena);
    try layout.write(&out.writer);
    try dir.writeFile(io, .{ .sub_path = "mesh/quad.json", .data = out.written() });
}

// Counted short, a mesh with clusters is refused as longer than it says; uploaded into the index buffer,
// its clusters would be read as indices.
test "a mesh's clusters load into a buffer of their own, beside the vertices they name and their triangles" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    try writeClusteredQuad(arena_state.allocator(), tmp.dir, false);
    var manager = try GpuManager.init(std.testing.allocator, std.testing.io, gpu, null, try makeFixtureRoot(arena_state.allocator(), &tmp, .{ .mesh = quad }, "mesh/quad.json"));
    defer manager.deinit();

    try manager.loadMesh(quad);
    try manager.wait(.{ .mesh = quad });
    const mesh = manager.mesh(quad).?;
    const clusters = mesh.clusters.?;
    // The quad's six indices come first, the cluster's four vertices after them, then its two triangles
    // after the cluster and those four.
    try std.testing.expectEqual(@as(u32, 6), clusters.indices_from);
    try std.testing.expectEqual(@as(usize, @sizeOf(asset.MeshLayout.Cluster) + 4 * @sizeOf(u32)), clusters.triangles_offset);
    _ = try gpu.gpuAddress(clusters.buffer);
    manager.unload(.{ .mesh = quad });
    try std.testing.expectError(error.BufferNotFound, gpu.gpuAddress(clusters.buffer));
}

test "a mesh whose cluster strays more than its parent is refused by name" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    try writeClusteredQuad(arena_state.allocator(), tmp.dir, true);
    var manager = try GpuManager.init(std.testing.allocator, std.testing.io, backend.gpuContext(), null, try makeFixtureRoot(arena_state.allocator(), &tmp, .{ .mesh = quad }, "mesh/quad.json"));
    defer manager.deinit();
    try manager.loadMesh(quad);
    defer manager.unload(.{ .mesh = quad });
    try std.testing.expectError(error.MeshClusterInvalid, manager.wait(.{ .mesh = quad }));
}

test "an atlas or a font whose layout cannot be read or used, a texture no baked texture or baked from other metadata, and a normal map not its page's size are refused by name" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;

    // The atlas as built: its layout, its sRGB page and its linear normal map, 20x10 both.
    const built = std.fs.path.dirname(try findFixtureArtifact(arena, .{ .atlas = bumps })).?;
    const read = struct {
        fn read(allocator: std.mem.Allocator, dir: []const u8, name: []const u8) ![]u8 {
            return std.Io.Dir.cwd().readFileAlloc(std.testing.io, try std.fs.path.join(allocator, &.{ dir, name }), allocator, .limited(1 << 20));
        }
    }.read;
    const layout = try read(arena, built, "bumps.json");
    const page = try read(arena, built, "bumps.png.texture");
    const normal_map = try read(arena, built, "bumps_n.png.texture");
    // A linear texture of 4x4, one level: baked right, but not the page's size.
    var small: std.Io.Writer.Allocating = .init(arena);
    const small_texels: [4 * 4 * 4]u8 = @splat(128);
    try (asset.TextureImage{ .format = .rgba8_unorm, .size = .{ .w = 4, .h = 4 }, .levels = 1, .texels = &small_texels }).write(&small.writer);

    const Case = struct { handle: asset.Handle, artifact: []const u8, page: []const u8, normal_map: []const u8, expected: anyerror };
    const cases = [_]Case{
        .{ .handle = .{ .atlas = bumps }, .artifact = "missing.json", .page = page, .normal_map = normal_map, .expected = error.AtlasLayoutUnreadable },
        .{ .handle = .{ .atlas = bumps }, .artifact = "garbage.json", .page = page, .normal_map = normal_map, .expected = error.AtlasLayoutInvalid },
        .{ .handle = .{ .font = inter }, .artifact = "missing.json", .page = page, .normal_map = normal_map, .expected = error.FontLayoutUnreadable },
        .{ .handle = .{ .font = inter }, .artifact = "garbage.json", .page = page, .normal_map = normal_map, .expected = error.FontLayoutInvalid },
        .{ .handle = .{ .atlas = bumps }, .artifact = "atlas/bumps.json", .page = page, .normal_map = small.written(), .expected = error.AtlasNormalPageSizeMismatch },
        // A page that is the image itself, as an artifact not baked would be.
        .{ .handle = .{ .atlas = bumps }, .artifact = "atlas/bumps.json", .page = "\x89PNG\r\n\x1a\n", .normal_map = normal_map, .expected = error.TextureImageUnrecognized },
        // The sRGB page as the normal map, which is linear whatever the page is.
        .{ .handle = .{ .atlas = bumps }, .artifact = "atlas/bumps.json", .page = page, .normal_map = page, .expected = error.TextureImageFormatMismatch },
        // A texture asset naming the font's distance page, one byte a texel where its metadata says sRGB color.
        .{ .handle = .{ .texture = test_texture }, .artifact = "inter.texture", .page = page, .normal_map = normal_map, .expected = error.TextureImageFormatMismatch },
    };
    const font_page = try read(arena, std.fs.path.dirname(try findFixtureArtifact(arena, .{ .font = inter })).?, "Inter-Regular.texture");
    for (cases) |case| {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try tmp.dir.writeFile(io, .{ .sub_path = "garbage.json", .data = "not a layout" });
        try tmp.dir.writeFile(io, .{ .sub_path = "inter.texture", .data = font_page });
        try tmp.dir.createDirPath(io, "atlas");
        try tmp.dir.writeFile(io, .{ .sub_path = "atlas/bumps.json", .data = layout });
        try tmp.dir.writeFile(io, .{ .sub_path = "atlas/bumps.png.texture", .data = case.page });
        try tmp.dir.writeFile(io, .{ .sub_path = "atlas/bumps_n.png.texture", .data = case.normal_map });

        var manager = try GpuManager.init(std.testing.allocator, io, backend.gpuContext(), null, try makeFixtureRoot(arena, &tmp, case.handle, case.artifact));
        defer manager.deinit();
        // Started, and the failure the load's: reported by the wait, its reference held until unloaded.
        switch (case.handle) {
            .atlas => |handle| try manager.loadAtlas(handle),
            .font => |handle| try manager.loadFont(handle),
            .texture => |handle| try manager.loadTexture(handle),
            else => unreachable,
        }
        defer manager.unload(case.handle);
        try std.testing.expectError(case.expected, manager.wait(case.handle));
    }
}

test "a mesh whose layout cannot be read or used, or whose buffer holds other than it says, is refused by name" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;

    // The quad's buffer as built — four 48-byte vertices, then six indices — cut short, made longer,
    // and with an index naming a fifth vertex.
    const built = std.fs.path.dirname(try findFixtureArtifact(arena, .{ .mesh = quad })).?;
    const whole = try std.Io.Dir.cwd().readFileAlloc(io, try std.fs.path.join(arena, &.{ built, "quad.bin" }), arena, .limited(1 << 20));
    const past = try arena.dupe(u8, whole);
    std.mem.writeInt(u32, past[4 * 48 ..][0..4], 4, .little);
    const Case = struct { artifact: []const u8, buffer: []const u8, expected: anyerror };
    const cases = [_]Case{
        .{ .artifact = "missing.json", .buffer = whole, .expected = error.MeshLayoutUnreadable },
        .{ .artifact = "garbage.json", .buffer = whole, .expected = error.MeshLayoutInvalid },
        .{ .artifact = "mesh/quad.json", .buffer = whole[0 .. whole.len - 4], .expected = error.MeshBufferSizeMismatch },
        .{ .artifact = "mesh/quad.json", .buffer = try std.mem.concat(arena, u8, &.{ whole, "more" }), .expected = error.MeshBufferSizeMismatch },
        .{ .artifact = "mesh/quad.json", .buffer = past, .expected = error.MeshIndexOutOfRange },
    };
    for (cases) |case| {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try tmp.dir.writeFile(io, .{ .sub_path = "garbage.json", .data = "not a layout" });
        // The quad whole — its layout and pages as built — but for its buffer.
        try tmp.dir.createDirPath(io, "mesh");
        for ([_][]const u8{ "quad.json", "quad_0.texture", "quad_1.texture" }) |name| {
            const bytes = try std.Io.Dir.cwd().readFileAlloc(io, try std.fs.path.join(arena, &.{ built, name }), arena, .limited(1 << 20));
            try tmp.dir.writeFile(io, .{ .sub_path = try std.fs.path.join(arena, &.{ "mesh", name }), .data = bytes });
        }
        try tmp.dir.writeFile(io, .{ .sub_path = "mesh/quad.bin", .data = case.buffer });

        var manager = try GpuManager.init(std.testing.allocator, io, backend.gpuContext(), null, try makeFixtureRoot(arena, &tmp, .{ .mesh = quad }, case.artifact));
        defer manager.deinit();
        // Started, and the failure the load's: reported by the wait, its reference held until unloaded.
        try manager.loadMesh(quad);
        defer manager.unload(.{ .mesh = quad });
        try std.testing.expectError(case.expected, manager.wait(.{ .mesh = quad }));
    }
}

test "a texture sprite spawns drawn, and one an animator names stands still" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var manager = try GpuManager.init(std.testing.allocator, std.testing.io, backend.gpuContext(), null, try makeFixtureRoot(arena_state.allocator(), &tmp, null, ""));
    defer manager.deinit();

    var scene: Scene2D = .init(std.testing.allocator);
    defer scene.deinit();
    const photo: engine.renderer2d.sprite.Sprite = .{ .source = .{ .texture = test_texture } };
    try scene.put(testUuid(1), .{ .tag = try .fromText("photo"), .transform = at(0, 0), .sprite = photo });
    try scene.put(testUuid(2), .{ .tag = try .fromText("spinning"), .transform = at(2, 0), .sprite = photo, .animation = .{ .animator = .fromInt(0x00000000_0000_4000_8000_0000000000f1) } });
    var fixture: Fixture = undefined;
    {
        // The animated one is logged: an animator plays an atlas's frames.
        const level = std.testing.log_level;
        std.testing.log_level = .err;
        defer std.testing.log_level = level;
        try fixture.initWith(manager.assets(), &scene);
    }
    defer fixture.deinit();
    const world = &fixture.world;

    const still = world.get(world.findByUuid(testUuid(1)).?).?;
    try std.testing.expect(fixture.renderer.transform(.{ .sprite = still.instance.sprite.? }) != null);
    try std.testing.expectEqual(null, still.instance.animator);
    const animated = world.get(world.findByUuid(testUuid(2)).?).?;
    try std.testing.expect(animated.instance.sprite != null);
    try std.testing.expectEqual(null, animated.instance.animator);
}

/// A jumper drawing the fixtures' texture with a kinematic body, at depth 0.5, and its shadow a unit
/// below it drawing the texture with a body of its own, in a world over the fixtures' manager.
const JumperFixture = struct {
    arena: std.heap.ArenaAllocator,
    tmp: std.testing.TmpDir,
    manager: GpuManager,
    fixture: Fixture,

    const depth: f32 = 0.5;

    /// Made where it lives: its world keeps a pointer to its renderer.
    fn init(self: *JumperFixture) !void {
        self.arena = .init(std.testing.allocator);
        errdefer self.arena.deinit();
        self.tmp = std.testing.tmpDir(.{});
        errdefer self.tmp.cleanup();
        const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
        self.manager = try GpuManager.init(std.testing.allocator, std.testing.io, backend.gpuContext(), null, try makeFixtureRoot(self.arena.allocator(), &self.tmp, null, ""));
        errdefer self.manager.deinit();
        var scene: Scene2D = .init(std.testing.allocator);
        defer scene.deinit();
        const photo: engine.renderer2d.sprite.Sprite = .{ .source = .{ .texture = test_texture } };
        const body: engine.physics2d.BodyDesc = .{ .collider = unit_box, .kind = .kinematic };
        try scene.put(testUuid(1), .{ .tag = try .fromText("jumper"), .transform = .{ .position = .{ .x = 2, .y = 0, .z = depth } }, .sprite = photo, .body = body });
        try scene.put(testUuid(2), .{ .tag = try .fromText("shadow"), .parent = testUuid(1), .transform = at(0, -1), .sprite = photo, .body = body });
        try self.fixture.initWith(self.manager.assets(), &scene);
    }

    fn deinit(self: *JumperFixture) void {
        self.fixture.deinit();
        self.manager.deinit();
        self.tmp.cleanup();
        self.arena.deinit();
    }

    fn jumper(self: *const JumperFixture) World2D.Id {
        return self.fixture.world.findByUuid(testUuid(1)).?;
    }

    /// Where the sprite of the entity spawned from `uuid` is drawn: what the renderer was last handed.
    fn findSprite(self: *const JumperFixture, uuid: EntityUuid) math.Mat4f {
        const entity = self.fixture.world.get(self.fixture.world.findByUuid(uuid).?).?;
        return self.fixture.renderer.transform(.{ .sprite = entity.instance.sprite.? }).?;
    }

    /// Where the body of the entity spawned from `uuid` is.
    fn findBody(self: *JumperFixture, uuid: EntityUuid) math.Vec2f {
        const entity = self.fixture.world.get(self.fixture.world.findByUuid(uuid).?).?;
        return self.fixture.world.physics.get(entity.instance.body.?).?.position;
    }
};

test "a draw offset moves what the entity draws itself, never its body, what is under it or its depth" {
    var jumper: JumperFixture = undefined;
    try jumper.init();
    defer jumper.deinit();
    const world = &jumper.fixture.world;
    const id = jumper.jumper();

    // Three up and squashed to half its height, in its own frame; the 7 asked of its depth is not read.
    world.setDrawOffset(id, .{ .position = .{ .x = 0, .y = 3, .z = 7 }, .scale = .{ .x = 1, .y = 0.5 } });
    const drawn = jumper.findSprite(testUuid(1));
    try std.testing.expectEqual(@as(f32, 2), drawn[3][0]);
    try std.testing.expectEqual(@as(f32, 3), drawn[3][1]);
    try std.testing.expectEqual(JumperFixture.depth, drawn[3][2]);
    try std.testing.expectEqual(@as(f32, 0.5), drawn[1][1]);
    // Its body, its transform, and its shadow — drawn and colliding — stay where they are.
    try std.testing.expectEqual(math.Vec2f{ .x = 2, .y = 0 }, jumper.findBody(testUuid(1)));
    try std.testing.expectEqual(@as(f32, 0), world.get(id).?.transform.position.y);
    try std.testing.expectEqual(@as(f32, -1), jumper.findSprite(testUuid(2))[3][1]);
    try std.testing.expectEqual(math.Vec2f{ .x = 2, .y = -1 }, jumper.findBody(testUuid(2)));

    // Moved, it carries the offset along; its shadow follows where it is.
    world.place(id, .{ .position = .{ .x = 4, .y = 0, .z = JumperFixture.depth } });
    try std.testing.expectEqual(@as(f32, 4), jumper.findSprite(testUuid(1))[3][0]);
    try std.testing.expectEqual(@as(f32, 3), jumper.findSprite(testUuid(1))[3][1]);
    try std.testing.expectEqual(math.Vec2f{ .x = 4, .y = 0 }, jumper.findBody(testUuid(1)));
    try std.testing.expectEqual(math.Vec2f{ .x = 4, .y = -1 }, jumper.findBody(testUuid(2)));
    try std.testing.expectEqual(@as(f32, -1), jumper.findSprite(testUuid(2))[3][1]);

    // Set back, it draws where it is.
    world.setDrawOffset(id, .identity);
    try std.testing.expectEqual(world.get(id).?.transform.mat4(), jumper.findSprite(testUuid(1)));
}

test "a frame between steps draws a draw offset from where it was as the step began, and a teleport takes it at once" {
    var jumper: JumperFixture = undefined;
    try jumper.init();
    defer jumper.deinit();
    const world = &jumper.fixture.world;
    const id = jumper.jumper();

    // Risen four in a step: halfway up half a step past it, its shadow on the ground.
    try world.update(1.0 / 60.0);
    world.setDrawOffset(id, at(0, 4));
    try jumper.fixture.renderAt(0.5);
    try std.testing.expectEqual(@as(f32, 2), jumper.findSprite(testUuid(1))[3][1]);
    try std.testing.expectEqual(JumperFixture.depth, jumper.findSprite(testUuid(1))[3][2]);
    try std.testing.expectEqual(@as(f32, -1), jumper.findSprite(testUuid(2))[3][1]);
    // The next step leaves it up: drawn there, whatever the fraction.
    try world.update(1.0 / 60.0);
    try jumper.fixture.renderAt(0.5);
    try std.testing.expectEqual(@as(f32, 4), jumper.findSprite(testUuid(1))[3][1]);

    // Coming down to two and teleported in one step: drawn there at once, its shadow with it.
    try world.update(1.0 / 60.0);
    world.setDrawOffset(id, at(0, 2));
    world.teleport(id, .{ .position = .{ .x = 10, .y = 0, .z = JumperFixture.depth } });
    try jumper.fixture.renderAt(0.5);
    try std.testing.expectEqual(@as(f32, 10), jumper.findSprite(testUuid(1))[3][0]);
    try std.testing.expectEqual(@as(f32, 2), jumper.findSprite(testUuid(1))[3][1]);
    try std.testing.expectEqual(@as(f32, 10), jumper.findSprite(testUuid(2))[3][0]);
    try std.testing.expectEqual(@as(f32, -1), jumper.findSprite(testUuid(2))[3][1]);
}

test "a world made from a scene requested without blocking loads nothing it did not list" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const level = std.testing.log_level;
    // An animator on a texture sprite is logged, and the sprite stands.
    std.testing.log_level = .err;
    defer std.testing.log_level = level;

    // The fixtures' textures, atlas and font, and beside them a scene naming each kind of asset an
    // entity can — a prefab whose root draws, a drawn and collided map, an animator — and a backdrop.
    // The atlas only the map names, so its listing (`listMapAssets`) is checked on its own.
    const scene_handle: asset.SceneHandle = .fromInt(0x00000000_0000_4000_8000_000000000a01);
    const crate: asset.PrefabHandle = .fromInt(0x00000000_0000_4000_8000_000000000a02);
    const ground: asset.TilemapHandle = .fromInt(0x00000000_0000_4000_8000_000000000a03);
    const spin: asset.AnimatorHandle = .fromInt(0x00000000_0000_4000_8000_000000000a04);
    const test_alpha: asset.TextureHandle = .fromInt(0x2368d1dd_526b_4953_9f0a_0bc78472091e);
    var manifest = try asset.Manifest.parse(arena, try std.Io.Dir.cwd().readFileAlloc(io, pipeline_fixtures.manifest, arena, .limited(1 << 20)));
    try manifest.entries.put(arena, .{ .scene = scene_handle }, .{ .artifact_path = "level.json", .metadata = .{ .scene = .{} } });
    try manifest.entries.put(arena, .{ .prefab = crate }, .{ .artifact_path = "crate.json", .metadata = .{ .prefab = .{} } });
    try manifest.entries.put(arena, .{ .tilemap = ground }, .{ .artifact_path = "ground.json", .metadata = .{ .tilemap = .{} } });
    try manifest.entries.put(arena, .{ .animator = spin }, .{ .artifact_path = "spin.json", .metadata = .{ .animator = .{} } });
    var manifest_out: std.Io.Writer.Allocating = .init(arena);
    try manifest.write(&manifest_out.writer);
    try tmp.dir.writeFile(io, .{ .sub_path = "manifest.json", .data = manifest_out.written() });
    try tmp.dir.writeFile(io, .{ .sub_path = "ground.json", .data =
        \\{"format":"egg9.tilemap","version":1,"atlas":"ebd99c00-80c8-4b0c-8f81-0795db67ffff","width":2,"height":1,
        \\ "palette":[{"sprite":"flat","solid":true}],"cells":[1,1]}
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "spin.json", .data =
        \\{"format":"egg9.animator","version":1,"states":[{"name":"spin","speed":1}],"parameters":[],"transitions":[]}
    });
    var prefab: Scene2D = .init(std.testing.allocator);
    defer prefab.deinit();
    try prefab.put(testUuid(0x20), .{ .sprite = .{ .source = .{ .texture = test_texture } } });
    var authored: Scene2D = .init(std.testing.allocator);
    defer authored.deinit();
    authored.settings.backdrops.append(.{ .texture = test_texture, .placement = .{} }) catch unreachable;
    try authored.put(testUuid(1), .{ .tag = try .fromText("hero"), .transform = at(0, 0), .sprite = .{ .source = .{ .texture = test_alpha } }, .animation = .{ .animator = spin } });
    try authored.put(testUuid(2), .{ .tag = try .fromText("photo"), .transform = at(1, 0), .sprite = .{ .source = .{ .texture = test_alpha } } });
    try authored.put(testUuid(3), .{ .tag = try .fromText("sign"), .transform = at(2, 0), .text = .{ .font = inter, .string = try .fromText("hi") } });
    try authored.put(testUuid(4), .{ .tag = try .fromText("ground"), .transform = at(0, -2), .tilemap = .{ .map = ground }, .tilemap_collider = .{ .map = ground } });
    try authored.put(testUuid(5), .{ .tag = try .fromText("crate"), .transform = at(3, 0), .prefab = crate });
    inline for (.{ .{ "level.json", &authored }, .{ "crate.json", &prefab } }) |file| {
        var out: std.Io.Writer.Allocating = .init(arena);
        try file[1].save(&out.writer, null);
        try tmp.dir.writeFile(io, .{ .sub_path = file[0], .data = out.written() });
    }
    var manager = try GpuManager.init(std.testing.allocator, io, backend.gpuContext(), null, try std.fs.path.join(arena, &.{ ".zig-cache", "tmp", &tmp.sub_path }));
    defer manager.deinit();

    var load = try engine.scene2d.SceneLoad.start(std.testing.allocator, manager.assets(), null, scene_handle);
    defer load.deinit();
    const scene = while (true) {
        if (try load.poll()) |scene| break scene;
        // What the runtime does each frame: staged uploads submitted.
        try backend.flushUploads();
    };
    // A world taking its own reference to what is loaded adds none: anything it loaded that the load
    // did not list would be a new entry, and a wait.
    const loaded = manager.loaded.count();
    var renderer: Renderer2D = try .init(std.testing.allocator, backend.gpuContext(), .{});
    defer renderer.deinit();
    var world: World2D = try .init(std.testing.allocator, manager.assets(), &renderer, null, scene);
    defer world.deinit();
    try std.testing.expectEqual(loaded, manager.loaded.count());
    try std.testing.expect(world.findByUuid(testUuid(5)) != null);
}

/// `mixer`'s next 512 frames, the last frame's left and right: past the ramp of a move.
fn hear(mixer: *Mixer) struct { left: f32, right: f32 } {
    var out: [512 * Mixer.channels]f32 = undefined;
    mixer.render(&out);
    return .{ .left = out[out.len - 2], .right = out[out.len - 1] };
}

test "a scene's sources play where their entities are, at z 0, move and stop with them, and are ignored with no audio" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var mixer: Mixer = try .init(std.testing.allocator, .{});
    defer mixer.deinit();
    const audio = mixer.audio();
    var manager = try asset_manager.Manager(.{}).init(std.testing.allocator, std.testing.io, {}, audio, try asset_manager.testing.makeArtifactRoot(arena.allocator(), &tmp));
    defer manager.deinit();
    const chirp = asset_manager.testing.chirp;

    // A cart at depth 0.5 with a horn under it, 1 across and 2 up, at depth 0.25 more; a bell on the
    // screen layer.
    var scene: Scene2D = .init(std.testing.allocator);
    defer scene.deinit();
    try scene.put(testUuid(1), .{ .tag = try .fromText("cart"), .transform = .{ .position = .{ .x = 10, .y = 0, .z = 0.5 } } });
    try scene.put(testUuid(2), .{ .tag = try .fromText("horn"), .parent = testUuid(1), .transform = .{ .position = .{ .x = 1, .y = 2, .z = 0.25 } }, .source = .{ .sound = chirp, .looping = true } });
    try scene.put(testUuid(3), .{ .tag = try .fromText("bell"), .transform = at(5, 5), .screen_anchor = .{}, .source = .{ .sound = chirp, .looping = true } });

    var fixture: Fixture = undefined;
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    fixture.renderer = try .init(std.testing.allocator, backend.gpuContext(), .{});
    defer fixture.renderer.deinit();
    const bus = try audio.createBus(.{});
    fixture.world = try .init(std.testing.allocator, manager.assets(), &fixture.renderer, audio.viewAt(bus), &scene);
    defer fixture.world.deinit();
    const world = &fixture.world;
    const sources = &world.sources.?;

    // Heard where its world placement is, its depth no place.
    const horn = world.get(world.findByUuid(testUuid(2)).?).?.instance.source.?;
    try std.testing.expectEqual(math.Vec3f{ .x = 11, .y = 2, .z = 0 }, sources.position(horn).?);
    const voice = sources.voice(horn).?;
    try std.testing.expect(audio.isPlaying(voice));
    // On the screen layer, heard unplaced.
    const bell = world.get(world.findByUuid(testUuid(3)).?).?.instance.source.?;
    try std.testing.expectEqual(null, sources.position(bell));

    // The cart moved carries the horn with it, and the frame hands the move over: heard to the right of
    // the listener at the origin, then — the cart moved across it — to its left. The bell, unplaced, is
    // as loud on either side, so the side heard louder is the horn's.
    const cart = world.findByUuid(testUuid(1)).?;
    world.place(cart, .{ .position = .{ .x = 20, .y = 0, .z = 0.5 } });
    try std.testing.expectEqual(math.Vec3f{ .x = 21, .y = 2, .z = 0 }, sources.position(horn).?);
    try fixture.renderAt(1);
    const right = hear(&mixer);
    try std.testing.expect(right.right > right.left + 0.01);
    world.place(cart, .{ .position = .{ .x = -20, .y = 0, .z = 0.5 } });
    try fixture.renderAt(1);
    const left = hear(&mixer);
    try std.testing.expect(left.left > left.right + 0.01);

    // Into the bus the app chose: muted, nothing is heard.
    try audio.setBusMuted(bus, true);
    try std.testing.expectEqual(0, hear(&mixer).left);
    try audio.setBusMuted(bus, false);

    // The cart removed takes the horn, its voice stopped.
    try std.testing.expect(world.remove(cart));
    try std.testing.expect(!audio.isPlaying(voice));

    // With no audio, a source is no instance and its sound is never loaded.
    var silent: World2D = try .init(std.testing.allocator, manager.assets(), &fixture.renderer, null, &scene);
    defer silent.deinit();
    try std.testing.expectEqual(null, silent.sources);
    try std.testing.expectEqual(null, silent.get(silent.findByUuid(testUuid(2)).?).?.instance.source);
    try std.testing.expect(!silent.assets.holds(.{ .sound = chirp }));
}

test "after a reload, a world's update plays again each source that was playing a sound it replaced" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var mixer: Mixer = try .init(std.testing.allocator, .{});
    defer mixer.deinit();
    const audio = mixer.audio();
    const testing_root = asset_manager.testing;
    var manager = try asset_manager.Manager(.{}).init(std.testing.allocator, std.testing.io, {}, audio, try testing_root.makeArtifactRoot(arena.allocator(), &tmp));
    defer manager.deinit();
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var renderer: Renderer2D = try .init(std.testing.allocator, backend.gpuContext(), .{});
    defer renderer.deinit();
    var world: World2D = try .load(std.testing.allocator, manager.assets(), &renderer, audio, testing_root.chiming);
    defer world.deinit();
    const bell = world.get(world.findByUuid(try .parse("00000000-0000-4000-8000-000000000051")).?).?.instance.source.?;
    const before = world.sources.?.voice(bell).?;

    try testing_root.rebuildArtifactRoot(arena.allocator(), &tmp, "next", testing_root.scene_bytes, testing_root.tilemap_bytes);
    try testing_root.writeSound(arena.allocator(), &tmp, "next/sounds", "chirp", 2, 8000, &testing_root.chirp_stereo_samples);
    try tmp.dir.createDirPath(std.testing.io, "next/scenes");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "next/scenes/chiming.json", .data = testing_root.chiming_bytes });
    _ = try manager.reloadChanged();
    try std.testing.expect(!audio.isPlaying(before));
    try world.update(1.0 / 60.0);
    try std.testing.expect(audio.isPlaying(world.sources.?.voice(bell).?));
}

const puppet: asset.RigHandle = .fromInt(0x7e0b1f52_3c4d_4a5e_9f60_718293a4b5c6);
const puppet_swing: asset.RigClipHandle = .fromInt(0x8f1c2a63_4d5e_4b6f_a071_8293a4b5c6d7);
const arm: asset.RigBone = .{ .rig = puppet, .index = 1 };
const item: asset.RigSlot = .{ .rig = puppet, .index = 1 };
const hit: asset.RigEvent = .{ .clip = puppet_swing, .index = 0 };

// The fixtures' puppet: a root and an arm 8 pixels out, at 8 pixels a unit; its swing turns the arm a
// quarter over a second, `hit` half way. The world spawns it from a scene, plays its clip, reports the
// event in the step that passes it, and hands the renderer a figure placed by the entity.
test "a rig is spawned, posed by its clip each step, its event reported, its figure drawn where its entity is" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var manager = try GpuManager.init(std.testing.allocator, std.testing.io, backend.gpuContext(), null, try makeFixtureRoot(arena_state.allocator(), &tmp, null, ""));
    defer manager.deinit();

    var scene: Scene2D = .init(std.testing.allocator);
    defer scene.deinit();
    try scene.put(testUuid(0), .{ .tag = try .fromText("puppet"), .transform = at(10, 0), .rig = .{ .rig = puppet, .clip = puppet_swing } });
    var fixture: Fixture = undefined;
    try fixture.initWith(manager.assets(), &scene);
    defer fixture.deinit();
    const world = &fixture.world;
    const id = world.findByUuid(testUuid(0)).?;

    // At rest: the arm starts one unit along x from the entity.
    const rest = try world.findBoneTransform(id, arm);
    try std.testing.expectApproxEqAbs(@as(f32, 11), rest[3][0], 1e-4);

    // A quarter second in, before `hit`; then past it.
    for (0..15) |_| try world.update(1.0 / 60.0);
    try std.testing.expectEqual(@as(usize, 0), world.rig_events.len);
    var reported: usize = 0;
    for (0..30) |_| {
        try world.update(1.0 / 60.0);
        for (world.rig_events) |event| {
            try std.testing.expect(event.entity.eql(id));
            try std.testing.expectEqual(hit, event.event);
            reported += 1;
        }
    }
    try std.testing.expectEqual(@as(usize, 1), reported);

    // The tip: on the arm 4 pixels out, its point 4 more — one unit along the arm, which has turned.
    const tip = (try world.findRigPoint(id, item, "tip")).?;
    const turned = try world.findBoneTransform(id, arm);
    const along = math.Vec2f{ .x = turned[0][0], .y = turned[0][1] };
    try std.testing.expectApproxEqAbs(turned[3][0] + along.x * 8, tip[3][0], 1e-3);
    try std.testing.expectApproxEqAbs(turned[3][1] + along.y * 8, tip[3][1], 1e-3);

    // The figure is placed where the entity is, and moves with it.
    const rig = world.get(id).?.instance.rig.?;
    try std.testing.expectEqual(@as(f32, 10), fixture.renderer.transform(.{ .rig = rig.drawn }).?[3][0]);
    world.teleport(id, at(-5, 0));
    try std.testing.expectEqual(@as(f32, -5), fixture.renderer.transform(.{ .rig = rig.drawn }).?[3][0]);
    try std.testing.expectApproxEqAbs(@as(f32, -5), (try world.findBoneTransform(id, .{ .rig = puppet, .index = 0 }))[3][0], 1e-5);
    try fixture.renderAt(1);

    // An id of another rig is refused by name, and an entity without a rig too.
    try std.testing.expectError(error.RigIdOfAnotherRig, world.findBoneTransform(id, .{ .rig = .fromInt(0x00000000_0000_4000_8000_000000000099), .index = 1 }));
}

// The puppet's group holds both its slots: the world hands the renderer its silhouette from the rig file,
// its lengths in the rig's pixels made world units, and with each pose which slot is which member, where
// its fade's bone is and its look and the group's light as the clip keys them — no game code asked.
test "a rig's groups are drawn as silhouettes from its file, each pose naming its slots' members, their bones and their looks" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var manager = try GpuManager.init(std.testing.allocator, std.testing.io, backend.gpuContext(), null, try makeFixtureRoot(arena_state.allocator(), &tmp, null, ""));
    defer manager.deinit();

    var scene: Scene2D = .init(std.testing.allocator);
    defer scene.deinit();
    try scene.put(testUuid(0), .{ .tag = try .fromText("puppet"), .transform = at(1, 0), .rig = .{ .rig = puppet, .clip = puppet_swing } });
    var fixture: Fixture = undefined;
    try fixture.initWith(manager.assets(), &scene);
    defer fixture.deinit();
    const world = &fixture.world;
    const id = world.findByUuid(testUuid(0)).?;
    try world.update(1.0 / 60.0);

    const figure = fixture.renderer.rigs.entries.get(world.get(id).?.instance.rig.?.drawn).?;
    try std.testing.expectEqual(@as(usize, 1), figure.silhouettes.len);
    const silhouette = figure.silhouettes[0];
    // Two of the rig's pixels at eight a unit; the light in the figure's frame.
    try std.testing.expectEqual(@as(f32, 0.25), silhouette.outline.?.width);
    try std.testing.expectEqual(@as(f32, 1), silhouette.outline.?.color.r);
    try std.testing.expectEqual(@as(f32, 0.125), silhouette.inner_edge.?.width);
    try std.testing.expectEqual(Renderer2D.RigSilhouette.LightSpace.figure, silhouette.light_space);
    try std.testing.expectEqual(@as(f32, 0.5), silhouette.members[0].edge_fade.?.far);
    // The clip keys the light to 0° — +x, where the rig's is 90°.
    try std.testing.expectApproxEqAbs(@as(f32, 1), figure.silhouette_poses[0].toward_light.x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0), figure.silhouette_poses[0].toward_light.y, 1e-6);

    // Drawn body first, then the item: the body is the group's second slot, the item its first, its
    // fade measured from the arm's origin in the figure's frame, a unit out.
    const posed = figure.posed_info.items;
    try std.testing.expectEqual(@as(usize, 2), posed.len);
    try std.testing.expectEqual(@as(u8, 1), posed[0].membership.?.member);
    try std.testing.expectEqual(@as(u8, 0), posed[1].membership.?.member);
    // The body as the rig says, toned whole and drawing no edge; the item as the clip keys it, toned a
    // quarter where the rig says a half, its edge off.
    try std.testing.expectEqual(@as(f32, 1), posed[0].membership.?.tone);
    try std.testing.expect(!posed[0].membership.?.edge);
    try std.testing.expectEqual(@as(f32, 0.25), posed[1].membership.?.tone);
    try std.testing.expect(!posed[1].membership.?.edge and posed[1].membership.?.edge_fade);
    const arm_origin = posed[1].membership.?.edge_from;
    try std.testing.expectApproxEqAbs(@as(f32, 1), arm_origin.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0), arm_origin.y, 1e-5);
    // Drawn on the device: its silhouette, the composites among the world's sprites.
    try fixture.renderAt(1);
}

test "a rig's parts are swapped by the game, one added drawn and its points read, and its bones overridden" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var manager = try GpuManager.init(std.testing.allocator, std.testing.io, backend.gpuContext(), null, try makeFixtureRoot(arena_state.allocator(), &tmp, null, ""));
    defer manager.deinit();

    var scene: Scene2D = .init(std.testing.allocator);
    defer scene.deinit();
    try scene.put(testUuid(0), .{ .tag = try .fromText("puppet"), .transform = at(0, 0), .rig = .{ .rig = puppet } });
    try scene.put(testUuid(1), .{ .tag = try .fromText("lamp"), .transform = at(0, 0), .light = .{} });
    var fixture: Fixture = undefined;
    try fixture.initWith(manager.assets(), &scene);
    defer fixture.deinit();
    const world = &fixture.world;
    const id = world.findByUuid(testUuid(0)).?;

    // A part the rig file never named — a longer blade, its tip 6 pixels out — swapped into the hand.
    const blade = try world.addRigPart(id, .{ .sprite = .{ .atlas = bumps, .name = "flat" } }, .{ .x = 4 }, &.{.{ .name = "tip", .x = 6 }});
    try world.setRigPart(id, item, .{ .added = blade });
    try world.update(1.0 / 60.0);
    // The arm 8 pixels out, the blade 4 more, its tip 6 more: 18 pixels, 2.25 units.
    try std.testing.expectApproxEqAbs(@as(f32, 2.25), (try world.findRigPoint(id, item, "tip")).?[3][0], 1e-4);

    // The slot emptied shows no point; back to the rig's own part, its tip at 16 pixels.
    try world.setRigPart(id, item, null);
    try world.update(1.0 / 60.0);
    try std.testing.expectEqual(@as(?math.Mat4f, null), try world.findRigPoint(id, item, "tip"));
    try world.setRigPart(id, item, .{ .rig = .{ .rig = puppet, .index = 1 } });
    // The arm held turned a quarter by the game: the tip straight up from the arm's start.
    try world.setBoneOverride(id, arm, .{ .x = 8, .rotation = 90 });
    try world.update(1.0 / 60.0);
    const tip = (try world.findRigPoint(id, item, "tip")).?;
    try std.testing.expectApproxEqAbs(@as(f32, 1), tip[3][0], 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 1), tip[3][1], 1e-4);

    // A clip of the rig played by the game; one of another rig, or on an entity without a rig, refused.
    try world.playRig(id, puppet_swing, .{ .duration = 0.5, .loop = false });
    try std.testing.expectError(error.EntityWithoutRig, world.playRig(world.findByUuid(testUuid(1)).?, puppet_swing, .{}));
    try std.testing.expectError(error.PlayDurationInvalid, world.playRig(id, puppet_swing, .{ .duration = -1 }));
    try std.testing.expect(world.remove(id));
    try std.testing.expectError(error.EntityHandleStale, world.playRig(id, puppet_swing, .{}));
}

// The puppet's swing, looped over a second with `hit` at half way, matched to a distance: held still,
// then advanced by the game, its event reported in the step after, once; its time read and set, and each
// refusal by name.
test "a rig's clip is advanced, sped and moved by the game while it plays, its event reported once" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var manager = try GpuManager.init(std.testing.allocator, std.testing.io, backend.gpuContext(), null, try makeFixtureRoot(arena_state.allocator(), &tmp, null, ""));
    defer manager.deinit();

    var scene: Scene2D = .init(std.testing.allocator);
    defer scene.deinit();
    try scene.put(testUuid(0), .{ .tag = try .fromText("puppet"), .transform = at(0, 0), .rig = .{ .rig = puppet, .clip = puppet_swing } });
    try scene.put(testUuid(1), .{ .tag = try .fromText("crate"), .transform = at(5, 0) });
    var fixture: Fixture = undefined;
    try fixture.initWith(manager.assets(), &scene);
    defer fixture.deinit();
    const world = &fixture.world;
    const id = world.findByUuid(testUuid(0)).?;

    try world.setRigSpeed(id, 0, 0);
    try world.setRigTime(id, 0, 0.25);
    try world.update(1.0 / 60.0);
    try std.testing.expectEqual(@as(?f32, 0.25), try world.rigTime(id, 0));
    // Advanced past `hit` by two moves between steps: reported by the next step alone, once.
    try world.advanceRig(id, 0, 0.2);
    try world.advanceRig(id, 0, 0.2);
    try std.testing.expectApproxEqAbs(@as(f32, 0.65), (try world.rigTime(id, 0)).?, 1e-6);
    try world.update(1.0 / 60.0);
    try std.testing.expectEqual(@as(usize, 1), world.rig_events.len);
    try std.testing.expect(world.rig_events[0].entity.eql(id));
    try std.testing.expectEqual(hit, world.rig_events[0].event);
    try world.update(1.0 / 60.0);
    try std.testing.expectEqual(@as(usize, 0), world.rig_events.len);
    // The arm posed where the advance put the clip, 0.65 of a 90° swing: its x axis turned 58.5°, an
    // eighth of a unit long at eight pixels a unit.
    const turned = try world.findBoneTransform(id, arm);
    try std.testing.expectApproxEqAbs(@as(f32, std.math.cos(std.math.degreesToRadians(58.5))) / 8, turned[0][0], 1e-4);

    try std.testing.expectError(error.PlaySpeedInvalid, world.setRigSpeed(id, 0, -1));
    try std.testing.expectError(error.PlayAdvanceInvalid, world.advanceRig(id, 0, -1));
    try std.testing.expectError(error.PlayStartOutOfRange, world.setRigTime(id, 0, std.math.nan(f32)));
    try std.testing.expectError(error.EntityWithoutRig, world.advanceRig(world.findByUuid(testUuid(1)).?, 0, 0.1));
    try world.stopRig(id, .{});
    try std.testing.expectEqual(@as(?f32, null), try world.rigTime(id, 0));
    try std.testing.expectError(error.PlaybackMissing, world.advanceRig(id, 0, 0.1));
    try std.testing.expectError(error.PlaybackMissing, world.setRigSpeed(id, 0, 1));
    try std.testing.expectError(error.PlaybackMissing, world.setRigTime(id, 0, 0));
}

// The puppet's masks: `arm`, its arm alone, and `still`, its root alone.
const arm_mask: asset.RigMask = .{ .rig = puppet, .index = 0 };
const still_mask: asset.RigMask = .{ .rig = puppet, .index = 1 };

/// The cosine of `arm`'s turn in the world: its x axis's x, an eighth of a unit long at eight pixels a
/// unit, over that length.
fn findArmCosine(world: *const World2D, id: World2D.Id) !f32 {
    return (try world.findBoneTransform(id, arm))[0][0] * 8;
}

// The puppet's swing on two layers through the world's calls: the base held half way, at 45°; the same
// swing added on a layer over it at its end's 90°, weighted, masked, its weight changed live, reporting
// its events with its layer on a clock of its own, and stopped by a fade.
test "a rig plays clips on layers through the world: added and weighted, limited to a mask, each on its own clock and reporting its layer" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var manager = try GpuManager.init(std.testing.allocator, std.testing.io, backend.gpuContext(), null, try makeFixtureRoot(arena_state.allocator(), &tmp, null, ""));
    defer manager.deinit();

    var scene: Scene2D = .init(std.testing.allocator);
    defer scene.deinit();
    try scene.put(testUuid(0), .{ .tag = try .fromText("puppet"), .transform = at(0, 0), .rig = .{ .rig = puppet, .clip = puppet_swing } });
    var fixture: Fixture = undefined;
    try fixture.initWith(manager.assets(), &scene);
    defer fixture.deinit();
    const world = &fixture.world;
    const id = world.findByUuid(testUuid(0)).?;

    try world.setRigSpeed(id, 0, 0);
    try world.setRigTime(id, 0, 0.5);
    // Half of the swing's 90 at its end added over the base's 45: the arm straight up.
    try world.playRig(id, puppet_swing, .{ .layer = 1, .blend = .add, .weight = 0.5, .start = 1, .speed = 0, .loop = false });
    try world.update(1.0 / 60.0);
    try std.testing.expectApproxEqAbs(@as(f32, 0), try findArmCosine(world, id), 1e-4);
    // The layer counting for nothing: the base's 45 alone.
    try world.setRigLayerWeight(id, 1, 0);
    try world.update(1.0 / 60.0);
    try std.testing.expectApproxEqAbs(std.math.sqrt1_2, try findArmCosine(world, id), 1e-4);
    // All of it in place of the base, limited to the arm: the arm at the layer's 90; limited to the root,
    // which the swing does not key, the base's 45.
    try world.playRig(id, puppet_swing, .{ .layer = 1, .weight = 1, .mask = arm_mask, .start = 1, .speed = 0, .loop = false });
    try world.update(1.0 / 60.0);
    try std.testing.expectApproxEqAbs(@as(f32, 0), try findArmCosine(world, id), 1e-4);
    try world.playRig(id, puppet_swing, .{ .layer = 1, .mask = still_mask, .start = 1, .speed = 0, .loop = false });
    try world.update(1.0 / 60.0);
    try std.testing.expectApproxEqAbs(std.math.sqrt1_2, try findArmCosine(world, id), 1e-4);

    // The layer's own clock running past `hit` while the base, held, is advanced past it by the game:
    // both reported in the next step, each with its layer, the advance's first.
    try world.setRigTime(id, 0, 0.25);
    try world.playRig(id, puppet_swing, .{ .layer = 1, .weight = 0, .start = 0.4 });
    try world.advanceRig(id, 0, 0.5);
    try world.update(0.2);
    try std.testing.expectEqual(@as(usize, 2), world.rig_events.len);
    try std.testing.expectEqual(@as(u8, 0), world.rig_events[0].layer);
    try std.testing.expectEqual(@as(u8, 1), world.rig_events[1].layer);
    for (world.rig_events) |event| try std.testing.expectEqual(hit, event.event);
    try std.testing.expectApproxEqAbs(@as(f32, 0.75), (try world.rigTime(id, 0)).?, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.6), (try world.rigTime(id, 1)).?, 1e-6);
    // Stopped by a fade, the layer plays nothing; the base plays on.
    try world.stopRig(id, .{ .layer = 1, .fade = 0.25 });
    try std.testing.expectEqual(@as(?f32, null), try world.rigTime(id, 1));
    try std.testing.expect(try world.rigTime(id, 0) != null);

    // A mask of another rig, or past the puppet's two, and a layer past the rig's, refused by name.
    try std.testing.expectError(error.RigIdOfAnotherRig, world.playRig(id, puppet_swing, .{ .mask = .{ .rig = flag, .index = 0 } }));
    try std.testing.expectError(error.RigIdOutOfRange, world.playRig(id, puppet_swing, .{ .mask = .{ .rig = puppet, .index = 2 } }));
    try std.testing.expectError(error.RigLayerOutOfRange, world.playRig(id, puppet_swing, .{ .layer = engine.rig2d.RigSet.max_layers }));
    try std.testing.expectError(error.RigLayerOutOfRange, world.setRigLayerWeight(id, engine.rig2d.RigSet.max_layers, 1));
    try std.testing.expectError(error.RigLayerWeightInvalid, world.setRigLayerWeight(id, 1, 2));
    try std.testing.expectError(error.RigLayerOutOfRange, world.rigTime(id, engine.rig2d.RigSet.max_layers));
    try std.testing.expectError(error.RigLayerOutOfRange, world.stopRig(id, .{ .layer = engine.rig2d.RigSet.max_layers }));
}

const flag: asset.RigHandle = .fromInt(0x9a2d3b74_5e6f_4c70_b182_93a4b5c6d7e8);

// The fixtures' flag: a cloth one unit square on its pole, its left edge weighted to the pole and its
// right to the tip, 8 pixels out. The tip moved a unit up by the game bends the cloth: its right edge
// rises with the tip, its left stays — the figure covers what only the bent cloth reaches.
test "a mesh part is skinned by its bones each step and drawn where they bend it" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var manager = try GpuManager.init(std.testing.allocator, std.testing.io, backend.gpuContext(), null, try makeFixtureRoot(arena_state.allocator(), &tmp, null, ""));
    defer manager.deinit();

    var scene: Scene2D = .init(std.testing.allocator);
    defer scene.deinit();
    try scene.put(testUuid(0), .{ .tag = try .fromText("flag"), .transform = at(0, 0), .rig = .{ .rig = flag } });
    var fixture: Fixture = undefined;
    try fixture.initWith(manager.assets(), &scene);
    defer fixture.deinit();
    const world = &fixture.world;
    const id = world.findByUuid(testUuid(0)).?;
    const drawn: Renderer2D.Drawable = .{ .rig = world.get(id).?.instance.rig.?.drawn };

    try world.update(1.0 / 60.0);
    // At rest the cloth is the unit square from x 0 to 1, y -0.5 to 0.5.
    try std.testing.expect(fixture.renderer.findDepthAt(drawn, .{ .x = 0.9, .y = 0.4 }) != null);
    try std.testing.expectEqual(@as(?f32, null), fixture.renderer.findDepthAt(drawn, .{ .x = 0.9, .y = 1.2 }));

    // The tip a unit up: at x 0.9 the cloth now runs from y 0.4 to 1.4, and at x 0.1 still about rest.
    try world.setBoneOverride(id, .{ .rig = flag, .index = 1 }, .{ .x = 8, .y = 8 });
    try world.update(1.0 / 60.0);
    try std.testing.expect(fixture.renderer.findDepthAt(drawn, .{ .x = 0.9, .y = 1.2 }) != null);
    try std.testing.expectEqual(@as(?f32, null), fixture.renderer.findDepthAt(drawn, .{ .x = 0.1, .y = 0.8 }));
    try std.testing.expect(fixture.renderer.findDepthAt(drawn, .{ .x = 0.1, .y = -0.3 }) != null);
    // Moved with its entity, the bent figure goes along.
    world.teleport(id, at(5, 0));
    try std.testing.expect(fixture.renderer.findDepthAt(drawn, .{ .x = 5.9, .y = 1.2 }) != null);
    try fixture.renderAt(1);
}

const follow: asset.RigConstraint = .{ .rig = flag, .index = 0 };
const reach: asset.RigConstraint = .{ .rig = flag, .index = 1 };

// The flag's tip is one bone of ik, `reach`, naming no target: the game gives it one in the world, and
// the tip turns to point at it from the next step, wherever the flag is moved, until it is cleared.
test "an ik target the game sets in the world turns its chain toward it, kept there as the rig moves" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var manager = try GpuManager.init(std.testing.allocator, std.testing.io, backend.gpuContext(), null, try makeFixtureRoot(arena_state.allocator(), &tmp, null, ""));
    defer manager.deinit();

    var scene: Scene2D = .init(std.testing.allocator);
    defer scene.deinit();
    try scene.put(testUuid(0), .{ .tag = try .fromText("flag"), .transform = at(0, 0), .rig = .{ .rig = flag } });
    try scene.put(testUuid(1), .{ .tag = try .fromText("lamp"), .transform = at(0, 0), .light = .{} });
    var fixture: Fixture = undefined;
    try fixture.initWith(manager.assets(), &scene);
    defer fixture.deinit();
    const world = &fixture.world;
    const id = world.findByUuid(testUuid(0)).?;
    const tip: asset.RigBone = .{ .rig = flag, .index = 1 };

    // The tip starts a unit out, pointing along x. Straight above it is (1, 3): it turns a quarter.
    try world.setRigIkTarget(id, reach, .{ .x = 1, .y = 3 });
    try world.update(1.0 / 60.0);
    var turned = try world.findBoneTransform(id, tip);
    try std.testing.expectApproxEqAbs(@as(f32, 0), turned[0][0], 1e-5);
    try std.testing.expect(turned[0][1] > 0);

    // The flag moved 2 left: the target stays at (1, 3) in the world, so from the tip, now at (-1, 0), it
    // lies along (2, 3) — the tip's x axis two parts across to three up.
    // Moved after its step, as a game moves what it places: posed again at once, not a step late.
    world.teleport(id, at(-2, 0));
    turned = try world.findBoneTransform(id, tip);
    try std.testing.expectApproxEqAbs(@as(f32, 2.0 / 3.0), turned[0][0] / turned[0][1], 1e-4);
    try world.update(1.0 / 60.0);
    turned = try world.findBoneTransform(id, tip);
    try std.testing.expectApproxEqAbs(@as(f32, 2.0 / 3.0), turned[0][0] / turned[0][1], 1e-4);

    // Cleared, the tip stands as its rig rests: along x.
    try world.setRigIkTarget(id, reach, null);
    try world.update(1.0 / 60.0);
    turned = try world.findBoneTransform(id, tip);
    try std.testing.expectApproxEqAbs(@as(f32, 0), turned[0][1], 1e-5);

    // A transform constraint has no target to set; an id of another rig, and an entity without one, refused.
    try std.testing.expectError(error.RigConstraintNotIk, world.setRigIkTarget(id, follow, .{ .x = 0, .y = 0 }));
    try std.testing.expectError(error.RigIdOfAnotherRig, world.setRigIkTarget(id, .{ .rig = puppet, .index = 0 }, null));
    try std.testing.expectError(error.EntityWithoutRig, world.setRigIkTarget(world.findByUuid(testUuid(1)).?, reach, null));
    // Ids past what the rig has — generated from a newer build of it than the world's — refused by name.
    try std.testing.expectError(error.RigIdOutOfRange, world.setRigIkTarget(id, .{ .rig = flag, .index = 7 }, null));
    try std.testing.expectError(error.RigIdOutOfRange, world.findBoneTransform(id, .{ .rig = flag, .index = 9 }));
    try std.testing.expectError(error.RigIdOutOfRange, world.setRigPart(id, .{ .rig = flag, .index = 0 }, .{ .added = 99 }));
    try std.testing.expectError(error.RigIdOutOfRange, world.setRigPart(id, .{ .rig = flag, .index = 4 }, null));
}

const limbs: asset.RigHandle = .fromInt(0xb1e201b8_14e7_471c_846c_118a6c4f63d9);
const limbs_upper: asset.RigSlot = .{ .rig = limbs, .index = 0 };
const limbs_fore: asset.RigSlot = .{ .rig = limbs, .index = 1 };

// The fixtures' limbs: a figure of shapes alone, at 8 pixels a unit — an upper arm along x from the origin,
// a capsule 4 pixels wide at its head and 2 at its tail, reaching a pixel before and past its 8 pixels,
// and a forearm at its end, an ellipse 8 long and 2 wide with a hand at its tail — outlined together. The
// world spawns it from a scene with no game code, its parts drawn where its bones are, round where they
// say, and swapped for a shape the game hands it.
test "a rig of shape parts is spawned and drawn where its bones pose it, and the game swaps in a shape of its own" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var manager = try GpuManager.init(std.testing.allocator, std.testing.io, backend.gpuContext(), null, try makeFixtureRoot(arena_state.allocator(), &tmp, null, ""));
    defer manager.deinit();

    var scene: Scene2D = .init(std.testing.allocator);
    defer scene.deinit();
    try scene.put(testUuid(0), .{ .tag = try .fromText("limbs"), .transform = at(0, 0), .rig = .{ .rig = limbs } });
    var fixture: Fixture = undefined;
    try fixture.initWith(manager.assets(), &scene);
    defer fixture.deinit();
    const world = &fixture.world;
    const id = world.findByUuid(testUuid(0)).?;
    const drawn: Renderer2D.Drawable = .{ .rig = world.get(id).?.instance.rig.?.drawn };
    try world.update(1.0 / 60.0);

    // Half a unit along, the upper arm's side is 1.5 pixels — 0.19 — out from its axis.
    try std.testing.expect(fixture.renderer.findDepthAt(drawn, .{ .x = 0.5, .y = 0.15 }) != null);
    try std.testing.expectEqual(@as(?f32, null), fixture.renderer.findDepthAt(drawn, .{ .x = 0.5, .y = 0.22 }));
    // Its head reaches a pixel before the root, round: on its axis there, covered; at the corner of the
    // box it spans, (−0.9, 1.6) pixels, 2.34 from the center of its head's circle of radius 1.81, not.
    try std.testing.expect(fixture.renderer.findDepthAt(drawn, .{ .x = -0.1, .y = 0 }) != null);
    try std.testing.expectEqual(@as(?f32, null), fixture.renderer.findDepthAt(drawn, .{ .x = -0.1125, .y = 0.2 }));
    // The forearm's ellipse, a unit long from x 1, a pixel — 0.125 — out from its axis at its middle.
    try std.testing.expect(fixture.renderer.findDepthAt(drawn, .{ .x = 1.5, .y = 0.1 }) != null);
    try std.testing.expectEqual(@as(?f32, null), fixture.renderer.findDepthAt(drawn, .{ .x = 1.5, .y = 0.15 }));
    try std.testing.expectApproxEqAbs(@as(f32, 2), (try world.findRigPoint(id, limbs_fore, "hand")).?[3][0], 1e-5);
    // Each drawn in its own color, the sRGB brown and skin made linear: #8b5a37's red 0x8b is 0.258.
    const figure = fixture.renderer.rigs.entries.get(drawn.rig).?;
    try std.testing.expectApproxEqAbs(@as(f32, 0.2582), figure.posed.items[0].quad.data.tint.r, 1e-3);
    try std.testing.expectEqual(@as(usize, 2), figure.silhouettes[0].members.len);

    // The upper arm turned a quarter: the forearm stands up from (0, 1), the hand at (0, 2).
    try world.setBoneOverride(id, .{ .rig = limbs, .index = 0 }, .{ .rotation = 90 });
    try world.update(1.0 / 60.0);
    try std.testing.expect(fixture.renderer.findDepthAt(drawn, .{ .x = 0.15, .y = 0.5 }) != null);
    try std.testing.expectEqual(@as(?f32, null), fixture.renderer.findDepthAt(drawn, .{ .x = 0.5, .y = 0.15 }));
    const hand = (try world.findRigPoint(id, limbs_fore, "hand")).?;
    try std.testing.expectApproxEqAbs(@as(f32, 0), hand[3][0], 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 2), hand[3][1], 1e-5);

    // A square box a unit long and wide swapped in for the upper arm: its corner, which the capsule's
    // round head leaves out, covered.
    const box = try world.addRigPart(id, .{ .shape = .{ .length = 8, .widths = .{ 8, 8 }, .roundness = 0, .color = "#0000ff" } }, .{}, &.{});
    try world.setRigPart(id, limbs_upper, .{ .added = box });
    try world.update(1.0 / 60.0);
    try std.testing.expect(fixture.renderer.findDepthAt(drawn, .{ .x = -0.45, .y = 0.05 }) != null);
    // A shape that is not whole is refused by name, and nothing added.
    const count = try world.rigs.countAttachments(world.get(id).?.instance.rig.?.played);
    try std.testing.expectError(error.RigShapeWidthInvalid, world.addRigPart(id, .{ .shape = .{ .length = 8, .widths = .{ 0, 8 } } }, .{}, &.{}));
    try std.testing.expectEqual(count, try world.rigs.countAttachments(world.get(id).?.instance.rig.?.played));
    // Drawn on the device: the shapes into their silhouette, the composites among the world's sprites.
    try fixture.renderAt(1);
}
