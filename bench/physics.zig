//! Physics benchmark: `zig build bench-physics --release=fast`.
//!
//! Times the physics simulation at several body counts — `Simulation.findContacts` in two scenes, then
//! `Simulation.step` and the casts:
//!
//! - **static** — the same simulation queried repeatedly;
//! - **moving** — every body drifts a little between queries, as in a running app. This is the case
//!   temporal coherence is about: bodies barely move between frames, so last frame's sort order is
//!   nearly right;
//! - **step @N** — the same bodies made dynamic, with their drift as velocity and no gravity, timed
//!   through `Simulation.step` at N sub-steps: prediction, integration and the solver together. The
//!   sub-step count is the physics accuracy knob, so its cost is measured at three settings;
//! - **ray** and **shape** — one `Simulation.castRay` and one `Simulation.castShape` (a box), each the mean over
//!   a batch of seeded casts a quarter of the world long. Every body is visited per cast, so these
//!   grow with the count; they are the figures that say when a broad-phase query is due.
//!
//! A second table times what a tree in the broad phase would change (`src/engine/CLAUDE.md`, physics):
//!
//! - **column** — the same bodies in a column four units wide, at the same density: every body shares
//!   an x-range with most others, sort-and-sweep's worst case, static and moving as above;
//! - **short rays** — a frame of 1024 rays one unit long, as a game casts for the ground under each of
//!   its characters: every body is visited per cast however short it is, so this is the cost a query
//!   through the broad phase would remove.
//!
//! A third table times 3D physics (`physics3d`) the same way: detection still and drifting, `step` at
//! 1, 4 and 8 sub-steps with every body dynamic, a step with every body asleep, one ray and one box cast a
//! quarter of the world long, and a frame of 1024 rays a meter long down at the ground. Its bodies are
//! a seeded mix of spheres, capsules and turned boxes in a slab four meters deep, at a density that stays
//! the same as the count grows; detection is timed on them as kinematic bodies, since static ones never
//! pair with each other.
//!
//! Bodies are a seeded random mix of circles and rotated boxes, spread so density (and so contacts
//! per body) stays roughly constant as the count grows. The static figure is the fastest of several
//! runs, the least noisy estimate of what the code costs; the moving figure is the mean over a
//! sequence of frames, since every frame is different work. Refuses to run unoptimized, where the
//! numbers would describe safety checks rather than the algorithms.

const std = @import("std");
const builtin = @import("builtin");
const engine = @import("egg-9");

const physics2d = engine.physics2d;
const physics3d = engine.physics3d;
const math = engine.math;

const counts = [_]usize{ 256, 1024, 4096, 16384 };
const static_runs = 25;
const moving_frames = 120;
const cast_count = 256;
const short_rays = 1024;
/// Bodies to a square unit, as the main scene spreads them (`side`).
const density: f32 = 1.0 / (0.9 * 0.9);

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    var stdout_buffer: [4096]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(io, &stdout_buffer);
    const out = &stdout_writer.interface;
    defer out.flush() catch {};

    if (builtin.mode != .fast) {
        try out.print("bench-physics: build with --release=fast; a {t} build measures safety checks, not the code.\n", .{builtin.mode});
        try out.flush();
        std.process.exit(1);
    }

    const allocator = init.gpa;
    try out.print("Simulation.findContacts: static is the fastest of {d} runs, moving the mean over {d} frames\n\n", .{ static_runs, moving_frames });
    try out.print("{s: >7} {s: >9} | {s: >12} | {s: >12} | {s: >12} | {s: >12} | {s: >12} | {s: >12} | {s: >12}\n", .{ "bodies", "contacts", "static", "moving", "step @1", "step @4", "step @8", "ray", "shape" });

    for (counts) |count| {
        var prng: std.Random.DefaultPrng = .init(0x9e3779b9 + count);
        const random = prng.random();

        // Side length grows with sqrt(count), keeping density constant.
        const side: f32 = @sqrt(@as(f32, @floatFromInt(count)) / density);
        var simulation = physics2d.Simulation(u32).init(allocator);
        defer simulation.deinit();
        const handles = try allocator.alloc(physics2d.BodyHandle, count);
        defer allocator.free(handles);
        const velocities = try allocator.alloc(math.Vec2f, count);
        defer allocator.free(velocities);
        try fill(&simulation, random, handles, velocities, side, side);
        const found = try timeContacts(io, &simulation, handles, velocities);

        // Casts from random points in random directions, a quarter of the world long.
        const reach = side / 4;
        const crate: physics2d.Collider = .{ .shape = .{ .box = .{ .size = .{ .x = 0.6, .y = 0.6 } } } };
        var ray_total: u64 = 0;
        var shape_total: u64 = 0;
        for (0..cast_count) |_| {
            const origin = math.Vec2f{ .x = random.float(f32) * side, .y = random.float(f32) * side };
            const angle = random.float(f32) * std.math.tau;
            const translation = math.Vec2f{ .x = @cos(angle) * reach, .y = @sin(angle) * reach };
            var start = std.Io.Timestamp.now(io, .awake);
            std.mem.doNotOptimizeAway(simulation.castRay(origin, translation, .{}));
            ray_total += elapsed(io, start);
            start = std.Io.Timestamp.now(io, .awake);
            std.mem.doNotOptimizeAway(simulation.castShape(crate, origin, angle, translation, .{}));
            shape_total += elapsed(io, start);
        }

        // The solver resolves only pairs with a dynamic body, so make them all dynamic, carrying their
        // drift as velocity. No gravity: the bodies stay spread at the same density rather than piling
        // up, which would measure a different scene.
        simulation.gravity = .{ .x = 0, .y = 0 };
        for (handles, velocities) |handle, velocity| {
            const body = simulation.get(handle).?;
            body.kind = .dynamic;
            body.velocity = .{ .x = velocity.x * 60, .y = velocity.y * 60 };
        }
        var step_means: [3]f64 = undefined;
        for ([_]u32{ 1, 4, 8 }, &step_means) |substeps, *mean| {
            simulation.substeps = substeps;
            var step_total: u64 = 0;
            for (0..moving_frames) |_| {
                const start = std.Io.Timestamp.now(io, .awake);
                std.mem.doNotOptimizeAway((try simulation.step(1.0 / 60.0)).len);
                step_total += elapsed(io, start);
            }
            mean.* = micros(step_total / moving_frames);
        }

        try out.print("{d: >7} {d: >9} | {d: >9.1} us | {d: >9.1} us | {d: >9.1} us | {d: >9.1} us | {d: >9.1} us | {d: >9.1} us | {d: >9.1} us\n", .{
            count,
            found.contacts,
            found.static_best,
            found.moving_mean,
            step_means[0],
            step_means[1],
            step_means[2],
            micros(ray_total / cast_count),
            micros(shape_total / cast_count),
        });
    }

    try out.print("\nWhat a tree in the broad phase would change: a column four units wide, and a frame of {d} rays one unit long\n\n", .{short_rays});
    try out.print("{s: >7} {s: >9} | {s: >14} | {s: >14} | {s: >14}\n", .{ "bodies", "contacts", "column static", "column moving", "short rays" });
    for (counts) |count| {
        var prng: std.Random.DefaultPrng = .init(0x7f4a7c15 + count);
        const random = prng.random();
        const width: f32 = 4;
        const height = @as(f32, @floatFromInt(count)) / density / width;
        var simulation = physics2d.Simulation(u32).init(allocator);
        defer simulation.deinit();
        const handles = try allocator.alloc(physics2d.BodyHandle, count);
        defer allocator.free(handles);
        const velocities = try allocator.alloc(math.Vec2f, count);
        defer allocator.free(velocities);
        try fill(&simulation, random, handles, velocities, width, height);
        const column = try timeContacts(io, &simulation, handles, velocities);

        // The rays over the main scene's square, as many characters each checking under its feet.
        const side: f32 = @sqrt(@as(f32, @floatFromInt(count)) / density);
        var square = physics2d.Simulation(u32).init(allocator);
        defer square.deinit();
        try fill(&square, random, handles, velocities, side, side);
        const start = std.Io.Timestamp.now(io, .awake);
        for (0..short_rays) |_| {
            const origin = math.Vec2f{ .x = random.float(f32) * side, .y = random.float(f32) * side };
            std.mem.doNotOptimizeAway(square.castRay(origin, .{ .x = 0, .y = -1 }, .{}));
        }
        const rays = micros(elapsed(io, start));

        try out.print("{d: >7} {d: >9} | {d: >11.1} us | {d: >11.1} us | {d: >11.1} us\n", .{ count, column.contacts, column.static_best, column.moving_mean, rays });
    }

    try benchmark3D(io, allocator, out);
}

/// Bodies to a cubic meter in the 3D scene's slab, as `fill3D` spreads them.
const density_3d: f32 = 0.6;
/// How deep the 3D slab is.
const slab_height: f32 = 4;

fn benchmark3D(io: std.Io, allocator: std.mem.Allocator, out: *std.Io.Writer) !void {
    try out.print("\nphysics3d: detection static is the fastest of {d} runs, the rest the mean over {d} frames\n\n", .{ static_runs, moving_frames });
    try out.print("{s: >7} {s: >9} | {s: >12} | {s: >12} | {s: >12} | {s: >12} | {s: >12} | {s: >12} | {s: >12} | {s: >12} | {s: >12}\n", .{ "bodies", "contacts", "static", "moving", "step @1", "step @4", "step @8", "asleep", "ray", "shape", "short rays" });
    for (counts) |count| {
        var prng: std.Random.DefaultPrng = .init(0x3c6ef372 + count);
        const random = prng.random();
        const side: f32 = @sqrt(@as(f32, @floatFromInt(count)) / density_3d / slab_height);
        var simulation = physics3d.Simulation(u32).init(allocator);
        defer simulation.deinit();
        const handles = try allocator.alloc(physics3d.BodyHandle, count);
        defer allocator.free(handles);
        const velocities = try allocator.alloc(math.Vec3f, count);
        defer allocator.free(velocities);
        try fill3D(&simulation, random, handles, velocities, side, false);

        var static_best: u64 = std.math.maxInt(u64);
        var contacts: usize = 0;
        for (0..static_runs) |_| {
            const start = std.Io.Timestamp.now(io, .awake);
            contacts = (try simulation.findContacts()).len;
            static_best = @min(static_best, elapsed(io, start));
        }
        var moving_total: u64 = 0;
        for (0..moving_frames) |_| {
            for (handles, velocities) |handle, velocity| {
                const body = simulation.get(handle).?;
                body.position = math.Vector.add(body.position, velocity);
            }
            const start = std.Io.Timestamp.now(io, .awake);
            std.mem.doNotOptimizeAway((try simulation.findContacts()).len);
            moving_total += elapsed(io, start);
        }

        const reach = side / 4;
        const crate: physics3d.Collider = .{ .shape = .{ .box = .{ .size = .{ .x = 0.6, .y = 0.6, .z = 0.6 } } } };
        var ray_total: u64 = 0;
        var shape_total: u64 = 0;
        for (0..cast_count) |_| {
            const origin = randomPoint(random, side);
            const direction = math.Vector.normalize(math.Vec3f{ .x = random.float(f32) - 0.5, .y = random.float(f32) - 0.5, .z = random.float(f32) - 0.5 });
            const translation = math.Vector.mulScalar(direction, reach);
            var start = std.Io.Timestamp.now(io, .awake);
            std.mem.doNotOptimizeAway(simulation.castRay(origin, translation, .{}));
            ray_total += elapsed(io, start);
            start = std.Io.Timestamp.now(io, .awake);
            std.mem.doNotOptimizeAway(simulation.castShape(crate, .{ .position = origin }, translation, .{}));
            shape_total += elapsed(io, start);
        }
        var start = std.Io.Timestamp.now(io, .awake);
        for (0..short_rays) |_| {
            std.mem.doNotOptimizeAway(simulation.castRay(randomPoint(random, side), .{ .x = 0, .y = -1, .z = 0 }, .{}));
        }
        const rays = elapsed(io, start);

        // Every body dynamic, carrying its drift as velocity, and no gravity: the scene stays spread at
        // the same density rather than piling up.
        simulation.gravity = .{ .x = 0, .y = 0, .z = 0 };
        for (handles, velocities) |handle, velocity| {
            const body = simulation.get(handle).?;
            body.kind = .dynamic;
            body.velocity = math.Vector.mulScalar(velocity, 60);
        }
        var step_means: [3]f64 = undefined;
        for ([_]u32{ 1, 4, 8 }, &step_means) |substeps, *mean| {
            simulation.substeps = substeps;
            var step_total: u64 = 0;
            for (0..moving_frames) |_| {
                start = std.Io.Timestamp.now(io, .awake);
                std.mem.doNotOptimizeAway((try simulation.step(1.0 / 60.0)).len);
                step_total += elapsed(io, start);
            }
            mean.* = micros(step_total / moving_frames);
        }

        // The same scene asleep: what a settled level costs a step.
        var sleeping = physics3d.Simulation(u32).init(allocator);
        defer sleeping.deinit();
        try fill3D(&sleeping, random, handles, velocities, side, true);
        var asleep_total: u64 = 0;
        for (0..moving_frames) |_| {
            start = std.Io.Timestamp.now(io, .awake);
            std.mem.doNotOptimizeAway((try sleeping.step(1.0 / 60.0)).len);
            asleep_total += elapsed(io, start);
        }

        try out.print("{d: >7} {d: >9} | {d: >9.1} us | {d: >9.1} us | {d: >9.1} us | {d: >9.1} us | {d: >9.1} us | {d: >9.1} us | {d: >9.1} us | {d: >9.1} us | {d: >9.1} us\n", .{
            count,
            contacts,
            micros(static_best),
            micros(moving_total / moving_frames),
            step_means[0],
            step_means[1],
            step_means[2],
            micros(asleep_total / moving_frames),
            micros(ray_total / cast_count),
            micros(shape_total / cast_count),
            micros(rays),
        });
    }
}

fn randomPoint(random: std.Random, side: f32) math.Vec3f {
    return .{ .x = random.float(f32) * side, .y = random.float(f32) * slab_height, .z = random.float(f32) * side };
}

/// `handles.len` bodies in `simulation`, a seeded mix of spheres, capsules and turned boxes spread over a
/// slab `side` square and `slab_height` deep — kinematic, so detection pairs them, or dynamic and asleep —
/// each with a drift in `velocities` of up to a twentieth of a meter a frame.
fn fill3D(simulation: *physics3d.Simulation(u32), random: std.Random, handles: []physics3d.BodyHandle, velocities: []math.Vec3f, side: f32, asleep: bool) !void {
    for (handles, velocities, 0..) |*handle, *velocity, index| {
        const shape: physics3d.Shape = switch (random.uintLessThan(u8, 3)) {
            0 => .{ .sphere = .{ .radius = 0.1 + random.float(f32) * 0.4 } },
            1 => .{ .capsule = .{ .radius = 0.1 + random.float(f32) * 0.2, .half_height = 0.1 + random.float(f32) * 0.3 } },
            else => .{ .box = .{ .size = .{ .x = 0.2 + random.float(f32) * 0.8, .y = 0.2 + random.float(f32) * 0.8, .z = 0.2 + random.float(f32) * 0.8 } } },
        };
        handle.* = try simulation.add(.{
            .collider = .{ .shape = shape },
            .position = randomPoint(random, side),
            .rotation = math.Quat.fromAxisAngle(.{ .x = random.float(f32) - 0.5, .y = random.float(f32) - 0.5, .z = random.float(f32) - 0.5 }, random.float(f32) * std.math.tau),
            .kind = if (asleep) .dynamic else .kinematic,
            .asleep = asleep,
            .user = @intCast(index),
        });
        velocity.* = .{ .x = (random.float(f32) - 0.5) * 0.1, .y = (random.float(f32) - 0.5) * 0.1, .z = (random.float(f32) - 0.5) * 0.1 };
    }
}

/// `handles.len` bodies in `simulation`, a seeded random mix of circles and rotated boxes spread over
/// `width` by `height`, each with a drift in `velocities` of up to a twentieth of a unit a frame.
fn fill(simulation: *physics2d.Simulation(u32), random: std.Random, handles: []physics2d.BodyHandle, velocities: []math.Vec2f, width: f32, height: f32) !void {
    for (handles, velocities, 0..) |*handle, *velocity, index| {
        const collider: physics2d.Collider = if (random.boolean())
            .{ .shape = .{ .circle = .{ .radius = 0.1 + random.float(f32) * 0.4 } } }
        else
            .{ .shape = .{ .box = .{ .size = .{ .x = 0.2 + random.float(f32) * 0.8, .y = 0.2 + random.float(f32) * 0.8 } } } };
        handle.* = try simulation.add(.{
            .collider = collider,
            .position = .{ .x = random.float(f32) * width, .y = random.float(f32) * height },
            .rotation = random.float(f32) * std.math.tau,
            .user = @intCast(index),
        });
        // Up to a twentieth of a unit per frame: small next to a body, as at 60 Hz.
        velocity.* = .{ .x = (random.float(f32) - 0.5) * 0.1, .y = (random.float(f32) - 0.5) * 0.1 };
    }
}

/// `Simulation.findContacts` timed on `simulation` as it is — the fastest of several runs — and then
/// with every body drifting by its velocity between queries — the mean over a sequence of frames.
fn timeContacts(io: std.Io, simulation: *physics2d.Simulation(u32), handles: []const physics2d.BodyHandle, velocities: []const math.Vec2f) !struct { contacts: usize, static_best: f64, moving_mean: f64 } {
    var static_best: u64 = std.math.maxInt(u64);
    var contacts: usize = 0;
    for (0..static_runs) |_| {
        const start = std.Io.Timestamp.now(io, .awake);
        contacts = (try simulation.findContacts()).len;
        static_best = @min(static_best, elapsed(io, start));
    }
    var moving_total: u64 = 0;
    for (0..moving_frames) |_| {
        // Moving the bodies is the app's work, not the query's, so it is outside the timing.
        for (handles, velocities) |handle, velocity| {
            const body = simulation.get(handle).?;
            body.position.x += velocity.x;
            body.position.y += velocity.y;
        }
        const start = std.Io.Timestamp.now(io, .awake);
        std.mem.doNotOptimizeAway((try simulation.findContacts()).len);
        moving_total += elapsed(io, start);
    }
    return .{ .contacts = contacts, .static_best = micros(static_best), .moving_mean = micros(moving_total / moving_frames) };
}

fn elapsed(io: std.Io, start: std.Io.Timestamp) u64 {
    return @intCast(start.untilNow(io, .awake).toNanoseconds());
}

fn micros(nanoseconds: u64) f64 {
    return @as(f64, @floatFromInt(nanoseconds)) / 1000.0;
}
