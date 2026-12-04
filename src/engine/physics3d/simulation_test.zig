//! The simulation's bodies, detection and queries, through its public API.

const std = @import("std");
const math = @import("math");
const simulation_file = @import("simulation.zig");
const shapes = @import("shapes.zig");
const casts = @import("casts.zig");
const fixtures = @import("fixtures.zig");
const BodyDesc = @import("BodyDesc.zig");

const Vec3f = math.Vec3f;
const testing = std.testing;
const TestSimulation = fixtures.TestSimulation;
const Body = TestSimulation.Body;

test "a body made from a desc carries every field the desc has" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    // Every field away from its default, so one dropped on the way shows.
    const desc: BodyDesc = .{
        .collider = .{ .shape = .{ .sphere = .{ .radius = 0.25 } }, .friction = 0.1 },
        .kind = .kinematic,
        .sensor = true,
        .layer = .{ .bits = 4 },
        .mask = .{ .bits = 6 },
        .gravity_scale = 0.5,
        .linear_damping = 0.2,
        .angular_velocity = .{ .x = 0, .y = 1, .z = 0 },
        .angular_damping = 0.3,
        .fixed_rotation = true,
    };
    const handle = try simulation.addFromDesc(desc, .{ .position = .{ .x = 1, .y = 2, .z = 3 }, .scale = .{ .x = 2, .y = 2, .z = 2 } }, 9, null);
    const body = simulation.get(handle).?;
    inline for (comptime std.meta.fieldNames(BodyDesc)) |name| {
        if (comptime std.mem.eql(u8, name, "collider")) continue;
        try testing.expectEqual(@field(desc, name), @field(body.*, name));
    }
    // The scale applied once, to the collider.
    try testing.expectEqual(@as(f32, 0.5), body.collider.shape.sphere.radius);
    try testing.expectEqual(@as(u32, 9), body.user);
}

test "what a simulation cannot hold is refused by name, and leaves nothing behind" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    var turning = fixtures.withUser(fixtures.box(.{ .x = 0, .y = 0, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .static), 0);
    turning.angular_velocity = .{ .x = 1, .y = 0, .z = 0 };
    try testing.expectError(error.StaticBodyTurning, simulation.add(turning));
    var mesh: Body = .{ .collider = .{ .shape = .{ .mesh = .{ .mesh = .fromInt(0x00000000_0000_4000_8000_000000000001) } } }, .position = .{ .x = 0, .y = 0, .z = 0 }, .user = 0 };
    try testing.expectError(error.CollisionMeshMissing, simulation.add(mesh));
    mesh.kind = .kinematic;
    try testing.expectError(error.MeshBodyMoving, simulation.add(mesh));
    // A dynamic body with nothing to weigh: no density, or less.
    var weightless = fixtures.withUser(fixtures.box(.{ .x = 0, .y = 0, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .static), 0);
    weightless.kind = .dynamic;
    weightless.collider.density = 0;
    try testing.expectError(error.DynamicBodyMassless, simulation.add(weightless));
    weightless.collider.density = -1;
    try testing.expectError(error.DynamicBodyMassless, simulation.add(weightless));
    mesh.kind = .dynamic;
    try testing.expectError(error.MeshBodyMoving, simulation.add(mesh));
    try testing.expectEqual(@as(u32, 0), simulation.count());
}

test "a removed body's handle finds nothing, and removing it again is nothing" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    const handle = try simulation.add(fixtures.withUser(fixtures.box(.{ .x = 0, .y = 0, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .static), 0));
    simulation.remove(handle);
    try testing.expect(simulation.get(handle) == null);
    simulation.remove(handle);
    try testing.expectError(error.BodyHandleStale, simulation.castBody(handle, .{ .x = 1, .y = 0, .z = 0 }, .{}));
    // Its slot reused, the old handle still misses.
    _ = try simulation.add(fixtures.withUser(fixtures.box(.{ .x = 5, .y = 0, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .static), 1));
    try testing.expect(simulation.get(handle) == null);
}

test "contacts: overlapping pairs in handle order, layers both ways, sensors only when overlapping" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    const floor = try simulation.add(fixtures.withUser(fixtures.box(.{ .x = 0, .y = -0.5, .z = 0 }, .{ .x = 10, .y = 1, .z = 10 }, .static), 0));
    var crate = fixtures.withUser(fixtures.box(.{ .x = 0, .y = 0.45, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .static), 1);
    crate.kind = .kinematic;
    const crate_handle = try simulation.add(crate);
    // Its mask leaves out the floor's layer: no contact, whichever side asks.
    var ghost = fixtures.withUser(fixtures.box(.{ .x = 3, .y = 0.45, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .static), 2);
    ghost.kind = .kinematic;
    ghost.mask = .{ .bits = 2 };
    _ = try simulation.add(ghost);
    // A sensor a hair above the floor: near, but not overlapping.
    var coin = fixtures.withUser(fixtures.ball(.{ .x = -3, .y = 0.51, .z = 0 }, 0.5, .static), 3);
    coin.kind = .kinematic;
    coin.sensor = true;
    _ = try simulation.add(coin);
    const contacts = try simulation.predictContacts(1.0 / 60.0);
    try testing.expectEqual(@as(usize, 1), contacts.len);
    try testing.expect(contacts[0].a.eql(floor) and contacts[0].b.eql(crate_handle));
    try testing.expect(contacts[0].normal.y > 0.999);
    try testing.expect(contacts[0].isTouching());
    try testing.expectEqual(@as(?u32, 0), contacts[0].other(1));
    try testing.expectEqual(@as(?u32, null), contacts[0].other(7));
}

test "a gap within the speculative margin is predicted, not found" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    _ = try simulation.add(fixtures.withUser(fixtures.box(.{ .x = 0, .y = -0.5, .z = 0 }, .{ .x = 10, .y = 1, .z = 10 }, .static), 0));
    var ball = fixtures.withUser(fixtures.ball(.{ .x = 0, .y = 0.51, .z = 0 }, 0.5, .static), 1);
    ball.kind = .kinematic;
    _ = try simulation.add(ball);
    try testing.expectEqual(@as(usize, 0), (try simulation.findContacts()).len);
    const predicted = try simulation.predictContacts(1.0 / 60.0);
    try testing.expectEqual(@as(usize, 1), predicted.len);
    try testing.expect(!predicted[0].isTouching());
    try testing.expectApproxEqAbs(@as(f32, -0.01), predicted[0].points.constSlice()[0].depth, 1e-5);
}

test "a step moves a kinematic body by its velocity and turns it by its spin" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    var platform = fixtures.withUser(fixtures.box(.{ .x = 0, .y = 0, .z = 0 }, .{ .x = 2, .y = 0.2, .z = 2 }, .static), 0);
    platform.kind = .kinematic;
    platform.velocity = .{ .x = 1, .y = 0, .z = 0 };
    platform.angular_velocity = .{ .x = 0, .y = std.math.pi, .z = 0 };
    const handle = try simulation.add(platform);
    for (0..30) |_| _ = try simulation.step(1.0 / 60.0);
    const body = simulation.get(handle).?;
    try testing.expectApproxEqAbs(@as(f32, 0.5), body.position.x, 1e-5);
    // Half a second at π a second: a quarter turn, +x to -z.
    const turned = body.rotation.rotate(.{ .x = 1, .y = 0, .z = 0 });
    try testing.expectApproxEqAbs(@as(f32, -1), turned.z, 1e-4);
}

/// A field of random bodies, a quarter of them kinematic.
fn scatter(simulation: *TestSimulation, random: std.Random, count: usize, spread: f32) !void {
    for (0..count) |at| {
        const position: Vec3f = .{ .x = (random.float(f32) - 0.5) * spread, .y = (random.float(f32) - 0.5) * spread, .z = (random.float(f32) - 0.5) * spread };
        var body: Body = switch (random.uintLessThan(u8, 3)) {
            0 => fixtures.withUser(fixtures.ball(position, 0.3 + random.float(f32), .static), @intCast(at)),
            1 => .{ .collider = .{ .shape = .{ .capsule = .{ .radius = 0.3, .half_height = random.float(f32) } } }, .position = position, .user = @intCast(at) },
            else => fixtures.withUser(fixtures.box(position, .{ .x = 0.5 + random.float(f32), .y = 0.5 + random.float(f32), .z = 0.5 + random.float(f32) }, .static), @intCast(at)),
        };
        body.rotation = math.Quat.fromAxisAngle(.{ .x = random.float(f32), .y = random.float(f32) + 0.1, .z = random.float(f32) }, random.float(f32) * 6);
        if (at % 4 == 0) body.kind = .kinematic;
        if (at % 7 == 0) body.sensor = true;
        if (at % 5 == 0) body.layer = .{ .bits = 2 };
        _ = try simulation.add(body);
    }
}

test "a ray through the trees meets what looking at every body meets, the filter obeyed" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    var prng: std.Random.DefaultPrng = .init(41);
    const random = prng.random();
    try scatter(&simulation, random, 120, 20);
    const filters = [_]simulation_file.QueryFilter{ .{}, .{ .sensors = true }, .{ .mask = .{ .bits = 2 } } };
    var hits: usize = 0;
    for (0..300) |round| {
        const origin: Vec3f = .{ .x = (random.float(f32) - 0.5) * 30, .y = (random.float(f32) - 0.5) * 30, .z = (random.float(f32) - 0.5) * 30 };
        // Toward somewhere among the bodies and on past it.
        const aim: Vec3f = .{ .x = (random.float(f32) - 0.5) * 10, .y = (random.float(f32) - 0.5) * 10, .z = (random.float(f32) - 0.5) * 10 };
        const translation = math.Vector.mulScalar(math.Vector.sub(aim, origin), 2);
        const filter = filters[round % filters.len];
        var expected: ?TestSimulation.RayHit = null;
        var entries = simulation.bodies.constIterator();
        while (entries.next()) |entry| {
            if (!filter.admits(entry.handle, entry.value.body.layer, entry.value.body.sensor)) continue;
            const hit = casts.castPoint(origin, translation, entry.value.body.placed()) orelse continue;
            if (expected == null or hit.fraction < expected.?.fraction) expected = .{ .body = entry.handle, .user = entry.value.body.user, .point = origin, .normal = hit.normal, .fraction = hit.fraction };
        }
        const found = simulation.castRay(origin, translation, filter);
        try testing.expectEqual(expected == null, found == null);
        if (found) |hit| {
            hits += 1;
            try testing.expect(hit.body.eql(expected.?.body));
            try testing.expectEqual(expected.?.fraction, hit.fraction);
        }
        // Every hit, in order, the nearest the same.
        var all: std.ArrayList(TestSimulation.RayHit) = .empty;
        defer all.deinit(testing.allocator);
        try simulation.castRayAll(testing.allocator, origin, translation, filter, &all);
        if (found) |hit| try testing.expect(all.items[0].body.eql(hit.body));
        if (all.items.len > 1) for (all.items[1..], all.items[0 .. all.items.len - 1]) |later, earlier| try testing.expect(later.fraction >= earlier.fraction);
    }
    try testing.expect(hits > 50);
}

test "a shape cast through the trees meets what casting at every body meets" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    var prng: std.Random.DefaultPrng = .init(42);
    const random = prng.random();
    try scatter(&simulation, random, 80, 20);
    var hits: usize = 0;
    for (0..100) |_| {
        const placement: math.Transform3D = .{ .position = .{ .x = (random.float(f32) - 0.5) * 30, .y = (random.float(f32) - 0.5) * 30, .z = (random.float(f32) - 0.5) * 30 } };
        // Toward somewhere among the bodies and on past it.
        const aim: Vec3f = .{ .x = (random.float(f32) - 0.5) * 10, .y = (random.float(f32) - 0.5) * 10, .z = (random.float(f32) - 0.5) * 10 };
        const translation = math.Vector.mulScalar(math.Vector.sub(aim, placement.position), 2);
        const collider: shapes.Collider = .{ .shape = .{ .capsule = .{ .radius = 0.4, .half_height = 0.5 } } };
        const mover = shapes.Placed.place(collider, placement.position, placement.rotation, null);
        var expected: ?f32 = null;
        var entries = simulation.bodies.constIterator();
        while (entries.next()) |entry| {
            if (entry.value.body.sensor) continue;
            const hit = casts.cast(mover, translation, entry.value.body.placed()) orelse continue;
            if (expected == null or hit.fraction < expected.?) expected = hit.fraction;
        }
        const found = simulation.castShape(collider, placement.position, placement.rotation, translation, .{});
        try testing.expectEqual(expected == null, found == null);
        if (found) |hit| {
            hits += 1;
            try testing.expectEqual(expected.?, hit.fraction);
        }
    }
    try testing.expect(hits > 20);
}

test "a point query finds the solids holding it, a box query the bounds it meets, in handle order, after what the list held" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    const big = try simulation.add(fixtures.withUser(fixtures.box(.{ .x = 0, .y = 0, .z = 0 }, .{ .x = 4, .y = 4, .z = 4 }, .static), 0));
    const ball = try simulation.add(fixtures.withUser(fixtures.ball(.{ .x = 1, .y = 1, .z = 1 }, 0.5, .static), 1));
    _ = try simulation.add(fixtures.withUser(fixtures.ball(.{ .x = 10, .y = 0, .z = 0 }, 0.5, .static), 2));
    var hits: std.ArrayList(simulation_file.BodyHandle) = .empty;
    defer hits.deinit(testing.allocator);
    try simulation.queryPoint(testing.allocator, .{ .x = 1.1, .y = 1, .z = 1 }, .{}, &hits);
    try testing.expectEqual(@as(usize, 2), hits.items.len);
    try testing.expect(hits.items[0].eql(big) and hits.items[1].eql(ball));
    // Inside the big box, and inside the ball's bounds but not the ball — appended, the first two kept.
    try simulation.queryPoint(testing.allocator, .{ .x = 1.45, .y = 1.45, .z = 1 }, .{}, &hits);
    try testing.expectEqual(@as(usize, 3), hits.items.len);
    try testing.expect(hits.items[0].eql(big) and hits.items[1].eql(ball) and hits.items[2].eql(big));
    hits.clearRetainingCapacity();
    try simulation.queryAabb(testing.allocator, .{ .min = .{ .x = 9, .y = -1, .z = -1 }, .max = .{ .x = 9.6, .y = 1, .z = 1 } }, .{}, &hits);
    try testing.expectEqual(@as(usize, 1), hits.items.len);
    try testing.expectEqual(@as(u32, 2), simulation.get(hits.items[0]).?.user);
}

test "the same bodies make the same contacts, bit for bit" {
    var results: [2]std.ArrayList(TestSimulation.Contact) = .{ .empty, .empty };
    defer for (&results) |*list| list.deinit(testing.allocator);
    for (&results) |*list| {
        var simulation: TestSimulation = .init(testing.allocator);
        defer simulation.deinit();
        var prng: std.Random.DefaultPrng = .init(43);
        try scatter(&simulation, prng.random(), 150, 8);
        for (try simulation.predictContacts(1.0 / 60.0)) |contact| try list.append(testing.allocator, contact);
    }
    try testing.expect(results[0].items.len > 10);
    try testing.expectEqual(results[0].items.len, results[1].items.len);
    for (results[0].items, results[1].items) |a, b| try testing.expect(std.meta.eql(a, b));
}

test "a mesh body is collided as its triangles" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const positions = [_][3]f32{ .{ -2, 0, -2 }, .{ 2, 0, 2 }, .{ -2, 0, 2 }, .{ 2, 0, -2 } };
    const triangles = [_][3]u32{ .{ 0, 1, 2 }, .{ 0, 3, 1 } };
    const parts = try fixtures.buildTree(arena.allocator(), try arena.allocator().dupe([3]f32, &positions), try arena.allocator().dupe([3]u32, &triangles), &.{ 0b110, 0b011 });
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    const desc: BodyDesc = .{ .collider = .{ .shape = .{ .mesh = .{ .mesh = .fromInt(0x00000000_0000_4000_8000_000000000001) } } } };
    _ = try simulation.addFromDesc(desc, .{ .position = .{ .x = 0, .y = 1, .z = 0 } }, 0, try fixtures.loaded(arena.allocator(), parts));
    var crate = fixtures.withUser(fixtures.box(.{ .x = 0.1, .y = 1.48, .z = -0.2 }, .{ .x = 1, .y = 1, .z = 1 }, .static), 1);
    crate.kind = .kinematic;
    _ = try simulation.add(crate);
    const contacts = try simulation.findContacts();
    try testing.expectEqual(@as(usize, 1), contacts.len);
    try testing.expect(contacts[0].normal.y > 0.999);
    try testing.expectEqual(@as(usize, 4), contacts[0].points.len);
    // And a ray finds the floor where it was put, a meter up.
    const hit = simulation.castRay(.{ .x = 1, .y = 5, .z = 1.5 }, .{ .x = 0, .y = -10, .z = 0 }, .{}).?;
    try testing.expectApproxEqAbs(@as(f32, 1), hit.point.y, 1e-5);
}

test "a body put somewhere else is found there, and no longer where it was" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    var mover = fixtures.withUser(fixtures.box(.{ .x = 0, .y = 0, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .static), 0);
    mover.kind = .kinematic;
    const handle = try simulation.add(mover);
    simulation.setTransform(handle, .{ .position = .{ .x = 20, .y = 0, .z = 0 } });
    try testing.expect(simulation.castRay(.{ .x = 0, .y = 5, .z = 0 }, .{ .x = 0, .y = -10, .z = 0 }, .{}) == null);
    try testing.expect(simulation.castRay(.{ .x = 20, .y = 5, .z = 0 }, .{ .x = 0, .y = -10, .z = 0 }, .{}).?.body.eql(handle));
}

test "the debug view outlines every collider, those touching again, and each touching point's normal" {
    var simulation: TestSimulation = .init(testing.allocator);
    defer simulation.deinit();
    _ = try simulation.add(fixtures.withUser(fixtures.box(.{ .x = 0, .y = -0.5, .z = 0 }, .{ .x = 10, .y = 1, .z = 10 }, .static), 0));
    var crate = fixtures.withUser(fixtures.box(.{ .x = 0, .y = 0.45, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .static), 1);
    crate.kind = .kinematic;
    _ = try simulation.add(crate);
    _ = try simulation.add(fixtures.withUser(fixtures.box(.{ .x = 5, .y = 3, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 }, .static), 2));
    const Recorder = struct {
        batches: std.ArrayList(struct { count: usize, color: math.Color }) = .empty,
        ends: std.ArrayList([2]Vec3f) = .empty,
        fn drawSegments(ctx: *anyopaque, segments: []const @import("DebugDrawer.zig").Segment, color: math.Color) @import("DebugDrawer.zig").Error!void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            try self.batches.append(testing.allocator, .{ .count = segments.len, .color = color });
            try self.ends.appendSlice(testing.allocator, segments);
        }
    };
    var recorder: Recorder = .{};
    defer recorder.batches.deinit(testing.allocator);
    defer recorder.ends.deinit(testing.allocator);
    const style: @import("debug_draw.zig").DebugStyle = .{};
    try simulation.drawDebug(try simulation.findContacts(), .{ .ctx = &recorder, .vtab = &.{ .drawSegments = Recorder.drawSegments } }, style);
    const batches = recorder.batches.items;
    try testing.expectEqual(@as(usize, 3), batches.len);
    // Three boxes of twelve edges; the two touching again; the crate's four corners' normals.
    try testing.expectEqual(@as(usize, 36), batches[0].count);
    try testing.expectEqual(style.collider, batches[0].color);
    try testing.expectEqual(@as(usize, 24), batches[1].count);
    try testing.expectEqual(style.touching, batches[1].color);
    try testing.expectEqual(@as(usize, 4), batches[2].count);
    for (recorder.ends.items[60..]) |normal| try testing.expectApproxEqAbs(style.normal_length, normal[1].y - normal[0].y, 1e-5);
}
