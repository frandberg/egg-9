//! An app as something runs it: the app, and the input it reads. The runtime runs every program's app
//! this way, and the editor the game it plays.
//!
//! **The input is the app's own**, folded from the events its host routes to it (`feed`), so a host
//! decides what reaches it — the editor keeps keys typed into its inspector from the game it plays.
//!
//! **Edges are cleared after every step, whether the app updated or not** — `tick` updates and
//! clears, `idle` only clears — so a press is seen by exactly one update, and one made while the app
//! is held still is not seen when it resumes (`src/application/CLAUDE.md`).
//!
//! **Pausing is the host's**: a host holding its app still calls `idle` instead of `tick`. A step is
//! one `tick`.

const std = @import("std");
const core = @import("core");
const asset = @import("asset");
const interface = @import("interface.zig");
const check = @import("check.zig");

pub fn Hosted(comptime App: type) type {
    comptime check.validate(App);
    return struct {
        const Self = @This();

        app: App,
        input: core.InputState = .{},

        /// What each call fails with: the error set of the app's callback it makes, none for a
        /// callback the app does not declare.
        pub const StartError = ErrorSetOf(@TypeOf(App.onInit));
        pub const FeedError = if (@hasDecl(App, "onEvent")) ErrorSetOf(@TypeOf(App.onEvent)) else error{};
        pub const TickError = ErrorSetOf(@TypeOf(App.onUpdate));
        pub const RenderError = if (@hasDecl(App, "onRender")) ErrorSetOf(@TypeOf(App.onRender)) else error{};
        pub const ReloadError = if (@hasDecl(App, "onReload")) ErrorSetOf(@TypeOf(App.onReload)) else error{};

        /// Start `App` where it will live: the app may keep pointers into itself, so it is initialized
        /// in place rather than returned and moved — `self` must not move afterwards. Every field of
        /// the app that has a default holds it when `onInit` is called; the rest are undefined until
        /// `onInit` sets them. `start_scene` is the scene it starts on, for an app declaring
        /// `start_scene`, else `{}`.
        pub fn start(self: *Self, ctx: interface.Context(App.declaration), start_scene: interface.StartScene(App.declaration)) StartError!void {
            self.* = .{ .app = undefined };
            const info = @typeInfo(App).@"struct";
            inline for (info.field_names, info.field_types, info.field_attrs) |name, FieldType, attrs| {
                if (comptime !attrs.@"comptime") {
                    if (comptime attrs.defaultValue(FieldType)) |default| @field(self.app, name) = default;
                }
            }
            if (comptime App.declaration.start_scene) {
                try App.onInit(&self.app, ctx, start_scene);
            } else {
                try App.onInit(&self.app, ctx);
            }
        }

        pub fn stop(self: *Self) void {
            self.app.onDeinit();
        }

        /// An event the host routed to the app: folded into what it reads, then handed to its
        /// `onEvent`, if it has one.
        pub fn feed(self: *Self, event: core.WindowSystem.Event) FeedError!void {
            self.input.apply(event);
            if (@hasDecl(App, "onEvent")) try self.app.onEvent(event);
        }

        /// One step: the app updates, then this step's edges are cleared. Returns what the app asked of
        /// its host.
        pub fn tick(self: *Self, time_step: std.Io.Duration) TickError!interface.Request {
            defer self.input.beginFrame();
            return self.app.onUpdate(self.input.input(), time_step);
        }

        /// A step in which the app does not update — its host is holding it still — with this step's
        /// edges cleared as `tick` would clear them.
        pub fn idle(self: *Self) void {
            self.input.beginFrame();
        }

        /// The app draws a frame `step_fraction` of a step past its last step (`onRender`).
        pub fn render(self: *Self, frame: core.rendering.Frame, step_fraction: f32) RenderError!void {
            if (@hasDecl(App, "onRender")) try self.app.onRender(frame, step_fraction);
        }

        /// The app's code was swapped under its state by a host that reloads it: its `onReload`, if it
        /// has one. The runtime never reloads, so never calls it.
        pub fn reload(self: *Self) ReloadError!void {
            if (@hasDecl(App, "onReload")) try self.app.onReload();
        }
    };
}

/// The error set a function of type `Function` returns: `check` has made sure each callback returns
/// an error union.
fn ErrorSetOf(comptime Function: type) type {
    return @typeInfo(@typeInfo(Function).@"fn".return_type.?).error_union.error_set;
}

/// A fake app that counts its updates and notes whether space was pressed in the last one — enough to
/// drive `Hosted`'s control flow, which is the subject; nothing here needs a device.
const Counter = struct {
    pub const declaration: interface.Declaration = .{ .canvases = &.{}, .gpu = false, .audio = false, .time_step = interface.hertz(60), .on_close = .quit, .reload_assets = false, .start_scene = false };
    updates: u32 = 0,
    saw_press: bool = false,
    quit_next: bool = false,
    /// Where `onInit` ran.
    address: usize = 0,
    /// One field alone, as an app initializing itself in place may: its other fields' defaults and
    /// what `Hosted` holds beside the app are then `Hosted`'s to have set, which the first two tests
    /// check.
    pub fn onInit(self: *Counter, _: interface.Context(declaration)) !void {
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

test "an app is initialized where it lives, and what it reads starts at its defaults" {
    var hosted: Hosted(Counter) = undefined;
    try hosted.start(testContext(), {});
    defer hosted.stop();
    try std.testing.expectEqual(@intFromPtr(&hosted.app), hosted.app.address);
    // `hosted` began as undefined memory, and the app set only its own fields: the input reads as at
    // rest because `start` reset it. Its deltas, since Debug's undefined bytes read as `false` but
    // not as 0.
    const input = hosted.input.input();
    try std.testing.expectEqual(@as(@TypeOf(input.scrollDelta()), .{ .x = 0, .y = 0 }), input.scrollDelta());
    try std.testing.expectEqual(@as(@TypeOf(input.cursorDelta()), .{ .x = 0, .y = 0 }), input.cursorDelta());
}

test "an app's fields hold their defaults when its onInit sets only some" {
    var hosted: Hosted(Counter) = undefined;
    // Debug's undefined bytes are 0xaa: an `updates` never given its default reads as 0xaaaaaaaa.
    @memset(std.mem.asBytes(&hosted), 0xaa);
    try hosted.start(testContext(), {});
    defer hosted.stop();
    try std.testing.expectEqual(@as(u32, 0), hosted.app.updates);
}

/// A fake app starting on the scene its host names: what `onInit` was handed.
const Starting = struct {
    pub const declaration: interface.Declaration = .{ .canvases = &.{}, .gpu = false, .audio = false, .time_step = interface.hertz(60), .on_close = .quit, .reload_assets = false, .start_scene = true };
    started_on: asset.SceneHandle,
    pub fn onInit(self: *Starting, _: interface.Context(declaration), start_scene: asset.SceneHandle) !void {
        self.* = .{ .started_on = start_scene };
    }
    pub fn onDeinit(_: *Starting) void {}
    pub fn onUpdate(_: *Starting, _: core.Input, _: std.Io.Duration) !interface.Request {
        return .none;
    }
};

test "an app declaring a start scene starts on the one its host names" {
    var hosted: Hosted(Starting) = undefined;
    var ctx: interface.Context(Starting.declaration) = undefined;
    ctx.allocator = std.testing.allocator;
    const level: asset.SceneHandle = .fromInt(0x00000000_0000_4000_8000_00000000001e);
    try hosted.start(ctx, level);
    defer hosted.stop();
    try std.testing.expect(hosted.app.started_on.eql(level));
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
    try std.testing.expectEqual(@as(interface.Request, .quit), try hosted.tick(step_time));
}
