//! GLFW in the runtime: its backend, and the program run on a loop of its own, since GLFW's events are
//! polled — its frames no faster than the fastest display refreshes.

const std = @import("std");
const glfw = @import("glfw_api");
const loop = @import("../loop.zig");

pub const Backend = glfw.Backend;

/// Runs `Program` (a `Runtime`) from start to end on this thread, on the loop.
pub fn run(
    comptime Program: type,
    allocator: std.mem.Allocator,
    io: std.Io,
    environ: *std.process.Environ.Map,
    args: []const [:0]const u8,
) (Program.InitError || Program.FrameError || std.Io.Cancelable)!void {
    const display = struct {
        fn findPeriod(program: *Program) ?std.Io.Duration {
            return program.window_system.findShortestRefreshPeriod();
        }
    };
    return loop.run(Program, display.findPeriod, allocator, io, environ, args);
}
