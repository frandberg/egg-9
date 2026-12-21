//! The driver of a program whose platform leaves the loop to it — headless, or on a window system
//! whose events are polled: the program started, frames run as fast as presenting lets them and
//! no faster than the fastest display refreshes, or, when a frame shows nothing, each time a step is
//! owed — or, on a simulated clock, one step a frame and no waiting — and the program stopped once it
//! is no longer running or has run the frames it was given.

const std = @import("std");

const Duration = std.Io.Duration;

/// How the loop runs a program: with windows or none, on which clock, and for how many frames.
pub const Run = struct {
    /// Whether the program runs with no window system, its canvases offscreen targets: what its `init`
    /// is told. A program built with no window system runs with none whatever this says.
    headless: bool,
    clock: Clock = .real,
    /// The frames the program runs before it stops, as cleanly as if its app had asked to quit;
    /// `null` for as many as it runs.
    frames: ?u64 = null,

    pub const Clock = enum {
        /// Each frame advanced to when it starts, and the loop waiting as `run` says: the app's time
        /// keeps the clock's pace.
        real,
        /// Each frame one step after the last, from zero, and no wait between frames: every frame owes
        /// exactly one step, as fast as the program goes, the same steps on every run whatever the
        /// machine.
        simulated,
    };
};

/// Runs `Program` from start to end on this thread: a `Runtime`, or any type declaring what this calls
/// of one — `InitError`, `FrameError` and `time_step`, `init` taking `run.headless` and returning a
/// `*Program`, `deinit`, `isRunning`, `runFrame` taking when its frame is shown and whether it is the
/// last of `run.frames`, returning whether it showed, and `nextStepTime`.
///
/// On the real clock, after a frame shown it waits until the display period `findDisplayPeriod`
/// returns, less a tenth, has passed since the frame started: presenting waits for the display only
/// while a window is on screen, and a window covered, or on a screen locked, would otherwise be drawn
/// as fast as the processor can. A tenth less, so a display a little faster than the whole hertz it
/// reports is never held back. After a frame no window showed, or one shown where no display reports
/// its period — none connected, or every one asleep — it waits until the next step is owed. `null`
/// for a program with no display to ask. On the simulated clock it never waits.
pub fn run(
    comptime Program: type,
    comptime findDisplayPeriod: ?fn (*Program) ?Duration,
    how: Run,
    allocator: std.mem.Allocator,
    io: std.Io,
    environ: *std.process.Environ.Map,
    args: []const [:0]const u8,
) (Program.InitError || Program.FrameError || std.Io.Cancelable)!void {
    const program = try Program.init(allocator, io, environ, args, how.headless);
    defer program.deinit();

    var frames: u64 = 0;
    while (program.isRunning()) : (frames += 1) {
        if (how.frames) |limit| if (frames == limit) break;
        const is_last = if (how.frames) |limit| frames + 1 == limit else false;
        switch (how.clock) {
            .simulated => {
                const step: i96 = Program.time_step.toNanoseconds();
                _ = try program.runFrame(.fromNanoseconds(@as(i96, frames) * step), is_last);
            },
            .real => {
                const start = std.Io.Timestamp.now(io, .awake);
                // Advanced to its start: a window system polled has no time its frame is shown.
                const shown = try program.runFrame(start, is_last);
                const display_period = if (findDisplayPeriod) |find| (if (shown) find(program) else null) else null;
                if (display_period) |period| {
                    const shortest: Duration = .fromNanoseconds(period.nanoseconds - @divTrunc(period.nanoseconds, 10));
                    try start.addDuration(shortest).withClock(.awake).wait(io);
                } else {
                    try program.nextStepTime().wait(io);
                }
            },
        }
    }
}

/// A program of four frames recording when each started, each shown or not as `shown` says, a step
/// owed 15 ms after each.
fn TestProgram(comptime shown: bool) type {
    return struct {
        io: std.Io,
        allocator: std.mem.Allocator,
        frames: usize = 0,

        const Self = @This();
        pub const InitError = std.mem.Allocator.Error;
        pub const FrameError = error{};
        pub const time_step = step;

        /// When each frame started, read once `run` has returned.
        var starts: [4]std.Io.Timestamp = undefined;
        const step: Duration = .fromMilliseconds(15);

        pub fn init(allocator: std.mem.Allocator, io: std.Io, _: *std.process.Environ.Map, _: []const [:0]const u8, _: bool) InitError!*Self {
            const self = try allocator.create(Self);
            self.* = .{ .io = io, .allocator = allocator };
            return self;
        }

        pub fn deinit(self: *Self) void {
            self.allocator.destroy(self);
        }

        pub fn isRunning(self: *const Self) bool {
            return self.frames < starts.len;
        }

        pub fn runFrame(self: *Self, start: std.Io.Timestamp, _: bool) FrameError!bool {
            starts[self.frames] = start;
            self.frames += 1;
            return shown;
        }

        pub fn nextStepTime(self: *const Self) std.Io.Clock.Timestamp {
            return starts[self.frames - 1].addDuration(step).withClock(.awake);
        }

        fn findDisplayPeriod(_: *Self) ?Duration {
            return .fromMilliseconds(20);
        }

        fn findNoDisplayPeriod(_: *Self) ?Duration {
            return null;
        }

        /// The shortest time between two frames' starts.
        fn findShortestGap() Duration {
            var shortest: Duration = .fromSeconds(1);
            for (starts[0 .. starts.len - 1], starts[1..]) |earlier, later| {
                const gap = earlier.durationTo(later);
                if (gap.nanoseconds < shortest.nanoseconds) shortest = gap;
            }
            return shortest;
        }
    };
}

fn runTestProgram(comptime Program: type, comptime findDisplayPeriod: ?fn (*Program) ?Duration) !void {
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    try run(Program, findDisplayPeriod, .{ .headless = false }, std.testing.allocator, std.testing.io, &environ, &.{});
}

// A covered window's present returns at once: without the wait its frames come back to back.
test "a frame shown is followed no sooner than nine tenths of the display's period after it starts" {
    const Program = TestProgram(true);
    try runTestProgram(Program, Program.findDisplayPeriod);
    try std.testing.expect(Program.findShortestGap().nanoseconds >= Duration.fromMilliseconds(18).nanoseconds);
}

// Headless, or every window minimized: the program runs at its step instead of spinning.
test "a frame no window showed is followed once a step is owed, whatever the display's period" {
    const Program = TestProgram(false);
    try runTestProgram(Program, Program.findDisplayPeriod);
    try std.testing.expect(Program.findShortestGap().nanoseconds >= Program.step.nanoseconds);
}

// A window system may list no display while every one is asleep: a frame presented then still returns
// at once.
test "a frame shown where no display reports its period is followed once a step is owed" {
    const Program = TestProgram(true);
    try runTestProgram(Program, Program.findNoDisplayPeriod);
    try std.testing.expect(Program.findShortestGap().nanoseconds >= Program.step.nanoseconds);
}

/// A program that runs until it is stopped, its app's time a `FixedStep`: each frame records the steps
/// it owed and the fraction it drew at, and a wait for the next step is counted rather than made.
const SimulatedProgram = struct {
    allocator: std.mem.Allocator,
    headless: bool,
    fixed_step: FixedStep = .init(time_step),
    owed: [8]u32 = undefined,
    fractions: [8]f32 = undefined,
    last_frames: [8]bool = undefined,
    frames: usize = 0,
    waits: usize = 0,

    const FixedStep = @import("../pacing/FixedStep.zig");
    pub const InitError = std.mem.Allocator.Error;
    pub const FrameError = error{};
    pub const time_step: Duration = .fromMilliseconds(10);

    /// The program `run` made, read once it has returned: freed by the test.
    var last: ?SimulatedProgram = null;

    pub fn init(allocator: std.mem.Allocator, _: std.Io, _: *std.process.Environ.Map, _: []const [:0]const u8, headless: bool) InitError!*SimulatedProgram {
        const self = try allocator.create(SimulatedProgram);
        self.* = .{ .allocator = allocator, .headless = headless };
        return self;
    }

    pub fn deinit(self: *SimulatedProgram) void {
        last = self.*;
        self.allocator.destroy(self);
    }

    pub fn isRunning(_: *const SimulatedProgram) bool {
        return true;
    }

    pub fn runFrame(self: *SimulatedProgram, shown_at: std.Io.Timestamp, is_last: bool) FrameError!bool {
        self.last_frames[self.frames] = is_last;
        self.owed[self.frames] = self.fixed_step.advance(shown_at);
        self.fractions[self.frames] = self.fixed_step.fraction();
        self.frames += 1;
        return true;
    }

    pub fn nextStepTime(self: *SimulatedProgram) std.Io.Clock.Timestamp {
        self.waits += 1;
        return std.Io.Timestamp.zero.withClock(.awake);
    }
};

// A deterministic run: on the simulated clock every frame owes exactly one step and draws it whole, the
// program stops after the frames it was given though it would run on, told which is the last of them —
// what a run drawing only its captures draws its final state on — and nothing waits for the clock.
test "on the simulated clock, n frames run exactly n steps with no wait, the last told it is, and the run stops after them" {
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    try run(SimulatedProgram, null, .{ .headless = true, .clock = .simulated, .frames = 6 }, std.testing.allocator, std.testing.io, &environ, &.{});
    const program = SimulatedProgram.last.?;
    try std.testing.expect(program.headless);
    try std.testing.expectEqual(@as(usize, 6), program.frames);
    try std.testing.expectEqualSlices(u32, &.{ 1, 1, 1, 1, 1, 1 }, program.owed[0..6]);
    try std.testing.expectEqualSlices(f32, &.{ 0, 0, 0, 0, 0, 0 }, program.fractions[0..6]);
    try std.testing.expectEqualSlices(bool, &.{ false, false, false, false, false, true }, program.last_frames[0..6]);
    try std.testing.expectEqual(@as(usize, 0), program.waits);
}
