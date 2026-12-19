//! The engine's live 3D world (`engine.World3D`) on a real headless device: `zig build test-gpu`. A
//! world draws through a `Renderer3D` it borrows, which needs a device, so its tests sit here; what each
//! checks is the world's own work — entities spawned and found, placements carried to their drawables
//! and down their hierarchy, removals.

const std = @import("std");
const engine = @import("egg-9");
const gpu_backend = @import("gpu_backend");
const asset_manager = @import("asset_manager");
const asset = @import("asset");
const pipeline_fixtures = @import("fixtures");
const OffscreenCanvas = @import("canvas.zig");
const Mixer = @import("mixer").Mixer;

const math = engine.math;
const World3D = engine.World3D;
const Scene3D = engine.scene3d.Scene3D;
const Renderer3D = engine.renderer3d.Renderer3D;
const EntityUuid = engine.asset.EntityUuid;
const GpuManager = asset_manager.Manager(.{ .gpu = .{} });

// The pipeline's fixture models (`tests/assets/registry.json`).
const quad: asset.MeshHandle = .fromInt(0x1d46a4d2_623e_4ad6_985a_76f811d32b10);
const cube: asset.MeshHandle = .fromInt(0xa46098c2_97ea_4bf7_8c22_7b47a1802ded);

fn testUuid(n: u8) EntityUuid {
    return .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

fn at(x: f32, y: f32, z: f32) math.Transform3D {
    return .{ .position = .{ .x = x, .y = y, .z = z } };
}

/// A crate at (1, 0, 0) with a sign above it, 2 up, which a lamp hangs under; a camera behind them
/// the scene starts with, and an ambient of its own.
fn makeYard() !Scene3D {
    var scene: Scene3D = .init(std.testing.allocator);
    errdefer scene.deinit();
    try scene.put(testUuid(1), .{ .tag = try .fromText("crate"), .transform = at(1, 0, 0), .mesh = .{ .mesh = cube } });
    try scene.put(testUuid(2), .{ .tag = try .fromText("sign"), .transform = at(0, 2, 0), .parent = testUuid(1), .mesh = .{ .mesh = quad } });
    try scene.put(testUuid(3), .{ .tag = try .fromText("lamp"), .transform = at(0, 0.5, 0), .parent = testUuid(2), .light = .{} });
    try scene.put(testUuid(4), .{ .tag = try .fromText("eye"), .transform = at(0, 1, -5), .camera = .{ .projection = .{ .perspective = .{ .fov_y = 1 } } } });
    scene.settings.camera = testUuid(4);
    scene.settings.environment.ambient = .{ .r = 0.3, .g = 0.3, .b = 0.3, .a = 1 };
    scene.settings.clear_color = .{ .r = 0, .g = 0, .b = 1, .a = 1 };
    return scene;
}

/// A renderer and the device's asset manager over the pipeline's fixtures.
const Fixture = struct {
    tmp: std.testing.TmpDir,
    arena: std.heap.ArenaAllocator,
    manager: GpuManager,
    renderer: Renderer3D,

    fn init(self: *Fixture) !void {
        self.tmp = std.testing.tmpDir(.{});
        errdefer self.tmp.cleanup();
        self.arena = .init(std.testing.allocator);
        errdefer self.arena.deinit();
        const arena = self.arena.allocator();
        const io = std.testing.io;
        const manifest = try std.Io.Dir.cwd().readFileAlloc(io, pipeline_fixtures.manifest, arena, .limited(1 << 20));
        try self.tmp.dir.writeFile(io, .{ .sub_path = "manifest.json", .data = manifest });
        const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
        self.manager = try .init(std.testing.allocator, io, backend.gpuContext(), null, try std.fs.path.join(arena, &.{ ".zig-cache", "tmp", &self.tmp.sub_path }));
        errdefer self.manager.deinit();
        self.renderer = try .init(std.testing.allocator, backend.gpuContext(), .{});
    }

    fn deinit(self: *Fixture) void {
        self.renderer.deinit();
        self.manager.deinit();
        self.arena.deinit();
        self.tmp.cleanup();
    }

    fn meshAt(self: *const Fixture, world: *const World3D, uuid: EntityUuid) ?math.Mat4f {
        const entity = world.get(world.findByUuid(uuid) orelse return null) orelse return null;
        return self.renderer.transform(.{ .mesh = entity.instance.mesh orelse return null });
    }
};

fn expectPlacedAt(expected: math.Transform3D, got: ?math.Mat4f) !void {
    const want = expected.mat4();
    const have = got orelse return error.TestExpectedDrawable;
    inline for (0..4) |column| inline for (0..4) |row| try std.testing.expectApproxEqAbs(want[column][row], have[column][row], 1e-5);
}

test "a world takes its scene's settings and places each drawable where its hierarchy puts it" {
    var scene = try makeYard();
    defer scene.deinit();
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    var world: World3D = try .init(std.testing.allocator, fixture.manager.assets(), &fixture.renderer, null, &scene);
    defer world.deinit();

    // The sign is 2 above the crate, which is at (1, 0, 0); the lamp half above the sign.
    try expectPlacedAt(at(1, 0, 0), fixture.meshAt(&world, testUuid(1)));
    try expectPlacedAt(at(1, 2, 0), fixture.meshAt(&world, testUuid(2)));
    const lamp = world.get(world.findByUuid(testUuid(3)).?).?;
    try expectPlacedAt(at(1, 2.5, 0), fixture.renderer.transform(.{ .light = lamp.instance.light.? }));
    try std.testing.expectEqual(world.findByUuid(testUuid(2)).?, lamp.parent.?);
    // Seen through its starting camera, and lit and cleared as it says.
    try std.testing.expectEqual(@as(f32, -5), world.camera.transform().position.z);
    try std.testing.expect(world.camera == .perspective);
    const look = fixture.renderer.groups.get(world.group).?;
    try std.testing.expectEqual(@as(f32, 0.3), look.environment.ambient.r);
    try std.testing.expectEqual(@as(f32, 1), look.clear_color.b);
}

/// `world` rendered `step_fraction` of a step past its last, onto an offscreen canvas.
fn renderAt(world: *World3D, step_fraction: f32) !void {
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var canvas: OffscreenCanvas = try .init(backend.gpuContext(), .{ .width = 16, .height = 16 });
    defer canvas.deinit();
    {
        const frame = try backend.beginRendering();
        errdefer gpu_backend.testing.abandonFrame(backend);
        try world.render(frame, canvas.canvas(), step_fraction);
        try backend.endRendering();
    }
    try backend.submit();
}

test "a frame between steps draws what the last step moved between where it was and where it is" {
    var scene = try makeYard();
    defer scene.deinit();
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    var world: World3D = try .init(std.testing.allocator, fixture.manager.assets(), &fixture.renderer, null, &scene);
    defer world.deinit();
    const crate = world.findByUuid(testUuid(1)).?;

    // A step moves the crate from x 1 to 5 and turns it a quarter about +y; the sign above goes with it.
    try world.update(1.0 / 60.0);
    world.place(crate, .{ .position = .{ .x = 5, .y = 0, .z = 0 }, .rotation = .fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, std.math.pi / 2.0) });
    try renderAt(&world, 0.5);
    try expectPlacedAt(.{ .position = .{ .x = 3, .y = 0, .z = 0 }, .rotation = .fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, std.math.pi / 4.0) }, fixture.meshAt(&world, testUuid(1)));
    try expectPlacedAt(.{ .position = .{ .x = 3, .y = 2, .z = 0 }, .rotation = .fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, std.math.pi / 4.0) }, fixture.meshAt(&world, testUuid(2)));
    // The next step leaves it still: drawn where it is.
    try world.update(1.0 / 60.0);
    try renderAt(&world, 0.5);
    try expectPlacedAt(.{ .position = .{ .x = 5, .y = 0, .z = 0 }, .rotation = .fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, std.math.pi / 2.0) }, fixture.meshAt(&world, testUuid(1)));
}

test "a teleport is drawn where it went at once, with what is under it" {
    var scene = try makeYard();
    defer scene.deinit();
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    var world: World3D = try .init(std.testing.allocator, fixture.manager.assets(), &fixture.renderer, null, &scene);
    defer world.deinit();
    try world.update(1.0 / 60.0);
    world.teleport(world.findByUuid(testUuid(1)).?, at(9, 0, 0));
    try renderAt(&world, 0.5);
    try expectPlacedAt(at(9, 0, 0), fixture.meshAt(&world, testUuid(1)));
    const lamp = world.get(world.findByUuid(testUuid(3)).?).?;
    try expectPlacedAt(at(9, 2.5, 0), fixture.renderer.transform(.{ .light = lamp.instance.light.? }));
}

/// A jumper drawing a cube with a kinematic body at (1, 0, 0), and its shadow a unit below it drawing a
/// quad with a body of its own.
fn makeJumperYard() !Scene3D {
    var scene: Scene3D = .init(std.testing.allocator);
    errdefer scene.deinit();
    const body: engine.physics3d.BodyDesc = .{ .collider = .{ .shape = .{ .box = .{ .size = .{ .x = 1, .y = 1, .z = 1 } } } }, .kind = .kinematic };
    try scene.put(testUuid(1), .{ .tag = try .fromText("jumper"), .transform = at(1, 0, 0), .mesh = .{ .mesh = cube }, .body = body });
    try scene.put(testUuid(2), .{ .tag = try .fromText("shadow"), .transform = at(0, -1, 0), .parent = testUuid(1), .mesh = .{ .mesh = quad }, .body = body });
    return scene;
}

/// Where the body of the entity spawned from `uuid` is.
fn findBody(world: *World3D, uuid: EntityUuid) math.Vec3f {
    const entity = world.get(world.findByUuid(uuid).?).?;
    return world.physics.get(entity.instance.body.?).?.position;
}

test "a draw offset moves what the entity draws itself, never its body or what is under it" {
    var scene = try makeJumperYard();
    defer scene.deinit();
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    var world: World3D = try .init(std.testing.allocator, fixture.manager.assets(), &fixture.renderer, null, &scene);
    defer world.deinit();
    const jumper = world.findByUuid(testUuid(1)).?;

    // A unit up, turned a quarter about +y and squashed to half its height, in its own frame.
    const offset: math.Transform3D = .{
        .position = .{ .x = 0, .y = 1, .z = 0 },
        .rotation = .fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, std.math.pi / 2.0),
        .scale = .{ .x = 1, .y = 0.5, .z = 1 },
    };
    world.setDrawOffset(jumper, offset);
    try expectPlacedAt(.{ .position = .{ .x = 1, .y = 1, .z = 0 }, .rotation = offset.rotation, .scale = offset.scale }, fixture.meshAt(&world, testUuid(1)));
    // Its body, its transform, and its shadow — drawn and colliding — stay where they are.
    try std.testing.expectEqual(math.Vec3f{ .x = 1, .y = 0, .z = 0 }, findBody(&world, testUuid(1)));
    try std.testing.expectEqual(at(1, 0, 0), world.get(jumper).?.transform);
    try expectPlacedAt(at(1, -1, 0), fixture.meshAt(&world, testUuid(2)));
    try std.testing.expectEqual(math.Vec3f{ .x = 1, .y = -1, .z = 0 }, findBody(&world, testUuid(2)));

    // Moved, it carries the offset along; its shadow follows where it is.
    world.place(jumper, at(3, 0, 0));
    try expectPlacedAt(.{ .position = .{ .x = 3, .y = 1, .z = 0 }, .rotation = offset.rotation, .scale = offset.scale }, fixture.meshAt(&world, testUuid(1)));
    try std.testing.expectEqual(math.Vec3f{ .x = 3, .y = 0, .z = 0 }, findBody(&world, testUuid(1)));
    try expectPlacedAt(at(3, -1, 0), fixture.meshAt(&world, testUuid(2)));
    try std.testing.expectEqual(math.Vec3f{ .x = 3, .y = -1, .z = 0 }, findBody(&world, testUuid(2)));

    // Set back, it draws exactly where it is.
    world.setDrawOffset(jumper, .identity);
    try std.testing.expectEqual(at(3, 0, 0).mat4(), fixture.meshAt(&world, testUuid(1)).?);
}

test "a frame between steps draws a draw offset from where it was as the step began, a teleport takes it at once, and none draws the blend exactly" {
    var scene = try makeJumperYard();
    defer scene.deinit();
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    var world: World3D = try .init(std.testing.allocator, fixture.manager.assets(), &fixture.renderer, null, &scene);
    defer world.deinit();
    const jumper = world.findByUuid(testUuid(1)).?;

    // Moved and turned with no offset: drawn at the blend of its transforms itself, to the bit.
    try world.update(1.0 / 60.0);
    const turned: math.Transform3D = .{ .position = .{ .x = 5, .y = 0, .z = 0 }, .rotation = .fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, std.math.pi / 2.0) };
    world.place(jumper, turned);
    try renderAt(&world, 0.3);
    try std.testing.expectEqual(math.Transform3D.lerp(at(1, 0, 0), turned, 0.3).mat4(), fixture.meshAt(&world, testUuid(1)).?);

    // Risen four in a step, then put back unturned: halfway up half a step past it, its shadow on the
    // ground.
    try world.update(1.0 / 60.0);
    world.teleport(jumper, at(1, 0, 0));
    world.setDrawOffset(jumper, at(0, 4, 0));
    try renderAt(&world, 0.5);
    try expectPlacedAt(at(1, 2, 0), fixture.meshAt(&world, testUuid(1)));
    try expectPlacedAt(at(1, -1, 0), fixture.meshAt(&world, testUuid(2)));
    // The next step leaves it up: drawn there, whatever the fraction.
    try world.update(1.0 / 60.0);
    try renderAt(&world, 0.5);
    try expectPlacedAt(at(1, 4, 0), fixture.meshAt(&world, testUuid(1)));

    // Coming down to two and teleported in one step: drawn there at once, its shadow with it.
    try world.update(1.0 / 60.0);
    world.setDrawOffset(jumper, at(0, 2, 0));
    world.teleport(jumper, at(9, 0, 0));
    try renderAt(&world, 0.5);
    try expectPlacedAt(at(9, 2, 0), fixture.meshAt(&world, testUuid(1)));
    try expectPlacedAt(at(9, -1, 0), fixture.meshAt(&world, testUuid(2)));
}

test "moving a parent moves what is under it, their drawables with them" {
    var scene = try makeYard();
    defer scene.deinit();
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    var world: World3D = try .init(std.testing.allocator, fixture.manager.assets(), &fixture.renderer, null, &scene);
    defer world.deinit();

    world.place(world.findByUuid(testUuid(1)).?, at(5, 0, 0));
    try expectPlacedAt(at(5, 0, 0), fixture.meshAt(&world, testUuid(1)));
    try expectPlacedAt(at(5, 2, 0), fixture.meshAt(&world, testUuid(2)));
    const lamp = world.get(world.findByUuid(testUuid(3)).?).?;
    try expectPlacedAt(at(5, 2.5, 0), fixture.renderer.transform(.{ .light = lamp.instance.light.? }));
    // A child placed in the world keeps its place relative to its parent from then on.
    world.place(world.findByUuid(testUuid(2)).?, at(5, 4, 0));
    const local = world.get(world.findByUuid(testUuid(2)).?).?.local.position;
    try std.testing.expectEqual(math.Vec3f{ .x = 0, .y = 4, .z = 0 }, local);
}

test "a removal takes what is under it and their drawables, and a second removal is nothing" {
    var scene = try makeYard();
    defer scene.deinit();
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    var world: World3D = try .init(std.testing.allocator, fixture.manager.assets(), &fixture.renderer, null, &scene);
    defer world.deinit();

    const sign = world.get(world.findByUuid(testUuid(2)).?).?.instance.mesh.?;
    const lamp = world.get(world.findByUuid(testUuid(3)).?).?.instance.light.?;
    const crate = world.findByUuid(testUuid(1)).?;
    try std.testing.expect(world.remove(crate));
    try std.testing.expectEqual(null, world.findByUuid(testUuid(2)));
    try std.testing.expectEqual(null, fixture.renderer.transform(.{ .mesh = sign }));
    try std.testing.expectEqual(null, fixture.renderer.transform(.{ .light = lamp }));
    try std.testing.expect(!world.remove(crate));
    // The camera's entity, not under it, stays.
    try std.testing.expect(world.findByUuid(testUuid(4)) != null);
}

test "a world's drawables go with it, and another's in the same renderer stay" {
    var scene = try makeYard();
    defer scene.deinit();
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    var kept: World3D = try .init(std.testing.allocator, fixture.manager.assets(), &fixture.renderer, null, &scene);
    defer kept.deinit();
    var gone: World3D = try .init(std.testing.allocator, fixture.manager.assets(), &fixture.renderer, null, &scene);
    const theirs = gone.get(gone.findByUuid(testUuid(1)).?).?.instance.mesh.?;
    gone.deinit();
    try std.testing.expectEqual(null, fixture.renderer.transform(.{ .mesh = theirs }));
    try expectPlacedAt(at(1, 0, 0), fixture.meshAt(&kept, testUuid(1)));
}

test "a 2D scene's file is refused by name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const testing_root = asset_manager.testing;
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var manager: GpuManager = try .init(std.testing.allocator, std.testing.io, backend.gpuContext(), null, try testing_root.makeArtifactRoot(arena.allocator(), &tmp));
    defer manager.deinit();
    var renderer: Renderer3D = try .init(std.testing.allocator, backend.gpuContext(), .{});
    defer renderer.deinit();
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    try std.testing.expectError(error.SceneOfAnotherKind, World3D.load(std.testing.allocator, manager.assets(), &renderer, null, testing_root.demo));
}

// The pipeline's fixture cube baked as a collision mesh: a unit cube at (2, 1, 0) by its nodes.
const cube_shape: asset.CollisionMeshHandle = .fromInt(0x6f2b7c1d_58e4_4a9b_9c3d_2e7f1a0b4c85);

/// A yard with physics: a floor of the cube's collision mesh, a kinematic platform moving along x with
/// a crate on it as its child, a walker standing on the floor, and gravity of its own.
fn makePhysicalYard() !Scene3D {
    var scene: Scene3D = .init(std.testing.allocator);
    errdefer scene.deinit();
    try scene.put(testUuid(1), .{ .tag = try .fromText("block"), .transform = at(0, 0, 0), .body = .{ .collider = .{ .shape = .{ .mesh = .{ .mesh = cube_shape } } } } });
    try scene.put(testUuid(2), .{ .tag = try .fromText("platform"), .transform = at(10, 0, 0), .body = .{ .collider = .{ .shape = .{ .box = .{ .size = .{ .x = 2, .y = 0.2, .z = 2 } } } }, .kind = .kinematic } });
    try scene.put(testUuid(3), .{ .tag = try .fromText("rider"), .transform = at(0, 1, 0), .parent = testUuid(2), .mesh = .{ .mesh = cube } });
    // On top of the block, whose top is at y = 1.5: a capsule 1.6 tall, its middle 0.8 up.
    try scene.put(testUuid(4), .{ .tag = try .fromText("walker"), .transform = at(2, 2.3, 0), .body = .{ .collider = .{ .shape = .{ .capsule = .{ .radius = 0.3, .half_height = 0.5 } } }, .kind = .kinematic } });
    scene.settings.gravity = .{ .x = 0, .y = -20, .z = 0 };
    return scene;
}

test "a world's bodies move in its simulation: a platform carries its child, a walker slides on a collision mesh" {
    var scene = try makePhysicalYard();
    defer scene.deinit();
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    var world: World3D = try .init(std.testing.allocator, fixture.manager.assets(), &fixture.renderer, null, &scene);
    defer world.deinit();
    try std.testing.expectEqual(@as(f32, -20), world.physics.gravity.y);

    // The platform given a speed: a step moves it, and the rider and its mesh with it.
    const platform = world.findByUuid(testUuid(2)).?;
    world.physics.get(world.get(platform).?.instance.body.?).?.velocity = .{ .x = 1, .y = 0, .z = 0 };
    for (0..30) |_| try world.update(1.0 / 60.0);
    try std.testing.expectApproxEqAbs(@as(f32, 10.5), world.get(platform).?.transform.position.x, 1e-4);
    try expectPlacedAt(at(10.5, 1, 0), fixture.meshAt(&world, testUuid(3)));

    // The walker pressed down onto the block's top: it stands there, placed where its body went.
    const walker = world.findByUuid(testUuid(4)).?;
    var slide: World3D.Physics.Slide = undefined;
    for (0..10) |_| slide = try world.moveAndSlide(walker, .{ .x = 0.5, .y = -5, .z = 0 }, 1.0 / 60.0, .{});
    try std.testing.expect(slide.on_floor);
    const stood = world.get(walker).?.transform.position;
    try std.testing.expectApproxEqAbs(@as(f32, 2.3), stood.y, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 2 + 0.5 * 10.0 / 60.0), stood.x, 1e-4);

    // The physics drawn for the frame: lines in the renderer, from every collider — the block's twelve
    // triangles alone are 36.
    try world.drawDebug(.{}, 1.5);
    try std.testing.expect(fixture.renderer.lines_pass.lines.items.len > 36);

    // An entity with no body cannot be slid; a removed one is gone.
    try std.testing.expectError(error.EntityWithoutBody, world.moveAndSlide(world.findByUuid(testUuid(3)).?, .{ .x = 1, .y = 0, .z = 0 }, 1.0 / 60.0, .{}));
    _ = world.remove(walker);
    try std.testing.expectError(error.EntityHandleStale, world.moveAndSlide(walker, .{ .x = 1, .y = 0, .z = 0 }, 1.0 / 60.0, .{}));
    try std.testing.expectEqual(@as(u32, 2), world.physics.count());
}

test "a dynamic body falls onto a collision mesh, its entity and mesh with it, and stays where it lands when its parent moves" {
    var scene = try makePhysicalYard();
    defer scene.deinit();
    // A crate under the platform, a unit cube four up over the block — from 1.5 to 2.5 along x, its top
    // at 1.5 — falling; the walker standing there taken away.
    _ = scene.destroy(testUuid(4));
    try scene.put(testUuid(5), .{
        .tag = try .fromText("crate"),
        .transform = at(-8, 4, 0),
        .parent = testUuid(2),
        .mesh = .{ .mesh = cube },
        .body = .{ .collider = .{ .shape = .{ .box = .{ .size = .{ .x = 1, .y = 1, .z = 1 } } } }, .kind = .dynamic },
    });
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    var world: World3D = try .init(std.testing.allocator, fixture.manager.assets(), &fixture.renderer, null, &scene);
    defer world.deinit();
    const crate = world.findByUuid(testUuid(5)).?;
    try std.testing.expectEqual(@as(f32, 4), world.get(crate).?.transform.position.y);

    // Two seconds: on the block's top, its middle half a unit above it, its mesh drawn there.
    for (0..120) |_| try world.update(1.0 / 60.0);
    const landed = world.get(crate).?.transform;
    try std.testing.expectApproxEqAbs(@as(f32, 2), landed.position.y, 2 * world.physics.slop);
    try std.testing.expectApproxEqAbs(@as(f32, 2), landed.position.x, 5e-3);
    try expectPlacedAt(landed, fixture.meshAt(&world, testUuid(5)));

    // Its parent moved: the crate is physics', so it stays, only its place relative to the platform
    // changing.
    world.place(world.findByUuid(testUuid(2)).?, at(15, 0, 0));
    try std.testing.expectEqual(landed.position, world.get(crate).?.transform.position);
    try std.testing.expectApproxEqAbs(landed.position.x - 15, world.get(crate).?.local.position.x, 1e-4);
    try world.update(1.0 / 60.0);
    try std.testing.expectApproxEqAbs(landed.position.x, world.get(crate).?.transform.position.x, 1e-3);
}

test "a scene's sources play where their entities are, move and stop with them, and are ignored with no audio" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var mixer: Mixer = try .init(std.testing.allocator, .{});
    defer mixer.deinit();
    const audio = mixer.audio();
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var manager: GpuManager = try .init(std.testing.allocator, std.testing.io, backend.gpuContext(), audio, try asset_manager.testing.makeArtifactRoot(arena.allocator(), &tmp));
    defer manager.deinit();
    var renderer: Renderer3D = try .init(std.testing.allocator, backend.gpuContext(), .{});
    defer renderer.deinit();
    const chirp = asset_manager.testing.chirp;

    // A mill at (0, 0, 5) turned a quarter about +y, its wheel 1 along the mill's +x: in the world, 1
    // along -z from the mill.
    var scene: Scene3D = .init(std.testing.allocator);
    defer scene.deinit();
    const turned = math.Quat.fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, std.math.pi / 2.0);
    try scene.put(testUuid(1), .{ .tag = try .fromText("mill"), .transform = .{ .position = .{ .x = 0, .y = 0, .z = 5 }, .rotation = turned } });
    try scene.put(testUuid(2), .{ .tag = try .fromText("wheel"), .parent = testUuid(1), .transform = at(1, 0, 0), .source = .{ .sound = chirp, .looping = true } });
    var world: World3D = try .init(std.testing.allocator, manager.assets(), &renderer, audio, &scene);
    defer world.deinit();
    const sources = &world.sources.?;

    const wheel_id = world.findByUuid(testUuid(2)).?;
    const wheel = world.get(wheel_id).?.instance.source.?;
    const heard = sources.position(wheel).?;
    // Where the hierarchy puts it, which is where its entity is.
    try std.testing.expectEqual(world.get(wheel_id).?.transform.position, heard);
    try std.testing.expectApproxEqAbs(@as(f32, 0), heard.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 4), heard.z, 1e-5);
    const voice = sources.voice(wheel).?;
    try std.testing.expect(audio.isPlaying(voice));

    // The mill moved up carries the wheel with it.
    const mill = world.findByUuid(testUuid(1)).?;
    world.place(mill, .{ .position = .{ .x = 0, .y = 3, .z = 5 }, .rotation = turned });
    try std.testing.expectApproxEqAbs(@as(f32, 3), sources.position(wheel).?.y, 1e-5);
    // And the frame hands the move over: to the right of the listener at the origin, facing +z, then
    // across it to its left.
    world.place(mill, .{ .position = .{ .x = 5, .y = 0, .z = 5 }, .rotation = turned });
    try renderAt(&world, 1);
    var out: [512 * Mixer.channels]f32 = undefined;
    mixer.render(&out);
    try std.testing.expect(out[out.len - 1] > out[out.len - 2] + 0.01);
    world.place(mill, .{ .position = .{ .x = -5, .y = 0, .z = 5 }, .rotation = turned });
    try renderAt(&world, 1);
    mixer.render(&out);
    try std.testing.expect(out[out.len - 2] > out[out.len - 1] + 0.01);
    // The mill removed takes the wheel, its voice stopped.
    try std.testing.expect(world.remove(mill));
    try std.testing.expect(!audio.isPlaying(voice));

    // With no audio, a source is no instance.
    var silent: World3D = try .init(std.testing.allocator, manager.assets(), &renderer, null, &scene);
    defer silent.deinit();
    try std.testing.expectEqual(null, silent.sources);
    try std.testing.expectEqual(null, silent.get(silent.findByUuid(testUuid(2)).?).?.instance.source);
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
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    var manager: GpuManager = try .init(std.testing.allocator, std.testing.io, backend.gpuContext(), audio, try testing_root.makeArtifactRoot(arena.allocator(), &tmp));
    defer manager.deinit();
    var renderer: Renderer3D = try .init(std.testing.allocator, backend.gpuContext(), .{});
    defer renderer.deinit();
    var scene: Scene3D = .init(std.testing.allocator);
    defer scene.deinit();
    try scene.put(testUuid(1), .{ .tag = try .fromText("brook"), .transform = at(0, 0, 3), .source = .{ .sound = testing_root.chirp, .looping = true } });
    var world: World3D = try .init(std.testing.allocator, manager.assets(), &renderer, audio, &scene);
    defer world.deinit();
    const brook = world.get(world.findByUuid(testUuid(1)).?).?.instance.source.?;
    const before = world.sources.?.voice(brook).?;

    try testing_root.rebuildArtifactRoot(arena.allocator(), &tmp, "next", testing_root.scene_bytes, testing_root.tilemap_bytes);
    try testing_root.writeSound(arena.allocator(), &tmp, "next/sounds", "chirp", 2, 8000, &testing_root.chirp_stereo_samples);
    _ = try manager.reloadChanged();
    try std.testing.expect(!audio.isPlaying(before));
    try world.update(1.0 / 60.0);
    try std.testing.expect(audio.isPlaying(world.sources.?.voice(brook).?));
}
