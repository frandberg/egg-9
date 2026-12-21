//! A run with no window, as the program's environment asks for it: `EGG9_HEADLESS` and
//! `EGG9_HEADLESS_FRAMES`, read once, before the window system would start, and `EGG9_HEADLESS_SCALE`
//! and `EGG9_HEADLESS_DRAW`, read by the runtime as it starts headless. Headless, the program starts
//! no window system — no application, no window, no display link — and each canvas its app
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
/// The content scale a headless run's canvases answer as, a number from 1/8 to 8: 2 for a Retina
/// display's.
pub const scale_variable = "EGG9_HEADLESS_SCALE";

/// Which of a headless run's frames are drawn: `all`, the default, or `captures`.
pub const draw_variable = "EGG9_HEADLESS_DRAW";

/// Which of a headless run's frames the app draws (`EGG9_HEADLESS_DRAW`).
pub const Draw = enum {
    /// Every frame, as a run in windows draws them.
    all,
    /// Only a frame something captures — one the capture run (`EGG9_CAPTURE_EVERY`) is due on, or the
    /// one after the app asked for a capture (`Request.capture`) — and the run's last, so its final
    /// state is drawn. Every other frame runs its steps and everything else a frame does, and neither
    /// calls the app's `onRender` nor submits anything to the device; it still counts, toward
    /// `EGG9_HEADLESS_FRAMES` and the capture run's schedule alike.
    captures,
};

/// Which frames `environ` asks a headless run to draw (`EGG9_HEADLESS_DRAW`): `all` when unset. A value
/// that is neither `all` nor `captures` is a warning and `all`.
pub fn findDraw(environ: *const std.process.Environ.Map) Draw {
    const text = environ.get(draw_variable) orelse return .all;
    return std.meta.stringToEnum(Draw, text) orelse {
        log.warn("{s} is \"{s}\", neither \"all\" nor \"captures\": every frame is drawn", .{ draw_variable, text });
        return .all;
    };
}

/// The content scale `environ` gives a headless run's canvases (`EGG9_HEADLESS_SCALE`), 1 when unset:
/// a canvas renders its window's size times it, in pixels, and answers it as its content scale, so a
/// run at 2 frames a scene and draws its UI as a window on a Retina display does. A value that is no
/// number from 1/8 to 8 is a warning and scale 1.
pub fn findScale(environ: *const std.process.Environ.Map) f32 {
    const text = environ.get(scale_variable) orelse return 1;
    const scale = std.fmt.parseFloat(f32, text) catch std.math.nan(f32);
    if (!(scale >= 0.125 and scale <= 8)) {
        log.warn("{s} is \"{s}\", not a number from 1/8 to 8: the canvases answer as scale 1", .{ scale_variable, text });
        return 1;
    }
    return scale;
}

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

fn expectScale(expected: f32, value: ?[]const u8) !void {
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    if (value) |text| try environ.put(scale_variable, text);
    try std.testing.expectEqual(expected, findScale(&environ));
}

test "a headless run's canvases answer as scale 1, or the scale the environment gives from 1/8 to 8" {
    try expectScale(1, null);
    try expectScale(2, "2");
    try expectScale(1.5, "1.5");
    try expectScale(0.125, "0.125");
    try expectScale(8, "8");
    // Each of these is a mistake the program warns of, and runs at scale 1.
    const log_level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = log_level;
    try expectScale(1, "0");
    try expectScale(1, "-2");
    try expectScale(1, "9");
    try expectScale(1, "retina");
    try expectScale(1, "nan");
    try expectScale(1, "");
}

fn expectDraw(expected: Draw, value: ?[]const u8) !void {
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    if (value) |text| try environ.put(draw_variable, text);
    try std.testing.expectEqual(expected, findDraw(&environ));
}

test "a headless run draws every frame, or only what is captured when the environment says captures" {
    try expectDraw(.all, null);
    try expectDraw(.all, "all");
    try expectDraw(.captures, "captures");
    // Each of these is a mistake the program warns of, and draws every frame.
    const log_level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = log_level;
    try expectDraw(.all, "");
    try expectDraw(.all, "Captures");
    try expectDraw(.all, "capture");
    try expectDraw(.all, "none");
    try expectDraw(.all, "1");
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
