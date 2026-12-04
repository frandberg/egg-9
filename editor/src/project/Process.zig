//! One program the editor started and watches — a build, or the game run as its own program: each line
//! it writes to stderr logged as it comes, under the scope of what it is, and how it ended kept for the
//! frame that asks (`collect`).
//!
//! **Watched on a thread of its own**, which reads the pipe and waits for the end; the frame never
//! blocks on a build. The thread logs through `log_sink`, which is locked for this. The rest is the
//! main thread's: it starts the program, interrupts it, and collects the end once `done` says so.
//!
//! **Its own process group**, so an interrupt reaches everything it started — a build's compilers as
//! well as the build runner — and a Ctrl+C in the editor's terminal reaches the editor alone.

const std = @import("std");
const builtin = @import("builtin");

const Process = @This();

/// What the program is: which log scope its lines go under, and what the status line calls it.
pub const Source = enum { build, game };

source: Source,
/// The program's id while it runs, kept apart from the child the thread waits on, which clears its
/// own at the end: what `interrupt` signals.
id: ?std.process.Child.Id = null,
child: std.process.Child = undefined,
thread: ?std.Thread = null,
/// Set by the thread once the program has ended and `end` is written.
done: std.atomic.Value(bool) = .init(false),
end: End = .{ .failed = error.Unexpected },

/// How a program ended.
pub const End = union(enum) {
    /// It ran to an end of its own, or was interrupted.
    ended: std.process.Child.Term,
    /// It could not be waited for.
    failed: std.process.Child.WaitError,

    /// Whether it ended as a successful program does: exit status 0.
    pub fn succeeded(self: End) bool {
        return switch (self) {
            .ended => |term| term.success(),
            .failed => false,
        };
    }
};

/// Whether a program has been started and not yet collected.
pub fn isRunning(self: *const Process) bool {
    return self.thread != null;
}

/// Start `argv` in `cwd`, watched. Refuses while one is running: one program of each kind at a time.
pub fn start(self: *Process, io: std.Io, argv: []const []const u8, cwd: []const u8) (std.process.SpawnError || std.Thread.SpawnError || error{ProcessAlreadyRunning})!void {
    if (self.isRunning()) return error.ProcessAlreadyRunning;
    self.child = try std.process.spawn(io, .{
        .argv = argv,
        .cwd = .{ .path = cwd },
        .stdin = .ignore,
        .stdout = .ignore,
        .stderr = .pipe,
        .pgid = if (builtin.os.tag == .windows) null else 0,
    });
    self.id = self.child.id;
    self.done.store(false, .release);
    self.thread = std.Thread.spawn(.{}, watch, .{ self, io }) catch |err| {
        self.child.kill(io);
        self.id = null;
        return err;
    };
}

/// The thread: every line of stderr logged, then the end waited for.
fn watch(self: *Process, io: std.Io) void {
    var buffer: [2048]u8 = undefined;
    var reader = self.child.stderr.?.readerStreaming(io, &buffer);
    while (true) {
        const line = reader.interface.takeDelimiter('\n') catch |err| switch (err) {
            // Longer than the buffer: what fitted, and the rest of it skipped.
            error.StreamTooLong => {
                logLine(self.source, reader.interface.buffered());
                _ = reader.interface.discardDelimiterInclusive('\n') catch break;
                continue;
            },
            error.ReadFailed => break,
        } orelse break;
        logLine(self.source, std.mem.trimEnd(u8, line, "\r\n"));
    }
    self.end = if (self.child.wait(io)) |term| .{ .ended = term } else |err| .{ .failed = err };
    self.done.store(true, .release);
}

/// How the program ended, once it has, and the watch over — or `null` while it runs or when none was
/// started. Each end is collected once.
pub fn collect(self: *Process) ?End {
    const thread = self.thread orelse return null;
    if (!self.done.load(.acquire)) return null;
    thread.join();
    self.thread = null;
    self.id = null;
    return self.end;
}

/// Ask the program to stop, as Ctrl+C would — a game shuts down as it does under its terminal — and
/// its process group with it. Nothing while none runs; collected as any end is.
pub fn interrupt(self: *Process) void {
    const id = self.id orelse return;
    if (self.done.load(.acquire)) return;
    if (builtin.os.tag == .windows) {
        _ = std.os.windows.ntdll.NtTerminateProcess(id, @fromBackingInt(@intCast(1)));
    } else {
        // The group: its leader's id, negated.
        std.posix.kill(-id, .INT) catch {};
    }
}

/// Interrupt it if it runs and wait for the end: for shutdown.
pub fn stop(self: *Process) void {
    self.interrupt();
    if (self.thread) |thread| {
        thread.join();
        self.thread = null;
        self.id = null;
    }
}

fn logLine(source: Source, line: []const u8) void {
    if (line.len == 0) return;
    switch (source) {
        .build => logAt(std.log.scoped(.build), line),
        .game => logAt(std.log.scoped(.game), line),
    }
}

fn logAt(comptime log: type, line: []const u8) void {
    switch (levelOf(line)) {
        .err => log.err("{s}", .{line}),
        .warn => log.warn("{s}", .{line}),
        .info => log.info("{s}", .{line}),
        .debug => log.debug("{s}", .{line}),
    }
}

/// The level a line was written at: a Zig log line's own (`error(scope): …`), a compiler's diagnostic
/// (`path:1:2: error: …`), or information.
fn levelOf(line: []const u8) std.log.Level {
    const prefixes = [_]struct { []const u8, std.log.Level }{
        .{ "error", .err }, .{ "warning", .warn }, .{ "info", .info }, .{ "debug", .debug },
    };
    for (prefixes) |prefix| {
        if (std.mem.startsWith(u8, line, prefix[0]) and line.len > prefix[0].len and (line[prefix[0].len] == '(' or line[prefix[0].len] == ':')) return prefix[1];
    }
    if (std.mem.find(u8, line, ": error: ") != null) return .err;
    if (std.mem.find(u8, line, ": warning: ") != null) return .warn;
    return .info;
}

test "a line is logged at the level it was written at" {
    try std.testing.expectEqual(.err, levelOf("error(game): no scene"));
    try std.testing.expectEqual(.warn, levelOf("warning(vulkan_context): no loader"));
    try std.testing.expectEqual(.debug, levelOf("debug(physics): 3 contacts"));
    try std.testing.expectEqual(.info, levelOf("info(editor): opened"));
    try std.testing.expectEqual(.err, levelOf("src/game/Game.zig:4:5: error: use of undeclared identifier"));
    try std.testing.expectEqual(.err, levelOf("error: the following command failed with 1 compilation errors:"));
    try std.testing.expectEqual(.info, levelOf("errors are words too"));
    try std.testing.expectEqual(.info, levelOf("install"));
}

test "a second program is refused while one runs" {
    // A shell that waits: one on every platform but Windows, which is not tried here.
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    const io = std.testing.io;
    var process: Process = .{ .source = .build };
    try process.start(io, &.{ "/bin/sh", "-c", "sleep 2" }, ".");
    defer process.stop();
    try std.testing.expectError(error.ProcessAlreadyRunning, process.start(io, &.{ "/bin/sh", "-c", "true" }, "."));
}
