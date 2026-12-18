//! The driver of a program whose platform leaves the loop to it — headless, or on a window system
//! whose events are polled: the program started, frames run as fast as presenting lets them and
//! no faster than the fastest display refreshes, or, when a frame shows nothing, each time a step is
//! owed, and the program stopped once it is no longer running.

const std = @import("std");

const Duration = std.Io.Duration;

/// Runs `Program` from start to end on this thread: a `Runtime`, or any type declaring what this calls
/// of one — `InitError` and `FrameError`, `init` returning a `*Program`, `deinit`, `isRunning`,
/// `runFrame` taking when its frame is shown and returning whether a window showed it, and
/// `nextStepTime`. After a frame shown it waits until
/// the display period `findDisplayPeriod` returns, less a tenth, has passed since the frame started:
/// presenting waits for the display only while a window is on screen, and a window covered, or on a
/// screen locked, would otherwise be drawn as fast as the processor can. A tenth less, so a display a
/// little faster than the whole hertz it reports is never held back. After a frame no window showed,
/// or one shown where no display reports its period — none connected, or every one asleep — it waits
/// until the next step is owed. `null` for a program with no display to ask.
pub fn run(
    comptime Program: type,
    comptime findDisplayPeriod: ?fn (*Program) ?Duration,
    allocator: std.mem.Allocator,
    io: std.Io,
    environ: *std.process.Environ.Map,
    args: []const [:0]const u8,
) (Program.InitError || Program.FrameError || std.Io.Cancelable)!void {
    const program = try Program.init(allocator, io, environ, args);
    defer program.deinit();

    while (program.isRunning()) {
        const start = std.Io.Timestamp.now(io, .awake);
        // Advanced to its start: a window system polled has no time its frame is shown.
        const shown = try program.runFrame(start);
        const display_period = if (findDisplayPeriod) |find| (if (shown) find(program) else null) else null;
        if (display_period) |period| {
            const shortest: Duration = .fromNanoseconds(period.nanoseconds - @divTrunc(period.nanoseconds, 10));
            try start.addDuration(shortest).withClock(.awake).wait(io);
        } else {
            try program.nextStepTime().wait(io);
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

        /// When each frame started, read once `run` has returned.
        var starts: [4]std.Io.Timestamp = undefined;
        const step: Duration = .fromMilliseconds(15);

        pub fn init(allocator: std.mem.Allocator, io: std.Io, _: *std.process.Environ.Map, _: []const [:0]const u8) InitError!*Self {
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

        pub fn runFrame(self: *Self, start: std.Io.Timestamp) FrameError!bool {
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
    try run(Program, findDisplayPeriod, std.testing.allocator, std.testing.io, &environ, &.{});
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
