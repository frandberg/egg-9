//! Randomized scenes checked against rules that must always hold.
//!
//! The hand-written tests in `dynamics_test.zig` pin cases someone thought of. These are for the ones
//! nobody did: each seed builds a small level — a tiled floor, walls, a few static blocks, a pile of
//! crates and balls — sets a random sub-step count, and drives a kinematic player through it with
//! random input, the way a game would, then lets it settle. After **every** frame:
//!
//! 1. nothing is NaN or infinite — positions, velocities, angles and spins;
//! 2. no dynamic body has gone through the floor — its lowest point, however it is turned — or out
//!    through a wall;
//! 3. no overlap involving a dynamic body is deeper than a quarter of a unit (an impact may compress
//!    briefly; anything deeper is on its way through something);
//! 4. once the scene has settled, overlaps are back to resting depth.
//!
//! And per seed: the run replayed gives a bit-identical final state.
//!
//! A failure prints the seed and the frame. Everything is seeded, so `runScenario(seed)` replays it
//! exactly; the seed is its only input, which is the shape a fuzzer's input can drive.

const std = @import("std");
const math = @import("math");
const physics2d = @import("physics2d.zig");

const TestSimulation = @import("fixtures.zig").TestSimulation;
const Vec2f = math.Vec2f;
const dt: f32 = 1.0 / 60.0;

const frames = 300;
/// The last this-many frames have no input, so the scene can settle before rule 4 applies.
const settle_frames = 90;
/// Rule 4 is checked over the final frames only, once anything that was thrown has landed.
const settled_check_frames = 30;

const floor_left: f32 = -6;
const floor_right: f32 = 24;

const fixtures = @import("fixtures.zig");
const box = fixtures.box;
const circle = fixtures.circle;

/// A dynamic body's state at the end of a run: what a replay must match, bit for bit.
const Final = struct {
    position: Vec2f,
    velocity: Vec2f,
    rotation: f32,
    angular_velocity: f32,
};

const Outcome = struct {
    /// Every dynamic body's final state, in handle order.
    final: std.ArrayList(Final) = .empty,
    substeps: u32,
};

fn runScenario(seed: u64, outcome: *Outcome) !void {
    var prng: std.Random.DefaultPrng = .init(seed);
    const random = prng.random();

    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    simulation.gravity = .{ .x = 0, .y = -30 };
    simulation.substeps = 1 + random.uintLessThan(u32, 8);
    outcome.substeps = simulation.substeps;

    // The level: tiles with tops at y = 0, a wall at each end, and a few static ledges above where
    // anything spawns (crates start below y = 8), for what is thrown up to land on.
    var x = floor_left;
    while (x <= floor_right) : (x += 1) _ = try simulation.add(box(x, -0.5, 1, 1, .static));
    _ = try simulation.add(box(floor_left - 1, 5, 1, 11, .static));
    _ = try simulation.add(box(floor_right + 1, 5, 1, 11, .static));
    for (0..random.uintLessThan(usize, 4)) |_| {
        _ = try simulation.add(box(@round(random.float(f32) * 24 - 4), 11 + @round(random.float(f32) * 2), 1 + 2 * @round(random.float(f32) * 2), 1, .static));
    }

    // Crates and balls on a grid of slots, so none starts inside another: columns 1.2 apart for bodies
    // at most 1 wide, and each row its own 4-high band with a body's random height inside it.
    var slot: usize = 0;
    const count = 6 + random.uintLessThan(usize, 14);
    for (0..count) |_| {
        const column: f32 = @floatFromInt(slot % 20);
        const row: f32 = @floatFromInt(slot / 20);
        slot += 1 + random.uintLessThan(usize, 2);
        const cx = floor_left + 2 + column * 1.2;
        const cy = 0.6 + row * 4 + random.float(f32) * 2.5;
        var body = if (random.uintLessThan(u8, 3) == 0)
            circle(cx, cy, 0.2 + random.float(f32) * 0.3, .dynamic)
        else
            box(cx, cy, 0.5 + random.float(f32) * 0.5, 0.5 + random.float(f32) * 0.5, .dynamic);
        body.collider.restitution = if (random.boolean()) 0 else random.float(f32) * 0.6;
        body.collider.friction = random.float(f32);
        _ = try simulation.add(body);
    }

    const player = try simulation.add(circle(floor_left + 1.5, 0.375, 0.375, .kinematic));
    var velocity = Vec2f{ .x = 0, .y = 0 };
    var on_floor = false;
    var direction: f32 = 0;

    for (0..frames) |frame| {
        const settling = frame >= frames - settle_frames;
        // New input every 20 frames: left, right or nothing, and sometimes a jump.
        if (frame % 20 == 0) direction = if (settling) 0 else @as(f32, @floatFromInt(random.uintLessThan(u8, 3))) - 1;
        const jump = !settling and on_floor and random.uintLessThan(u8, 30) == 0;

        velocity.x += std.math.clamp(direction * 6 - velocity.x, -60 * dt, 60 * dt);
        if (jump) velocity.y = 13;
        velocity.y = @max(velocity.y - 30 * dt, -20);
        const slide = try simulation.moveAndSlide(player, velocity, dt, .{});
        velocity = slide.velocity;
        on_floor = slide.on_floor;
        _ = try simulation.step(dt);

        try checkFrame(&simulation, seed, frame, frame >= frames - settled_check_frames);
    }

    var it = simulation.bodies.constIterator();
    while (it.next()) |entry| {
        if (entry.value.kind != .dynamic) continue;
        try outcome.final.append(std.testing.allocator, .{ .position = entry.value.position, .velocity = entry.value.velocity, .rotation = entry.value.rotation, .angular_velocity = entry.value.angular_velocity });
    }
}

fn checkFrame(simulation: *TestSimulation, seed: u64, frame: usize, settled: bool) !void {
    errdefer std.debug.print("physics invariant broken: seed {}, frame {}, {} substeps\n", .{ seed, frame, simulation.substeps });

    var it = simulation.bodies.constIterator();
    while (it.next()) |entry| {
        const body = entry.value;
        // 1. Finite.
        if (!std.math.isFinite(body.position.x) or !std.math.isFinite(body.position.y) or
            !std.math.isFinite(body.velocity.x) or !std.math.isFinite(body.velocity.y) or
            !std.math.isFinite(body.rotation) or !std.math.isFinite(body.angular_velocity)) return error.NonFiniteBody;
        if (body.kind != .dynamic) continue;
        // 2. Not through the floor (its lowest point, as turned, at most a quarter unit below its top)
        //    and not out past a wall.
        if (body.placed().bounds().min.y < -0.25) return error.ThroughTheFloor;
        if (body.position.x < floor_left - 1 or body.position.x > floor_right + 1) return error.ThroughAWall;
    }

    // 3 and 4: true overlaps only, and only those with a dynamic body and no kinematic one — a body
    // the player is shoving into a wall may legitimately overlap the player.
    for (try simulation.findContacts()) |contact| {
        const a = simulation.get(contact.a).?;
        const b = simulation.get(contact.b).?;
        if (a.kind != .dynamic and b.kind != .dynamic) continue;
        if (a.kind == .kinematic or b.kind == .kinematic) continue;
        if (a.sensor or b.sensor) continue;
        if (contact.depth > 0.25) {
            printPair(contact, a.*, b.*);
            return error.DeepOverlap;
        }
        // Settled: about resting depth. The bound loosens below four sub-steps, the knob's coarse end,
        // where a stack compresses (see "more substeps hold a tall stack better").
        const resting: f32 = if (simulation.substeps >= 4) 4 * simulation.slop else 0.1;
        if (settled and contact.depth > resting) {
            std.debug.print("settled overlap deeper than {d:.4}\n", .{resting});
            printPair(contact, a.*, b.*);
            return error.NotSettled;
        }
    }
}

fn printPair(contact: TestSimulation.Contact, a: TestSimulation.Body, b: TestSimulation.Body) void {
    std.debug.print("  depth {d:.4}, normal ({d:.3}, {d:.3})\n", .{ contact.depth, contact.normal.x, contact.normal.y });
    for ([_]TestSimulation.Body{ a, b }) |body| {
        std.debug.print("  {t} {any} at ({d:.3}, {d:.3}) moving ({d:.3}, {d:.3})\n", .{ body.kind, body.collider.shape, body.position.x, body.position.y, body.velocity.x, body.velocity.y });
    }
}

fn expectScenario(seed: u64) !void {
    var first: Outcome = .{ .substeps = 0 };
    defer first.final.deinit(std.testing.allocator);
    try runScenario(seed, &first);

    // 5. The same seed again: bit-identical.
    var replay: Outcome = .{ .substeps = 0 };
    defer replay.final.deinit(std.testing.allocator);
    try runScenario(seed, &replay);
    try std.testing.expectEqual(first.final.items.len, replay.final.items.len);
    for (first.final.items, replay.final.items) |want, got| {
        try std.testing.expectEqual(want, got);
    }
}

test "random scenes keep every physics invariant, seeds 0..31" {
    for (0..32) |seed| try expectScenario(seed);
}

test "random scenes keep every physics invariant, seeds 1000..1031" {
    for (1000..1032) |seed| try expectScenario(seed);
}
