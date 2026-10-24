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
//! Bodies are a seeded random mix of circles and rotated boxes, spread so density (and so contacts
//! per body) stays roughly constant as the count grows. The static figure is the fastest of several
//! runs, the least noisy estimate of what the code costs; the moving figure is the mean over a
//! sequence of frames, since every frame is different work. Refuses to run unoptimised, where the
//! numbers would describe safety checks rather than the algorithms.

const std = @import("std");
const builtin = @import("builtin");
const engine = @import("egg-9");

const physics = engine.physics;
const math = engine.math;

const counts = [_]usize{ 256, 1024, 4096, 16384 };
const static_runs = 25;
const moving_frames = 120;
const cast_count = 256;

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
        const side: f32 = @sqrt(@as(f32, @floatFromInt(count))) * 0.9;
        var simulation = physics.Simulation(u32).init(allocator);
        defer simulation.deinit();
        const handles = try allocator.alloc(physics.BodyHandle, count);
        defer allocator.free(handles);
        const velocities = try allocator.alloc(math.Vec2f, count);
        defer allocator.free(velocities);
        for (handles, velocities, 0..) |*handle, *velocity, index| {
            const collider: physics.Collider = if (random.boolean())
                .{ .shape = .{ .circle = .{ .radius = 0.1 + random.float(f32) * 0.4 } } }
            else
                .{ .shape = .{ .box = .{ .half_extents = .{ .x = 0.1 + random.float(f32) * 0.4, .y = 0.1 + random.float(f32) * 0.4 } } } };
            handle.* = try simulation.add(.{
                .collider = collider,
                .position = .{ .x = random.float(f32) * side, .y = random.float(f32) * side },
                .rotation = random.float(f32) * std.math.tau,
                .user = @intCast(index),
            });
            // Up to a twentieth of a unit per frame: small next to a body, as at 60 Hz.
            velocity.* = .{ .x = (random.float(f32) - 0.5) * 0.1, .y = (random.float(f32) - 0.5) * 0.1 };
        }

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

        // Casts from random points in random directions, a quarter of the world long.
        const reach = side / 4;
        const crate: physics.Collider = .{ .shape = .{ .box = .{ .half_extents = .{ .x = 0.3, .y = 0.3 } } } };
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
            contacts,
            micros(static_best),
            micros(moving_total / moving_frames),
            step_means[0],
            step_means[1],
            step_means[2],
            micros(ray_total / cast_count),
            micros(shape_total / cast_count),
        });
    }
}

fn elapsed(io: std.Io, start: std.Io.Timestamp) u64 {
    return @intCast(start.untilNow(io, .awake).toNanoseconds());
}

fn micros(nanoseconds: u64) f64 {
    return @as(f64, @floatFromInt(nanoseconds)) / 1000.0;
}
