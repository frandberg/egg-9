//! Islands and sleeping through `Simulation`'s public API: what falls asleep, what it costs asleep, and
//! each thing that wakes it.

const std = @import("std");
const math = @import("math");
const simulation_file = @import("simulation.zig");

const Vec3f = math.Vec3f;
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

fn addFloor(simulation: *TestSimulation) !BodyHandle {
    return simulation.add(box(.{ .x = 0, .y = -0.5, .z = 0 }, .{ .x = 40, .y = 1, .z = 40 }, .static));
}

/// Three crates stacked at `x`, given time to settle and fall asleep.
fn addStack(simulation: *TestSimulation, x: f32) ![3]BodyHandle {
    var crates: [3]BodyHandle = undefined;
    for (&crates, 0..) |*crate, index| crate.* = try simulation.add(box(.{ .x = x, .y = 0.5 + @as(f32, @floatFromInt(index)) * 1.01, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .dynamic));
    return crates;
}

fn isAsleep(simulation: *TestSimulation, handles: []const BodyHandle) bool {
    for (handles) |handle| if (!simulation.get(handle).?.asleep) return false;
    return true;
}

fn isAwake(simulation: *TestSimulation, handles: []const BodyHandle) bool {
    for (handles) |handle| if (simulation.get(handle).?.asleep) return false;
    return true;
}

test "a settled stack falls asleep together, and asleep costs no contact and moves nothing" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    _ = try addFloor(&simulation);
    const crates = try addStack(&simulation, 0);
    // Awake for the half second it must be still, then asleep.
    try stepFor(&simulation, 25);
    try testing.expect(isAwake(&simulation, &crates));
    try stepFor(&simulation, 155);
    try testing.expect(isAsleep(&simulation, &crates));
    // Asleep, a step finds no contact at all — the floor and the crates are all in the static tree — and
    // moves nothing.
    var before: [3]Vec3f = undefined;
    for (&before, crates) |*at, crate| at.* = simulation.get(crate).?.position;
    for (0..60) |_| try testing.expectEqual(@as(usize, 0), (try simulation.step(dt)).len);
    for (before, crates) |at, crate| try testing.expectEqual(at, simulation.get(crate).?.position);
}

test "a body still for less than the sleep time, or a simulation that never sleeps, stays awake" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    simulation.sleep_after = std.math.inf(f32);
    _ = try addFloor(&simulation);
    const crates = try addStack(&simulation, 0);
    try stepFor(&simulation, 300);
    try testing.expect(isAwake(&simulation, &crates));
}

test "an impulse on one body wakes its island, and only its island" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    _ = try addFloor(&simulation);
    const near = try addStack(&simulation, 0);
    const far = try addStack(&simulation, 5);
    try stepFor(&simulation, 180);
    try testing.expect(isAsleep(&simulation, &near) and isAsleep(&simulation, &far));
    simulation.applyLinearImpulse(near[2], .{ .x = 0.1, .y = 0, .z = 0 }, null);
    try testing.expect(isAwake(&simulation, &near));
    try testing.expect(isAsleep(&simulation, &far));
    _ = try simulation.step(dt);
    try testing.expect(simulation.get(near[2]).?.position.x > 0);
}

test "a force, a velocity set by hand and a move elsewhere each wake a sleeping body; a move to where it is does not" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    _ = try addFloor(&simulation);
    const crate = try simulation.add(box(.{ .x = 0, .y = 0.5, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .dynamic));
    try stepFor(&simulation, 60);
    try testing.expect(simulation.get(crate).?.asleep);

    const body = simulation.get(crate).?;
    simulation.setTransform(crate, .{ .position = body.position, .rotation = body.rotation });
    try testing.expect(simulation.get(crate).?.asleep);
    simulation.setTransform(crate, .{ .position = .{ .x = 3, .y = 0.5, .z = 0 } });
    try testing.expect(!simulation.get(crate).?.asleep);

    try stepFor(&simulation, 60);
    try testing.expect(simulation.get(crate).?.asleep);
    simulation.applyForce(crate, .{ .x = 10, .y = 0, .z = 0 }, null);
    try testing.expect(!simulation.get(crate).?.asleep);

    try stepFor(&simulation, 90);
    try testing.expect(simulation.get(crate).?.asleep);
    simulation.get(crate).?.velocity = .{ .x = 0, .y = 3, .z = 0 };
    _ = try simulation.step(dt);
    try testing.expect(!simulation.get(crate).?.asleep);
    try testing.expect(simulation.get(crate).?.position.y > 0.5);
}

test "removing the bottom crate wakes what it held, and it falls" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    _ = try addFloor(&simulation);
    const crates = try addStack(&simulation, 0);
    try stepFor(&simulation, 180);
    try testing.expect(isAsleep(&simulation, &crates));
    const held = simulation.get(crates[1]).?.position.y;
    simulation.remove(crates[0]);
    try testing.expect(isAwake(&simulation, crates[1..]));
    try stepFor(&simulation, 60);
    // Down to the floor: a crate's height lower.
    try testing.expectApproxEqAbs(held - 1, simulation.get(crates[1]).?.position.y, 0.02);
}

test "removing the floor under a sleeping crate wakes it" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    const floor = try addFloor(&simulation);
    const crate = try simulation.add(box(.{ .x = 0, .y = 0.5, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .dynamic));
    try stepFor(&simulation, 60);
    try testing.expect(simulation.get(crate).?.asleep);
    simulation.remove(floor);
    try testing.expect(!simulation.get(crate).?.asleep);
    try stepFor(&simulation, 10);
    try testing.expect(simulation.get(crate).?.position.y < 0.4);
}

test "a ball dropped onto a sleeping stack wakes it and joins its island" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    _ = try addFloor(&simulation);
    const crates = try addStack(&simulation, 0);
    try stepFor(&simulation, 180);
    try testing.expect(isAsleep(&simulation, &crates));
    const ball = try simulation.add(.{ .collider = .{ .shape = .{ .sphere = .{ .radius = 0.3 } } }, .position = .{ .x = 0, .y = 5, .z = 0 }, .kind = .dynamic, .user = 0 });
    const rested = simulation.get(crates[0]).?.position.y;
    var woke = false;
    for (0..60) |_| {
        _ = try simulation.step(dt);
        if (isAwake(&simulation, &crates)) woke = true;
        // Never into the top crate: its island woke in time for the step that meets it.
        try testing.expect(simulation.get(ball).?.position.y > 3.3 - 0.3 - 2 * simulation.slop);
        // Nor the stack into the floor: what it rests on is met the step it wakes, not a step's fall
        // after it, which would sink it nearly 2 mm.
        try testing.expect(simulation.get(crates[0]).?.position.y > rested - 5e-4);
    }
    try testing.expect(woke);
    // And sleeps again with them.
    try stepFor(&simulation, 240);
    try testing.expect(isAsleep(&simulation, &crates) and simulation.get(ball).?.asleep);
}

test "a walker pushing a sleeping crate wakes it; standing on one leaves it asleep" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    _ = try addFloor(&simulation);
    const pushed = try simulation.add(box(.{ .x = 1, .y = 0.5, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .dynamic));
    const stood_on = try simulation.add(box(.{ .x = 0, .y = 0.5, .z = 5 }, .{ .x = 1, .y = 1, .z = 1 }, .dynamic));
    const capsule: Body = .{ .collider = .{ .shape = .{ .capsule = .{ .radius = 0.3, .half_height = 0.5 } } }, .position = .{ .x = 0, .y = 0, .z = 0 }, .kind = .kinematic, .user = 1 };
    var walking = capsule;
    walking.position = .{ .x = -0.5, .y = 0.85, .z = 0 };
    const walker = try simulation.add(walking);
    var standing = capsule;
    standing.position = .{ .x = 0, .y = 1.8, .z = 5 };
    const stander = try simulation.add(standing);
    try stepFor(&simulation, 60);
    try testing.expect(simulation.get(pushed).?.asleep and simulation.get(stood_on).?.asleep);

    // The walker reaches the crate a third of a second in, and pushes it for the rest of a second.
    for (0..60) |_| {
        _ = try simulation.moveAndSlide(walker, .{ .x = 2, .y = 0, .z = 0 }, dt, .{});
        _ = try simulation.moveAndSlide(stander, .{ .x = 0, .y = -2, .z = 0 }, dt, .{});
        _ = try simulation.step(dt);
    }
    try testing.expect(simulation.get(pushed).?.position.x > 1.5);
    try testing.expect(simulation.get(stood_on).?.asleep);
}

test "a kinematic platform that starts moving wakes the crate asleep on it" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    const lift = try simulation.add(box(.{ .x = 0, .y = -0.5, .z = 0 }, .{ .x = 4, .y = 1, .z = 4 }, .kinematic));
    const crate = try simulation.add(box(.{ .x = 0, .y = 0.5, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .dynamic));
    try stepFor(&simulation, 60);
    try testing.expect(simulation.get(crate).?.asleep);
    simulation.get(lift).?.velocity = .{ .x = 0, .y = 1, .z = 0 };
    try stepFor(&simulation, 30);
    try testing.expect(!simulation.get(crate).?.asleep);
    // Carried up half a meter with it.
    try testing.expectApproxEqAbs(@as(f32, 1), simulation.get(crate).?.position.y, 0.02);
}

test "a body added asleep stays where it is put until something wakes it" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    _ = try addFloor(&simulation);
    var hung = box(.{ .x = 0, .y = 3, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .dynamic);
    hung.asleep = true;
    const crate = try simulation.add(hung);
    try stepFor(&simulation, 60);
    try testing.expectEqual(@as(f32, 3), simulation.get(crate).?.position.y);
    simulation.wake(crate);
    try stepFor(&simulation, 60);
    try testing.expectApproxEqAbs(@as(f32, 0.5), simulation.get(crate).?.position.y, 2 * simulation.slop);
}
