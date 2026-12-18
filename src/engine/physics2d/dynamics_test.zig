//! Dynamics and kinematics through `Simulation`'s public API: integration, resolution, one-way bodies,
//! sensors, the phase split, `moveAndSlide`, and determinism. Expected values are derived in the
//! comments beside them, not read off a run.

const std = @import("std");
const math = @import("math");
const physics2d = @import("physics2d.zig");

const TestSimulation = @import("fixtures.zig").TestSimulation;
const Vec2f = math.Vec2f;
const dt: f32 = 1.0 / 60.0;

const fixtures = @import("fixtures.zig");
const box = fixtures.box;
const circle = fixtures.circle;

fn stepFor(simulation: *TestSimulation, steps: usize) !void {
    for (0..steps) |_| _ = try simulation.step(dt);
}

/// A 20-wide static floor whose top is at y = 0.
fn addFloor(simulation: *TestSimulation) !physics2d.BodyHandle {
    return simulation.add(box(0, -0.5, 20, 1, .static));
}

test "free fall follows semi-implicit Euler exactly" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    const ball = try simulation.add(circle(0, 100, 0.5, .dynamic));

    // Sixty steps of four sub-steps: n = 240 updates of v += g·h; p += v·h with h = 1/240, so
    // v = n·g·h and the fall is g·h²·n(n+1)/2 = 9.8/57600·28920 = 4.9204 — a little past ½gt² = 4.9,
    // the scheme's known first-order lead, and four times closer to it than one sub-step's 4.9817.
    try std.testing.expectEqual(@as(u32, 4), simulation.substeps);
    try stepFor(&simulation, 60);
    const body = simulation.get(ball).?;
    try std.testing.expectApproxEqAbs(@as(f32, -9.8), body.velocity.y, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 100 - 4.92042), body.position.y, 1e-3);
    try std.testing.expectEqual(@as(f32, 0), body.position.x);
}

test "gravity scale and damping shape the motion" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    var floating = circle(0, 0, 0.5, .dynamic);
    floating.gravity_scale = 0;
    floating.velocity = .{ .x = 2, .y = 0 };
    floating.linear_damping = 1;
    const handle = try simulation.add(floating);

    // No gravity: y stays put. Damping 1: each of the 240 sub-steps (60 steps of 4) multiplies v by
    // 1/(1 + 1/240), so v = 2·(240/241)^240 = 0.7373 — approaching 2·e⁻¹ = 0.7358 as sub-steps grow.
    try stepFor(&simulation, 60);
    const body = simulation.get(handle).?;
    try std.testing.expectEqual(@as(f32, 0), body.position.y);
    try std.testing.expectApproxEqAbs(@as(f32, 2) * std.math.pow(f32, 240.0 / 241.0, 240), body.velocity.x, 1e-4);
}

test "a box dropped on the floor comes to rest on it and stays" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    _ = try addFloor(&simulation);
    const crate = try simulation.add(box(0, 3, 1, 1, .dynamic));

    try stepFor(&simulation, 180);
    // Resting: its bottom (y - 0.5) on the floor top, within the slop the solver leaves.
    const settled = simulation.get(crate).?.position.y;
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), settled, 2 * simulation.slop);
    try std.testing.expectApproxEqAbs(@as(f32, 0), simulation.get(crate).?.velocity.y, 0.2);

    // And stays: another two seconds moves it by less than the slop.
    try stepFor(&simulation, 120);
    try std.testing.expectApproxEqAbs(settled, simulation.get(crate).?.position.y, simulation.slop);
}

test "a stack of three settles without sinking" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    _ = try addFloor(&simulation);
    var crates: [3]physics2d.BodyHandle = undefined;
    for (&crates, 0..) |*c, i| c.* = try simulation.add(box(0, 0.5 + @as(f32, @floatFromInt(i)) * 1.05, 1, 1, .dynamic));

    try stepFor(&simulation, 300);
    // Centers at 0.5, 1.5, 2.5: each crate's slop compounds, so allow one slop per level.
    for (crates, 0..) |c, i| {
        const expected = 0.5 + @as(f32, @floatFromInt(i));
        try std.testing.expectApproxEqAbs(expected, simulation.get(c).?.position.y, @as(f32, @floatFromInt(i + 1)) * 2 * simulation.slop);
        try std.testing.expectApproxEqAbs(@as(f32, 0), simulation.get(c).?.position.x, 1e-4);
    }
}

test "restitution 1 bounces back up near the drop height, 0 does not bounce" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    _ = try addFloor(&simulation);
    var bouncy = circle(-3, 2.5, 0.5, .dynamic);
    bouncy.collider.restitution = 1;
    const ball = try simulation.add(bouncy);
    const dead = try simulation.add(circle(3, 2.5, 0.5, .dynamic));

    // Dropped from 2 above the floor contact. Track the highest point after the first bounce.
    var bounced = false;
    var peak: f32 = 0;
    var dead_peak: f32 = 0;
    for (0..240) |_| {
        _ = try simulation.step(dt);
        const b = simulation.get(ball).?;
        if (b.velocity.y > 0) bounced = true;
        if (bounced) peak = @max(peak, b.position.y);
        if (bounced) dead_peak = @max(dead_peak, simulation.get(dead).?.position.y);
    }
    try std.testing.expect(bounced);
    // Discrete steps lose a little to the penetration the contact starts at; within 10%.
    try std.testing.expectApproxEqAbs(@as(f32, 2.5), peak, 0.2);
    // The dead ball never rises past its resting height.
    try std.testing.expect(dead_peak < 0.5 + 0.05);
}

test "friction stops a sliding box; without it the box keeps going" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    const floor_handle = try addFloor(&simulation);
    var rough = box(-5, 0.5, 1, 1, .dynamic);
    rough.velocity = .{ .x = 3, .y = 0 };
    const sliding = try simulation.add(rough);
    var slick = box(-5, 3, 1, 1, .dynamic);
    slick.velocity = .{ .x = 3, .y = 0 };
    slick.collider.friction = 0;
    // On a frictionless shelf of its own, so the two boxes cannot meet.
    var shelf = box(0, 2, 20, 1, .static);
    shelf.collider.friction = 0;
    _ = try simulation.add(shelf);
    const gliding = try simulation.add(slick);
    _ = floor_handle;

    // μ = 0.6 decelerates at μg = 5.88: 3 m/s stops in about 0.51 s, after ~0.77 m.
    try stepFor(&simulation, 60);
    try std.testing.expectApproxEqAbs(@as(f32, 0), simulation.get(sliding).?.velocity.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, -5 + 0.765), simulation.get(sliding).?.position.x, 0.1);
    // μ = 0 on both sides: still 3 m/s.
    try std.testing.expectApproxEqAbs(@as(f32, 3), simulation.get(gliding).?.velocity.x, 1e-3);
}

test "equal masses exchange velocities head on; a heavy body barely notices a light one" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    simulation.gravity = .{ .x = 0, .y = 0 };
    var left = circle(-1, 0, 0.5, .dynamic);
    left.velocity = .{ .x = 2, .y = 0 };
    left.collider.restitution = 1;
    var right = circle(1, 0, 0.5, .dynamic);
    right.collider.restitution = 1;
    const l = try simulation.add(left);
    const r = try simulation.add(right);
    try stepFor(&simulation, 60);
    // Elastic, equal masses: the mover stops and the struck ball leaves at its speed.
    try std.testing.expectApproxEqAbs(@as(f32, 0), simulation.get(l).?.velocity.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 2), simulation.get(r).?.velocity.x, 1e-3);

    var heavy_simulation = TestSimulation.init(std.testing.allocator);
    defer heavy_simulation.deinit();
    heavy_simulation.gravity = .{ .x = 0, .y = 0 };
    var light = circle(-1, 0, 0.5, .dynamic);
    light.velocity = .{ .x = 2, .y = 0 };
    var heavy = circle(1, 0, 0.5, .dynamic);
    heavy.collider.density = 1000;
    _ = try heavy_simulation.add(light);
    const h = try heavy_simulation.add(heavy);
    try stepFor(&heavy_simulation, 60);
    // Inelastic: both end at the common velocity 2·m/(m + 1000m) = 0.002.
    try std.testing.expectApproxEqAbs(@as(f32, 2.0 / 1001.0), heavy_simulation.get(h).?.velocity.x, 1e-4);
}

test "a static body never moves; a kinematic one moves by its velocity alone, whatever pushes on it" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    const ground = try simulation.add(box(0, 0, 4, 1, .static));
    var mover = box(0, 0.8, 1, 1, .kinematic);
    mover.velocity = .{ .x = 1, .y = 0 };
    const kinematic = try simulation.add(mover);
    // Overlapping both, dynamic, so the solver has every reason to push.
    _ = try simulation.add(box(0, 0.6, 1, 1, .dynamic));
    try stepFor(&simulation, 30);
    try std.testing.expectEqual(Vec2f{ .x = 0, .y = 0 }, simulation.get(ground).?.position);
    // Half a second at 1 unit/s along x, and not pushed up or down by the crate under gravity.
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), simulation.get(kinematic).?.position.x, 1e-4);
    try std.testing.expectEqual(@as(f32, 0.8), simulation.get(kinematic).?.position.y);
}

test "moveAndSlide leaves the mover's velocity at zero, so the step neither moves it again nor drives what it landed on" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    _ = try addFloor(&simulation);
    const crate = try simulation.add(box(0, 0.5, 1, 1, .dynamic));
    const player = try simulation.add(circle(0, 1.6, 0.375, .kinematic));
    // Falling fast onto the crate: one frame's move lands it.
    _ = try simulation.moveAndSlide(player, .{ .x = 0, .y = -15 }, dt, .{});
    try std.testing.expectEqual(Vec2f{ .x = 0, .y = 0 }, simulation.get(player).?.velocity);
    const landed = simulation.get(player).?.position.y;
    _ = try simulation.step(dt);
    try std.testing.expectEqual(landed, simulation.get(player).?.position.y);
    // The crate was not driven into the floor by a player the solver thought was still falling.
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), simulation.get(crate).?.position.y, 2 * simulation.slop);
}

test "a sensor reports its contact and resolves nothing" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    var coin = circle(0, 0, 0.5, .static);
    coin.sensor = true;
    coin.user = 7;
    _ = try simulation.add(coin);
    var falling = circle(0, 0.6, 0.5, .dynamic);
    falling.gravity_scale = 0;
    falling.user = 1;
    const ball = try simulation.add(falling);

    const contacts = try simulation.step(dt);
    try std.testing.expectEqual(@as(usize, 1), contacts.len);
    try std.testing.expectEqual([2]u32{ 7, 1 }, contacts[0].users);
    // Not pushed out: still overlapping at its start.
    try std.testing.expectEqual(@as(f32, 0.6), simulation.get(ball).?.position.y);
}

test "a contact the app disables between the phases is not resolved" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    _ = try addFloor(&simulation);
    var crate = box(0, 0.4, 1, 1, .dynamic);
    crate.gravity_scale = 0;
    const handle = try simulation.add(crate);

    // Default path pushes it out of the 0.1 overlap...
    var copy = try simulation.predictContacts(dt);
    try std.testing.expectEqual(@as(usize, 1), copy.len);
    // ...but the caller says no.
    copy[0].enabled = false;
    try simulation.solve(copy, dt);
    try std.testing.expectEqual(@as(f32, 0.4), simulation.get(handle).?.position.y);

    copy = try simulation.predictContacts(dt);
    try simulation.solve(copy, dt);
    try std.testing.expect(simulation.get(handle).?.position.y > 0.4);
}

test "a one-way platform is landed on from above and passed through from below" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    var platform = box(0, 0, 4, 0.2, .static);
    platform.one_way = true;
    _ = try simulation.add(platform);

    const landing = try simulation.add(box(-1, 2, 0.5, 0.5, .dynamic));
    var rising = box(1, -1, 0.5, 0.5, .dynamic);
    rising.velocity = .{ .x = 0, .y = 8 };
    const jumper = try simulation.add(rising);

    // The jumper rises through (8 m/s up, apex 3.27 above its start) and comes back down on top;
    // the lander falls onto it. Both rest with their bottoms on the top face at y = 0.1.
    try stepFor(&simulation, 60);
    try stepFor(&simulation, 180);
    try std.testing.expectApproxEqAbs(@as(f32, 0.35), simulation.get(landing).?.position.y, 2 * simulation.slop);
    try std.testing.expectApproxEqAbs(@as(f32, 0.35), simulation.get(jumper).?.position.y, 2 * simulation.slop);
}

test "a body inside a one-way platform is not snapped up onto it" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    var platform = box(0, 0, 4, 1, .static);
    platform.one_way = true;
    _ = try simulation.add(platform);
    // Halfway through, at the top of a jump: depth 0.5, which no single step's fall explains.
    var inside = box(0, 0.25, 0.5, 0.5, .dynamic);
    inside.velocity = .{ .x = 0, .y = 0 };
    const handle = try simulation.add(inside);
    const contacts = try simulation.step(dt);
    try std.testing.expect(!contacts[0].enabled);
    try std.testing.expect(simulation.get(handle).?.position.y < 0.25);
}

test "moveAndSlide stops at a wall and keeps the motion along it" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    _ = try simulation.add(box(2, 0, 1, 10, .static)); // a wall whose face is at x = 1.5
    const player = try simulation.add(circle(0, 0, 0.5, .kinematic));

    // Diagonal into the wall: x stops at the face, y carries on.
    var slide = try simulation.moveAndSlide(player, .{ .x = 3, .y = 1 }, 1, .{});
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), simulation.get(player).?.position.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 1), simulation.get(player).?.position.y, 1e-3);
    try std.testing.expect(slide.on_wall and !slide.on_floor);
    try std.testing.expectApproxEqAbs(@as(f32, 0), slide.velocity.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 1), slide.velocity.y, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, -1), slide.hits[0].normal.x, 1e-4);

    // Moving away is not blocked.
    slide = try simulation.moveAndSlide(player, .{ .x = -1, .y = 0 }, 1, .{});
    try std.testing.expect(!slide.on_wall);
    try std.testing.expectApproxEqAbs(@as(f32, 0), simulation.get(player).?.position.x, 1e-3);
}

test "moveAndSlide reports the floor only when standing on one" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    _ = try addFloor(&simulation);
    const player = try simulation.add(box(0, 0.5, 0.8, 1, .kinematic));

    // Gravity-like motion into the floor: blocked, on the floor, vertical velocity removed.
    var slide = try simulation.moveAndSlide(player, .{ .x = 1, .y = -5 }, dt, .{});
    try std.testing.expect(slide.on_floor and !slide.on_wall);
    try std.testing.expectApproxEqAbs(@as(f32, 0), slide.velocity.y, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 1), slide.velocity.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), simulation.get(player).?.position.y, 1e-3);

    // In the air: nothing.
    slide = try simulation.moveAndSlide(player, .{ .x = 0, .y = 60 }, dt, .{});
    try std.testing.expect(!slide.on_floor and !slide.on_wall and !slide.on_ceiling);
}

test "moveAndSlide does not tunnel through a thin wall at speed" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    _ = try simulation.add(box(5, 0, 0.1, 10, .static)); // 0.1 thick
    const player = try simulation.add(circle(0, 0, 0.25, .kinematic));
    // 100 units in one call: without sub-steps the body lands at x = 100, far past the wall.
    _ = try simulation.moveAndSlide(player, .{ .x = 100, .y = 0 }, 1, .{});
    try std.testing.expectApproxEqAbs(@as(f32, 5 - 0.05 - 0.25), simulation.get(player).?.position.x, 1e-3);
}

test "moveAndSlide pushes a dynamic crate from the side by velocity, and the step moves it" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    _ = try addFloor(&simulation);
    const player = try simulation.add(box(0, 0.5, 1, 1, .kinematic));
    const crate = try simulation.add(box(1.2, 0.5, 1, 1, .dynamic));

    // Walking into it: blocked at its face like a wall, and the crate is handed the walking speed.
    const slide = try simulation.moveAndSlide(player, .{ .x = 3, .y = 0 }, 0.1, .{});
    try std.testing.expect(slide.on_wall);
    try std.testing.expectApproxEqAbs(@as(f32, 0.2), simulation.get(player).?.position.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 3), simulation.get(crate).?.velocity.x, 1e-3);
    // Not moved by position — that is the step's job, where its ground contact gets a say.
    try std.testing.expectEqual(@as(f32, 1.2), simulation.get(crate).?.position.x);
    _ = try simulation.step(dt);
    try std.testing.expect(simulation.get(crate).?.position.x > 1.2);
}

/// One frame of a platformer as a game runs it: the game's gravity into `moveAndSlide`, then
/// the simulation's step.
fn playerFrame(simulation: *TestSimulation, player: physics2d.BodyHandle, velocity: *Vec2f) !TestSimulation.Slide {
    velocity.y -= 9.8 * dt;
    const slide = try simulation.moveAndSlide(player, velocity.*, dt, .{});
    velocity.* = slide.velocity;
    _ = try simulation.step(dt);
    return slide;
}

test "a player landing off-center on a crate stands on it without moving it" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    _ = try addFloor(&simulation);
    const crate = try simulation.add(box(0, 0.5, 1, 1, .dynamic));
    // Dropped 0.3 off-center: the landing normal tilts. Fails if that shoves the crate sideways, or
    // if standing on it drives it into the floor.
    const player = try simulation.add(circle(0.3, 3, 0.375, .kinematic));
    var velocity = Vec2f{ .x = 0, .y = 0 };
    var slide: TestSimulation.Slide = undefined;
    for (0..180) |_| slide = try playerFrame(&simulation, player, &velocity);

    try std.testing.expect(slide.on_floor);
    try std.testing.expectApproxEqAbs(@as(f32, 0), simulation.get(crate).?.position.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), simulation.get(crate).?.position.y, 2 * simulation.slop);
    // Crate top at 1, plus the radius.
    try std.testing.expectApproxEqAbs(@as(f32, 1.375), simulation.get(player).?.position.y, 2 * simulation.slop);
}

test "a hard landing across several crates does not push them through the floor" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    _ = try addFloor(&simulation);
    var crates: [3]physics2d.BodyHandle = undefined;
    for (&crates, 0..) |*c, i| c.* = try simulation.add(box(@as(f32, @floatFromInt(i)) - 1, 0.5, 1, 1, .dynamic));
    // A wide player arriving fast across the seam between the first two.
    const player = try simulation.add(box(-0.5, 4, 1.2, 0.8, .kinematic));
    var velocity = Vec2f{ .x = 0, .y = -15 };
    for (0..240) |_| _ = try playerFrame(&simulation, player, &velocity);

    for (crates, 0..) |c, i| {
        try std.testing.expectApproxEqAbs(@as(f32, 0.5), simulation.get(c).?.position.y, 2 * simulation.slop);
        try std.testing.expectApproxEqAbs(@as(f32, @floatFromInt(i)) - 1, simulation.get(c).?.position.x, 1e-3);
    }
}

test "moveAndSlide lands on a one-way platform from above, rises through it, and can drop through" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    var platform = box(0, 0, 4, 0.2, .static);
    platform.one_way = true;
    _ = try simulation.add(platform);
    const player = try simulation.add(box(0, -1, 0.5, 0.5, .kinematic));

    // Up through it from below.
    var slide = try simulation.moveAndSlide(player, .{ .x = 0, .y = 2 }, 1, .{});
    try std.testing.expect(!slide.on_ceiling);
    try std.testing.expectApproxEqAbs(@as(f32, 1), simulation.get(player).?.position.y, 1e-3);
    // Back down onto it.
    slide = try simulation.moveAndSlide(player, .{ .x = 0, .y = -2 }, 1, .{});
    try std.testing.expect(slide.on_floor);
    try std.testing.expectApproxEqAbs(@as(f32, 0.35), simulation.get(player).?.position.y, 1e-3);
    // And through it on request.
    slide = try simulation.moveAndSlide(player, .{ .x = 0, .y = -1 }, 1, .{ .pass_one_way = true });
    try std.testing.expect(!slide.on_floor);
    try std.testing.expectApproxEqAbs(@as(f32, -0.65), simulation.get(player).?.position.y, 1e-3);
}

test "moveAndSlide refuses a dynamic body" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    const crate = try simulation.add(box(0, 0, 1, 1, .dynamic));
    try std.testing.expectError(error.BodyNotKinematic, simulation.moveAndSlide(crate, .{ .x = 1, .y = 0 }, 1, .{}));
}

test "an AABB query finds the bodies whose bounds overlap it" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    const inside = try simulation.add(circle(0, 0, 0.5, .static));
    _ = try simulation.add(circle(5, 0, 0.5, .static));
    var hits: std.ArrayList(physics2d.BodyHandle) = .empty;
    defer hits.deinit(std.testing.allocator);
    try simulation.queryAabb(std.testing.allocator, .{ .min = .{ .x = 0.4, .y = -1 }, .max = .{ .x = 2, .y = 1 } }, .{}, &hits);
    try std.testing.expectEqual(@as(usize, 1), hits.items.len);
    try std.testing.expect(hits.items[0].eql(inside));
}

test "the same simulation stepped the same way gives bit-identical results" {
    var worlds: [2]TestSimulation = .{ .init(std.testing.allocator), .init(std.testing.allocator) };
    defer for (&worlds) |*w| w.deinit();
    for (&worlds) |*w| {
        _ = try addFloor(w);
        var prng: std.Random.DefaultPrng = .init(0xd1ce);
        const random = prng.random();
        for (0..40) |_| {
            var body = if (random.boolean())
                circle(random.float(f32) * 8 - 4, 1 + random.float(f32) * 10, 0.2 + random.float(f32) * 0.3, .dynamic)
            else
                box(random.float(f32) * 8 - 4, 1 + random.float(f32) * 10, 0.4 + random.float(f32) * 0.6, 0.4 + random.float(f32) * 0.6, .dynamic);
            body.collider.restitution = random.float(f32) * 0.5;
            _ = try w.add(body);
        }
    }
    try stepFor(&worlds[0], 300);
    try stepFor(&worlds[1], 300);
    var a = worlds[0].bodies.constIterator();
    var b = worlds[1].bodies.constIterator();
    while (a.next()) |ea| {
        const eb = b.next().?;
        try std.testing.expectEqual(ea.value.position, eb.value.position);
        try std.testing.expectEqual(ea.value.velocity, eb.value.velocity);
    }
}

test "a contact never pulls: a body leaving a surface keeps its speed" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    simulation.gravity = .{ .x = 0, .y = 0 };
    _ = try addFloor(&simulation);
    // Still slightly inside the floor, but already moving away from it. A solver that let the
    // normal impulse go negative would drag it back to zero normal speed.
    var leaving = circle(0, 0.45, 0.5, .dynamic);
    // Slow enough that one step moves it only 1/60 up, to 0.4667 — still inside the floor, so the
    // contact is solved throughout the step.
    leaving.velocity = .{ .x = 0, .y = 1 };
    const ball = try simulation.add(leaving);
    try std.testing.expectEqual(@as(usize, 1), (try simulation.step(dt)).len);
    try std.testing.expectApproxEqAbs(@as(f32, 1), simulation.get(ball).?.velocity.y, 1e-4);
}

test "crates dropped side by side and stacked stay on the floor" {
    // The solver on its own, no player: four touching crates dropped together, and a stack of three
    // beside them. Fails if resting crates sink with nothing pressing on them.
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    _ = try addFloor(&simulation);
    var row: [4]physics2d.BodyHandle = undefined;
    for (&row, 0..) |*c, i| c.* = try simulation.add(box(@as(f32, @floatFromInt(i)) - 4, 2, 1, 1, .dynamic));
    var stack: [3]physics2d.BodyHandle = undefined;
    for (&stack, 0..) |*c, i| c.* = try simulation.add(box(3, 0.5 + @as(f32, @floatFromInt(i)) * 1.05, 1, 1, .dynamic));

    try stepFor(&simulation, 600);
    for (row, 0..) |c, i| {
        const body = simulation.get(c).?;
        try std.testing.expectApproxEqAbs(@as(f32, 0.5), body.position.y, 2 * simulation.slop);
        try std.testing.expectApproxEqAbs(@as(f32, @floatFromInt(i)) - 4, body.position.x, 1e-3);
    }
    for (stack, 0..) |c, i| {
        const body = simulation.get(c).?;
        try std.testing.expectApproxEqAbs(0.5 + @as(f32, @floatFromInt(i)), body.position.y, @as(f32, @floatFromInt(i + 1)) * 2 * simulation.slop);
        try std.testing.expectApproxEqAbs(@as(f32, 3), body.position.x, 1e-3);
    }
}

test "a crate squeezed between a moving kinematic body and a wall stays out of the wall" {
    // Static wins: two infinite masses disagree about the crate, and there is no right answer — but
    // the crate must never be pushed through the static one. The wall is added first so that, in
    // handle order, its contact with the crate comes *before* the kinematic one.
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    simulation.gravity = .{ .x = 0, .y = 0 };
    _ = try simulation.add(box(2, 0, 1, 10, .static)); // face at x = 1.5
    const crate = try simulation.add(box(1, 0, 1, 1, .dynamic)); // touching it
    var pusher = box(-0.1, 0, 1, 1, .kinematic);
    pusher.velocity = .{ .x = 3, .y = 0 };
    const kinematic = try simulation.add(pusher);

    // A moving platform's way of moving: a velocity, which the step applies — 3 units a second, well
    // past where the crate could go.
    _ = kinematic;
    for (0..60) |frame| {
        _ = frame;
        _ = try simulation.step(dt);
        const body = simulation.get(crate).?;
        // Pinned or squeezed out backwards, but never into the wall: its right face stays at the
        // wall's face from the first step of the squeeze, since the touch before it is a speculative
        // contact and the wall answers at once. Without static winning, the face walks through the
        // wall and out the far side.
        try std.testing.expect(body.position.x + 0.5 <= 1.5 + 2 * simulation.slop);
        // And while pinned it does not report moving into the wall: the wall's contact is solved
        // last, so its velocity answer is the final one.
        if (body.position.x > 0.9) try std.testing.expect(body.velocity.x <= 1e-3);
    }
}

test "a push reaches the end of a touching chain in the same step" {
    // Three crates in a row, touching. Push the first: within ONE step the last must move too. Touching
    // is not an overlap, so this needs the chain constrained before anything has moved into anything.
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    simulation.gravity = .{ .x = 0, .y = 0 };
    var crates: [3]physics2d.BodyHandle = undefined;
    for (&crates, 0..) |*c, i| c.* = try simulation.add(box(@floatFromInt(i), 0, 1, 1, .dynamic));
    simulation.get(crates[0]).?.velocity = .{ .x = 3, .y = 0 };
    _ = try simulation.step(dt);
    for (crates) |c| try std.testing.expect(simulation.get(c).?.velocity.x > 0.5);
}

test "a fast dynamic ball does not tunnel through a thin wall" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    simulation.gravity = .{ .x = 0, .y = 0 };
    _ = try simulation.add(box(2, 0, 0.1, 4, .static)); // 0.1 thick, face at 1.95
    var fast = circle(0, 0, 0.1, .dynamic);
    // A unit per step at 60 Hz: ten times the wall's thickness plus the ball's diameter.
    fast.velocity = .{ .x = 60, .y = 0 };
    const ball = try simulation.add(fast);
    try stepFor(&simulation, 60);
    try std.testing.expect(simulation.get(ball).?.position.x < 1.95);
}

/// A tiled floor of separate 1x1 static boxes, tops at y = 0, from x = -5 to 30.
fn addTiledFloor(simulation: *TestSimulation) !void {
    for (0..36) |i| _ = try simulation.add(box(@as(f32, @floatFromInt(i)) - 5, -0.5, 1, 1, .static));
}

/// A platformer's player, holding right: run speed 6, ground acceleration 60, gravity 30.
fn runRight(simulation: *TestSimulation, player: physics2d.BodyHandle, velocity: *Vec2f) !void {
    velocity.x = velocity.x + std.math.clamp(6 - velocity.x, -60 * dt, 60 * dt);
    velocity.y -= 30 * dt;
    const slide = try simulation.moveAndSlide(player, velocity.*, dt, .{});
    velocity.* = slide.velocity;
    _ = try simulation.step(dt);
}

test "pushing two and three crates along tiled ground moves them every time" {
    for ([_]usize{ 2, 3 }) |count| for (0..10) |trial| {
        var simulation = TestSimulation.init(std.testing.allocator);
        defer simulation.deinit();
        simulation.gravity = .{ .x = 0, .y = -30 };
        try addTiledFloor(&simulation);
        // Each trial starts the row a different distance away, so the player arrives at a different
        // speed and phase against the tile seams.
        const start = 2 + @as(f32, @floatFromInt(trial)) * 0.137;
        var crates: [3]physics2d.BodyHandle = undefined;
        for (crates[0..count], 0..) |*c, i| c.* = try simulation.add(box(start + @as(f32, @floatFromInt(i)), 0.5, 1, 1, .dynamic));
        const player = try simulation.add(circle(0, 0.375, 0.375, .kinematic));
        var velocity = Vec2f{ .x = 0, .y = 0 };
        for (0..120) |_| try runRight(&simulation, player, &velocity);
        // Two seconds of holding right: the row must have been pushed a good way, not stuck.
        for (crates[0..count], 0..) |c, i| {
            const moved = simulation.get(c).?.position.x - (start + @as(f32, @floatFromInt(i)));
            std.testing.expect(moved > 2) catch |err| {
                std.debug.print("{} crates, trial {}: crate {} moved only {d:.3}\n", .{ count, trial, i, moved });
                return err;
            };
        }
    };
}

test "a crate sliding across tile seams does not snag on them" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    simulation.gravity = .{ .x = 0, .y = -30 };
    try addTiledFloor(&simulation);
    var sliding = box(0, 0.5, 1, 1, .dynamic);
    sliding.collider.friction = 0;
    sliding.velocity = .{ .x = 3, .y = 0 };
    const crate = try simulation.add(sliding);
    // Frictionless at 3 units/s for two seconds: 6 units, across six seams. A snag on a tile's side
    // face would stop it dead.
    try stepFor(&simulation, 120);
    try std.testing.expectApproxEqAbs(@as(f32, 6), simulation.get(crate).?.position.x, 0.05);
    try std.testing.expectApproxEqAbs(@as(f32, 3), simulation.get(crate).?.velocity.x, 0.01);
}

/// The deepest any crate in a settled ten-high stack sits into the one below, at `substeps`.
fn tallStackPenetration(substeps: u32) !f32 {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    simulation.substeps = substeps;
    _ = try addFloor(&simulation);
    var crates: [10]physics2d.BodyHandle = undefined;
    for (&crates, 0..) |*c, i| c.* = try simulation.add(box(0, 0.5 + @as(f32, @floatFromInt(i)) * 1.01, 1, 1, .dynamic));
    try stepFor(&simulation, 240);
    var deepest: f32 = 0;
    var below: f32 = 0; // the floor's top
    for (crates) |c| {
        const y = simulation.get(c).?.position.y;
        deepest = @max(deepest, below - (y - 0.5));
        below = y + 0.5;
    }
    return deepest;
}

test "more substeps hold a tall stack better" {
    // The deepest crate sits about 0.12 into the one below at one sub-step, 0.008 at four (the
    // default), 0.005 at eight, and the stack stands straight at each: a face's two points are solved
    // together (the block solver), or the first of them always has its say first and the stack leans
    // that way until it falls. One sub-step is squishy but still standing — less than half a crate, so
    // nothing passes its neighbor's center and falls through.
    const coarse = try tallStackPenetration(1);
    const fine = try tallStackPenetration(8);
    try std.testing.expect(fine < coarse);
    try std.testing.expect(fine < 2 * 0.005);
    try std.testing.expect(coarse < 0.5);
    // At the default four, three slops at most. Warm starting is what holds it there: without it each
    // sub-step's solve starts from zero instead of from the last one's answer, and the stack sinks
    // about 0.020, past this bound.
    try std.testing.expect(try tallStackPenetration(4) < 3 * 0.005);
}

test "results are bit-identical between runs at one and at eight substeps" {
    for ([_]u32{ 1, 8 }) |substeps| {
        var worlds: [2]TestSimulation = .{ .init(std.testing.allocator), .init(std.testing.allocator) };
        defer for (&worlds) |*w| w.deinit();
        for (&worlds) |*w| {
            w.substeps = substeps;
            try addTiledFloor(w);
            var prng: std.Random.DefaultPrng = .init(0x5eed + substeps);
            const random = prng.random();
            for (0..30) |_| _ = try w.add(box(random.float(f32) * 20 - 5, 1 + random.float(f32) * 8, 0.6, 0.6, .dynamic));
        }
        try stepFor(&worlds[0], 200);
        try stepFor(&worlds[1], 200);
        var a = worlds[0].bodies.constIterator();
        var b = worlds[1].bodies.constIterator();
        while (a.next()) |ea| {
            const eb = b.next().?;
            try std.testing.expectEqual(ea.value.position, eb.value.position);
            try std.testing.expectEqual(ea.value.velocity, eb.value.velocity);
        }
    }
}

test "an impulse off a body's center turns it by its lever over its inertia, and moves it by its mass" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    // A 2x1 box at density 1: mass 2, inertia 2·(2² + 1²)/12 = 5/6.
    const plank = try simulation.add(box(0, 0, 2, 1, .dynamic));
    // Up by 3 at its right end, 1 from the center: a lever of 1·3 = 3, so a spin of 3 / (5/6) = 3.6,
    // counterclockwise; and 3 / 2 = 1.5 up.
    simulation.applyLinearImpulse(plank, .{ .x = 0, .y = 3 }, .{ .x = 1, .y = 0 });
    try std.testing.expectApproxEqAbs(@as(f32, 3.6), simulation.get(plank).?.angular_velocity, 1e-5);
    try std.testing.expectEqual(Vec2f{ .x = 0, .y = 1.5 }, simulation.get(plank).?.velocity);
    // At its center, it only moves; an angular impulse only turns.
    simulation.applyLinearImpulse(plank, .{ .x = 2, .y = 0 }, null);
    simulation.applyAngularImpulse(plank, -5.0 / 6.0);
    try std.testing.expectApproxEqAbs(@as(f32, 2.6), simulation.get(plank).?.angular_velocity, 1e-5);
    try std.testing.expectEqual(Vec2f{ .x = 1, .y = 1.5 }, simulation.get(plank).?.velocity);
}

test "a force pushes and turns through one step, then is spent" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    simulation.gravity = .{ .x = 0, .y = 0 };
    simulation.substeps = 1;
    // The 2x1 plank again: mass 2, inertia 5/6. 12 right at its top-center, half a unit up: a lever of
    // 0.5·12 the wrong way round, a torque of −6, plus 1 more counterclockwise — −5 in all.
    const plank = try simulation.add(box(0, 0, 2, 1, .dynamic));
    simulation.applyForce(plank, .{ .x = 12, .y = 0 }, .{ .x = 0, .y = 0.5 });
    simulation.applyTorque(plank, 1);
    _ = try simulation.step(0.5);
    // Over half a second: 12/2·0.5 = 3 right, and −5/(5/6)·0.5 = −3 rad/s.
    try std.testing.expectApproxEqAbs(@as(f32, 3), simulation.get(plank).?.velocity.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, -3), simulation.get(plank).?.angular_velocity, 1e-5);
    // Spent: the next step adds nothing.
    _ = try simulation.step(0.5);
    try std.testing.expectApproxEqAbs(@as(f32, 3), simulation.get(plank).?.velocity.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, -3), simulation.get(plank).?.angular_velocity, 1e-5);
}

test "an offset collider turns about its own center, carrying the body's position round it" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    simulation.gravity = .{ .x = 0, .y = 0 };
    // The collider one unit right of the body: its center of mass is at (1, 0), and it spins there.
    var body = circle(0, 0, 0.5, .dynamic);
    body.collider.offset = .{ .x = 1, .y = 0 };
    body.angular_velocity = 1;
    const spinning = try simulation.add(body);
    _ = try simulation.step(0.5);
    // Half a radian about (1, 0): the body's own position, a unit behind its collider, swings round.
    const turned = simulation.get(spinning).?;
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), turned.rotation, 1e-6);
    try std.testing.expectApproxEqAbs(1 - @cos(@as(f32, 0.5)), turned.position.x, 1e-5);
    try std.testing.expectApproxEqAbs(-@sin(@as(f32, 0.5)), turned.position.y, 1e-5);
}

test "a box dropped on its corner tips onto a face and comes to rest flat, whichever side of the pair it is" {
    // Added before the floor, the crate is the contact's first body; after, its second — each side's
    // turn is the solver's to give.
    for ([_]bool{ false, true }) |crate_first| {
        var simulation = TestSimulation.init(std.testing.allocator);
        defer simulation.deinit();
        var tilted = box(0, 2, 1, 1, .dynamic);
        tilted.rotation = 0.3;
        const crate = if (crate_first) try simulation.add(tilted) else undefined;
        _ = try addFloor(&simulation);
        const dropped = if (crate_first) crate else try simulation.add(tilted);
        try stepFor(&simulation, 240);
        // Flat: turned by a whole number of quarter turns, so sin(2θ) is zero; resting on a face, its
        // center half a unit up; still.
        const settled = simulation.get(dropped).?;
        try std.testing.expectApproxEqAbs(@as(f32, 0), @sin(2 * settled.rotation), 0.01);
        try std.testing.expectApproxEqAbs(@as(f32, 0.5), settled.position.y, 2 * simulation.slop);
        try std.testing.expectApproxEqAbs(@as(f32, 0), settled.angular_velocity, 0.01);
    }
}

test "a fixed-rotation body never turns, landing on its corner and staying there" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    _ = try addFloor(&simulation);
    var tilted = box(0, 2, 1, 1, .dynamic);
    tilted.rotation = 0.3;
    tilted.fixed_rotation = true;
    const crate = try simulation.add(tilted);
    simulation.applyAngularImpulse(crate, 10);
    simulation.applyTorque(crate, 10);
    try stepFor(&simulation, 240);
    const settled = simulation.get(crate).?;
    try std.testing.expectEqual(@as(f32, 0.3), settled.rotation);
    try std.testing.expectEqual(@as(f32, 0), settled.angular_velocity);
    // On its corner: its lowest point at the floor's top, within the slop.
    try std.testing.expectApproxEqAbs(@as(f32, 0), settled.placed().bounds().min.y, 2 * simulation.slop);
}

test "a ball rolls down a slope without slipping, at two thirds the frictionless acceleration" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    // A slope rising to the right at 0.3 rad; a radius-0.5 ball resting on it at its middle.
    const angle: f32 = 0.3;
    const up = Vec2f{ .x = -@sin(angle), .y = @cos(angle) };
    var slope = box(0, 0, 20, 1, .static);
    slope.rotation = angle;
    _ = try simulation.add(slope);
    const ball = try simulation.add(circle(up.x, up.y, 0.5, .dynamic));
    try stepFor(&simulation, 60);
    // A rolling disc's inertia is m·r²/2, so it accelerates down the slope at g·sin θ / (1 + 1/2):
    // 9.8·sin 0.3 / 1.5 = 1.93 per second, over one second.
    const rolled = simulation.get(ball).?;
    const speed = math.Vector.length(rolled.velocity);
    try std.testing.expectApproxEqAbs(@as(f32, 9.8) * @sin(angle) / 1.5, speed, 0.05);
    // Rolling, not slipping: its spin carries its surface at its speed — counterclockwise, rolling left.
    try std.testing.expectApproxEqAbs(speed, rolled.angular_velocity * 0.5, 0.02);
}

test "what stands on a turning platform is carried round by it" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    // A 4x1 kinematic platform turning slowly counterclockwise about its center, a crate on its middle.
    var platform = box(0, 0, 4, 1, .kinematic);
    platform.angular_velocity = 0.2;
    _ = try simulation.add(platform);
    const crate = try simulation.add(box(0, 1, 1, 1, .dynamic));
    try stepFor(&simulation, 30);
    // Face to face, friction holds the crate to the platform, so it turns with it as one: at 0.2, its
    // center a unit above the platform's moving at 0.2·1 = 0.2 to the left.
    const carried = simulation.get(crate).?;
    try std.testing.expectApproxEqAbs(@as(f32, -0.2), carried.velocity.x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 0.2), carried.angular_velocity, 0.01);
}

/// The lowest point, after one step, of a 4x0.2 bar spun at 12 rad/s with its center `height` above the
/// floor, in no gravity: its ends sweep 2·12/60 = 0.4 within the step.
fn lowestOfSpunBar(height: f32) !f32 {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    simulation.gravity = .{ .x = 0, .y = 0 };
    _ = try addFloor(&simulation);
    var spun = box(0, height, 4, 0.2, .dynamic);
    spun.angular_velocity = 12;
    const bar = try simulation.add(spun);
    _ = try simulation.step(dt);
    return simulation.get(bar).?.placed().bounds().min.y;
}

test "a bar spun while lying on the floor does not dig its end in within the step" {
    // Lying on it, its end turns 0.4 down into the floor within the step unless each sub-step's gap
    // follows the turn since detection; then it lifts off instead.
    try std.testing.expect(try lowestOfSpunBar(0.1) > -0.005);
}

test "a bar spinning just above the floor meets it within the step" {
    // 0.05 above it, the floor is reached only through the spin: a contact predicted by the bar's
    // speed alone, which is zero, is never made, and the end swings 0.35 into the floor.
    try std.testing.expect(try lowestOfSpunBar(0.15) > -0.005);
}

/// What a body dropped onto a floor does: its first three bounces' peaks — its lowest point's height
/// above the floor — and its spin as it first leaves the floor.
const Bounces = struct { peaks: [3]f32, spin: f32 };

/// A ball (`round`) or a 1x1 box of `restitution` dropped `drop` onto a floor — one static box, or a row
/// of unit tiles with a seam under it — at `gravity`, over ten seconds.
fn dropAndBounce(round: bool, restitution: f32, gravity: f32, tiled: bool, drop: f32) !Bounces {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    simulation.gravity = .{ .x = 0, .y = gravity };
    if (tiled) {
        for (0..20) |i| _ = try simulation.add(box(@as(f32, @floatFromInt(i)) - 9.5, -0.5, 1, 1, .static));
    } else _ = try addFloor(&simulation);
    // At x = 0.3, a 1x1 box lands across the seam at x = 0: on two tiles, two contacts.
    var dropped = if (round) circle(0.3, 0.5 + drop, 0.5, .dynamic) else box(0.3, 0.5 + drop, 1, 1, .dynamic);
    dropped.collider.restitution = restitution;
    const handle = try simulation.add(dropped);
    var result: Bounces = .{ .peaks = @splat(0), .spin = 0 };
    var bounce: usize = 0;
    var rising = false;
    for (0..600) |_| {
        _ = try simulation.step(dt);
        const body = simulation.get(handle).?;
        if (body.velocity.y > 0 and !rising) {
            rising = true;
            if (bounce == 0) result.spin = body.angular_velocity;
        }
        if (rising and bounce < result.peaks.len) result.peaks[bounce] = @max(result.peaks[bounce], body.position.y - 0.5);
        if (rising and body.velocity.y < 0) {
            rising = false;
            bounce += 1;
        }
    }
    return result;
}

test "a box bounces as high as a ball, to restitution squared of its drop, and leaves without a spin" {
    // Dropped 2: it lands at √(2·9.8·2) and leaves at e times that, rising e²·2 — 2 at e = 1, 0.5 at
    // e = 0.5. A face lands on two points, bounced in several passes until they agree; in one, the
    // first point's push spins it and the box rises three quarters as high.
    for ([_]f32{ 1, 0.5 }) |e| {
        const ball = try dropAndBounce(true, e, -9.8, false, 2);
        const crate = try dropAndBounce(false, e, -9.8, false, 2);
        try std.testing.expectApproxEqAbs(e * e * 2, crate.peaks[0], 0.05 * e * e * 2);
        try std.testing.expectApproxEqAbs(ball.peaks[0], crate.peaks[0], 0.01);
        try std.testing.expectApproxEqAbs(@as(f32, 0), crate.spin, 1e-3);
    }
}

test "a box landing across a tile seam bounces as high as on a flat floor, without a spin" {
    // At the platformer's gravity, 30: e = 0.8 off 2 rises 1.28. Across a seam it lands on two tiles,
    // each a contact; every point that pushed bounces, however the relax pass left its impulse, or
    // one tile's points never bounce and the box leaves spinning, a fifth as high.
    const flat = try dropAndBounce(false, 0.8, -30, false, 2);
    const seam = try dropAndBounce(false, 0.8, -30, true, 2);
    try std.testing.expectApproxEqAbs(flat.peaks[0], seam.peaks[0], 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 0), seam.spin, 1e-3);
    // Within 5% of 1.28: the speed it hit at is measured as each sub-step starts, short of one
    // sub-step's gravity — measured a whole step before the hit, it falls 9% short.
    try std.testing.expectApproxEqAbs(@as(f32, 1.28), seam.peaks[0], 0.064);
}

test "a ball at restitution 1 keeps nearly all its height, bounce after bounce" {
    // Each bounce loses what one sub-step's gravity and the landing take: about 2.5% of the height.
    const ball = try dropAndBounce(true, 1, -9.8, false, 2);
    for (ball.peaks, [_]f32{ 1.9, 1.85, 1.8 }) |peak, least| try std.testing.expect(peak > least);
}

test "a body landing slower than the restitution threshold does not bounce, and the threshold is the app's" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    _ = try addFloor(&simulation);
    // Dropped 0.01: it lands at √(2·9.8·0.01) = 0.44, under the default 0.5 — dead, at restitution 1.
    var bouncy = circle(0, 0.51, 0.5, .dynamic);
    bouncy.collider.restitution = 1;
    const ball = try simulation.add(bouncy);
    var rose = false;
    for (0..60) |_| {
        _ = try simulation.step(dt);
        if (simulation.get(ball).?.velocity.y > 0.1) rose = true;
    }
    try std.testing.expect(!rose);
    // With the threshold under that speed, the same drop bounces.
    simulation.restitution_threshold = 0.1;
    simulation.get(ball).?.position.y = 0.51;
    simulation.get(ball).?.velocity = .{ .x = 0, .y = 0 };
    for (0..60) |_| {
        _ = try simulation.step(dt);
        if (simulation.get(ball).?.velocity.y > 0.1) rose = true;
    }
    try std.testing.expect(rose);
}

test "moveAndSlide runs a circle along a hexagon's slanted edge" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    _ = try simulation.add(fixtures.hexagon(0, 0, 1, .static));
    const player = try simulation.add(circle(-2, -0.3, 0.25, .kinematic));
    // Straight right into the lower-left edge, whose outward normal is (−cos 30°, −sin 30°): what is
    // left of the motion runs along the edge, down and to the right, never into it.
    const normal = Vec2f{ .x = -@sqrt(3.0) / 2.0, .y = -0.5 };
    const slide = try simulation.moveAndSlide(player, .{ .x = 2, .y = 0 }, 1, .{});
    try std.testing.expect(slide.on_wall or slide.on_ceiling);
    try std.testing.expectApproxEqAbs(@as(f32, 0), slide.velocity.x * normal.x + slide.velocity.y * normal.y, 1e-4);
    try std.testing.expect(slide.velocity.x > 0 and slide.velocity.y < 0);
    // Where it ended, its center is at least its radius out from that edge's line, which runs through
    // the corner (−1, 0).
    const at = simulation.get(player).?.position;
    try std.testing.expect((at.x + 1) * normal.x + at.y * normal.y >= 0.25 - 1e-3);
    try std.testing.expect(at.y < -0.3);
}

test "add refuses a polygon that is not convex and counterclockwise" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    var body = fixtures.hexagon(0, 0, 1, .static);
    std.mem.reverse(Vec2f, body.collider.shape.polygon.points.slice());
    try std.testing.expectError(error.PolygonInvalid, simulation.add(body));
}
