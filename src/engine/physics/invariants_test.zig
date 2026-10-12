//! Randomized scenes checked against rules that must always hold.
//!
//! The hand-written tests in `dynamics_test.zig` pin cases someone thought of. These are for the ones
//! nobody did: each seed builds a small level — a tiled floor, walls, a few static blocks, a pile of
//! crates and balls — sets a random sub-step count, and drives a kinematic player through it with
//! random input, the way a game would, then lets it settle. After **every** frame:
//!
//! 1. nothing is NaN or infinite;
//! 2. no dynamic body has gone through the floor or out through a wall;
//! 3. no overlap involving a dynamic body is deeper than a quarter of a unit (an impact may compress
//!    briefly; anything deeper is on its way through something);
//! 4. once the scene has settled, overlaps are back to resting depth.
//!
//! And per seed: the run replayed gives a bit-identical final state.
//!
//! A failure prints the seed and the frame. Everything is seeded, so `runScenario(seed)` replays it
//! exactly; it takes nothing but the seed, which is the shape a fuzzer's input can drive later.

const std = @import("std");
const math = @import("math");
const physics = @import("physics.zig");

const TestWorld = physics.World(u32);
const Vec2f = math.Vec2f;
const dt: f32 = 1.0 / 60.0;

const frames = 300;
/// The last this-many frames have no input, so the scene can settle before rule 4 applies.
const settle_frames = 90;
/// Rule 4 is checked over the final frames only, once anything that was thrown has landed.
const settled_check_frames = 30;

const floor_left: f32 = -6;
const floor_right: f32 = 24;

fn box(x: f32, y: f32, half_x: f32, half_y: f32, kind: physics.Kind) TestWorld.Body {
    return .{
        .collider = .{ .shape = .{ .box = .{ .half_extents = .{ .x = half_x, .y = half_y } } } },
        .position = .{ .x = x, .y = y },
        .kind = kind,
        .user = 0,
    };
}

fn circle(x: f32, y: f32, radius: f32, kind: physics.Kind) TestWorld.Body {
    return .{
        .collider = .{ .shape = .{ .circle = .{ .radius = radius } } },
        .position = .{ .x = x, .y = y },
        .kind = kind,
        .user = 0,
    };
}

/// How far below a body's centre its lowest point is: what "through the floor" is measured against.
fn halfHeight(collider: physics.Collider) f32 {
    return switch (collider.shape) {
        .circle => |c| c.radius,
        .box => |b| b.half_extents.y,
    };
}

const Outcome = struct {
    /// Every dynamic body's final position and velocity, in handle order: what a replay must match.
    final: std.ArrayList([2]Vec2f) = .empty,
    substeps: u32,
};

fn runScenario(seed: u64, outcome: *Outcome) !void {
    var prng: std.Random.DefaultPrng = .init(seed);
    const random = prng.random();

    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();
    world.gravity = .{ .x = 0, .y = -30 };
    world.substeps = 1 + random.uintLessThan(u32, 8);
    outcome.substeps = world.substeps;

    // The level: tiles with tops at y = 0, a wall at each end, and a few static ledges above where
    // anything spawns (crates start below y = 8), for what is thrown up to land on.
    var x = floor_left;
    while (x <= floor_right) : (x += 1) _ = try world.add(box(x, -0.5, 0.5, 0.5, .static));
    _ = try world.add(box(floor_left - 1, 5, 0.5, 5.5, .static));
    _ = try world.add(box(floor_right + 1, 5, 0.5, 5.5, .static));
    for (0..random.uintLessThan(usize, 4)) |_| {
        _ = try world.add(box(@round(random.float(f32) * 24 - 4), 11 + @round(random.float(f32) * 2), 0.5 + @round(random.float(f32) * 2), 0.5, .static));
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
            box(cx, cy, 0.25 + random.float(f32) * 0.25, 0.25 + random.float(f32) * 0.25, .dynamic);
        body.collider.restitution = if (random.boolean()) 0 else random.float(f32) * 0.6;
        body.collider.friction = random.float(f32);
        _ = try world.add(body);
    }

    const player = try world.add(circle(floor_left + 1.5, 0.375, 0.375, .kinematic));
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
        const slide = try world.moveAndSlide(player, velocity, dt, .{});
        velocity = slide.velocity;
        on_floor = slide.on_floor;
        _ = try world.step(dt);

        try checkFrame(&world, seed, frame, frame >= frames - settled_check_frames);
    }

    var it = world.bodies.constIterator();
    while (it.next()) |entry| {
        if (entry.entity.kind != .dynamic) continue;
        try outcome.final.append(std.testing.allocator, .{ entry.entity.position, entry.entity.velocity });
    }
}

fn checkFrame(world: *TestWorld, seed: u64, frame: usize, settled: bool) !void {
    errdefer std.debug.print("physics invariant broken: seed {}, frame {}, {} substeps\n", .{ seed, frame, world.substeps });

    var it = world.bodies.constIterator();
    while (it.next()) |entry| {
        const body = entry.entity;
        // 1. Finite.
        if (!std.math.isFinite(body.position.x) or !std.math.isFinite(body.position.y) or
            !std.math.isFinite(body.velocity.x) or !std.math.isFinite(body.velocity.y)) return error.NonFiniteBody;
        if (body.kind != .dynamic) continue;
        // 2. Not through the floor (lowest point at most a quarter unit below its top) and not out
        //    past a wall.
        if (body.position.y - halfHeight(body.collider) < -0.25) return error.ThroughTheFloor;
        if (body.position.x < floor_left - 1 or body.position.x > floor_right + 1) return error.ThroughAWall;
    }

    // 3 and 4: true overlaps only, and only those with a dynamic body and no kinematic one — a body
    // the player is shoving into a wall may legitimately overlap the player.
    for (try world.findContacts()) |contact| {
        const a = world.get(contact.a).?;
        const b = world.get(contact.b).?;
        if (a.kind != .dynamic and b.kind != .dynamic) continue;
        if (a.kind == .kinematic or b.kind == .kinematic) continue;
        if (a.sensor or b.sensor) continue;
        if (contact.depth > 0.25) {
            printPair(contact, a.*, b.*);
            return error.DeepOverlap;
        }
        // Settled: about resting depth. The bound loosens at one sub-step, the knob's coarse end,
        // where a stack is known to compress (see "more substeps hold a tall stack better").
        const resting: f32 = if (world.substeps >= 4) 4 * world.slop else 0.1;
        if (settled and contact.depth > resting) {
            std.debug.print("settled overlap deeper than {d:.4}\n", .{resting});
            printPair(contact, a.*, b.*);
            return error.NotSettled;
        }
    }
}

fn printPair(contact: TestWorld.Contact, a: TestWorld.Body, b: TestWorld.Body) void {
    std.debug.print("  depth {d:.4}, normal ({d:.3}, {d:.3})\n", .{ contact.depth, contact.normal.x, contact.normal.y });
    for ([_]TestWorld.Body{ a, b }) |body| {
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
        try std.testing.expectEqual(want[0], got[0]);
        try std.testing.expectEqual(want[1], got[1]);
    }
}

test "random scenes keep every physics invariant, seeds 0..31" {
    for (0..32) |seed| try expectScenario(seed);
}

test "random scenes keep every physics invariant, seeds 1000..1031" {
    for (1000..1032) |seed| try expectScenario(seed);
}
