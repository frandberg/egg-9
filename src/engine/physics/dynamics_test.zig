//! Dynamics and kinematics through `World`'s public API: integration, resolution, one-way bodies,
//! sensors, the phase split, `moveAndSlide`, and determinism. Expected values are derived in the
//! comments beside them, not read off a run.

const std = @import("std");
const math = @import("math");
const physics = @import("physics.zig");

const TestWorld = physics.World(u32);
const Vec2f = math.Vec2f;
const dt: f32 = 1.0 / 60.0;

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

fn stepFor(world: *TestWorld, steps: usize) !void {
    for (0..steps) |_| _ = try world.step(dt);
}

/// A 20-wide static floor whose top is at y = 0.
fn addFloor(world: *TestWorld) !physics.BodyHandle {
    return world.add(box(0, -0.5, 10, 0.5, .static));
}

test "free fall follows semi-implicit Euler exactly" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();
    const ball = try world.add(circle(0, 100, 0.5, .dynamic));

    // After n steps of v += g·dt; p += v·dt: v = n·g·dt and p = p0 + g·dt²·n(n+1)/2. At n = 60,
    // g = -9.8: v = -9.8, and the fall is 9.8/3600·1830 = 4.9817 — a little past ½gt² = 4.9, which is
    // the scheme's known first-order lead.
    try stepFor(&world, 60);
    const body = world.get(ball).?;
    try std.testing.expectApproxEqAbs(@as(f32, -9.8), body.velocity.y, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 100 - 4.98167), body.position.y, 1e-3);
    try std.testing.expectEqual(@as(f32, 0), body.position.x);
}

test "gravity scale and damping shape the motion" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();
    var floating = circle(0, 0, 0.5, .dynamic);
    floating.gravity_scale = 0;
    floating.velocity = .{ .x = 2, .y = 0 };
    floating.linear_damping = 1;
    const handle = try world.add(floating);

    // No gravity: y stays put. Damping 1: each step multiplies v by 1/(1 + 1/60), so after 60 steps
    // v = 2·(60/61)^60 = 0.7426.
    try stepFor(&world, 60);
    const body = world.get(handle).?;
    try std.testing.expectEqual(@as(f32, 0), body.position.y);
    try std.testing.expectApproxEqAbs(@as(f32, 2) * std.math.pow(f32, 60.0 / 61.0, 60), body.velocity.x, 1e-4);
}

test "a box dropped on the floor comes to rest on it and stays" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();
    _ = try addFloor(&world);
    const crate = try world.add(box(0, 3, 0.5, 0.5, .dynamic));

    try stepFor(&world, 180);
    // Resting: its bottom (y - 0.5) on the floor top, within the slop the solver leaves.
    const settled = world.get(crate).?.position.y;
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), settled, 2 * world.slop);
    try std.testing.expectApproxEqAbs(@as(f32, 0), world.get(crate).?.velocity.y, 0.2);

    // And stays: another two seconds moves it by less than the slop.
    try stepFor(&world, 120);
    try std.testing.expectApproxEqAbs(settled, world.get(crate).?.position.y, world.slop);
}

test "a stack of three settles without sinking" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();
    _ = try addFloor(&world);
    var crates: [3]physics.BodyHandle = undefined;
    for (&crates, 0..) |*c, i| c.* = try world.add(box(0, 0.5 + @as(f32, @floatFromInt(i)) * 1.05, 0.5, 0.5, .dynamic));

    try stepFor(&world, 300);
    // Centres at 0.5, 1.5, 2.5: each crate's slop compounds, so allow one slop per level.
    for (crates, 0..) |c, i| {
        const expected = 0.5 + @as(f32, @floatFromInt(i));
        try std.testing.expectApproxEqAbs(expected, world.get(c).?.position.y, @as(f32, @floatFromInt(i + 1)) * 2 * world.slop);
        try std.testing.expectApproxEqAbs(@as(f32, 0), world.get(c).?.position.x, 1e-4);
    }
}

test "restitution 1 bounces back up near the drop height, 0 does not bounce" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();
    _ = try addFloor(&world);
    var bouncy = circle(-3, 2.5, 0.5, .dynamic);
    bouncy.collider.restitution = 1;
    const ball = try world.add(bouncy);
    const dead = try world.add(circle(3, 2.5, 0.5, .dynamic));

    // Dropped from 2 above the floor contact. Track the highest point after the first bounce.
    var bounced = false;
    var peak: f32 = 0;
    var dead_peak: f32 = 0;
    for (0..240) |_| {
        _ = try world.step(dt);
        const b = world.get(ball).?;
        if (b.velocity.y > 0) bounced = true;
        if (bounced) peak = @max(peak, b.position.y);
        if (bounced) dead_peak = @max(dead_peak, world.get(dead).?.position.y);
    }
    try std.testing.expect(bounced);
    // Discrete steps lose a little to the penetration the contact starts at; within 10%.
    try std.testing.expectApproxEqAbs(@as(f32, 2.5), peak, 0.2);
    // The dead ball never rises past its resting height.
    try std.testing.expect(dead_peak < 0.5 + 0.05);
}

test "friction stops a sliding box; without it the box keeps going" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();
    const floor_handle = try addFloor(&world);
    var rough = box(-5, 0.5, 0.5, 0.5, .dynamic);
    rough.velocity = .{ .x = 3, .y = 0 };
    const sliding = try world.add(rough);
    var slick = box(-5, 3, 0.5, 0.5, .dynamic);
    slick.velocity = .{ .x = 3, .y = 0 };
    slick.collider.friction = 0;
    // On a frictionless shelf of its own, so the two boxes cannot meet.
    var shelf = box(0, 2, 10, 0.5, .static);
    shelf.collider.friction = 0;
    _ = try world.add(shelf);
    const gliding = try world.add(slick);
    _ = floor_handle;

    // μ = 0.6 decelerates at μg = 5.88: 3 m/s stops in about 0.51 s, after ~0.77 m.
    try stepFor(&world, 60);
    try std.testing.expectApproxEqAbs(@as(f32, 0), world.get(sliding).?.velocity.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, -5 + 0.765), world.get(sliding).?.position.x, 0.1);
    // μ = 0 on both sides: still 3 m/s.
    try std.testing.expectApproxEqAbs(@as(f32, 3), world.get(gliding).?.velocity.x, 1e-3);
}

test "equal masses exchange velocities head on; a heavy body barely notices a light one" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();
    world.gravity = .{ .x = 0, .y = 0 };
    var left = circle(-1, 0, 0.5, .dynamic);
    left.velocity = .{ .x = 2, .y = 0 };
    left.collider.restitution = 1;
    var right = circle(1, 0, 0.5, .dynamic);
    right.collider.restitution = 1;
    const l = try world.add(left);
    const r = try world.add(right);
    try stepFor(&world, 60);
    // Elastic, equal masses: the mover stops and the struck ball leaves at its speed.
    try std.testing.expectApproxEqAbs(@as(f32, 0), world.get(l).?.velocity.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 2), world.get(r).?.velocity.x, 1e-3);

    var heavy_world = TestWorld.init(std.testing.allocator);
    defer heavy_world.deinit();
    heavy_world.gravity = .{ .x = 0, .y = 0 };
    var light = circle(-1, 0, 0.5, .dynamic);
    light.velocity = .{ .x = 2, .y = 0 };
    var heavy = circle(1, 0, 0.5, .dynamic);
    heavy.collider.density = 1000;
    _ = try heavy_world.add(light);
    const h = try heavy_world.add(heavy);
    try stepFor(&heavy_world, 60);
    // Inelastic: both end at the common velocity 2·m/(m + 1000m) = 0.002.
    try std.testing.expectApproxEqAbs(@as(f32, 2.0 / 1001.0), heavy_world.get(h).?.velocity.x, 1e-4);
}

test "static and kinematic bodies are never moved by the step" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();
    const ground = try world.add(box(0, 0, 2, 0.5, .static));
    var mover = box(0, 0.8, 0.5, 0.5, .kinematic);
    mover.velocity = .{ .x = 1, .y = 0 };
    const kinematic = try world.add(mover);
    // Overlapping both, dynamic, so `resolve` has every reason to push.
    _ = try world.add(box(0, 0.6, 0.5, 0.5, .dynamic));
    try stepFor(&world, 30);
    try std.testing.expectEqual(Vec2f{ .x = 0, .y = 0 }, world.get(ground).?.position);
    // Kinematic: its velocity is what moveAndSlide last moved it at, and `integrate` does not apply it.
    try std.testing.expectEqual(Vec2f{ .x = 0, .y = 0.8 }, world.get(kinematic).?.position);
}

test "a sensor reports its contact and resolves nothing" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();
    var coin = circle(0, 0, 0.5, .static);
    coin.sensor = true;
    coin.user = 7;
    _ = try world.add(coin);
    var falling = circle(0, 0.6, 0.5, .dynamic);
    falling.gravity_scale = 0;
    falling.user = 1;
    const ball = try world.add(falling);

    const contacts = try world.step(dt);
    try std.testing.expectEqual(@as(usize, 1), contacts.len);
    try std.testing.expectEqual([2]u32{ 7, 1 }, contacts[0].users);
    // Not pushed out: still overlapping at its start.
    try std.testing.expectEqual(@as(f32, 0.6), world.get(ball).?.position.y);
}

test "a contact the game disables between the phases is not resolved" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();
    _ = try addFloor(&world);
    var crate = box(0, 0.4, 0.5, 0.5, .dynamic);
    crate.gravity_scale = 0;
    const handle = try world.add(crate);

    // Default path pushes it out of the 0.1 overlap...
    var copy = try world.findContacts();
    try std.testing.expectEqual(@as(usize, 1), copy.len);
    // ...but the game says no.
    copy[0].enabled = false;
    try world.resolve(copy, dt);
    try std.testing.expectEqual(@as(f32, 0.4), world.get(handle).?.position.y);

    copy = try world.findContacts();
    try world.resolve(copy, dt);
    try std.testing.expect(world.get(handle).?.position.y > 0.4);
}

test "a one-way platform is landed on from above and passed through from below" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();
    var platform = box(0, 0, 2, 0.1, .static);
    platform.one_way = true;
    _ = try world.add(platform);

    const landing = try world.add(box(-1, 2, 0.25, 0.25, .dynamic));
    var rising = box(1, -1, 0.25, 0.25, .dynamic);
    rising.velocity = .{ .x = 0, .y = 8 };
    const jumper = try world.add(rising);

    // The jumper rises through (8 m/s up, apex 3.27 above its start) and comes back down on top;
    // the lander falls onto it. Both rest with their bottoms on the top face at y = 0.1.
    try stepFor(&world, 60);
    try stepFor(&world, 180);
    try std.testing.expectApproxEqAbs(@as(f32, 0.35), world.get(landing).?.position.y, 2 * world.slop);
    try std.testing.expectApproxEqAbs(@as(f32, 0.35), world.get(jumper).?.position.y, 2 * world.slop);
}

test "a body inside a one-way platform is not snapped up onto it" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();
    var platform = box(0, 0, 2, 0.5, .static);
    platform.one_way = true;
    _ = try world.add(platform);
    // Halfway through, at the top of a jump: depth 0.5, which no single step's fall explains.
    var inside = box(0, 0.25, 0.25, 0.25, .dynamic);
    inside.velocity = .{ .x = 0, .y = 0 };
    const handle = try world.add(inside);
    const contacts = try world.step(dt);
    try std.testing.expect(!contacts[0].enabled);
    try std.testing.expect(world.get(handle).?.position.y < 0.25);
}

test "moveAndSlide stops at a wall and keeps the motion along it" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();
    _ = try world.add(box(2, 0, 0.5, 5, .static)); // a wall whose face is at x = 1.5
    const player = try world.add(circle(0, 0, 0.5, .kinematic));

    // Diagonal into the wall: x stops at the face, y carries on.
    var slide = try world.moveAndSlide(player, .{ .x = 3, .y = 1 }, 1, .{});
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), world.get(player).?.position.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 1), world.get(player).?.position.y, 1e-3);
    try std.testing.expect(slide.on_wall and !slide.on_floor);
    try std.testing.expectApproxEqAbs(@as(f32, 0), slide.velocity.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 1), slide.velocity.y, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, -1), slide.hits[0].normal.x, 1e-4);

    // Moving away is not blocked.
    slide = try world.moveAndSlide(player, .{ .x = -1, .y = 0 }, 1, .{});
    try std.testing.expect(!slide.on_wall);
    try std.testing.expectApproxEqAbs(@as(f32, 0), world.get(player).?.position.x, 1e-3);
}

test "moveAndSlide reports the floor only when standing on one" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();
    _ = try addFloor(&world);
    const player = try world.add(box(0, 0.5, 0.4, 0.5, .kinematic));

    // Gravity-like motion into the floor: blocked, on the floor, vertical velocity removed.
    var slide = try world.moveAndSlide(player, .{ .x = 1, .y = -5 }, dt, .{});
    try std.testing.expect(slide.on_floor and !slide.on_wall);
    try std.testing.expectApproxEqAbs(@as(f32, 0), slide.velocity.y, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 1), slide.velocity.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), world.get(player).?.position.y, 1e-3);

    // In the air: nothing.
    slide = try world.moveAndSlide(player, .{ .x = 0, .y = 60 }, dt, .{});
    try std.testing.expect(!slide.on_floor and !slide.on_wall and !slide.on_ceiling);
}

test "moveAndSlide does not tunnel through a thin wall at speed" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();
    _ = try world.add(box(5, 0, 0.05, 5, .static)); // 0.1 thick
    const player = try world.add(circle(0, 0, 0.25, .kinematic));
    // 100 units in one call: without sub-steps the body lands at x = 100, far past the wall.
    _ = try world.moveAndSlide(player, .{ .x = 100, .y = 0 }, 1, .{});
    try std.testing.expectApproxEqAbs(@as(f32, 5 - 0.05 - 0.25), world.get(player).?.position.x, 1e-3);
}

test "moveAndSlide pushes a dynamic crate from the side by velocity, and the step moves it" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();
    _ = try addFloor(&world);
    const player = try world.add(box(0, 0.5, 0.5, 0.5, .kinematic));
    const crate = try world.add(box(1.2, 0.5, 0.5, 0.5, .dynamic));

    // Walking into it: blocked at its face like a wall, and the crate is handed the walking speed.
    const slide = try world.moveAndSlide(player, .{ .x = 3, .y = 0 }, 0.1, .{});
    try std.testing.expect(slide.on_wall);
    try std.testing.expectApproxEqAbs(@as(f32, 0.2), world.get(player).?.position.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 3), world.get(crate).?.velocity.x, 1e-3);
    // Not moved by position — that is the step's job, where its ground contact gets a say.
    try std.testing.expectEqual(@as(f32, 1.2), world.get(crate).?.position.x);
    _ = try world.step(dt);
    try std.testing.expect(world.get(crate).?.position.x > 1.2);
}

/// One frame of a platformer, as the sandbox runs it: the game's gravity into `moveAndSlide`, then
/// the world's step.
fn playerFrame(world: *TestWorld, player: physics.BodyHandle, velocity: *Vec2f) !TestWorld.Slide {
    velocity.y -= 9.8 * dt;
    const slide = try world.moveAndSlide(player, velocity.*, dt, .{});
    velocity.* = slide.velocity;
    _ = try world.step(dt);
    return slide;
}

test "a player landing off-centre on a crate stands on it without moving it" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();
    _ = try addFloor(&world);
    const crate = try world.add(box(0, 0.5, 0.5, 0.5, .dynamic));
    // Dropped 0.3 off-centre: the landing normal tilts, which used to shove the crate sideways, and
    // every frame of standing used to drive it into the floor.
    const player = try world.add(circle(0.3, 3, 0.375, .kinematic));
    var velocity = Vec2f{ .x = 0, .y = 0 };
    var slide: TestWorld.Slide = undefined;
    for (0..180) |_| slide = try playerFrame(&world, player, &velocity);

    try std.testing.expect(slide.on_floor);
    try std.testing.expectApproxEqAbs(@as(f32, 0), world.get(crate).?.position.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), world.get(crate).?.position.y, 2 * world.slop);
    // Crate top at 1, plus the radius.
    try std.testing.expectApproxEqAbs(@as(f32, 1.375), world.get(player).?.position.y, 2 * world.slop);
}

test "a hard landing across several crates does not push them through the floor" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();
    _ = try addFloor(&world);
    var crates: [3]physics.BodyHandle = undefined;
    for (&crates, 0..) |*c, i| c.* = try world.add(box(@as(f32, @floatFromInt(i)) - 1, 0.5, 0.5, 0.5, .dynamic));
    // A wide player arriving fast across the seam between the first two.
    const player = try world.add(box(-0.5, 4, 0.6, 0.4, .kinematic));
    var velocity = Vec2f{ .x = 0, .y = -15 };
    for (0..240) |_| _ = try playerFrame(&world, player, &velocity);

    for (crates, 0..) |c, i| {
        try std.testing.expectApproxEqAbs(@as(f32, 0.5), world.get(c).?.position.y, 2 * world.slop);
        try std.testing.expectApproxEqAbs(@as(f32, @floatFromInt(i)) - 1, world.get(c).?.position.x, 1e-3);
    }
}

test "moveAndSlide lands on a one-way platform from above, rises through it, and can drop through" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();
    var platform = box(0, 0, 2, 0.1, .static);
    platform.one_way = true;
    _ = try world.add(platform);
    const player = try world.add(box(0, -1, 0.25, 0.25, .kinematic));

    // Up through it from below.
    var slide = try world.moveAndSlide(player, .{ .x = 0, .y = 2 }, 1, .{});
    try std.testing.expect(!slide.on_ceiling);
    try std.testing.expectApproxEqAbs(@as(f32, 1), world.get(player).?.position.y, 1e-3);
    // Back down onto it.
    slide = try world.moveAndSlide(player, .{ .x = 0, .y = -2 }, 1, .{});
    try std.testing.expect(slide.on_floor);
    try std.testing.expectApproxEqAbs(@as(f32, 0.35), world.get(player).?.position.y, 1e-3);
    // And through it on request.
    slide = try world.moveAndSlide(player, .{ .x = 0, .y = -1 }, 1, .{ .pass_one_way = true });
    try std.testing.expect(!slide.on_floor);
    try std.testing.expectApproxEqAbs(@as(f32, -0.65), world.get(player).?.position.y, 1e-3);
}

test "moveAndSlide refuses a dynamic body" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();
    const crate = try world.add(box(0, 0, 0.5, 0.5, .dynamic));
    try std.testing.expectError(error.NotKinematic, world.moveAndSlide(crate, .{ .x = 1, .y = 0 }, 1, .{}));
}

test "an AABB query finds the bodies whose bounds overlap it" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();
    const inside = try world.add(circle(0, 0, 0.5, .static));
    _ = try world.add(circle(5, 0, 0.5, .static));
    var hits: std.ArrayList(physics.BodyHandle) = .empty;
    defer hits.deinit(std.testing.allocator);
    try world.queryAabb(std.testing.allocator, .{ .min = .{ .x = 0.4, .y = -1 }, .max = .{ .x = 2, .y = 1 } }, std.math.maxInt(u32), &hits);
    try std.testing.expectEqual(@as(usize, 1), hits.items.len);
    try std.testing.expect(hits.items[0].eql(inside));
}

test "the same world stepped the same way gives bit-identical results" {
    var worlds: [2]TestWorld = .{ .init(std.testing.allocator), .init(std.testing.allocator) };
    defer for (&worlds) |*w| w.deinit();
    for (&worlds) |*w| {
        _ = try addFloor(w);
        var prng: std.Random.DefaultPrng = .init(0xd1ce);
        const random = prng.random();
        for (0..40) |_| {
            var body = if (random.boolean())
                circle(random.float(f32) * 8 - 4, 1 + random.float(f32) * 10, 0.2 + random.float(f32) * 0.3, .dynamic)
            else
                box(random.float(f32) * 8 - 4, 1 + random.float(f32) * 10, 0.2 + random.float(f32) * 0.3, 0.2 + random.float(f32) * 0.3, .dynamic);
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
        try std.testing.expectEqual(ea.entity.position, eb.entity.position);
        try std.testing.expectEqual(ea.entity.velocity, eb.entity.velocity);
    }
}

test "a contact never pulls: a body leaving a surface keeps its speed" {
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();
    world.gravity = .{ .x = 0, .y = 0 };
    _ = try addFloor(&world);
    // Still slightly inside the floor, but already moving away from it. A solver that let the
    // normal impulse go negative would drag it back to zero normal speed.
    var leaving = circle(0, 0.45, 0.5, .dynamic);
    // Slow enough to still overlap after `integrate` moves it (1/60 up, to 0.4667), so the contact
    // reaches `resolve`.
    leaving.velocity = .{ .x = 0, .y = 1 };
    const ball = try world.add(leaving);
    try std.testing.expectEqual(@as(usize, 1), (try world.step(dt)).len);
    try std.testing.expectApproxEqAbs(@as(f32, 1), world.get(ball).?.velocity.y, 1e-4);
}

test "crates dropped side by side and stacked stay on the floor" {
    // The solver on its own, no player: the baseline that says crates sinking in the sandbox came from
    // somewhere else. Four touching crates dropped together, and a stack of three beside them.
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();
    _ = try addFloor(&world);
    var row: [4]physics.BodyHandle = undefined;
    for (&row, 0..) |*c, i| c.* = try world.add(box(@as(f32, @floatFromInt(i)) - 4, 2, 0.5, 0.5, .dynamic));
    var stack: [3]physics.BodyHandle = undefined;
    for (&stack, 0..) |*c, i| c.* = try world.add(box(3, 0.5 + @as(f32, @floatFromInt(i)) * 1.05, 0.5, 0.5, .dynamic));

    try stepFor(&world, 600);
    for (row, 0..) |c, i| {
        const body = world.get(c).?;
        try std.testing.expectApproxEqAbs(@as(f32, 0.5), body.position.y, 2 * world.slop);
        try std.testing.expectApproxEqAbs(@as(f32, @floatFromInt(i)) - 4, body.position.x, 1e-3);
    }
    for (stack, 0..) |c, i| {
        const body = world.get(c).?;
        try std.testing.expectApproxEqAbs(0.5 + @as(f32, @floatFromInt(i)), body.position.y, @as(f32, @floatFromInt(i + 1)) * 2 * world.slop);
        try std.testing.expectApproxEqAbs(@as(f32, 3), body.position.x, 1e-3);
    }
}

test "a crate squeezed between a moving kinematic body and a wall stays out of the wall" {
    // Static wins: two infinite masses disagree about the crate, and there is no right answer — but
    // the crate must never be pushed through the static one. The wall is added first so that, in
    // handle order, its contact with the crate comes *before* the kinematic one.
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();
    world.gravity = .{ .x = 0, .y = 0 };
    _ = try world.add(box(2, 0, 0.5, 5, .static)); // face at x = 1.5
    const crate = try world.add(box(1, 0, 0.5, 0.5, .dynamic)); // touching it
    var pusher = box(-0.1, 0, 0.5, 0.5, .kinematic);
    pusher.velocity = .{ .x = 3, .y = 0 };
    const kinematic = try world.add(pusher);

    // A moving platform's way of moving: the game sets its transform every frame, 3 units a second,
    // well past where the crate could go.
    for (0..60) |frame| {
        const x = -0.1 + 0.05 * @as(f32, @floatFromInt(frame + 1));
        world.setTransform(kinematic, .{ .translation = .{ .x = x, .y = 0, .z = 0 }, .rotation = 0, .scale = .{ .x = 1, .y = 1 } });
        _ = try world.step(dt);
        const body = world.get(crate).?;
        // Pinned or squeezed out backwards, but never into the wall: its right face stays at the
        // wall's face. The one exception is the step the squeeze begins — the crate only touches the
        // wall before it, and touching is not a contact, so that step can overlap by its own motion
        // (0.05 here); the next step corrects it. Without static winning, the face walks through the
        // wall and out the far side.
        try std.testing.expect(body.position.x + 0.5 <= 1.5 + 0.05 + 2 * world.slop);
        if (frame > 2) try std.testing.expect(body.position.x + 0.5 <= 1.5 + 2 * world.slop);
        // And while pinned it does not report moving into the wall: the wall's contact is solved
        // last, so its velocity answer is the final one.
        if (frame > 2 and body.position.x > 0.9) try std.testing.expect(body.velocity.x <= 1e-3);
    }
}
