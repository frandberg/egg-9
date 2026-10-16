//! An applet: the piece a host runs, apart from the program that hosts it.
//!
//! **The applet** is logic over a live world it builds from an authored scene. It is handed what it may
//! use — `Services`, an `Input`, an output to draw into — and never creates a window, never quits the
//! process, and never sees the `RuntimeContext`. **The host** owns everything else: the window, which
//! scene, whose input, when to call `update`. `shell.Shell` (its own module) is the host every applet can run in alone; the
//! editor is another, playing the scene it is editing, paused or stepped as it likes.
//!
//! An applet is a struct type declaring:
//!
//! ```zig
//! pub const Components = …; // what its scenes' entities hold: `scene.Scene(Components)`
//! pub fn init(self: *Applet, services: applet.Services, scene: *const scene.Scene(Components)) !void
//! pub fn deinit(self: *Applet) void
//! pub fn update(self: *Applet, input: Input, time_step: std.Io.Duration, view_size: math.Size2Du) !applet.Request
//! pub fn render(self: *Applet, frame: Frame, output: rendering.RenderTarget) !void
//! ```
//!
//! **Not generic over the app's `Config`.** It was — `Game(config)` — only because `Assets` was, and
//! that made the same applet a different type under every config that differed in anything. An applet is
//! one type now; what a host's platform can do is the host's to check (the shell refuses a config
//! without rendering), and an asset kind the platform lacks fails at its load (`core.Assets`).
//!
//! **Plain verbs, not `on*`.** The prefix is reserved for what the runtime invokes through
//! `application.reflect`; a host calls these directly, and when — or whether — is its call.

const std = @import("std");
const math = @import("math");
const core = @import("core");
const scene = @import("../scene/scene.zig");

/// What an applet may use: memory, I/O, the device and the assets. Deliberately not the window system or
/// presentation — an applet that could open a window or quit the process could not be hosted.
///
/// A plain struct the host fills in, rather than something built from a `RuntimeContext`: no engine code
/// names the runtime contract at all (the shell is a module of its own, above both), and a host that is
/// not an app — a test, a replay tool — can run an applet too.
pub const Services = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    gpu: core.Gpu.Context,
    assets: core.Assets,
};

/// What `update` asks of its host. The applet asks; the host decides what it means — the shell quits the
/// process, the editor stops playing.
pub const Request = enum {
    none,
    /// The applet is finished: Escape, a quit menu, the last level won.
    quit,
};

/// An applet as a host runs it: the applet and the input it reads — the part of hosting that every host
/// writes the same way.
///
/// **The input is the applet's own**, folded from the events its host routes to it (`feed`) rather than
/// read off the runtime, so a host decides what reaches the applet — the editor keeps keys typed into its
/// inspector away from it — and a host that is not an app can run an applet at all.
///
/// **Edges are cleared after every step, whether the applet updated or not** — `tick` updates and
/// clears, `idle` only clears. After the applet has read them, and before the next events arrive: the
/// same point as `InputState`'s own rule, "clear before the drain, never after it", since the next
/// drain is the next frame's events. A host that holds its applet still — the editor pausing it — and
/// skipped the clear would keep a press made in the meantime and fire it on the resume; clearing
/// before the update would hide every press from the applet. It fails silently, so it is written once.
///
/// **Pausing is the host's, not this type's.** It is not calling `update`, so a host that pauses calls
/// `idle` instead of `tick`, and a step is one `tick`; the editor does exactly that. Holding an applet
/// still is not something every host does — a shell never does — so it lives with the one that does.
pub fn Hosted(comptime Applet: type) type {
    comptime validate(Applet);
    return struct {
        const Self = @This();

        applet: Applet,
        input: core.InputState = .{},

        /// Start `Applet` on a scene it is lent for `init` only.
        ///
        /// In place, like the applet's own `init`: the applet may keep pointers into itself, so it is
        /// initialised where it will live rather than returned and moved.
        pub fn start(self: *Self, services: Services, authored: *const scene.Scene(Applet.Components)) !void {
            self.* = .{ .applet = undefined };
            try Applet.init(&self.applet, services, authored);
        }

        pub fn stop(self: *Self) void {
            self.applet.deinit();
        }

        /// An event the host routed to the applet, folded into what it reads.
        pub fn feed(self: *Self, event: core.WindowSystem.Event) void {
            self.input.apply(event);
        }

        /// One fixed step: the applet updates, then this step's edges are cleared. Returns what the applet
        /// asked of its host.
        pub fn tick(self: *Self, time_step: std.Io.Duration, view_size: math.Size2Du) !Request {
            defer self.input.beginFrame();
            return self.applet.update(self.input.input(), time_step, view_size);
        }

        /// A step in which the applet does not update — its host is holding it still — with this step's
        /// edges cleared as `tick` would clear them.
        pub fn idle(self: *Self) void {
            self.input.beginFrame();
        }

        pub fn render(self: *Self, frame: core.rendering.Frame, output: core.rendering.RenderTarget) !void {
            try self.applet.render(frame, output);
        }
    };
}

/// Whether `Applet` has the whole interface, as a message naming what is missing or mistyped, or `null`.
///
/// A message rather than a compile error so it can be tested; `validate` is the compile error, and is
/// what a host calls. Two hosts call the same methods, so a mismatch should fail at the host's door
/// with a sentence, not three generics deep.
pub fn check(comptime Applet: type) ?[]const u8 {
    if (@typeInfo(Applet) != .@"struct") return "engine.applet: an applet is a struct type, not " ++ @typeName(Applet);
    if (!@hasDecl(Applet, "Components") or @TypeOf(Applet.Components) != type) {
        return "engine.applet: " ++ @typeName(Applet) ++ " must declare `pub const Components`, the struct of components its scenes hold";
    }
    if (@typeInfo(Applet.Components) != .@"struct") {
        return "engine.applet: " ++ @typeName(Applet) ++ ".Components must be a struct, one field per component";
    }
    const Scene = scene.Scene(Applet.Components);
    if (checkMethod(Applet, "init", &.{ *Applet, Services, *const Scene }, void, .fallible, "pub fn init(self: *Self, services: engine.applet.Services, scene: *const engine.scene.Scene(Components)) !void")) |message| return message;
    if (checkMethod(Applet, "deinit", &.{*Applet}, void, .infallible, "pub fn deinit(self: *Self) void")) |message| return message;
    if (checkMethod(Applet, "update", &.{ *Applet, core.Input, std.Io.Duration, math.Size2Du }, Request, .fallible, "pub fn update(self: *Self, input: engine.Input, time_step: std.Io.Duration, view_size: math.Size2Du) !engine.applet.Request")) |message| return message;
    if (checkMethod(Applet, "render", &.{ *Applet, core.rendering.Frame, core.rendering.RenderTarget }, void, .fallible, "pub fn render(self: *Self, frame: engine.rendering.Frame, output: engine.rendering.RenderTarget) !void")) |message| return message;
    return null;
}

/// `check` as a compile error. Called by every host on the applet type it runs.
pub fn validate(comptime Applet: type) void {
    if (comptime check(Applet)) |message| @compileError(message);
}

fn checkMethod(
    comptime Applet: type,
    comptime name: []const u8,
    comptime params: []const type,
    comptime Payload: type,
    comptime failure: enum { fallible, infallible },
    comptime signature: []const u8,
) ?[]const u8 {
    const subject = "engine.applet: " ++ @typeName(Applet) ++ "." ++ name;
    const expected = " — an applet declares `" ++ signature ++ "`";
    if (!@hasDecl(Applet, name)) return subject ++ " is missing" ++ expected;
    const info = switch (@typeInfo(@TypeOf(@field(Applet, name)))) {
        .@"fn" => |info| info,
        else => return subject ++ " is not a function" ++ expected,
    };
    if (info.param_types.len != params.len) return subject ++ " takes the wrong number of parameters" ++ expected;
    for (info.param_types, params) |param, Param| {
        if (param != Param) return subject ++ " takes the wrong parameter types" ++ expected;
    }
    const Return = info.return_type orelse return subject ++ " has a return type that depends on its arguments" ++ expected;
    const returned = switch (failure) {
        .fallible => switch (@typeInfo(Return)) {
            .error_union => |error_union| error_union.payload,
            else => return subject ++ " must return an error union" ++ expected,
        },
        .infallible => Return,
    };
    if (returned != Payload) return subject ++ " returns the wrong type" ++ expected;
    return null;
}

// Fake applets for `check`. None of their methods is ever called — the check reads only types — which
// is what makes faking them harmless here, unlike `Gpu.Context` (root `CLAUDE.md`).

const TestComponents = struct { health: struct { hp: u8 } };
const TestScene = scene.Scene(TestComponents);

const Complete = struct {
    pub const Components = TestComponents;
    pub fn init(_: *Complete, _: Services, _: *const TestScene) !void {
        return error.NeverCalled;
    }
    pub fn deinit(_: *Complete) void {}
    pub fn update(_: *Complete, _: core.Input, _: std.Io.Duration, _: math.Size2Du) !Request {
        return error.NeverCalled;
    }
    pub fn render(_: *Complete, _: core.rendering.Frame, _: core.rendering.RenderTarget) !void {
        return error.NeverCalled;
    }
};

fn expectNamed(comptime message: ?[]const u8, comptime needle: []const u8) !void {
    const text = message orelse return error.TestExpectedMessage;
    if (std.mem.indexOf(u8, text, needle) == null) {
        std.debug.print("\"{s}\" does not name \"{s}\"\n", .{ text, needle });
        return error.TestMessageNamesWrongThing;
    }
}

test "an applet with the whole interface passes the check" {
    try std.testing.expectEqual(@as(?[]const u8, null), comptime check(Complete));
}

test "an applet without Components is told to declare them" {
    const NoComponents = struct {
        pub fn deinit(_: *@This()) void {}
    };
    try expectNamed(comptime check(NoComponents), "pub const Components");
}

test "an init that may edit the scene it is lent is rejected, by name" {
    const EditsScene = struct {
        pub const Components = TestComponents;
        pub fn init(_: *@This(), _: Services, _: *TestScene) !void {
            return error.NeverCalled;
        }
        pub fn deinit(_: *@This()) void {}
        pub fn update(_: *@This(), _: core.Input, _: std.Io.Duration, _: math.Size2Du) !Request {
            return error.NeverCalled;
        }
        pub fn render(_: *@This(), _: core.rendering.Frame, _: core.rendering.RenderTarget) !void {
            return error.NeverCalled;
        }
    };
    try expectNamed(comptime check(EditsScene), ".init takes the wrong parameter types");
}

test "an init that returns the applet to be moved is rejected, by name" {
    const ByValue = struct {
        pub const Components = TestComponents;
        pub fn init(_: Services, _: *const TestScene) !@This() {
            return error.NeverCalled;
        }
        pub fn deinit(_: *@This()) void {}
        pub fn update(_: *@This(), _: core.Input, _: std.Io.Duration, _: math.Size2Du) !Request {
            return error.NeverCalled;
        }
        pub fn render(_: *@This(), _: core.rendering.Frame, _: core.rendering.RenderTarget) !void {
            return error.NeverCalled;
        }
    };
    try expectNamed(comptime check(ByValue), "pub fn init(self: *Self,");
}

test "a deinit that can fail is rejected, by name" {
    const FallibleDeinit = struct {
        pub const Components = TestComponents;
        pub fn init(_: *@This(), _: Services, _: *const TestScene) !void {
            return error.NeverCalled;
        }
        pub fn deinit(_: *@This()) !void {
            return error.NeverCalled;
        }
        pub fn update(_: *@This(), _: core.Input, _: std.Io.Duration, _: math.Size2Du) !Request {
            return error.NeverCalled;
        }
        pub fn render(_: *@This(), _: core.rendering.Frame, _: core.rendering.RenderTarget) !void {
            return error.NeverCalled;
        }
    };
    try expectNamed(comptime check(FallibleDeinit), ".deinit returns the wrong type");
}

test "an update that cannot ask its host anything is rejected, by name" {
    const NoRequest = struct {
        pub const Components = TestComponents;
        pub fn init(_: *@This(), _: Services, _: *const TestScene) !void {
            return error.NeverCalled;
        }
        pub fn deinit(_: *@This()) void {}
        pub fn update(_: *@This(), _: core.Input, _: std.Io.Duration, _: math.Size2Du) !void {
            return error.NeverCalled;
        }
        pub fn render(_: *@This(), _: core.rendering.Frame, _: core.rendering.RenderTarget) !void {
            return error.NeverCalled;
        }
    };
    try expectNamed(comptime check(NoRequest), ".update returns the wrong type");
}

test "an applet that cannot render is told so, by name" {
    const NoRender = struct {
        pub const Components = TestComponents;
        pub fn init(_: *@This(), _: Services, _: *const TestScene) !void {
            return error.NeverCalled;
        }
        pub fn deinit(_: *@This()) void {}
        pub fn update(_: *@This(), _: core.Input, _: std.Io.Duration, _: math.Size2Du) !Request {
            return error.NeverCalled;
        }
    };
    try expectNamed(comptime check(NoRender), ".render is missing");
}

/// A fake applet that counts its updates and notes whether space was pressed in the last one — enough to
/// drive `Hosted`'s control flow, which is the subject; nothing here needs a device.
const Counter = struct {
    pub const Components = TestComponents;
    updates: u32 = 0,
    saw_press: bool = false,
    quit_next: bool = false,
    pub fn init(self: *Counter, _: Services, _: *const TestScene) !void {
        self.* = .{};
    }
    pub fn deinit(_: *Counter) void {}
    pub fn update(self: *Counter, input: core.Input, _: std.Io.Duration, _: math.Size2Du) !Request {
        self.updates += 1;
        self.saw_press = input.wasKeyPressed(.space);
        return if (self.quit_next) .quit else .none;
    }
    pub fn render(_: *Counter, _: core.rendering.Frame, _: core.rendering.RenderTarget) !void {}
};

const step_time: std.Io.Duration = .fromNanoseconds(16_666_667);
const view = math.Size2Du{ .width = 1, .height = 1 };
const press: core.WindowSystem.Event = .{ .key = .{ .window = .{ .value = 0 }, .key = .space, .action = .press, .mods = .{} } };

test "a press is seen by exactly one update" {
    var hosted: Hosted(Counter) = .{ .applet = .{} };
    hosted.feed(press);
    _ = try hosted.tick(step_time, view);
    try std.testing.expect(hosted.applet.saw_press);
    _ = try hosted.tick(step_time, view);
    try std.testing.expect(!hosted.applet.saw_press);
}

test "an idle step clears edges without updating, so a press made while held still is not seen after" {
    var hosted: Hosted(Counter) = .{ .applet = .{} };
    hosted.feed(.{ .key = .{ .window = .{ .value = 0 }, .key = .space, .action = .release, .mods = .{} } });
    hosted.feed(press);
    hosted.idle();
    try std.testing.expectEqual(@as(u32, 0), hosted.applet.updates);
    _ = try hosted.tick(step_time, view);
    try std.testing.expectEqual(@as(u32, 1), hosted.applet.updates);
    try std.testing.expect(!hosted.applet.saw_press);
}

test "the applet's request reaches its host" {
    var hosted: Hosted(Counter) = .{ .applet = .{ .quit_next = true } };
    try std.testing.expectEqual(Request.quit, try hosted.tick(step_time, view));
}
