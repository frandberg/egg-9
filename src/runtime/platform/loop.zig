//! The driver of a program whose platform leaves the loop to it — headless, or on a window system
//! whose events are polled (GLFW): the program started, a frame run each time a step is owed, and the
//! program stopped once it is no longer running.

const std = @import("std");

/// Runs `Program` (a `Runtime`) from start to end on this thread, waiting after each frame until the
/// next step is owed.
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
        try program.runFrame();
        try program.nextStepTime().wait(io);
    }
}
