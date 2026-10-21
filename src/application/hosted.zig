//! An app as something runs it: the app, and the input it reads. The runtime runs every program's app
//! this way, and the editor the game it plays — the part of hosting every host writes the same way.
//!
//! **The input is the app's own**, folded from the events its host routes to it (`feed`), so a host
//! decides what reaches it — the editor keeps keys typed into its inspector from the game it plays.
//!
//! **Edges are cleared after every step, whether the app updated or not** — `tick` updates and
//! clears, `idle` only clears. After the app has read them, and before the next events arrive: the
//! same point as `InputState`'s own rule, "clear before the drain, never after it", since the next
//! drain is the next frame's events. A host holding its app still — the editor pausing its game — and
//! skipping the clear would keep a press made meanwhile and fire it on the resume; clearing before the
//! update would hide every press. It fails silently, so it is written once, here.
//!
//! **Pausing is the host's, not this type's**: a host holding its app still calls `idle` instead of
//! `tick`, and a step is one `tick`. Only the editor does; the runtime never pauses.

const std = @import("std");
const core = @import("core");
const interface = @import("interface.zig");
const check = @import("check.zig");

pub fn Hosted(comptime App: type) type {
    comptime check.validate(App);
    return struct {
        const Self = @This();

        app: App,
        input: core.InputState = .{},

        /// Start `App` where it will live: the app may keep pointers into itself, so it is initialised
        /// in place rather than returned and moved — `self` must not move afterwards.
        pub fn start(self: *Self, ctx: interface.Context(App.declaration)) !void {
            self.* = .{ .app = undefined };
            try App.onInit(&self.app, ctx);
        }

        pub fn stop(self: *Self) void {
            self.app.onDeinit();
        }

        /// An event the host routed to the app: folded into what it reads, then handed to its
        /// `onEvent`, if it has one.
        pub fn feed(self: *Self, event: core.WindowSystem.Event) !void {
            self.input.apply(event);
            if (@hasDecl(App, "onEvent")) try self.app.onEvent(event);
        }

        /// One step: the app updates, then this step's edges are cleared. Returns what the app asked of
        /// its host.
        pub fn tick(self: *Self, time_step: std.Io.Duration) !interface.Request {
            defer self.input.beginFrame();
            return self.app.onUpdate(self.input.input(), time_step);
        }

        /// A step in which the app does not update — its host is holding it still — with this step's
        /// edges cleared as `tick` would clear them.
        pub fn idle(self: *Self) void {
            self.input.beginFrame();
        }

        pub fn render(self: *Self, frame: core.rendering.Frame) !void {
            if (@hasDecl(App, "onRender")) try self.app.onRender(frame);
        }
    };
}

/// A fake app that counts its updates and notes whether space was pressed in the last one — enough to
/// drive `Hosted`'s control flow, which is the subject; nothing here needs a device.
const Counter = struct {
    pub const declaration: interface.Declaration = .{ .canvases = &.{}, .gpu = false, .time_step = interface.hertz(60), .on_close = .quit, .reload_assets = false };
    updates: u32 = 0,
    saw_press: bool = false,
    quit_next: bool = false,
    /// Where `onInit` ran.
    address: usize = 0,
    /// Field by field, as an app initialising itself in place may: what `Hosted` holds beside the app
    /// is then `Hosted`'s to have set, which is what the first test checks.
    pub fn onInit(self: *Counter, _: interface.Context(declaration)) !void {
        self.updates = 0;
        self.saw_press = false;
        self.quit_next = false;
        self.address = @intFromPtr(self);
    }
    pub fn onDeinit(_: *Counter) void {}
    pub fn onUpdate(self: *Counter, input: core.Input, _: std.Io.Duration) !interface.Request {
        self.updates += 1;
        self.saw_press = input.wasKeyPressed(.space);
        return if (self.quit_next) .quit else .none;
    }
};

const step_time: std.Io.Duration = .fromNanoseconds(16_666_667);
const press: core.WindowSystem.Event = .{ .key = .{ .window = .{ .value = 0 }, .key = .space, .action = .press, .mods = .{} } };

fn testContext() interface.Context(Counter.declaration) {
    var ctx: interface.Context(Counter.declaration) = undefined;
    ctx.allocator = std.testing.allocator;
    return ctx;
}

test "an app is initialised where it lives, and what it reads starts at its defaults" {
    var hosted: Hosted(Counter) = undefined;
    try hosted.start(testContext());
    defer hosted.stop();
    try std.testing.expectEqual(@intFromPtr(&hosted.app), hosted.app.address);
    // `hosted` began as undefined memory, and the app set only its own fields: the input reads as at
    // rest because `start` reset it. Its deltas, since Debug's undefined bytes read as `false` but
    // not as 0.
    const input = hosted.input.input();
    try std.testing.expectEqual(@as(@TypeOf(input.scrollDelta()), .{ .x = 0, .y = 0 }), input.scrollDelta());
    try std.testing.expectEqual(@as(@TypeOf(input.cursorDelta()), .{ .x = 0, .y = 0 }), input.cursorDelta());
}

test "a press is seen by exactly one update" {
    var hosted: Hosted(Counter) = .{ .app = .{} };
    try hosted.feed(press);
    _ = try hosted.tick(step_time);
    try std.testing.expect(hosted.app.saw_press);
    _ = try hosted.tick(step_time);
    try std.testing.expect(!hosted.app.saw_press);
}

test "an idle step clears edges without updating, so a press made while held still is not seen after" {
    var hosted: Hosted(Counter) = .{ .app = .{} };
    try hosted.feed(.{ .key = .{ .window = .{ .value = 0 }, .key = .space, .action = .release, .mods = .{} } });
    try hosted.feed(press);
    hosted.idle();
    try std.testing.expectEqual(@as(u32, 0), hosted.app.updates);
    _ = try hosted.tick(step_time);
    try std.testing.expectEqual(@as(u32, 1), hosted.app.updates);
    try std.testing.expect(!hosted.app.saw_press);
}

test "the app's request reaches its host" {
    var hosted: Hosted(Counter) = .{ .app = .{ .quit_next = true } };
    try std.testing.expectEqual(interface.Request.quit, try hosted.tick(step_time));
}
