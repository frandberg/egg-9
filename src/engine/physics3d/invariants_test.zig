//! Randomized scenes checked against rules that must always hold — 2D's suite in three dimensions.
//!
//! The hand-written tests in `dynamics_test.zig` pin cases someone thought of. These are for the ones
//! nobody did: each seed builds a small level — a floor of a collision mesh tiled into cells, its seams
//! and diagonals not edges, four walls round it — a pile of boxes, balls and capsules at random turns,
//! a random sub-step count, and drives a kinematic player through it with random input, the way a game
//! would, then lets it settle. After **every** frame:
//!
//! 1. nothing is NaN or infinite — positions, velocities, turns and spins;
//! 2. no dynamic body has gone through the floor — its lowest point, however it is turned — or out
//!    through a wall;
//! 3. no overlap between dynamic bodies, or one and the level, is deeper than a quarter of a metre;
//! 4. once the scene has settled, overlaps are back to resting depth.
//!
//! And per seed: the run replayed gives a bit-identical final state.
//!
//! A failure prints the seed and the frame. Everything is seeded, so `runScenario(seed)` replays it
//! exactly; the seed is its only input, which `zig build test --fuzz` searches (the last test). The
//! fixed seeds below are what `zig build test` runs each time: few, since each is a few hundred frames
//! of a pile in a debug build.

const std = @import("std");
const math = @import("math");
const simulation_file = @import("simulation.zig");
const fixtures = @import("fixtures.zig");

const Vec3f = math.Vec3f;
const Vector = math.Vector;
const Quat = math.Quat;
const TestSimulation = simulation_file.Simulation(u32);
const Body = TestSimulation.Body;
const dt: f32 = 1.0 / 60.0;

const frames = 300;
/// The last this-many frames have no input, so the scene can settle before rule 4 applies.
const settle_frames = 100;
/// Rule 4 is checked over the final frames only, once anything that was thrown has landed.
const settled_check_frames = 30;
/// The floor's half width: it spans −10 to 10 along x and z, its top at y = 0.
const half_width: f32 = 10;
/// Cells along each side of the floor.
const cells = 8;

/// A dynamic body's state at the end of a run: what a replay must match, bit for bit.
const Final = struct {
    position: Vec3f,
    velocity: Vec3f,
    rotation: Quat,
    angular_velocity: Vec3f,
};

const Outcome = struct {
    final: std.ArrayList(Final) = .empty,
};

/// The floor: `cells` by `cells` squares of two triangles each, at y = 0. Only its outer rim is an edge;
/// every seam and diagonal lies flat, so nothing sliding across one should catch.
fn makeFloor(arena: std.mem.Allocator) !@import("core").Assets.CollisionMesh {
    const step = 2 * half_width / cells;
    const positions = try arena.alloc([3]f32, (cells + 1) * (cells + 1));
    for (0..cells + 1) |j| for (0..cells + 1) |i| {
        positions[j * (cells + 1) + i] = .{ -half_width + @as(f32, @floatFromInt(i)) * step, 0, -half_width + @as(f32, @floatFromInt(j)) * step };
    };
    const triangles = try arena.alloc([3]u32, cells * cells * 2);
    const edges = try arena.alloc(u8, cells * cells * 2);
    for (0..cells) |j| for (0..cells) |i| {
        const corner = struct {
            fn at(x: usize, z: usize) u32 {
                return @intCast(z * (cells + 1) + x);
            }
        }.at;
        const cell = (j * cells + i) * 2;
        // Bit k is the edge from corner k to the next: the diagonal never, a side only on the rim.
        triangles[cell] = .{ corner(i, j), corner(i + 1, j + 1), corner(i, j + 1) };
        edges[cell] = @as(u8, @intFromBool(j + 1 == cells)) << 1 | @as(u8, @intFromBool(i == 0)) << 2;
        triangles[cell + 1] = .{ corner(i, j), corner(i + 1, j), corner(i + 1, j + 1) };
        edges[cell + 1] = @as(u8, @intFromBool(j == 0)) | @as(u8, @intFromBool(i + 1 == cells)) << 1;
    };
    return fixtures.loaded(arena, try fixtures.buildTree(arena, positions, triangles, edges));
}

fn runScenario(seed: u64, outcome: *Outcome) !void {
    var prng: std.Random.DefaultPrng = .init(seed);
    const random = prng.random();
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    var simulation: TestSimulation = .init(std.testing.allocator);
    defer simulation.deinit();
    simulation.substeps = 1 + random.uintLessThan(u32, 8);

    _ = try simulation.add(.{ .collider = .{ .shape = .{ .mesh = .{ .mesh = .fromInt(0x00000000_0000_4000_8000_000000000001) } } }, .position = .{ .x = 0, .y = 0, .z = 0 }, .mesh = try makeFloor(arena.allocator()), .user = 0 });
    const walls = [_][2]Vec3f{
        .{ .{ .x = half_width + 0.5, .y = 3, .z = 0 }, .{ .x = 1, .y = 6, .z = 2 * half_width + 2 } },
        .{ .{ .x = -half_width - 0.5, .y = 3, .z = 0 }, .{ .x = 1, .y = 6, .z = 2 * half_width + 2 } },
        .{ .{ .x = 0, .y = 3, .z = half_width + 0.5 }, .{ .x = 2 * half_width, .y = 6, .z = 1 } },
        .{ .{ .x = 0, .y = 3, .z = -half_width - 0.5 }, .{ .x = 2 * half_width, .y = 6, .z = 1 } },
    };
    for (walls) |wall| _ = try simulation.add(.{ .collider = .{ .shape = .{ .box = .{ .size = wall[1] } } }, .position = wall[0], .user = 0 });

    // Bodies on a grid of slots so none starts inside another: columns 2 apart for bodies reaching at
    // most 0.85 from their middle however turned, and each layer its own 2.5-high band.
    var slot: usize = 0;
    const count = 6 + random.uintLessThan(usize, 18);
    for (0..count) |_| {
        const column: f32 = @floatFromInt(slot % 8);
        const row: f32 = @floatFromInt((slot / 8) % 8);
        const layer: f32 = @floatFromInt(slot / 64);
        slot += 1 + random.uintLessThan(usize, 3);
        const at: Vec3f = .{ .x = -7 + column * 2, .y = 1 + layer * 2.5 + random.float(f32), .z = -7 + row * 2 };
        var body: Body = .{
            .collider = .{ .shape = switch (random.uintLessThan(u8, 3)) {
                0 => .{ .sphere = .{ .radius = 0.2 + random.float(f32) * 0.3 } },
                1 => .{ .capsule = .{ .radius = 0.15 + random.float(f32) * 0.2, .half_height = 0.1 + random.float(f32) * 0.4 } },
                else => .{ .box = .{ .size = .{ .x = 0.4 + random.float(f32) * 0.6, .y = 0.4 + random.float(f32) * 0.6, .z = 0.4 + random.float(f32) * 0.6 } } },
            } },
            .position = at,
            .rotation = Quat.fromAxisAngle(.{ .x = random.float(f32) - 0.5, .y = random.float(f32) - 0.5, .z = random.float(f32) - 0.5 }, random.float(f32) * std.math.tau),
            .kind = .dynamic,
            .user = 0,
        };
        body.collider.restitution = if (random.boolean()) 0 else random.float(f32) * 0.6;
        body.collider.friction = random.float(f32);
        body.collider.density = 0.5 + random.float(f32) * 2;
        _ = try simulation.add(body);
    }

    const player = try simulation.add(.{
        .collider = .{ .shape = .{ .capsule = .{ .radius = 0.3, .half_height = 0.5 } } },
        .position = .{ .x = 0, .y = 0.8, .z = -9 },
        .kind = .kinematic,
        .user = 1,
    });
    var fall: f32 = 0;
    var on_floor = false;
    var heading: Vec3f = .{ .x = 0, .y = 0, .z = 0 };

    for (0..frames) |frame| {
        const settling = frame >= frames - settle_frames;
        // New input every 20 frames: a direction along the floor, or none, and sometimes a jump.
        if (frame % 20 == 0) {
            const angle = random.float(f32) * std.math.tau;
            heading = if (settling or random.uintLessThan(u8, 4) == 0) .{ .x = 0, .y = 0, .z = 0 } else .{ .x = 5 * @cos(angle), .y = 0, .z = 5 * @sin(angle) };
        }
        if (!settling and on_floor and random.uintLessThan(u8, 30) == 0) fall = 6;
        fall = @max(fall - 9.8 * dt, -20);
        const slide = try simulation.moveAndSlide(player, .{ .x = heading.x, .y = fall, .z = heading.z }, dt, .{ .step_height = 0.3, .snap_distance = 0.2 });
        fall = slide.velocity.y;
        on_floor = slide.on_floor;
        _ = try simulation.step(dt);

        try checkFrame(&simulation, seed, frame, frame >= frames - settled_check_frames);
    }

    var it = simulation.bodies.constIterator();
    while (it.next()) |entry| {
        const body = entry.value.body;
        if (body.kind != .dynamic) continue;
        try outcome.final.append(std.testing.allocator, .{ .position = body.position, .velocity = body.velocity, .rotation = body.rotation, .angular_velocity = body.angular_velocity });
    }
}

fn isFinite(v: Vec3f) bool {
    return std.math.isFinite(v.x) and std.math.isFinite(v.y) and std.math.isFinite(v.z);
}

fn checkFrame(simulation: *TestSimulation, seed: u64, frame: usize, settled: bool) !void {
    errdefer std.debug.print("physics invariant broken: seed {}, frame {}, {} substeps\n", .{ seed, frame, simulation.substeps });

    var it = simulation.bodies.constIterator();
    while (it.next()) |entry| {
        const body = entry.value.body;
        // 1. Finite.
        const turn = body.rotation;
        if (!isFinite(body.position) or !isFinite(body.velocity) or !isFinite(body.angular_velocity) or
            !std.math.isFinite(turn.x) or !std.math.isFinite(turn.y) or !std.math.isFinite(turn.z) or !std.math.isFinite(turn.w)) return error.NonFiniteBody;
        if (body.kind != .dynamic) continue;
        // 2. Not through the floor — its lowest point, as turned, at most a quarter metre below its top —
        //    nor out past a wall.
        if (body.placed().bounds().min.y < -0.25) return error.ThroughTheFloor;
        if (@abs(body.position.x) > half_width + 1 or @abs(body.position.z) > half_width + 1) return error.ThroughAWall;
    }

    // 3 and 4: true overlaps between dynamic bodies, or one and the level — a body the player shoves
    // into a wall may overlap the player.
    for (try simulation.findContacts()) |contact| {
        const a = simulation.get(contact.a).?;
        const b = simulation.get(contact.b).?;
        if (a.kind != .dynamic and b.kind != .dynamic) continue;
        if (a.kind == .kinematic or b.kind == .kinematic) continue;
        var depth: f32 = 0;
        for (contact.points.constSlice()) |point| depth = @max(depth, point.depth);
        if (depth > 0.25) {
            printPair(contact, depth, a.*, b.*);
            return error.DeepOverlap;
        }
        // Settled: about resting depth. Looser below four sub-steps, the knob's coarse end.
        const resting: f32 = if (simulation.substeps >= 4) 4 * simulation.slop else 0.1;
        if (settled and depth > resting) {
            std.debug.print("settled overlap deeper than {d:.4}\n", .{resting});
            printPair(contact, depth, a.*, b.*);
            return error.NotSettled;
        }
    }
}

fn printPair(contact: TestSimulation.Contact, depth: f32, a: Body, b: Body) void {
    std.debug.print("  depth {d:.4}, normal ({d:.3}, {d:.3}, {d:.3})\n", .{ depth, contact.normal.x, contact.normal.y, contact.normal.z });
    for ([_]Body{ a, b }) |body| {
        std.debug.print("  {t} {any} at ({d:.3}, {d:.3}, {d:.3}) moving ({d:.3}, {d:.3}, {d:.3})\n", .{ body.kind, body.collider.shape, body.position.x, body.position.y, body.position.z, body.velocity.x, body.velocity.y, body.velocity.z });
    }
}

fn expectScenario(seed: u64) !void {
    var first: Outcome = .{};
    defer first.final.deinit(std.testing.allocator);
    try runScenario(seed, &first);

    // 5. The same seed again: bit-identical.
    var replay: Outcome = .{};
    defer replay.final.deinit(std.testing.allocator);
    try runScenario(seed, &replay);
    try std.testing.expectEqual(first.final.items.len, replay.final.items.len);
    for (first.final.items, replay.final.items) |want, got| try std.testing.expectEqual(want, got);
}

test "random scenes keep every physics invariant, seeds 0..3 and 1000..1003" {
    for (0..4) |seed| try expectScenario(seed);
    for (1000..1004) |seed| try expectScenario(seed);
}

test "a scene of any seed keeps every physics invariant" {
    try std.testing.fuzz({}, struct {
        fn run(_: void, smith: *std.testing.Smith) anyerror!void {
            try expectScenario(smith.value(u64));
        }
    }.run, .{ .corpus = &.{""} });
}
