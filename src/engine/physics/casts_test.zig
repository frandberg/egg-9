//! The simulation's casts, through its public API: which bodies a ray or a shape meets and in what order,
//! the filter, one-way bodies, a body cast as itself — and a randomized check that a cast agrees with
//! moving the shape along its path and asking the narrow phase at every step.

const std = @import("std");
const math = @import("math");
const physics = @import("physics.zig");
const narrow = @import("narrow.zig");

const fixtures = @import("fixtures.zig");
const TestSimulation = fixtures.TestSimulation;
const box = fixtures.box;
const circle = fixtures.circle;
const withUser = fixtures.withUser;
const Vec2f = math.Vec2f;

test "a ray meets the nearest body, and every body in order" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    // A floor whose top is y = 0, and a crate on it whose top is y = 1. The floor first, so handle
    // order is not the answer.
    const floor = try simulation.add(withUser(box(0, -1, 10, 1, .static), 1));
    const crate = try simulation.add(withUser(box(2, 0.5, 0.5, 0.5, .static), 2));

    // Straight down from y = 5 over the crate: its top, 4 of 10.
    const hit = simulation.castRay(.{ .x = 2, .y = 5 }, .{ .x = 0, .y = -10 }, .{}) orelse return error.TestExpectedHit;
    try std.testing.expect(hit.body.eql(crate));
    try std.testing.expectEqual(@as(u32, 2), hit.user);
    try std.testing.expectApproxEqAbs(@as(f32, 0.4), hit.fraction, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 1), hit.point.y, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 1), hit.normal.y, 1e-5);
    // Beside the crate: the floor.
    try std.testing.expect(simulation.castRay(.{ .x = -2, .y = 5 }, .{ .x = 0, .y = -10 }, .{}).?.body.eql(floor));
    // Too short to reach anything.
    try std.testing.expectEqual(@as(?TestSimulation.RayHit, null), simulation.castRay(.{ .x = 2, .y = 5 }, .{ .x = 0, .y = -3 }, .{}));

    var hits: std.ArrayList(TestSimulation.RayHit) = .empty;
    defer hits.deinit(std.testing.allocator);
    try simulation.castRayAll(std.testing.allocator, .{ .x = 2, .y = 5 }, .{ .x = 0, .y = -10 }, .{}, &hits);
    try std.testing.expectEqual(@as(usize, 2), hits.items.len);
    try std.testing.expect(hits.items[0].body.eql(crate));
    try std.testing.expect(hits.items[1].body.eql(floor));
    // The ray passes into the crate and out of it, and meets the floor's top at y = 0 under it.
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), hits.items[1].fraction, 1e-5);
}

test "bodies met at one fraction come in handle order" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    // Crates stacked in one place, their users counting down, and one nearer the ray's origin at the
    // end — so neither user order nor the sort's input order is the answer, and enough of them that
    // an unstable sort reorders the tie.
    const count = 64;
    for (0..count) |index| _ = try simulation.add(withUser(box(0, 0, 0.5, 0.5, .static), @intCast(count - index)));
    _ = try simulation.add(withUser(box(0, 2, 0.5, 0.5, .static), 0));
    const first = simulation.castRay(.{ .x = 0, .y = 5 }, .{ .x = 0, .y = -10 }, .{}).?;
    try std.testing.expectEqual(@as(u32, 0), first.user);
    var hits: std.ArrayList(TestSimulation.RayHit) = .empty;
    defer hits.deinit(std.testing.allocator);
    try simulation.castRayAll(std.testing.allocator, .{ .x = 0, .y = 5 }, .{ .x = 0, .y = -10 }, .{}, &hits);
    try std.testing.expectEqual(@as(u32, 0), hits.items[0].user);
    for (hits.items[1..], 0..) |hit, index| try std.testing.expectEqual(@as(u32, count - @as(u32, @intCast(index))), hit.user);
    // Under the near one, among the stack: the lowest handle.
    try std.testing.expectEqual(@as(u32, count), simulation.castRay(.{ .x = 0, .y = 1.2 }, .{ .x = 0, .y = -10 }, .{}).?.user);
}

test "the filter leaves out sensors, bodies off its mask and the one excluded" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    var coin = withUser(circle(0, 2, 0.5, .static), 1);
    coin.sensor = true;
    const sensor = try simulation.add(coin);
    var glass = withUser(box(0, 1, 1, 0.1, .static), 2);
    glass.layer = .{ .bits = 0b10 };
    const pane = try simulation.add(glass);
    const floor = try simulation.add(withUser(box(0, -1, 10, 1, .static), 3));

    const down = Vec2f{ .x = 0, .y = -10 };
    const from = Vec2f{ .x = 0, .y = 5 };
    // Sensors are left out unless asked for.
    try std.testing.expect(simulation.castRay(from, down, .{}).?.body.eql(pane));
    try std.testing.expect(simulation.castRay(from, down, .{ .sensors = true }).?.body.eql(sensor));
    // A mask without the pane's layer sees through it.
    try std.testing.expect(simulation.castRay(from, down, .{ .mask = .{ .bits = 0b01 } }).?.body.eql(floor));
    try std.testing.expect(simulation.castRay(from, down, .{ .exclude = pane }).?.body.eql(floor));

    // Point and box queries take the same filter.
    var found: std.ArrayList(physics.BodyHandle) = .empty;
    defer found.deinit(std.testing.allocator);
    try simulation.queryPoint(std.testing.allocator, .{ .x = 0, .y = 2 }, .{}, &found);
    try std.testing.expectEqual(@as(usize, 0), found.items.len);
    try simulation.queryPoint(std.testing.allocator, .{ .x = 0, .y = 2 }, .{ .sensors = true }, &found);
    try std.testing.expectEqual(@as(usize, 1), found.items.len);
}

test "a one-way body is met from above only" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    var plank = withUser(box(0, 0, 2, 0.1, .static), 1);
    plank.one_way = true;
    const platform = try simulation.add(plank);

    // Down onto its top: met. Up from below: passed through.
    try std.testing.expect(simulation.castRay(.{ .x = 0, .y = 3 }, .{ .x = 0, .y = -6 }, .{}).?.body.eql(platform));
    try std.testing.expectEqual(@as(?TestSimulation.RayHit, null), simulation.castRay(.{ .x = 0, .y = -3 }, .{ .x = 0, .y = 6 }, .{}));
    // Into its end from the side: passed, as `moveAndSlide` lets a body clip a platform's end.
    try std.testing.expectEqual(@as(?TestSimulation.RayHit, null), simulation.castRay(.{ .x = -5, .y = 0 }, .{ .x = 10, .y = 0 }, .{}));
    // A shape half way up through it, falling again: still inside, so not snapped onto it.
    const crate: physics.Collider = .{ .shape = .{ .box = .{ .half_extents = .{ .x = 0.5, .y = 0.5 } } } };
    try std.testing.expectEqual(@as(?TestSimulation.ShapeHit, null), simulation.castShape(crate, .{ .x = 0, .y = 0.3 }, 0, .{ .x = 0, .y = -2 }, .{}));
    // From above, it lands on the top: its bottom at y = 0.1, so its centre at 0.6.
    const landed = simulation.castShape(crate, .{ .x = 0, .y = 3 }, 0, .{ .x = 0, .y = -4 }, .{}) orelse return error.TestExpectedHit;
    try std.testing.expectApproxEqAbs(@as(f32, 0.6), landed.position.y, 1e-5);
}

test "a body cast as itself meets what it collides with, never itself" {
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    _ = try simulation.add(withUser(box(0, -1, 10, 1, .static), 1));
    // A ghost on a layer the player's mask leaves out, in the way.
    var ghost = withUser(box(0, 2, 2, 0.2, .static), 2);
    ghost.layer = .{ .bits = 0b100 };
    _ = try simulation.add(ghost);
    var player = withUser(circle(0, 4, 0.5, .static), 3);
    player.kind = .kinematic;
    player.mask = .{ .bits = 0b011 };
    const handle = try simulation.add(player);

    // It stops on the floor, through the ghost and never meeting its own shape at 0.
    const hit = (try simulation.castBody(handle, .{ .x = 0, .y = -10 }, .{})) orelse return error.TestExpectedHit;
    try std.testing.expectEqual(@as(u32, 1), hit.user);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), hit.position.y, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0.35), hit.fraction, 1e-5);
    // The same shape cast as no body meets the ghost.
    const free = simulation.castShape(player.collider, player.position, 0, .{ .x = 0, .y = -10 }, .{ .exclude = handle }) orelse return error.TestExpectedHit;
    try std.testing.expectEqual(@as(u32, 2), free.user);

    simulation.remove(handle);
    try std.testing.expectError(error.StaleBodyHandle, simulation.castBody(handle, .{ .x = 0, .y = -1 }, .{}));
}

test "a shape cast agrees with moving it along its path and asking the narrow phase" {
    for (0..300) |seed| try checkCastAgainstStepping(seed);
}

/// How finely the path is walked: steps per cast.
const steps = 1500;
/// How deep an overlap the walk must see to call it one, and how far from touching the shape may be
/// where the cast says it meets: float slack, far below anything a game would notice.
const tolerance: f32 = 1e-3;

fn randomShape(random: std.Random) physics.Collider {
    return if (random.boolean())
        .{ .shape = .{ .circle = .{ .radius = 0.2 + random.float(f32) * 1.3 } } }
    else
        .{ .shape = .{ .box = .{ .half_extents = .{ .x = 0.2 + random.float(f32) * 1.8, .y = 0.2 + random.float(f32) * 1.8 } } } };
}

fn randomPoint(random: std.Random, extent: f32) Vec2f {
    return .{ .x = (random.float(f32) * 2 - 1) * extent, .y = (random.float(f32) * 2 - 1) * extent };
}

/// One seeded scene: still circles and turned boxes, and a shape of either kind, turned, cast across
/// it from somewhere it overlaps nothing. Wherever the cast says it meets something, the shape is
/// touching that body; everywhere before, and along the whole path if it meets nothing, the walk finds
/// no overlap.
fn checkCastAgainstStepping(seed: u64) !void {
    errdefer std.debug.print("cast disagrees with the walk: seed {}\n", .{seed});
    var prng: std.Random.DefaultPrng = .init(seed);
    const random = prng.random();
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    for (0..12) |index| {
        var body: TestSimulation.Body = .{ .collider = randomShape(random), .position = randomPoint(random, 10), .user = @intCast(index) };
        body.rotation = random.float(f32) * std.math.tau;
        _ = try simulation.add(body);
    }

    const collider = randomShape(random);
    const rotation = random.float(f32) * std.math.tau;
    // A start overlapping nothing; a few tries, and a seed that finds none is skipped.
    var start: Vec2f = undefined;
    for (0..50) |_| {
        start = randomPoint(random, 12);
        if (findDeepest(&simulation, physics.Placed.place(collider, start, rotation)) == null) break;
    } else return;
    const translation = randomPoint(random, 15);

    const hit = simulation.castShape(collider, start, rotation, translation, .{});
    const end: f32 = if (hit) |found| found.fraction else 1;
    if (hit) |found| {
        const at = physics.Placed.place(collider, found.position, rotation);
        const met = simulation.get(found.body).?;
        const theirs = physics.Placed.place(met.collider, met.position, met.rotation);
        // Touching: within the tolerance of it either way.
        const contact = narrow.measureSeparation(at, theirs, tolerance) orelse return error.TestCastNotTouching;
        try std.testing.expect(contact.depth <= tolerance);
    }
    // The walk up to where the cast stopped, short of it by the tolerance: no overlap anywhere.
    const length = @sqrt(translation.x * translation.x + translation.y * translation.y);
    const stop = end - tolerance / @max(length, tolerance);
    for (0..steps + 1) |index| {
        const t = @as(f32, @floatFromInt(index)) / steps * stop;
        if (t < 0) break;
        const placed = physics.Placed.place(collider, .{ .x = start.x + translation.x * t, .y = start.y + translation.y * t }, rotation);
        if (findDeepest(&simulation, placed)) |depth| {
            std.debug.print("overlap {d} at {d}, cast stopped at {d}\n", .{ depth, t, end });
            return error.TestOverlapBeforeHit;
        }
    }
}

/// The deepest overlap `placed` has with any body, if one is deeper than the tolerance.
fn findDeepest(simulation: *const TestSimulation, placed: physics.Placed) ?f32 {
    var deepest: ?f32 = null;
    var it = simulation.iterator();
    while (it.next()) |entry| {
        const theirs = entry.value.placed();
        const overlap = narrow.collide(placed, theirs) orelse continue;
        if (overlap.depth > tolerance and (deepest == null or overlap.depth > deepest.?)) deepest = overlap.depth;
    }
    return deepest;
}
