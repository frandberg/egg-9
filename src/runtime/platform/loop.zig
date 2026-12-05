//! The driver of a program whose platform leaves the loop to it — headless, or on a window system
//! whose events are polled (GLFW): the program started, frames run as fast as presenting lets them —
//! the display's pace — or, when a frame shows nothing, each time a step is owed, and the program
//! stopped once it is no longer running.

const std = @import("std");

/// Runs `Program` (a `Runtime`) from start to end on this thread, waiting after a frame no window
/// showed until the next step is owed.
pub fn run(
    comptime Program: type,
    allocator: std.mem.Allocator,
    io: std.Io,
    environ: *std.process.Environ.Map,
    args: []const [:0]const u8,
) (Program.InitError || Program.FrameError || std.Io.Cancelable)!void {
    const program = try Program.init(allocator, io, environ, args);
    defer program.deinit();

    while (program.isRunning()) {
        // Advanced to its start: a window system polled has no time its frame is shown.
        if (!try program.runFrame(std.Io.Timestamp.now(io, .awake))) try program.nextStepTime().wait(io);
    }
}
