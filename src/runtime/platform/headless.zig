//! A run with no window, as the program's environment asks for it: `EGG9_HEADLESS` and
//! `EGG9_HEADLESS_FRAMES`, read once, before the window system would start. Headless, the program
//! starts no window system — no application, no window, no display link — and each canvas its app
//! declares is an offscreen target the size of the window its program gives it, which a capture writes
//! as the frame drew it (`src/runtime/CLAUDE.md`): what a script, a test or an agent runs a game by
//! from a shell, with no display to show it and no screen to unlock.

const std = @import("std");
const loop = @import("loop.zig");

const log = std.log.scoped(.runtime);

/// `1` for a run at the app's own pace, `fast` for one as fast as it goes on a simulated clock.
pub const variable = "EGG9_HEADLESS";
/// How many frames a headless run lasts, a whole number from 1.
pub const frames_variable = "EGG9_HEADLESS_FRAMES";

/// The headless run `environ` asks for, `null` for none: `EGG9_HEADLESS` `1` on the real clock, `fast`
/// on the simulated one (`loop.Run.Clock`), stopping after `EGG9_HEADLESS_FRAMES` frames when that is
/// set. Any other value of `EGG9_HEADLESS` is a warning and no headless run, as is
/// `EGG9_HEADLESS_FRAMES` set without it; a count that is no whole number from 1 is a warning and a run
/// of no limit.
pub fn fromEnviron(environ: *const std.process.Environ.Map) ?loop.Run {
    const frames_text = environ.get(frames_variable);
    const mode = environ.get(variable) orelse {
        if (frames_text != null) log.warn("{s} is set without {s}: the program runs in its windows", .{ frames_variable, variable });
        return null;
    };
    const clock: loop.Run.Clock = if (std.mem.eql(u8, mode, "1"))
        .real
    else if (std.mem.eql(u8, mode, "fast"))
        .simulated
    else {
        log.warn("{s} is \"{s}\", neither \"1\" nor \"fast\": the program runs in its windows", .{ variable, mode });
        return null;
    };
    const frames: ?u64 = if (frames_text) |text| frames: {
        const count = std.fmt.parseInt(u64, text, 10) catch 0;
        if (count == 0) {
            log.warn("{s} is \"{s}\", not a whole number of frames from 1: the run has no limit", .{ frames_variable, text });
            break :frames null;
        }
        break :frames count;
    } else null;
    return .{ .headless = true, .clock = clock, .frames = frames };
}

fn expectRun(expected: ?loop.Run, pairs: []const [2][]const u8) !void {
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    for (pairs) |pair| try environ.put(pair[0], pair[1]);
    try std.testing.expectEqual(expected, fromEnviron(&environ));
}

test "a headless run is asked for by 1 at the app's pace and by fast on the simulated clock, for as many frames as it is given" {
    try expectRun(null, &.{});
    try expectRun(.{ .headless = true, .clock = .real }, &.{.{ variable, "1" }});
    try expectRun(.{ .headless = true, .clock = .simulated }, &.{.{ variable, "fast" }});
    try expectRun(.{ .headless = true, .clock = .simulated, .frames = 120 }, &.{ .{ variable, "fast" }, .{ frames_variable, "120" } });
    try expectRun(.{ .headless = true, .clock = .real, .frames = 1 }, &.{ .{ variable, "1" }, .{ frames_variable, "1" } });
}

test "no headless run for another value or a count alone, and no limit for a count that is no whole number from 1" {
    // Each of these is a mistake the program warns of.
    const log_level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = log_level;
    try expectRun(null, &.{.{ variable, "0" }});
    try expectRun(null, &.{.{ variable, "" }});
    try expectRun(null, &.{.{ variable, "Fast" }});
    try expectRun(null, &.{.{ variable, "true" }});
    try expectRun(null, &.{.{ frames_variable, "120" }});
    try expectRun(null, &.{ .{ variable, "yes" }, .{ frames_variable, "120" } });
    try expectRun(.{ .headless = true, .clock = .simulated }, &.{ .{ variable, "fast" }, .{ frames_variable, "0" } });
    try expectRun(.{ .headless = true, .clock = .simulated }, &.{ .{ variable, "fast" }, .{ frames_variable, "-3" } });
    try expectRun(.{ .headless = true, .clock = .real }, &.{ .{ variable, "1" }, .{ frames_variable, "many" } });
}
