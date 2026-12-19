//! A game as a dynamic library its host loads — the editor, playing a game whose code it reloads as it
//! changes — and what crosses between the two binaries: `GameApi`.
//!
//! **The library's one export is `egg9_game`** (`exportGame`), returning the game's `GameApi`. Its root
//! module is the build's (`build/project/project.zig`, `game-library`), and names the game and the
//! fingerprint the build made for it:
//!
//! ```zig
//! pub const std_options = application.library.std_options;
//! const Game = @import("game").Game;
//! const GameComponents = if (@hasDecl(Game, "GameComponents")) Game.GameComponents else struct {};
//! comptime {
//!     application.library.exportGame(Game, @import("fingerprint").fingerprint, @import("egg-9").scene.GameComponents.describe(GameComponents));
//! }
//! ```
//!
//! A game is written the same whether it is compiled into the runtime or built as a library, and runs
//! the same: every call is `Hosted`'s. What crosses is plain — the declaration's facts at run time, the
//! game's size, and calls taking an opaque pointer to it — and the library builds the game's `Context`
//! from what the host lends (`Lent`), its canvases found by name. Across the boundary:
//! - an error the game returns reaches the host as its name; one the host's interfaces return is
//!   translated by name in the library (`core.boundary`, `Host.error_name`);
//! - the game's log lines go to the host's log (`std_options`, `Host.log`);
//! - the game's `std.Io` is its own, a `std.Io.Threaded` made in the library at `start`; the allocator
//!   is the host's.
//!
//! What is trusted between the two binaries, and why these three are not: `src/application/CLAUDE.md`.

const std = @import("std");
const core = @import("core");
const asset = @import("asset");
const interface = @import("interface.zig");
const Hosted = @import("hosted.zig").Hosted;
const state_layout = @import("state_layout.zig");

/// The symbol a game's library exports, which its host looks up.
pub const entry_symbol = "egg9_game";

/// A game as its host sees it through the library: what it declared, and its calls. Every call takes the
/// game as the opaque pointer the host allocated for it (`size`, `alignment`). A call that fails returns
/// the error's name, in the library's memory, valid while it is loaded; `null` is success.
pub const GameApi = struct {
    /// What built the library, which the host compares with what built it (`build/CLAUDE.md`):
    /// within one fingerprint, Zig's layouts are trusted to match.
    fingerprint: []const u8,
    /// What the game declared, at run time: its canvases by name, in declaration order.
    canvases: []const []const u8,
    gpu: bool,
    /// Whether the game is handed audio (`Lent.audio`).
    audio: bool,
    time_step: std.Io.Duration,
    on_close: interface.OnClose,
    reload_assets: bool,
    /// Whether the game starts on a scene its host names (`Lent.start_scene`).
    start_scene: bool,
    /// The game's own components, described for a host built without the game: what an editor edits
    /// an entity's `game` component by. Empty for a game declaring none.
    game_components: []const asset.game_components.Component,
    /// What the host allocates for the game, before `start`.
    size: usize,
    alignment: std.mem.Alignment,
    /// The layout of the game's state — every type its memory reaches (`state_layout.hashLayout`). A host that swaps a running game's code for a rebuilt library's keeps
    /// the game's memory only when the two are equal.
    state_layout: u64,
    /// Once, when the host loads the library, before anything else.
    install: *const fn (host: *const Host) void,
    /// Start the game in the memory `game`, its context built from `lent`. Fails as `MissingCanvas`,
    /// `MissingDevice`, `MissingAudio`, `MissingClipboard`, `MissingGamepads` or `MissingStartScene`
    /// when the host lends less than the game declared, or as the error `onInit` returned.
    start: *const fn (game: *anyopaque, lent: *const Lent) ?[*:0]const u8,
    /// End the game: its `onDeinit`, then the library's I/O. The host frees `game` afterwards.
    stop: *const fn (game: *anyopaque) void,
    feed: *const fn (game: *anyopaque, event: core.WindowSystem.Event) ?[*:0]const u8,
    /// One step; what the game asked of its host in `request`. A capture's path points into the game's
    /// memory, valid until the host next calls the game: the host copies it before it does
    /// (`capture.Captures`).
    tick: *const fn (game: *anyopaque, time_step: std.Io.Duration, request: *interface.Request) ?[*:0]const u8,
    idle: *const fn (game: *anyopaque) void,
    /// A frame drawn `step_fraction` of a step past the last step.
    render: *const fn (game: *anyopaque, frame: core.rendering.Frame, step_fraction: f32) ?[*:0]const u8,
    /// The game's code was swapped under it: its memory, started by another library of the same
    /// `state_layout`, is this library's from now on. Runs the game's `onReload`, if it has one.
    reload: *const fn (game: *anyopaque) ?[*:0]const u8,

    /// Memory for the game, as `size` and `alignment` say — known only at run time, so through the
    /// allocator's raw calls. The host's: it holds the game for as long as it plays.
    pub fn allocate(self: *const GameApi, allocator: std.mem.Allocator) error{OutOfMemory}![]u8 {
        const memory = allocator.rawAlloc(self.size, self.alignment, @returnAddress()) orelse return error.OutOfMemory;
        return memory[0..self.size];
    }

    pub fn free(self: *const GameApi, allocator: std.mem.Allocator, memory: []u8) void {
        allocator.rawFree(memory, self.alignment, @returnAddress());
    }
};

/// What the host hands the library once, when it loads it.
pub const Host = struct {
    /// The host's error names (`core.boundary.errorName`), for what its interfaces return.
    error_name: *const fn (core.boundary.Value) callconv(.c) [*:0]const u8,
    /// Where the game's log lines go: the host's log, which the library's own would not reach.
    log: *const fn (level: std.log.Level, scope: []const u8, message: []const u8) void,
};

/// What the host lends the game for one play: what a `Context` holds, its canvases by name.
pub const Lent = struct {
    allocator: std.mem.Allocator,
    assets: core.Assets,
    environ: *const std.process.Environ.Map,
    args: []const [:0]const u8,
    device: ?core.Gpu.Context,
    /// A view of the host's mixer, for a game declaring audio: rooted at a bus the host keeps for it.
    audio: ?core.Audio,
    clipboard: ?core.WindowSystem.Clipboard,
    gamepads: ?core.WindowSystem.Gamepads,
    canvases: []const NamedCanvas,
    /// The scene the game starts on, for a game declaring `start_scene`; else ignored.
    start_scene: ?asset.SceneHandle,
};

pub const NamedCanvas = struct { name: []const u8, canvas: core.WindowSystem.Canvas };

/// The host's log, once installed: where `std_options` sends the library's lines.
var host_log: ?*const fn (level: std.log.Level, scope: []const u8, message: []const u8) void = null;

/// `std_options` for a game library's root: its log lines go to its host's log.
pub const std_options: std.Options = .{ .logFn = forwardLog };

fn forwardLog(comptime level: std.log.Level, comptime scope: @EnumLiteral(), comptime format: []const u8, args: anytype) void {
    const sink = host_log orelse return std.log.defaultLog(level, scope, format, args);
    var buffer: [1024]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // A line longer than the buffer keeps what fitted.
    writer.print(format, args) catch {};
    sink(level, @tagName(scope), writer.buffered());
}

/// Export `Game` from the library being built, as `egg9_game`, carrying `fingerprint` — what built
/// the library: the compiler, the target, the mode and the engine's sources, hashed by its build
/// (`src/tools/fingerprint/`) — and the description of its own components (`game_components`, made
/// by `engine.scene.GameComponents.describe`). Called once, in the library's root.
pub fn exportGame(comptime Game: type, comptime fingerprint: []const u8, comptime game_components: []const asset.game_components.Component) void {
    @export(&Library(Game, fingerprint, game_components).entry, .{ .name = entry_symbol });
}

/// `Game` behind a `GameApi` carrying `fingerprint` and `game_components`.
pub fn Library(comptime Game: type, comptime fingerprint: []const u8, comptime game_components: []const asset.game_components.Component) type {
    const declaration = interface.declarationOf(Game);
    const Name = interface.CanvasName(declaration);
    const names = comptime std.enums.values(Name);
    return struct {
        /// The game as the library runs it: the game and its input, and its own I/O.
        const Instance = struct {
            hosted: Hosted(Game),
            threaded: std.Io.Threaded,
        };

        const canvas_names: [names.len][]const u8 = blk: {
            var out: [names.len][]const u8 = undefined;
            for (names, 0..) |name, index| out[index] = @tagName(name);
            break :blk out;
        };

        pub const api: GameApi = .{
            .fingerprint = fingerprint,
            .canvases = &canvas_names,
            .gpu = declaration.gpu,
            .audio = declaration.audio,
            .time_step = declaration.time_step,
            .on_close = declaration.on_close,
            .reload_assets = declaration.reload_assets,
            .start_scene = declaration.start_scene,
            .game_components = game_components,
            .size = @sizeOf(Instance),
            .alignment = .of(Instance),
            .state_layout = state_layout.hashLayout(Instance),
            .install = &install,
            .start = &start,
            .stop = &stop,
            .feed = &feed,
            .tick = &tick,
            .idle = &idle,
            .render = &render,
            .reload = &reload,
        };

        pub fn entry() callconv(.c) *const GameApi {
            return &api;
        }

        fn from(game: *anyopaque) *Instance {
            return @ptrCast(@alignCast(game));
        }

        fn install(host: *const Host) void {
            core.boundary.host_error_name = host.error_name;
            host_log = host.log;
        }

        fn start(game: *anyopaque, lent: *const Lent) ?[*:0]const u8 {
            const instance = from(game);
            var canvases: std.enums.EnumArray(Name, core.WindowSystem.Canvas) = .initUndefined();
            inline for (names) |name| {
                canvases.set(name, findCanvas(lent.canvases, @tagName(name)) orelse return "MissingCanvas");
            }
            if (declaration.gpu and lent.device == null) return "MissingDevice";
            if (declaration.audio and lent.audio == null) return "MissingAudio";
            if (names.len > 0 and lent.clipboard == null) return "MissingClipboard";
            if (names.len > 0 and lent.gamepads == null) return "MissingGamepads";
            const start_scene: interface.StartScene(declaration) = if (comptime declaration.start_scene) lent.start_scene orelse return "MissingStartScene" else {};
            instance.threaded = .init(lent.allocator, .{});
            instance.hosted.start(.init(.{
                .allocator = lent.allocator,
                .io = instance.threaded.io(),
                .assets = lent.assets,
                .environ = lent.environ,
                .args = lent.args,
                .device = lent.device,
                .mixer = lent.audio,
                .system_clipboard = lent.clipboard,
                .system_gamepads = lent.gamepads,
                .canvases = canvases,
            }), start_scene) catch |err| {
                instance.threaded.deinit();
                return @errorName(err);
            };
            return null;
        }

        fn stop(game: *anyopaque) void {
            const instance = from(game);
            instance.hosted.stop();
            instance.threaded.deinit();
        }

        fn feed(game: *anyopaque, event: core.WindowSystem.Event) ?[*:0]const u8 {
            from(game).hosted.feed(event) catch |err| return @errorName(err);
            return null;
        }

        fn tick(game: *anyopaque, time_step: std.Io.Duration, request: *interface.Request) ?[*:0]const u8 {
            request.* = from(game).hosted.tick(time_step) catch |err| return @errorName(err);
            return null;
        }

        fn idle(game: *anyopaque) void {
            from(game).hosted.idle();
        }

        fn render(game: *anyopaque, frame: core.rendering.Frame, step_fraction: f32) ?[*:0]const u8 {
            from(game).hosted.render(frame, step_fraction) catch |err| return @errorName(err);
            return null;
        }

        fn reload(game: *anyopaque) ?[*:0]const u8 {
            from(game).hosted.reload() catch |err| return @errorName(err);
            return null;
        }
    };
}

fn findCanvas(lent: []const NamedCanvas, name: []const u8) ?core.WindowSystem.Canvas {
    for (lent) |named| if (std.mem.eql(u8, named.name, name)) return named.canvas;
    return null;
}

/// What the tests' libraries carry: no build made them.
const test_fingerprint = "test";

/// A fake game counting its updates and failing on request — the subject is what crosses, so faking
/// the game is fine; nothing here needs a device.
const Counter = struct {
    pub const declaration: interface.Declaration = .{ .canvases = &.{}, .gpu = false, .audio = false, .time_step = interface.hertz(60), .on_close = .quit, .reload_assets = false, .start_scene = false };
    updates: u32 = 0,

    pub fn onInit(self: *Counter, _: interface.Context(declaration)) !void {
        self.* = .{};
    }
    pub fn onDeinit(_: *Counter) void {}
    pub fn onUpdate(self: *Counter, _: core.Input, _: std.Io.Duration) !interface.Request {
        self.updates += 1;
        if (self.updates == 3) return error.ThirdUpdate;
        return if (self.updates == 2) .quit else .none;
    }
};

test "a game's library carries the description of its own components it was exported with" {
    const level: asset.game_components.Value = .{ .int = .{ .min = 0, .max = 255, .default = 3 } };
    const described = [_]asset.game_components.Component{.{ .name = "node", .value = .{ .@"struct" = &.{.{ .name = "charges", .value = level }} } }};
    const api = Library(Counter, test_fingerprint, &described).entry();
    try std.testing.expectEqual(@as(usize, 1), api.game_components.len);
    try std.testing.expectEqualStrings("charges", api.game_components[0].value.@"struct"[0].name);
    try std.testing.expectEqual(@as(usize, 0), Library(Counter, test_fingerprint, &.{}).entry().game_components.len);
}

test "a game behind its api: started in the host's memory, stepped, its requests and errors carried back" {
    const api = Library(Counter, test_fingerprint, &.{}).entry();
    try std.testing.expectEqualStrings(test_fingerprint, api.fingerprint);
    try std.testing.expectEqual(0, api.canvases.len);
    try std.testing.expectEqual(interface.hertz(60).toNanoseconds(), api.time_step.toNanoseconds());

    const memory = try api.allocate(std.testing.allocator);
    defer api.free(std.testing.allocator, memory);
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    var empty: u8 = 0;
    const lent: Lent = .{
        .allocator = std.testing.allocator,
        .assets = .{ .ctx = &empty, .vtab = undefined },
        .environ = &environ,
        .args = &.{},
        .device = null,
        .audio = null,
        .clipboard = null,
        .gamepads = null,
        .canvases = &.{},
        .start_scene = null,
    };
    try std.testing.expectEqual(null, api.start(memory.ptr, &lent));
    defer api.stop(memory.ptr);

    var request: interface.Request = .none;
    try std.testing.expectEqual(null, api.tick(memory.ptr, api.time_step, &request));
    try std.testing.expectEqual(.none, request);
    try std.testing.expectEqual(null, api.tick(memory.ptr, api.time_step, &request));
    try std.testing.expectEqual(.quit, request);
    // An error goes back as its name: the host's numbering is not this binary's.
    const failed = api.tick(memory.ptr, api.time_step, &request) orelse return error.TestExpectedError;
    try std.testing.expectEqualStrings("ThirdUpdate", std.mem.span(failed));
}

/// A fake game asking for a capture to a path in its own state, numbered by its update.
const Capturing = struct {
    pub const declaration: interface.Declaration = .{ .canvases = &.{}, .gpu = false, .audio = false, .time_step = interface.hertz(60), .on_close = .quit, .reload_assets = false, .start_scene = false };
    updates: u32 = 0,
    path: [32]u8 = undefined,

    pub fn onInit(self: *Capturing, _: interface.Context(declaration)) !void {
        self.* = .{};
    }
    pub fn onDeinit(_: *Capturing) void {}
    pub fn onUpdate(self: *Capturing, _: core.Input, _: std.Io.Duration) !interface.Request {
        self.updates += 1;
        return .{ .capture = .{ .path = try std.fmt.bufPrint(&self.path, "shot-{d}.png", .{self.updates}) } };
    }
};

test "a game's capture crosses to its host with its path, which is the game's until it is next called" {
    const api = Library(Capturing, test_fingerprint, &.{}).entry();
    const memory = try api.allocate(std.testing.allocator);
    defer api.free(std.testing.allocator, memory);
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    var empty: u8 = 0;
    const lent: Lent = .{
        .allocator = std.testing.allocator,
        .assets = .{ .ctx = &empty, .vtab = undefined },
        .environ = &environ,
        .args = &.{},
        .device = null,
        .audio = null,
        .clipboard = null,
        .gamepads = null,
        .canvases = &.{},
        .start_scene = null,
    };
    try std.testing.expectEqual(null, api.start(memory.ptr, &lent));
    defer api.stop(memory.ptr);

    var request: interface.Request = .none;
    try std.testing.expectEqual(null, api.tick(memory.ptr, api.time_step, &request));
    try std.testing.expectEqualStrings("shot-1.png", request.capture.path);
    const first = request.capture.path;
    try std.testing.expectEqual(null, api.tick(memory.ptr, api.time_step, &request));
    try std.testing.expectEqualStrings("shot-2.png", request.capture.path);
    // The same bytes, rewritten by the game's next step: why a host copies a path before calling again.
    try std.testing.expectEqualStrings("shot-2.png", first);
}

test "a game whose host lends no canvas it declared, or what comes with one, does not start, and says which is missing" {
    const Drawing = struct {
        pub const declaration: interface.Declaration = .{ .canvases = &.{.main}, .gpu = false, .audio = false, .time_step = interface.hertz(60), .on_close = .quit, .reload_assets = false, .start_scene = false };
        pub fn onInit(_: *@This(), _: interface.Context(declaration)) !void {}
        pub fn onDeinit(_: *@This()) void {}
        pub fn onUpdate(_: *@This(), _: core.Input, _: std.Io.Duration) !interface.Request {
            return .none;
        }
    };
    const api = Library(Drawing, test_fingerprint, &.{}).entry();
    try std.testing.expectEqualStrings("main", api.canvases[0]);
    const memory = try api.allocate(std.testing.allocator);
    defer api.free(std.testing.allocator, memory);
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    var empty: u8 = 0;
    var lent: Lent = .{ .allocator = std.testing.allocator, .assets = .{ .ctx = &empty, .vtab = undefined }, .environ = &environ, .args = &.{}, .device = null, .audio = null, .clipboard = null, .gamepads = null, .canvases = &.{}, .start_scene = null };
    try std.testing.expectEqualStrings("MissingCanvas", std.mem.span(api.start(memory.ptr, &lent).?));

    // A canvas comes with a clipboard and the gamepads' motors, each refused by name when not lent.
    const canvases = [_]NamedCanvas{.{ .name = "main", .canvas = .{ .id = .{ .value = 1 }, .ctx = &empty, .vtab = undefined } }};
    lent.canvases = &canvases;
    try std.testing.expectEqualStrings("MissingClipboard", std.mem.span(api.start(memory.ptr, &lent).?));
    lent.clipboard = .{ .ctx = &empty, .vtab = undefined };
    try std.testing.expectEqualStrings("MissingGamepads", std.mem.span(api.start(memory.ptr, &lent).?));
}

test "a game declaring audio starts on the view its host lends, and not without one" {
    const Sounding = struct {
        pub const declaration: interface.Declaration = .{ .canvases = &.{}, .gpu = false, .audio = true, .time_step = interface.hertz(60), .on_close = .quit, .reload_assets = false, .start_scene = false };
        root: core.Audio.Bus.Handle,
        pub fn onInit(self: *@This(), ctx: interface.Context(declaration)) !void {
            self.* = .{ .root = ctx.audio().master() };
        }
        pub fn onDeinit(_: *@This()) void {}
        pub fn onUpdate(_: *@This(), _: core.Input, _: std.Io.Duration) !interface.Request {
            return .none;
        }
    };
    const api = Library(Sounding, test_fingerprint, &.{}).entry();
    try std.testing.expect(api.audio);
    const memory = try api.allocate(std.testing.allocator);
    defer api.free(std.testing.allocator, memory);
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    var empty: u8 = 0;
    var lent: Lent = .{ .allocator = std.testing.allocator, .assets = .{ .ctx = &empty, .vtab = undefined }, .environ = &environ, .args = &.{}, .device = null, .audio = null, .clipboard = null, .gamepads = null, .canvases = &.{}, .start_scene = null };
    try std.testing.expectEqualStrings("MissingAudio", std.mem.span(api.start(memory.ptr, &lent).?));

    // Only its root is read: the game is handed the view, not a mixer of its own.
    const game_bus = core.Audio.Bus.Handle.next();
    lent.audio = .{ .ctx = &empty, .vtab = undefined, .root = game_bus };
    try std.testing.expectEqual(null, api.start(memory.ptr, &lent));
    defer api.stop(memory.ptr);
    const state: *Library(Sounding, test_fingerprint, &.{}).Instance = @ptrCast(@alignCast(memory.ptr));
    try std.testing.expect(state.hosted.app.root.eql(game_bus));
}

test "a game declaring a start scene starts on the one its host lends, and not without one" {
    const Starting = struct {
        pub const declaration: interface.Declaration = .{ .canvases = &.{}, .gpu = false, .audio = false, .time_step = interface.hertz(60), .on_close = .quit, .reload_assets = false, .start_scene = true };
        started_on: asset.SceneHandle,
        pub fn onInit(self: *@This(), _: interface.Context(declaration), start_scene: asset.SceneHandle) !void {
            self.* = .{ .started_on = start_scene };
        }
        pub fn onDeinit(_: *@This()) void {}
        pub fn onUpdate(_: *@This(), _: core.Input, _: std.Io.Duration) !interface.Request {
            return .none;
        }
    };
    const api = Library(Starting, test_fingerprint, &.{}).entry();
    try std.testing.expect(api.start_scene);
    const memory = try api.allocate(std.testing.allocator);
    defer api.free(std.testing.allocator, memory);
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    var empty: u8 = 0;
    var lent: Lent = .{ .allocator = std.testing.allocator, .assets = .{ .ctx = &empty, .vtab = undefined }, .environ = &environ, .args = &.{}, .device = null, .audio = null, .clipboard = null, .gamepads = null, .canvases = &.{}, .start_scene = null };
    try std.testing.expectEqualStrings("MissingStartScene", std.mem.span(api.start(memory.ptr, &lent).?));

    const level: asset.SceneHandle = .fromInt(0x00000000_0000_4000_8000_00000000001e);
    lent.start_scene = level;
    try std.testing.expectEqual(null, api.start(memory.ptr, &lent));
    defer api.stop(memory.ptr);
    const state: *Library(Starting, test_fingerprint, &.{}).Instance = @ptrCast(@alignCast(memory.ptr));
    try std.testing.expect(state.hosted.app.started_on.eql(level));
}

/// Two builds of one game, as a reload sees them: the same state, different code.
const Before = struct {
    pub const declaration: interface.Declaration = .{ .canvases = &.{}, .gpu = false, .audio = false, .time_step = interface.hertz(60), .on_close = .quit, .reload_assets = false, .start_scene = false };
    count: u32 = 0,
    reloads: u32 = 0,
    pub fn onInit(self: *@This(), _: interface.Context(declaration)) !void {
        self.* = .{};
    }
    pub fn onDeinit(_: *@This()) void {}
    pub fn onUpdate(self: *@This(), _: core.Input, _: std.Io.Duration) !interface.Request {
        self.count += 1;
        return .none;
    }
};
const After = struct {
    pub const declaration = Before.declaration;
    count: u32 = 0,
    reloads: u32 = 0,
    pub fn onInit(self: *@This(), _: interface.Context(declaration)) !void {
        self.* = .{};
    }
    pub fn onDeinit(_: *@This()) void {}
    pub fn onUpdate(self: *@This(), _: core.Input, _: std.Io.Duration) !interface.Request {
        self.count += 10;
        return .none;
    }
    pub fn onReload(self: *@This()) !void {
        self.reloads += 1;
    }
};
const Grown = struct {
    pub const declaration = Before.declaration;
    count: u32 = 0,
    reloads: u32 = 0,
    lives: u32 = 3,
    pub fn onInit(self: *@This(), _: interface.Context(declaration)) !void {
        self.* = .{};
    }
    pub fn onDeinit(_: *@This()) void {}
    pub fn onUpdate(_: *@This(), _: core.Input, _: std.Io.Duration) !interface.Request {
        return .none;
    }
};

test "a game's state goes on under rebuilt code of the same layout, which reloads it" {
    const before = Library(Before, test_fingerprint, &.{}).entry();
    const after = Library(After, test_fingerprint, &.{}).entry();
    try std.testing.expectEqual(before.state_layout, after.state_layout);
    try std.testing.expect(before.state_layout != Library(Grown, test_fingerprint, &.{}).entry().state_layout);

    const memory = try before.allocate(std.testing.allocator);
    defer before.free(std.testing.allocator, memory);
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    var empty: u8 = 0;
    const lent: Lent = .{ .allocator = std.testing.allocator, .assets = .{ .ctx = &empty, .vtab = undefined }, .environ = &environ, .args = &.{}, .device = null, .audio = null, .clipboard = null, .gamepads = null, .canvases = &.{}, .start_scene = null };
    try std.testing.expectEqual(null, before.start(memory.ptr, &lent));
    var request: interface.Request = .none;
    _ = before.tick(memory.ptr, before.time_step, &request);
    _ = before.tick(memory.ptr, before.time_step, &request);
    // The swap: the same memory, the rebuilt code, told once.
    try std.testing.expectEqual(null, after.reload(memory.ptr));
    _ = after.tick(memory.ptr, after.time_step, &request);
    after.stop(memory.ptr);
    const state: *Library(After, test_fingerprint, &.{}).Instance = @ptrCast(@alignCast(memory.ptr));
    try std.testing.expectEqual(@as(u32, 12), state.hosted.app.count);
    try std.testing.expectEqual(@as(u32, 1), state.hosted.app.reloads);
}
