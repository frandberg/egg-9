//! A game as a piece a host runs, apart from the program that hosts it.
//!
//! **The game** is logic over a live world it builds from an authored scene. It is handed what it may
//! use — `Services`, an `Input`, an output to draw into — and never creates a window, never quits the
//! process, and never sees the `RuntimeContext`. **The host** owns everything else: the window, which
//! scene, whose input, when to call `update`. `shell.Shell` (its own module) is the host every game can run in alone; the
//! editor is another, playing the scene it is editing, paused or stepped as it likes.
//!
//! A game is a struct type declaring:
//!
//! ```zig
//! pub const Components = …; // what its scenes' entities hold: `scene.Scene(Components)`
//! pub const art: game.Art = …; // how its art is shown: scale and filter
//! pub fn init(self: *Game, services: game.Services, scene: *const scene.Scene(Components)) !void
//! pub fn deinit(self: *Game) void
//! pub fn update(self: *Game, input: Input, time_step: std.Io.Duration, view_size: math.Size2Du) !game.Request
//! pub fn render(self: *Game, frame: Frame, output: rendering.RenderTarget) !void
//! ```
//!
//! **Not generic over the app's `Config`.** It was — `Game(config)` — only because `Assets` was, and
//! that made the same game a different type under every config that differed in anything. A game is
//! one type now; what a host's platform can do is the host's to check (the shell refuses a config
//! without rendering), and an asset kind the platform lacks fails at its load (`core.Assets`).
//!
//! **Plain verbs, not `on*`.** The prefix is reserved for what the runtime invokes through
//! `application.reflect`; a host calls these directly, and when — or whether — is its call.

const std = @import("std");
const math = @import("math");
const core = @import("core");
const scene = @import("../scene/scene.zig");

/// What a game may use: memory, I/O, the device and the assets. Deliberately not the window system or
/// presentation — a game that could open a window or quit the process could not be hosted.
///
/// A plain struct the host fills in, rather than something built from a `RuntimeContext`: no engine code
/// names the runtime contract at all (the shell is a module of its own, above both), and a host that is
/// not an app — a test, a replay tool — can run a game too.
pub const Services = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    gpu: core.Gpu.Context,
    assets: core.Assets,
};

/// How a game's art is shown — what a host drawing the game's scene *without* the game needs to draw
/// it as the game does. The editor's view of the scene is that host: it must draw sprites at the
/// game's size, start at the game's zoom and filter as the game filters.
///
/// **Part of the interface, not loose declarations beside it.** These were three module-level
/// constants the editor read off the game's module root, which `check` knew nothing about — a game
/// missing one got Zig's "no member" three generics deep instead of a sentence. Declared on the game
/// type, they are checked with the rest, and the game reads its own scale from the same place.
pub const Art = struct {
    /// World units per atlas pixel: the one scale every sprite and tile of the game is drawn at
    /// (`Sprite.placement`, `tilemap.buildQuads`).
    world_per_pixel: f32,
    /// Screen pixels per world unit at the starting zoom.
    pixels_per_unit: f32,
    /// How the art is sampled: `.nearest` keeps pixel art square.
    filter: core.Gpu.Sampler.Filter,
};

/// What `update` asks of its host. The game asks; the host decides what it means — the shell quits the
/// process, the editor stops playing.
pub const Request = enum {
    none,
    /// The game is finished: Escape, a quit menu, the last level won.
    quit,
};

/// A game as a host runs it: the game, the input it reads, and whether it is paused — the part of
/// hosting that every host wrote the same way.
///
/// **The input is the game's own**, folded from the events its host routes to it (`feed`) rather than
/// read off the runtime, so a host decides what reaches the game — the editor keeps keys typed into its
/// inspector away from it — and a host that is not an app can run a game at all.
///
/// **Edges are cleared after every tick, paused or not** (`tick`). After the game has read them, and
/// before the next events arrive: the same point as `InputState`'s own rule, "clear before the drain,
/// never after it", since the next drain is the next frame's events. Clearing only when the game
/// updated would hold a press made during a pause until the resume and fire it then; clearing before
/// the update would hide every press from the game. Both shells wrote this, and it fails silently.
///
/// **Pause is not calling `update`; a step is calling it once while paused.** The host owns the loop,
/// so there is nothing for the game to add for either.
pub fn Hosted(comptime Game: type) type {
    comptime validate(Game);
    return struct {
        const Self = @This();

        game: Game,
        input: core.InputState = .{},
        paused: bool = false,
        /// While paused, update once more at the next tick.
        stepping: bool = false,

        /// Start `Game` on a scene it is lent for `init` only.
        ///
        /// In place, like the game's own `init`: the game may keep pointers into itself, so it is
        /// initialised where it will live rather than returned and moved.
        pub fn start(self: *Self, services: Services, authored: *const scene.Scene(Game.Components)) !void {
            self.* = .{ .game = undefined };
            try Game.init(&self.game, services, authored);
        }

        pub fn stop(self: *Self) void {
            self.game.deinit();
        }

        /// An event the host routed to the game, folded into what it reads.
        pub fn feed(self: *Self, event: core.WindowSystem.Event) void {
            self.input.apply(event);
        }

        /// One fixed step: the game updates unless paused (and not stepping), then this step's edges
        /// are cleared whether it updated or not. Returns what the game asked of its host.
        pub fn tick(self: *Self, time_step: std.Io.Duration, view_size: math.Size2Du) !Request {
            defer self.input.beginFrame();
            if (self.paused and !self.stepping) return .none;
            self.stepping = false;
            return self.game.update(self.input.input(), time_step, view_size);
        }

        pub fn render(self: *Self, frame: core.rendering.Frame, output: core.rendering.RenderTarget) !void {
            try self.game.render(frame, output);
        }

        pub fn togglePause(self: *Self) void {
            self.paused = !self.paused;
            self.stepping = false;
        }

        /// Update once more while paused; nothing while running.
        pub fn step(self: *Self) void {
            if (self.paused) self.stepping = true;
        }
    };
}

/// Whether `Game` has the whole interface, as a message naming what is missing or mistyped, or `null`.
///
/// A message rather than a compile error so it can be tested; `validate` is the compile error, and is
/// what a host calls. Two hosts call the same methods, so a mismatch should fail at the host's door
/// with a sentence, not three generics deep.
pub fn check(comptime Game: type) ?[]const u8 {
    if (@typeInfo(Game) != .@"struct") return "engine.game: a game is a struct type, not " ++ @typeName(Game);
    if (!@hasDecl(Game, "Components") or @TypeOf(Game.Components) != type) {
        return "engine.game: " ++ @typeName(Game) ++ " must declare `pub const Components`, the struct of components its scenes hold";
    }
    if (@typeInfo(Game.Components) != .@"struct") {
        return "engine.game: " ++ @typeName(Game) ++ ".Components must be a struct, one field per component";
    }
    if (!@hasDecl(Game, "art") or @TypeOf(Game.art) != Art) {
        return "engine.game: " ++ @typeName(Game) ++ " must declare `pub const art: engine.game.Art`, how its art is shown — the scale its sprites are drawn at, its starting zoom and its filter";
    }
    const Scene = scene.Scene(Game.Components);
    if (checkMethod(Game, "init", &.{ *Game, Services, *const Scene }, void, .fallible, "pub fn init(self: *Self, services: engine.game.Services, scene: *const engine.scene.Scene(Components)) !void")) |message| return message;
    if (checkMethod(Game, "deinit", &.{*Game}, void, .infallible, "pub fn deinit(self: *Self) void")) |message| return message;
    if (checkMethod(Game, "update", &.{ *Game, core.Input, std.Io.Duration, math.Size2Du }, Request, .fallible, "pub fn update(self: *Self, input: engine.Input, time_step: std.Io.Duration, view_size: math.Size2Du) !engine.game.Request")) |message| return message;
    if (checkMethod(Game, "render", &.{ *Game, core.rendering.Frame, core.rendering.RenderTarget }, void, .fallible, "pub fn render(self: *Self, frame: engine.Frame, output: engine.rendering.RenderTarget) !void")) |message| return message;
    return null;
}

/// `check` as a compile error. Called by every host on the game type it runs.
pub fn validate(comptime Game: type) void {
    if (comptime check(Game)) |message| @compileError(message);
}

fn checkMethod(
    comptime Game: type,
    comptime name: []const u8,
    comptime params: []const type,
    comptime Payload: type,
    comptime failure: enum { fallible, infallible },
    comptime signature: []const u8,
) ?[]const u8 {
    const subject = "engine.game: " ++ @typeName(Game) ++ "." ++ name;
    const expected = " — a game declares `" ++ signature ++ "`";
    if (!@hasDecl(Game, name)) return subject ++ " is missing" ++ expected;
    const info = switch (@typeInfo(@TypeOf(@field(Game, name)))) {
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

// Fake games for `check`. None of their methods is ever called — the check reads only types — which
// is what makes faking them harmless here, unlike `Gpu.Context` (root `CLAUDE.md`).

const TestComponents = struct { health: struct { hp: u8 } };
const TestScene = scene.Scene(TestComponents);
const test_art: Art = .{ .world_per_pixel = 1, .pixels_per_unit = 1, .filter = .nearest };

const Complete = struct {
    pub const Components = TestComponents;
    pub const art = test_art;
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

test "a game with the whole interface passes the check" {
    try std.testing.expectEqual(@as(?[]const u8, null), comptime check(Complete));
}

test "a game without Components is told to declare them" {
    const NoComponents = struct {
        pub fn deinit(_: *@This()) void {}
    };
    try expectNamed(comptime check(NoComponents), "pub const Components");
}

test "a game that does not say how its art is shown is told to, by name" {
    const NoArt = struct {
        pub const Components = TestComponents;
        pub fn init(_: *@This(), _: Services, _: *const TestScene) !void {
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
    try expectNamed(comptime check(NoArt), "pub const art: engine.game.Art");
}

test "an init that may edit the scene it is lent is rejected, by name" {
    const EditsScene = struct {
        pub const Components = TestComponents;
    pub const art = test_art;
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

test "an init that returns the game to be moved is rejected, by name" {
    const ByValue = struct {
        pub const Components = TestComponents;
        pub const art = test_art;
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
    pub const art = test_art;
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
    pub const art = test_art;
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

test "a game that cannot render is told so, by name" {
    const NoRender = struct {
        pub const Components = TestComponents;
    pub const art = test_art;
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

/// A fake game that counts its updates and notes whether space was pressed in the last one — enough to
/// drive `Hosted`'s control flow, which is the subject; nothing here needs a device.
const Counter = struct {
    pub const Components = TestComponents;
    pub const art = test_art;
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

test "a paused game does not update, and a step updates it exactly once" {
    var hosted: Hosted(Counter) = .{ .game = .{} };
    _ = try hosted.tick(step_time, view);
    hosted.togglePause();
    _ = try hosted.tick(step_time, view);
    _ = try hosted.tick(step_time, view);
    try std.testing.expectEqual(@as(u32, 1), hosted.game.updates);
    hosted.step();
    _ = try hosted.tick(step_time, view);
    _ = try hosted.tick(step_time, view);
    try std.testing.expectEqual(@as(u32, 2), hosted.game.updates);
}

test "a press is seen by exactly one update, and one made while paused not after it" {
    var hosted: Hosted(Counter) = .{ .game = .{} };
    hosted.feed(press);
    _ = try hosted.tick(step_time, view);
    try std.testing.expect(hosted.game.saw_press);
    _ = try hosted.tick(step_time, view);
    try std.testing.expect(!hosted.game.saw_press);

    // Pressed while paused: gone by the time the game runs again.
    hosted.togglePause();
    hosted.feed(.{ .key = .{ .window = .{ .value = 0 }, .key = .space, .action = .release, .mods = .{} } });
    hosted.feed(press);
    _ = try hosted.tick(step_time, view);
    hosted.togglePause();
    _ = try hosted.tick(step_time, view);
    try std.testing.expect(!hosted.game.saw_press);
}

test "the game's request reaches its host" {
    var hosted: Hosted(Counter) = .{ .game = .{ .quit_next = true } };
    try std.testing.expectEqual(Request.quit, try hosted.tick(step_time, view));
}
