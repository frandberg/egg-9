//! A game as a dynamic library its host loads — the editor, playing a game it can reload as its code
//! changes — and what crosses between the two binaries: `GameApi`.
//!
//! **The library's one export is `egg9_game`** (`exportGame`), returning the game's `GameApi`. Its root
//! is the build's (`build/project/project.zig`, `game-library`), and names the game:
//!
//! ```zig
//! pub const std_options = application.library.std_options;
//! comptime { application.library.exportGame(@import("game").Game); }
//! ```
//!
//! **The comptime contract stays inside the library.** A game is generic over its declaration —
//! `Context(Game.declaration)`, `Hosted(Game)` — which a host loading any game cannot name. So what
//! crosses is plain: the declaration's facts at run time (canvas names, the device, the step), the
//! game's size, and calls taking an opaque pointer to it. The library builds the context from what the
//! host lends (`Lent`), its canvases found by name.
//!
//! **What is trusted, and what is not.** Both binaries are built by one compiler, for one target and
//! mode, from one engine — the fingerprint says so (`build/CLAUDE.md`) — so Zig's own layouts and calling
//! convention are the same on both sides, and `GameApi` and everything it passes are plain Zig. Three
//! things are each binary's own regardless, and are dealt with here:
//! - **error values**: an error the library returns goes back as its name; one the host's interfaces
//!   return is translated by name in the library (`core.boundary`, `Host.error_name`);
//! - **logging**: a library's `logFn` is its own, so its root forwards to the host's (`std_options`);
//! - **`std.Io`**: its vtable returns errors of its own, so the game's is made in the library, never the
//!   host's lent. The allocator is the host's: it returns no errors.

const std = @import("std");
const core = @import("core");
const interface = @import("interface.zig");
const Hosted = @import("hosted.zig").Hosted;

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
    time_step: std.Io.Duration,
    on_close: interface.OnClose,
    reload_assets: bool,
    /// What the host allocates for the game, before `start`.
    size: usize,
    alignment: std.mem.Alignment,
    /// Once, when the host loads the library, before anything else.
    install: *const fn (host: *const Host) void,
    start: *const fn (game: *anyopaque, lent: *const Lent) ?[*:0]const u8,
    stop: *const fn (game: *anyopaque) void,
    feed: *const fn (game: *anyopaque, event: core.WindowSystem.Event) ?[*:0]const u8,
    /// One step; what the game asked of its host in `request`.
    tick: *const fn (game: *anyopaque, time_step: std.Io.Duration, request: *interface.Request) ?[*:0]const u8,
    idle: *const fn (game: *anyopaque) void,
    render: *const fn (game: *anyopaque, frame: core.rendering.Frame) ?[*:0]const u8,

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
    device: ?core.Gpu.Context,
    clipboard: ?core.WindowSystem.Clipboard,
    canvases: []const NamedCanvas,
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
    sink(level, if (scope == .default) "game" else @tagName(scope), writer.buffered());
}

/// Export `Game` from the library being built, as `egg9_game`. Called once, in the library's root.
pub fn exportGame(comptime Game: type) void {
    @export(&Library(Game).entry, .{ .name = entry_symbol });
}

/// `Game` behind a `GameApi`.
pub fn Library(comptime Game: type) type {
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
            .time_step = declaration.time_step,
            .on_close = declaration.on_close,
            .reload_assets = declaration.reload_assets,
            .size = @sizeOf(Instance),
            .alignment = .of(Instance),
            .install = &install,
            .start = &start,
            .stop = &stop,
            .feed = &feed,
            .tick = &tick,
            .idle = &idle,
            .render = &render,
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
            if (names.len > 0 and lent.clipboard == null) return "MissingClipboard";
            instance.threaded = .init(lent.allocator, .{});
            instance.hosted.start(.init(.{
                .allocator = lent.allocator,
                .io = instance.threaded.io(),
                .assets = lent.assets,
                .environ = lent.environ,
                .device = lent.device,
                .system_clipboard = lent.clipboard,
                .canvases = canvases,
            })) catch |err| {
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

        fn render(game: *anyopaque, frame: core.rendering.Frame) ?[*:0]const u8 {
            from(game).hosted.render(frame) catch |err| return @errorName(err);
            return null;
        }
    };
}

fn findCanvas(lent: []const NamedCanvas, name: []const u8) ?core.WindowSystem.Canvas {
    for (lent) |named| if (std.mem.eql(u8, named.name, name)) return named.canvas;
    return null;
}

/// What built this binary — the compiler, the target, the mode and the engine's sources, hashed by the
/// build (`src/tools/fingerprint`) — which a host compares with a library's `GameApi.fingerprint`.
pub const fingerprint: []const u8 = @import("fingerprint").fingerprint;

/// A fake game counting its updates and failing on request — the subject is what crosses, so faking
/// the game is fine; nothing here needs a device.
const Counter = struct {
    pub const declaration: interface.Declaration = .{ .canvases = &.{}, .gpu = false, .time_step = interface.hertz(60), .on_close = .quit, .reload_assets = false };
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

test "a game behind its api: started in the host's memory, stepped, its requests and errors carried back" {
    const api = Library(Counter).entry();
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
        .device = null,
        .clipboard = null,
        .canvases = &.{},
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

test "a game whose host lends no canvas it declared does not start, and says which is missing" {
    const Drawing = struct {
        pub const declaration: interface.Declaration = .{ .canvases = &.{.main}, .gpu = false, .time_step = interface.hertz(60), .on_close = .quit, .reload_assets = false };
        pub fn onInit(_: *@This(), _: interface.Context(declaration)) !void {}
        pub fn onDeinit(_: *@This()) void {}
        pub fn onUpdate(_: *@This(), _: core.Input, _: std.Io.Duration) !interface.Request {
            return .none;
        }
    };
    const api = Library(Drawing).entry();
    try std.testing.expectEqualStrings("main", api.canvases[0]);
    const memory = try api.allocate(std.testing.allocator);
    defer api.free(std.testing.allocator, memory);
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    var empty: u8 = 0;
    const lent: Lent = .{ .allocator = std.testing.allocator, .assets = .{ .ctx = &empty, .vtab = undefined }, .environ = &environ, .device = null, .clipboard = null, .canvases = &.{} };
    try std.testing.expectEqualStrings("MissingCanvas", std.mem.span(api.start(memory.ptr, &lent).?));
}
