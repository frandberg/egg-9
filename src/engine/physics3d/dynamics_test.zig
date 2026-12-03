//! Dynamics through `Simulation`'s public API: integration, contacts, friction, restitution, turning,
//! kinematic bodies, `moveAndSlide`'s push, and determinism. Expected values are derived in the comments
//! beside them, not read off a run.

const std = @import("std");
const math = @import("math");
const simulation_file = @import("simulation.zig");

const Vec3f = math.Vec3f;
const Vector = math.Vector;
const Quat = math.Quat;
const testing = std.testing;
const TestSimulation = simulation_file.Simulation(u32);
const Body = TestSimulation.Body;
const BodyHandle = simulation_file.BodyHandle;
const Kind = simulation_file.Kind;

const dt: f32 = 1.0 / 60.0;

fn stepFor(simulation: *TestSimulation, steps: usize) !void {
    for (0..steps) |_| _ = try simulation.step(dt);
}

fn box(position: Vec3f, size: Vec3f, kind: Kind) Body {
    return .{ .collider = .{ .shape = .{ .box = .{ .size = size } } }, .position = position, .kind = kind, .user = 0 };
}

fn ball(position: Vec3f, radius: f32, kind: Kind) Body {
    return .{ .collider = .{ .shape = .{ .sphere = .{ .radius = radius } } }, .position = position, .kind = kind, .user = 0 };
}

/// A static floor 40 metres square, its top at y = 0.
fn addFloor(simulation: *TestSimulation) !BodyHandle {
    return simulation.add(box(.{ .x = 0, .y = -0.5, .z = 0 }, .{ .x = 40, .y = 1, .z = 40 }, .static));
}

fn expectVec(expected: Vec3f, actual: Vec3f, tolerance: f32) !void {
    try testing.expectApproxEqAbs(expected.x, actual.x, tolerance);
    try testing.expectApproxEqAbs(expected.y, actual.y, tolerance);
    try testing.expectApproxEqAbs(expected.z, actual.z, tolerance);
}

test "free fall follows semi-implicit Euler exactly" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    const falling = try simulation.add(ball(.{ .x = 0, .y = 100, .z = 0 }, 0.5, .dynamic));
    // Sixty steps of four sub-steps: n = 240 updates of v += g·h, p += v·h with h = 1/240, so v = n·g·h
    // and the fall is g·h²·n(n+1)/2 = 9.8/57600·28920 = 4.92042.
    try testing.expectEqual(@as(u32, 4), simulation.substeps);
    try stepFor(&simulation, 60);
    const body = simulation.get(falling).?;
    try testing.expectApproxEqAbs(@as(f32, -9.8), body.velocity.y, 1e-4);
    try testing.expectApproxEqAbs(@as(f32, 100 - 4.92042), body.position.y, 1e-3);
    try testing.expectEqual(@as(f32, 0), body.position.x);
    try testing.expectEqual(@as(f32, 0), body.position.z);
}

test "gravity scale and damping shape the motion" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    var floating = ball(.{ .x = 0, .y = 0, .z = 0 }, 0.5, .dynamic);
    floating.gravity_scale = 0;
    floating.velocity = .{ .x = 2, .y = 0, .z = 0 };
    floating.linear_damping = 1;
    floating.angular_velocity = .{ .x = 0, .y = 3, .z = 0 };
    floating.angular_damping = 1;
    const handle = try simulation.add(floating);
    // No gravity: y stays. Damping 1: each of 240 sub-steps multiplies by 1/(1 + 1/240), so the speed
    // is 2·(240/241)^240 and the spin 3·(240/241)^240.
    try stepFor(&simulation, 60);
    const body = simulation.get(handle).?;
    const kept = std.math.pow(f32, 240.0 / 241.0, 240);
    try testing.expectEqual(@as(f32, 0), body.position.y);
    try testing.expectApproxEqAbs(2 * kept, body.velocity.x, 1e-4);
    try testing.expectApproxEqAbs(3 * kept, body.angular_velocity.y, 1e-4);
}

test "a box dropped on the floor comes to rest on it and stays" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    _ = try addFloor(&simulation);
    const crate = try simulation.add(box(.{ .x = 0, .y = 3, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .dynamic));
    try stepFor(&simulation, 180);
    // Its bottom (y − 0.5) on the floor's top, within the slop the solver leaves.
    const settled = simulation.get(crate).?.position.y;
    try testing.expectApproxEqAbs(@as(f32, 0.5), settled, 2 * simulation.slop);
    // And stays: two more seconds move it less than the slop, and turn it not at all.
    try stepFor(&simulation, 120);
    try testing.expectApproxEqAbs(settled, simulation.get(crate).?.position.y, simulation.slop);
    try testing.expect(@abs(simulation.get(crate).?.rotation.w) > 1 - 1e-6);
}

test "a stack of three settles without sinking" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    _ = try addFloor(&simulation);
    var crates: [3]BodyHandle = undefined;
    for (&crates, 0..) |*crate, index| crate.* = try simulation.add(box(.{ .x = 0, .y = 0.5 + @as(f32, @floatFromInt(index)) * 1.05, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .dynamic));
    try stepFor(&simulation, 300);
    // Centres at 0.5, 1.5 and 2.5, each level's slop added to those below it, and still over each other.
    for (crates, 0..) |crate, index| {
        const at = simulation.get(crate).?.position;
        try testing.expectApproxEqAbs(0.5 + @as(f32, @floatFromInt(index)), at.y, @as(f32, @floatFromInt(index + 1)) * 2 * simulation.slop);
        try testing.expectApproxEqAbs(@as(f32, 0), at.x, 0.005);
        try testing.expectApproxEqAbs(@as(f32, 0), at.z, 0.005);
    }
}

test "a box and a ball bounce to restitution squared of their drop, the box without a spin" {
    for ([_]bool{ false, true }) |is_box| {
        var simulation: TestSimulation = .init(testing.allocator);
        defer simulation.deinit();
        _ = try addFloor(&simulation);
        // Its bottom 2 above the floor, a restitution of 0.5: back up 0.5² · 2 = 0.5.
        var dropped = if (is_box) box(.{ .x = 0, .y = 2.5, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .dynamic) else ball(.{ .x = 0, .y = 2.5, .z = 0 }, 0.5, .dynamic);
        dropped.collider.restitution = 0.5;
        const handle = try simulation.add(dropped);
        var bounced = false;
        var peak: f32 = 0;
        var spin: f32 = 0;
        for (0..150) |_| {
            _ = try simulation.step(dt);
            const body = simulation.get(handle).?;
            if (body.velocity.y > 0) bounced = true;
            if (bounced) peak = @max(peak, body.position.y);
            // On its way up from the first bounce: what it left the floor with.
            if (bounced and peak == body.position.y) spin = @max(spin, Vector.length(body.angular_velocity));
        }
        try testing.expect(bounced);
        // Discrete steps lose a little to the depth the contact starts at.
        try testing.expectApproxEqAbs(@as(f32, 0.5 + 0.5), peak, 0.05);
        try testing.expect(spin < 1e-3);
    }
}

test "friction stops a sliding box where v²/2μg says; without it the box keeps going" {
    for ([_]f32{ 0.5, 0 }) |friction| {
        var simulation: TestSimulation = .init(testing.allocator);
        defer simulation.deinit();
        var floor = box(.{ .x = 0, .y = -0.5, .z = 0 }, .{ .x = 40, .y = 1, .z = 40 }, .static);
        floor.collider.friction = friction;
        _ = try simulation.add(floor);
        var sliding = box(.{ .x = 0, .y = 0.5, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .dynamic);
        sliding.collider.friction = friction;
        // Diagonally, so the two directions along the surface share the stopping.
        sliding.velocity = .{ .x = 4 * std.math.sqrt1_2, .y = 0, .z = 4 * std.math.sqrt1_2 };
        const handle = try simulation.add(sliding);
        try stepFor(&simulation, 120);
        const body = simulation.get(handle).?;
        const travelled = Vector.length(Vec3f{ .x = body.position.x, .y = 0, .z = body.position.z });
        if (friction > 0) {
            // A pair's friction is √(0.5 · 0.5) = 0.5: it stops in 4² / (2 · 0.5 · 9.8) = 1.633 m, straight on.
            try testing.expectApproxEqAbs(@as(f32, 1.633), travelled, 0.05);
            try testing.expectApproxEqAbs(body.position.x, body.position.z, 1e-3);
            try testing.expect(Vector.length(body.velocity) < 1e-2);
        } else {
            // Two seconds at 4 m/s.
            try testing.expectApproxEqAbs(@as(f32, 8), travelled, 1e-2);
        }
    }
}

test "equal masses exchange velocities head on; a heavy body barely notices a light one" {
    for ([_]f32{ 1, 1000 }) |density| {
        var simulation: TestSimulation = .init(testing.allocator);
        defer simulation.deinit();
        var moving = ball(.{ .x = -2, .y = 0, .z = 0 }, 0.5, .dynamic);
        moving.gravity_scale = 0;
        moving.collider.restitution = 1;
        moving.collider.density = density;
        moving.velocity = .{ .x = 3, .y = 0, .z = 0 };
        var resting = ball(.{ .x = 0, .y = 0, .z = 0 }, 0.5, .dynamic);
        resting.gravity_scale = 0;
        resting.collider.restitution = 1;
        const hitter = try simulation.add(moving);
        const hit = try simulation.add(resting);
        try stepFor(&simulation, 60);
        const after_hitter = simulation.get(hitter).?.velocity.x;
        const after_hit = simulation.get(hit).?.velocity.x;
        if (density == 1) {
            try testing.expectApproxEqAbs(@as(f32, 0), after_hitter, 0.05);
            try testing.expectApproxEqAbs(@as(f32, 3), after_hit, 0.05);
        } else {
            // Elastic at 1000:1: the heavy one keeps (1000 − 1)/1001 of its speed, the light one leaves
            // at 2·1000/1001 of it.
            try testing.expectApproxEqAbs(@as(f32, 3) * 999 / 1001, after_hitter, 0.02);
            try testing.expectApproxEqAbs(@as(f32, 6) * 1000 / 1001, after_hit, 0.1);
        }
    }
}

test "an impulse off a body's centre turns it by its inverse inertia in the world, and moves it by its mass" {
    for ([_]bool{ false, true }) |turned| {
        var simulation: TestSimulation = .init(testing.allocator);
        defer simulation.deinit();
        // A box 2 by 1 by 1 of density 1: mass 2, and about its own z (m/12)(2² + 1²) = 10/12.
        var bar = box(.{ .x = 0, .y = 0, .z = 0 }, .{ .x = 2, .y = 1, .z = 1 }, .dynamic);
        bar.gravity_scale = 0;
        // Turned a quarter about +y its own +x lies along world −z, and its own +z along world +x.
        if (turned) bar.rotation = Quat.fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, std.math.pi / 2.0);
        const handle = try simulation.add(bar);
        // Up at the end of its long axis.
        const end: Vec3f = if (turned) .{ .x = 0, .y = 0, .z = -1 } else .{ .x = 1, .y = 0, .z = 0 };
        simulation.applyLinearImpulse(handle, .{ .x = 0, .y = 1, .z = 0 }, end);
        const body = simulation.get(handle).?;
        try expectVec(.{ .x = 0, .y = 0.5, .z = 0 }, body.velocity, 1e-6);
        // r × J is (0, 0, 1) unturned, about its own z: 1 / (10/12) = 1.2. Turned, r × J is (1, 0, 0),
        // world x, which is its own z again: 1.2 about world x.
        const expected: Vec3f = if (turned) .{ .x = 1.2, .y = 0, .z = 0 } else .{ .x = 0, .y = 0, .z = 1.2 };
        try expectVec(expected, body.angular_velocity, 1e-5);
    }
}

test "a force pushes and turns through one step, then is spent" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    var crate = box(.{ .x = 0, .y = 0, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .dynamic);
    crate.gravity_scale = 0;
    const handle = try simulation.add(crate);
    // Mass 1, and a sixth about each axis. 6 N along +x for a step: v = 6/60 = 0.1. A torque of 1 about
    // +y: ω = 1 · 6 / 60 = 0.1.
    simulation.applyForce(handle, .{ .x = 6, .y = 0, .z = 0 }, null);
    simulation.applyTorque(handle, .{ .x = 0, .y = 1, .z = 0 });
    _ = try simulation.step(dt);
    try expectVec(.{ .x = 0.1, .y = 0, .z = 0 }, simulation.get(handle).?.velocity, 1e-5);
    try expectVec(.{ .x = 0, .y = 0.1, .z = 0 }, simulation.get(handle).?.angular_velocity, 1e-5);
    _ = try simulation.step(dt);
    try expectVec(.{ .x = 0.1, .y = 0, .z = 0 }, simulation.get(handle).?.velocity, 1e-5);
    try expectVec(.{ .x = 0, .y = 0.1, .z = 0 }, simulation.get(handle).?.angular_velocity, 1e-5);
}

test "an offset collider turns about its own centre, carrying the body's position round it" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    var lever = ball(.{ .x = 0, .y = 0, .z = 0 }, 0.5, .dynamic);
    lever.gravity_scale = 0;
    lever.collider.offset = .{ .x = 1, .y = 0, .z = 0 };
    lever.angular_velocity = .{ .x = 0, .y = std.math.pi, .z = 0 };
    const handle = try simulation.add(lever);
    // Half a turn about +y through the ball's centre at (1, 0, 0): the body's position, a unit from it,
    // goes round to the far side, (2, 0, 0).
    try stepFor(&simulation, 60);
    const body = simulation.get(handle).?;
    try expectVec(.{ .x = 1, .y = 0, .z = 0 }, body.centerOfMass(), 1e-4);
    try expectVec(.{ .x = 2, .y = 0, .z = 0 }, body.position, 1e-3);
}

test "a box dropped on its corner tips onto a face and comes to rest flat" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    _ = try addFloor(&simulation);
    var tipped = box(.{ .x = 0, .y = 1.5, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .dynamic);
    tipped.rotation = Quat.fromAxisAngle(.{ .x = 0, .y = 0, .z = 1 }, 0.7).mul(.fromAxisAngle(.{ .x = 1, .y = 0, .z = 0 }, 0.55));
    const handle = try simulation.add(tipped);
    try stepFor(&simulation, 300);
    const body = simulation.get(handle).?;
    // Flat: one of its axes straight up, so it rests on a face, its centre half its size up.
    var upright: f32 = 0;
    for ([_]Vec3f{ .{ .x = 1, .y = 0, .z = 0 }, .{ .x = 0, .y = 1, .z = 0 }, .{ .x = 0, .y = 0, .z = 1 } }) |axis| upright = @max(upright, @abs(body.rotation.rotate(axis).y));
    try testing.expect(upright > 1 - 1e-3);
    try testing.expectApproxEqAbs(@as(f32, 0.5), body.position.y, 2 * simulation.slop);
    try testing.expect(Vector.length(body.angular_velocity) < 1e-2);
}

test "a fixed-rotation body never turns, landing on its corner and staying there" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    _ = try addFloor(&simulation);
    var tipped = box(.{ .x = 0, .y = 1.5, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .dynamic);
    const turn = Quat.fromAxisAngle(.{ .x = 0, .y = 0, .z = 1 }, 0.7);
    tipped.rotation = turn;
    tipped.fixed_rotation = true;
    const handle = try simulation.add(tipped);
    try stepFor(&simulation, 180);
    const body = simulation.get(handle).?;
    try testing.expectEqual(turn, body.rotation);
    // On its lowest edge: the box's reach down at 0.7 rad, (cos 0.7 + sin 0.7) / 2 = 0.7046.
    try testing.expectApproxEqAbs((@cos(@as(f32, 0.7)) + @sin(@as(f32, 0.7))) / 2, body.position.y, 2 * simulation.slop);
}

test "a ball rolls down a slope without slipping, at five sevenths of g sin θ" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    // A slope of 20° falling toward +x, its top through the origin.
    const angle = std.math.degreesToRadians(@as(f32, 20));
    const tilt = Quat.fromAxisAngle(.{ .x = 0, .y = 0, .z = 1 }, -angle);
    var slope = box(tilt.rotate(.{ .x = 0, .y = -0.5, .z = 0 }), .{ .x = 60, .y = 1, .z = 10 }, .static);
    slope.rotation = tilt;
    slope.collider.friction = 1;
    _ = try simulation.add(slope);
    var rolling = ball(tilt.rotate(.{ .x = 0, .y = 0.5, .z = 0 }), 0.5, .dynamic);
    rolling.collider.friction = 1;
    const handle = try simulation.add(rolling);
    // Settled onto it, then a second: a solid ball, I = 2/5 m r², rolls at g sin θ / (1 + 2/5).
    try stepFor(&simulation, 6);
    const start = simulation.get(handle).?.position;
    const start_speed = Vector.length(simulation.get(handle).?.velocity);
    try stepFor(&simulation, 60);
    const body = simulation.get(handle).?;
    const along = tilt.rotate(.{ .x = 1, .y = 0, .z = 0 });
    const speed = Vector.dot(body.velocity, along);
    const expected = 5.0 / 7.0 * 9.8 * @sin(angle);
    try testing.expectApproxEqAbs(expected, speed - start_speed, 0.05 * expected);
    // Rolling, not slipping: its spin is its speed over its radius, about the slope's horizontal.
    try testing.expectApproxEqAbs(speed / 0.5, Vector.length(body.angular_velocity), 0.02 * speed / 0.5);
    try testing.expect(Vector.dot(Vector.sub(body.position, start), along) > 0);
}

test "what stands on a turning platform is carried round by it" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    var platform = box(.{ .x = 0, .y = -0.5, .z = 0 }, .{ .x = 8, .y = 1, .z = 8 }, .kinematic);
    platform.angular_velocity = .{ .x = 0, .y = 1, .z = 0 };
    const turning = try simulation.add(platform);
    // A low crate 2 from the middle, already moving with the platform: (0, 1, 0) × (2, 0, 0) is
    // (0, 0, −2), and turning with it. Its friction keeps it there, a centripetal pull of ω²r = 2 m/s²
    // well inside μg.
    var riding = box(.{ .x = 2, .y = 0.2, .z = 0 }, .{ .x = 1, .y = 0.4, .z = 1 }, .dynamic);
    riding.velocity = .{ .x = 0, .y = 0, .z = -2 };
    riding.angular_velocity = .{ .x = 0, .y = 1, .z = 0 };
    const crate = try simulation.add(riding);
    try stepFor(&simulation, 60);
    // A radian about +y in a second carries (2, 0) to (2 cos 1, −2 sin 1).
    const at = simulation.get(crate).?.position;
    try testing.expectApproxEqAbs(2 * @cos(@as(f32, 1)), at.x, 0.05);
    try testing.expectApproxEqAbs(-2 * @sin(@as(f32, 1)), at.z, 0.05);
    try testing.expectApproxEqAbs(@as(f32, 0.2), at.y, 2 * simulation.slop);
    // The platform turned by its own spin alone, and stayed where it was.
    try testing.expectApproxEqAbs(@as(f32, 1), 2 * std.math.acos(@min(@abs(simulation.get(turning).?.rotation.w), 1)), 1e-3);
    try expectVec(.{ .x = 0, .y = -0.5, .z = 0 }, simulation.get(turning).?.position, 1e-6);
}

test "a fast dynamic ball does not tunnel through a thin wall" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    _ = try simulation.add(box(.{ .x = 3, .y = 0, .z = 0 }, .{ .x = 0.05, .y = 4, .z = 4 }, .static));
    var fast = ball(.{ .x = 0, .y = 0, .z = 0 }, 0.25, .dynamic);
    fast.gravity_scale = 0;
    // 200 m/s: over three metres a step, past the wall in one.
    fast.velocity = .{ .x = 200, .y = 0, .z = 0 };
    const handle = try simulation.add(fast);
    try stepFor(&simulation, 10);
    try testing.expect(simulation.get(handle).?.position.x < 3);
}

test "a contact never pulls: a body leaving a surface keeps its speed" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    _ = try addFloor(&simulation);
    var leaving = box(.{ .x = 0, .y = 0.5, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .dynamic);
    leaving.velocity = .{ .x = 0, .y = 5, .z = 0 };
    const handle = try simulation.add(leaving);
    _ = try simulation.step(dt);
    // Gravity alone takes from it: 5 − 9.8/60.
    try testing.expectApproxEqAbs(@as(f32, 5 - 9.8 / 60.0), simulation.get(handle).?.velocity.y, 1e-4);
}

test "a static body never moves; a kinematic one moves by its velocity alone, whatever pushes on it" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    const floor = try addFloor(&simulation);
    var lift = box(.{ .x = 0, .y = 0.5, .z = 0 }, .{ .x = 2, .y = 1, .z = 2 }, .kinematic);
    lift.velocity = .{ .x = 0, .y = 1, .z = 0 };
    const kinematic = try simulation.add(lift);
    _ = try simulation.add(box(.{ .x = 0, .y = 1.5, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .dynamic));
    try stepFor(&simulation, 60);
    try expectVec(.{ .x = 0, .y = -0.5, .z = 0 }, simulation.get(floor).?.position, 0);
    try expectVec(.{ .x = 0, .y = 1.5, .z = 0 }, simulation.get(kinematic).?.position, 1e-4);
}

test "a crate squeezed between a moving kinematic body and a wall stays out of the wall" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    // A wall whose face is at x = 2, and a pusher closing on it at 2 m/s.
    _ = try simulation.add(box(.{ .x = 2.5, .y = 0, .z = 0 }, .{ .x = 1, .y = 4, .z = 4 }, .static));
    var pusher = box(.{ .x = -1, .y = 0, .z = 0 }, .{ .x = 1, .y = 2, .z = 2 }, .kinematic);
    pusher.velocity = .{ .x = 2, .y = 0, .z = 0 };
    _ = try simulation.add(pusher);
    var squeezed = box(.{ .x = 0.6, .y = 0, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .dynamic);
    squeezed.gravity_scale = 0;
    const crate = try simulation.add(squeezed);
    for (0..90) |_| {
        _ = try simulation.step(dt);
        // Its face never past the wall's by more than a slop.
        try testing.expect(simulation.get(crate).?.position.x + 0.5 <= 2 + simulation.slop * 1.01);
    }
}

test "results are bit-identical between runs, at one sub-step and at eight" {
    for ([_]u32{ 1, 8 }) |substeps| {
        var runs: [2][6]Vec3f = undefined;
        for (&runs) |*run| {
            var simulation: TestSimulation = .init(testing.allocator);
            defer simulation.deinit();
            simulation.substeps = substeps;
            _ = try addFloor(&simulation);
            var handles: [6]BodyHandle = undefined;
            for (&handles, 0..) |*handle, index| {
                const i: f32 = @floatFromInt(index);
                var body = if (index % 2 == 0) box(.{ .x = i * 0.3, .y = 1 + i * 1.1, .z = -i * 0.2 }, .{ .x = 1, .y = 0.8, .z = 0.6 }, .dynamic) else ball(.{ .x = -i * 0.2, .y = 1 + i * 1.1, .z = i * 0.25 }, 0.4, .dynamic);
                body.rotation = Quat.fromAxisAngle(.{ .x = 1, .y = i, .z = 0.5 }, i * 0.4);
                handle.* = try simulation.add(body);
            }
            try stepFor(&simulation, 120);
            for (run, handles) |*at, handle| at.* = simulation.get(handle).?.position;
        }
        for (runs[0], runs[1]) |first, second| try testing.expectEqual(first, second);
    }
}

test "moveAndSlide pushes a dynamic crate from the side by velocity, and the step moves it" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    _ = try addFloor(&simulation);
    const crate = try simulation.add(box(.{ .x = 1, .y = 0.5, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .dynamic));
    const walker = try simulation.add(.{
        .collider = .{ .shape = .{ .capsule = .{ .radius = 0.3, .half_height = 0.5 } } },
        .position = .{ .x = 0.15, .y = 0.85, .z = 0 },
        .kind = .kinematic,
        .user = 1,
    });
    for (0..60) |_| {
        const slide = try simulation.moveAndSlide(walker, .{ .x = 2, .y = 0, .z = 0 }, dt, .{});
        // Pushing keeps its speed: only what cannot move takes it away.
        try testing.expectApproxEqAbs(@as(f32, 2), slide.velocity.x, 1e-5);
        _ = try simulation.step(dt);
    }
    // It went along, ahead of the walker, on the floor.
    const pushed = simulation.get(crate).?.position;
    try testing.expect(pushed.x > 1.5);
    try testing.expect(pushed.x - 0.5 >= simulation.get(walker).?.position.x + 0.3 - 0.05);
    try testing.expectApproxEqAbs(@as(f32, 0.5), pushed.y, 2 * simulation.slop);
}

test "a walker standing on a crate does not push it down, and passes through a sensor" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    _ = try addFloor(&simulation);
    const crate = try simulation.add(box(.{ .x = 0, .y = 0.5, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .dynamic));
    // A sensor between the walker and the crate, its top at 2.05: what a walker would stand on at 2.85
    // if it blocked.
    var trigger = box(.{ .x = 0, .y = 1.8, .z = 0 }, .{ .x = 2, .y = 0.5, .z = 2 }, .static);
    trigger.sensor = true;
    _ = try simulation.add(trigger);
    const walker = try simulation.add(.{
        .collider = .{ .shape = .{ .capsule = .{ .radius = 0.3, .half_height = 0.5 } } },
        .position = .{ .x = 0, .y = 3.5, .z = 0 },
        .kind = .kinematic,
        .user = 1,
    });
    for (0..60) |_| {
        _ = try simulation.moveAndSlide(walker, .{ .x = 0, .y = -5, .z = 0 }, dt, .{});
        _ = try simulation.step(dt);
    }
    // On the crate's top, at 1, its bottom 0.8 below its position; the crate still on the floor.
    try testing.expectApproxEqAbs(@as(f32, 1.8), simulation.get(walker).?.position.y, 0.01);
    try testing.expectApproxEqAbs(@as(f32, 0.5), simulation.get(crate).?.position.y, 2 * simulation.slop);
}

test "a bar spinning just above the floor meets it within the step" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    simulation.gravity = .{ .x = 0, .y = 0, .z = 0 };
    _ = try addFloor(&simulation);
    // A bar 4 long and level, its bottom 0.15 above the floor — farther than the speculative margin —
    // spun at 12 rad/s about z: its end drops 2 sin 0.2 = 0.4 within a step, through the floor's top
    // unless the step meets it.
    var spun = box(.{ .x = 0, .y = 0.25, .z = 0 }, .{ .x = 4, .y = 0.2, .z = 0.2 }, .dynamic);
    spun.angular_velocity = .{ .x = 0, .y = 0, .z = -12 };
    const bar = try simulation.add(spun);
    _ = try simulation.step(dt);
    try testing.expect(simulation.get(bar).?.placed().bounds().min.y > -2 * simulation.slop);
}

test "a stack of five stands for ten seconds, its top within a centimetre of where it began, settled no lower" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    _ = try addFloor(&simulation);
    var crates: [5]BodyHandle = undefined;
    for (&crates, 0..) |*crate, index| crate.* = try simulation.add(box(.{ .x = 0, .y = 0.5 + @as(f32, @floatFromInt(index)) * 1.01, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .dynamic));
    try stepFor(&simulation, 600);
    // Each step starts from the pushes the last ended with (`Simulation.kept`), so the stack holds; each
    // starting from nothing, the first point solved has its way, the stack leans, and its top drifts
    // about two centimetres in these ten seconds and settles twice as deep.
    const top = simulation.get(crates[4]).?.position;
    try testing.expect(Vector.length(Vec3f{ .x = top.x, .y = 0, .z = top.z }) < 0.01);
    try testing.expectApproxEqAbs(@as(f32, 4.5), top.y, 0.01);
}

test "what a contact pushed with is kept for the next step by its bodies, and a removed body keeps nothing" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    const floor = try addFloor(&simulation);
    const crate = try simulation.add(box(.{ .x = 0, .y = 0.5, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .dynamic));
    try stepFor(&simulation, 30);
    // Resting on four corners, which hold its weight together: 9.8 N between them.
    try testing.expectEqual(@as(u32, 4), simulation.kept.count());
    var total: f32 = 0;
    var keys = simulation.kept.iterator();
    while (keys.next()) |entry| {
        try testing.expect(entry.key_ptr.a.eql(floor) and entry.key_ptr.b.eql(crate));
        total += entry.value_ptr.normal;
    }
    try testing.expectApproxEqAbs(@as(f32, 9.8), total, 0.1);
    simulation.remove(crate);
    _ = try simulation.step(dt);
    try testing.expectEqual(@as(u32, 0), simulation.kept.count());
}
