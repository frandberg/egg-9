//! `moveAndSlide`, the character controller, on hand-made scenes whose answers are worked out beside
//! them.

const std = @import("std");
const math = @import("math");
const simulation_file = @import("simulation.zig");
const fixtures = @import("fixtures.zig");

const Vec3f = math.Vec3f;
const Quat = math.Quat;
const testing = std.testing;
const TestSimulation = simulation_file.Simulation(u32);
const Body = TestSimulation.Body;

const dt = 1.0 / 60.0;

fn staticBox(simulation: *TestSimulation, position: Vec3f, size: Vec3f, rotation: Quat) !simulation_file.BodyHandle {
    return simulation.add(.{ .collider = .{ .shape = .{ .box = .{ .size = size } } }, .position = position, .rotation = rotation, .user = 0 });
}

/// A floor 40 meters square, its top at y = 0.
fn addFloor(simulation: *TestSimulation) !void {
    _ = try staticBox(simulation, .{ .x = 0, .y = -0.5, .z = 0 }, .{ .x = 40, .y = 1, .z = 40 }, .identity);
}

/// A capsule 1.6 tall and 0.3 round, standing with its bottom at `feet`.
fn addWalker(simulation: *TestSimulation, feet: Vec3f) !simulation_file.BodyHandle {
    return simulation.add(.{
        .collider = .{ .shape = .{ .capsule = .{ .radius = 0.3, .half_height = 0.5 } } },
        .position = .{ .x = feet.x, .y = feet.y + 0.8, .z = feet.z },
        .kind = .kinematic,
        .user = 1,
    });
}

fn feetOf(simulation: *TestSimulation, walker: simulation_file.BodyHandle) Vec3f {
    const position = simulation.get(walker).?.position;
    return .{ .x = position.x, .y = position.y - 0.8, .z = position.z };
}

test "walking into a wall slides along it, the part into it taken away" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    try addFloor(&simulation);
    // A wall whose face is at x = 1.
    _ = try staticBox(&simulation, .{ .x = 1.5, .y = 1, .z = 0 }, .{ .x = 1, .y = 2, .z = 10 }, .identity);
    const walker = try addWalker(&simulation, .{ .x = 0, .y = 0, .z = 0 });
    var slide: TestSimulation.Slide = undefined;
    for (0..60) |_| slide = try simulation.moveAndSlide(walker, .{ .x = 2, .y = -1, .z = 1 }, dt, .{});
    const feet = feetOf(&simulation, walker);
    // Against the wall: its radius from the face.
    try testing.expectApproxEqAbs(@as(f32, 0.7), feet.x, 1e-3);
    // Along the wall, a meter in a second, nothing taken from it.
    try testing.expectApproxEqAbs(@as(f32, 1), feet.z, 1e-2);
    try testing.expect(slide.on_wall and slide.on_floor);
    try testing.expectApproxEqAbs(@as(f32, 0), slide.velocity.x, 1e-4);
    try testing.expectApproxEqAbs(@as(f32, 1), slide.velocity.z, 1e-4);
    // Its own velocity left at zero, so a step does not move it again.
    try testing.expectEqual(Vec3f{ .x = 0, .y = 0, .z = 0 }, simulation.get(walker).?.velocity);
}

test "a slope gentler than the floor angle is a floor, a steeper one a wall" {
    for ([_]struct { degrees: f32, floor: bool }{ .{ .degrees = 30, .floor = true }, .{ .degrees = 60, .floor = false } }) |case| {
        var simulation: TestSimulation = .init(testing.allocator);
        defer simulation.deinit();
        const tilt = Quat.fromAxisAngle(.{ .x = 0, .y = 0, .z = 1 }, std.math.degreesToRadians(case.degrees));
        _ = try staticBox(&simulation, .{ .x = 0, .y = -0.5, .z = 0 }, .{ .x = 20, .y = 1, .z = 20 }, tilt);
        const walker = try addWalker(&simulation, .{ .x = 0, .y = 0.5, .z = 0 });
        var slide: TestSimulation.Slide = undefined;
        for (0..30) |_| slide = try simulation.moveAndSlide(walker, .{ .x = 0, .y = -5, .z = 0 }, dt, .{});
        try testing.expectEqual(case.floor, slide.on_floor);
        try testing.expectEqual(!case.floor, slide.on_wall);
    }
}

test "a step no higher than the step height is climbed, a higher one blocks" {
    // 0.4 high, above the capsule's round bottom, so only stepping up gets it there: a lower ledge than
    // its radius it rides over by its own roundness.
    for ([_]struct { step_height: f32, climbs: bool }{ .{ .step_height = 0.45, .climbs = true }, .{ .step_height = 0.35, .climbs = false } }) |case| {
        var simulation: TestSimulation = .init(testing.allocator);
        defer simulation.deinit();
        try addFloor(&simulation);
        // A step 0.4 high from x = 1 on.
        _ = try staticBox(&simulation, .{ .x = 6, .y = 0.2, .z = 0 }, .{ .x = 10, .y = 0.4, .z = 10 }, .identity);
        const walker = try addWalker(&simulation, .{ .x = 0, .y = 0, .z = 0 });
        for (0..90) |_| _ = try simulation.moveAndSlide(walker, .{ .x = 2, .y = -2, .z = 0 }, dt, .{ .step_height = case.step_height });
        const feet = feetOf(&simulation, walker);
        if (case.climbs) {
            try testing.expect(feet.x > 2.5);
            try testing.expectApproxEqAbs(@as(f32, 0.4), feet.y, 1e-2);
        } else {
            // Against the step's face, its radius from it.
            try testing.expectApproxEqAbs(@as(f32, 0.7), feet.x, 1e-2);
            try testing.expectApproxEqAbs(@as(f32, 0), feet.y, 1e-2);
        }
    }
}

test "walking down a ramp with snapping stays on it, without leaves it" {
    for ([_]f32{ 0.3, 0 }) |snap| {
        var simulation: TestSimulation = .init(testing.allocator);
        defer simulation.deinit();
        // A ramp falling 30° toward +x.
        const tilt = Quat.fromAxisAngle(.{ .x = 0, .y = 0, .z = 1 }, std.math.degreesToRadians(-30));
        _ = try staticBox(&simulation, .{ .x = 0, .y = -0.5, .z = 0 }, .{ .x = 30, .y = 1, .z = 10 }, tilt);
        const walker = try addWalker(&simulation, .{ .x = -2, .y = 1.3, .z = 0 });
        // Settled onto it first.
        for (0..30) |_| _ = try simulation.moveAndSlide(walker, .{ .x = 0, .y = -3, .z = 0 }, dt, .{ .snap_distance = snap });
        var always = true;
        // Walking down it at 3 m/s with no fall speed of its own, as a walker gets off a ledge.
        for (0..30) |_| always = (try simulation.moveAndSlide(walker, .{ .x = 3, .y = 0, .z = 0 }, dt, .{ .snap_distance = snap })).on_floor and always;
        try testing.expectEqual(snap > 0, always);
    }
}

test "a thin wall is never passed through, however fast" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    try addFloor(&simulation);
    _ = try staticBox(&simulation, .{ .x = 2, .y = 1, .z = 0 }, .{ .x = 0.05, .y = 2, .z = 10 }, .identity);
    const walker = try addWalker(&simulation, .{ .x = 0, .y = 0, .z = 0 });
    // 300 m/s: five meters a step.
    _ = try simulation.moveAndSlide(walker, .{ .x = 300, .y = 0, .z = 0 }, dt, .{});
    try testing.expect(feetOf(&simulation, walker).x < 2);
}

test "walking across a mesh floor's diagonal goes straight on" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const positions = [_][3]f32{ .{ -5, 0, -5 }, .{ 5, 0, 5 }, .{ -5, 0, 5 }, .{ 5, 0, -5 } };
    const triangles = [_][3]u32{ .{ 0, 1, 2 }, .{ 0, 3, 1 } };
    const parts = try fixtures.buildTree(arena.allocator(), try arena.allocator().dupe([3]f32, &positions), try arena.allocator().dupe([3]u32, &triangles), &.{ 0b110, 0b011 });
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    _ = try simulation.add(.{ .collider = .{ .shape = .{ .mesh = .{ .mesh = .fromInt(0x00000000_0000_4000_8000_000000000001) } } }, .position = .{ .x = 0, .y = 0, .z = 0 }, .mesh = try fixtures.loaded(arena.allocator(), parts), .user = 0 });
    const walker = try addWalker(&simulation, .{ .x = -2, .y = 0, .z = 1 });
    // Across the diagonal at right angles, pressing down as gravity would.
    for (0..60) |_| {
        const slide = try simulation.moveAndSlide(walker, .{ .x = 2, .y = -1, .z = -2 }, dt, .{});
        try testing.expect(slide.on_floor and !slide.on_wall);
        try testing.expectApproxEqAbs(@as(f32, 2), slide.velocity.x, 1e-4);
    }
    const feet = feetOf(&simulation, walker);
    try testing.expectApproxEqAbs(@as(f32, 0), feet.y, 1e-3);
    try testing.expectApproxEqAbs(@as(f32, 0), feet.x, 1e-2);
}

test "a body that is not kinematic, or is gone, is refused by name" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    const wall = try staticBox(&simulation, .{ .x = 0, .y = 0, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .identity);
    try testing.expectError(error.BodyNotKinematic, simulation.moveAndSlide(wall, .{ .x = 1, .y = 0, .z = 0 }, dt, .{}));
    const walker = try addWalker(&simulation, .{ .x = 5, .y = 0, .z = 0 });
    simulation.remove(walker);
    try testing.expectError(error.BodyHandleStale, simulation.moveAndSlide(walker, .{ .x = 1, .y = 0, .z = 0 }, dt, .{}));
}
