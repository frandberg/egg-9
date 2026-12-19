const std = @import("std");

const core = @import("core");
const config = @import("config");
const asset = @import("asset");

const WindowSystem = core.WindowSystem;
const Gpu = core.Gpu;
const Audio = core.Audio;
const Assets = core.Assets;
const paths = @import("paths.zig");

/// What a program declares to the runtime, as `pub const app_desc: application.Desc` in its root
/// module: the app it runs, the platform it runs it on (a window system, a GPU backend and its tuning),
/// the window each canvas the app declared becomes there, and the scene it starts on.
///
/// ```zig
/// pub const app_desc: application.Desc = .{
///     .app = Game,
///     .platform = .{
///         .window_system = .{},
///         .gpu = .{ .rendering = true, .presentation = true },
///     },
///     .windows = &.{
///         .{ .canvas = .main, .spec = .{ .title = "Platformer", .size = .{ .width = 960, .height = 540 } } },
///     },
///     .start_scene = asset_names.level,
/// };
/// ```
///
/// **A window's title and size, and the scene the app starts on, are the program's, not the app's**:
/// another host provides them its own way. `validateDesc` checks `windows` and `start_scene` against
/// the app's declaration, with a sentence per mistake. Usable only at compile time, as `Declaration`
/// is.
pub const Desc = struct {
    /// The app this program runs.
    app: type,
    platform: config.Config,
    /// One per canvas the app declared. A canvas without one, one for no canvas, or a canvas given two
    /// is a compile error (`validateDesc`).
    windows: []const Window,
    /// The scene the app's `onInit` is handed, for an app declaring `start_scene`; `null` for one that
    /// does not. Either the other way is a compile error (`validateDesc`).
    start_scene: ?asset.SceneHandle,

    /// What the canvas named `canvas` becomes under the runtime.
    pub const Window = struct {
        canvas: @EnumLiteral(),
        spec: WindowSystem.WindowSpec,
    };

    /// The window for the canvas named `canvas`. After `validateDesc` there is exactly one.
    pub fn findWindow(comptime desc: Desc, comptime canvas: []const u8) WindowSystem.WindowSpec {
        for (desc.windows) |window| {
            if (std.mem.eql(u8, @tagName(window.canvas), canvas)) return window.spec;
        }
        @compileError("application: the program gives the canvas ." ++ canvas ++ " no window");
    }
};

/// What `onUpdate` asks of whoever runs the app. The app asks; its host decides what it means — the
/// runtime ends the program, the editor stops playing.
pub const Request = union(enum) {
    none,
    /// The app is finished: Escape, a quit menu, the last level won, a confirmed close.
    quit,
    /// Write the next frame presented on the app's first declared canvas to a PNG: what a script
    /// driving the app, or an agent that cannot see its window, reviews.
    capture: Capture,

    /// A frame to be written as a PNG, `.{ .capture = .{ .path = "shots/menu.png" } }`.
    ///
    /// The frame is the next one its host presents on the app's **first declared canvas** — choosing
    /// among several canvases is not supported — read at that canvas's size in pixels, written as 8-bit
    /// sRGB RGBA, top row first, whole or not at all. A capture its host cannot make — a path it cannot
    /// write, memory it does not have — is logged as a warning, and the app runs on. An app that asks
    /// for several before a frame is presented has that one frame written to each path. A host
    /// presenting nothing — a window off screen — captures nothing until it presents again.
    pub const Capture = struct {
        /// Where the PNG is written: absolute, or relative to the program's working directory; a
        /// file there is replaced. The host copies it when `onUpdate` returns, so it need stay valid
        /// only until the host next calls the app — a buffer in the app's own state will do.
        path: []const u8,
    };
};

/// What closing a canvas's window means.
pub const OnClose = enum {
    /// The program ends.
    quit,
    /// The app hears `window_quit` through `onEvent` and decides — asking about unsaved work, say —
    /// returning `.quit` from `onUpdate` once it agrees. An app asking needs an `onEvent`.
    ask,
};

/// What an app declares about itself, as `pub const declaration: application.Declaration` on its
/// type, so every host reads it — the runtime and the editor alike. The app never creates any of it:
/// each host provides it its own way. Every field is written out; none has a default.
pub const Declaration = struct {
    /// The places the app draws, by name: `&.{.main}`, or `&.{ .main, .map }`. The name is the
    /// handle — `ctx.canvas(.main)` — and a name not listed here is a compile error. Empty for an app
    /// that draws nothing.
    canvases: []const @EnumLiteral(),
    /// Whether the app is handed the device (`Context.gpu`). An app drawing anything is; a headless one
    /// says `false`, and needs no GPU of the program's platform.
    gpu: bool,
    /// Whether the app is handed audio (`Context.audio`): a view of its host's mixer, to play sounds
    /// in. An app making no sound says `false`, and its host opens no output for it.
    audio: bool,
    /// How long one `onUpdate` step is, and the `time_step` each one is handed; the runtime runs one
    /// step per `time_step`. Write it as `application.hertz(60)`.
    time_step: std.Io.Duration,
    on_close: OnClose,
    /// Whether its host reads assets again when a build changes them, while it runs — the runtime
    /// looks about once a second. A reload moves `Assets.revision`, and what an accessor handed out
    /// before it may be gone. An app saying `true` builds again whatever it made from an asset — quads
    /// from an atlas, a parsed prefab — when the revision moves; one that builds them once at load
    /// says `false`, or it would draw destroyed textures.
    reload_assets: bool,
    /// Whether its host names the scene it starts on. An app saying `true` is handed it in `onInit`, as
    /// a third parameter, `start_scene: asset.SceneHandle` (`StartScene`) — under the runtime its
    /// program's `Desc.start_scene` — and loads it as it loads any scene. One saying `false` starts on
    /// nothing its host chooses.
    start_scene: bool,
};

/// The type of the scene an app declaring `declaration` starts on, `onInit`'s third parameter:
/// `asset.SceneHandle` when it declares `start_scene`, else `void`, and `onInit` has no third.
pub fn StartScene(comptime declaration: Declaration) type {
    return if (declaration.start_scene) asset.SceneHandle else void;
}

/// A step `rate` times a second, from nanoseconds: `fromSeconds(1 / 60)` is `0`, both operands being
/// comptime integers.
pub fn hertz(comptime rate: u32) std.Io.Duration {
    return .fromNanoseconds(@divTrunc(std.time.ns_per_s, rate));
}

/// `App`'s declaration. A sentence rather than Zig's own error when it has none: every type here is
/// made from it, so a missing one would otherwise fail inside the first of them.
pub fn declarationOf(comptime App: type) Declaration {
    if (!@hasDecl(App, "declaration")) @compileError("application: " ++ @typeName(App) ++ " must declare `pub const declaration: application.Declaration` — its canvases, whether it takes the GPU and audio, its step, what closing means, whether it reloads assets and whether it starts on a scene");
    return App.declaration;
}

/// The names of a declaration's canvases, as an enum the engine makes from them: what a context, a
/// host's tables and a program's `windows` are keyed by, and what a `switch` over canvases is
/// exhaustive over.
pub fn CanvasName(comptime declaration: Declaration) type {
    const canvases = declaration.canvases;
    // `@Enum` refuses an empty exhaustive enum; `enum {}` is the same thing spelled the one way it allows.
    if (canvases.len == 0) return enum {};
    var names: [canvases.len][]const u8 = undefined;
    var values: [canvases.len]u8 = undefined;
    inline for (canvases, 0..) |canvas, i| {
        names[i] = @tagName(canvas);
        values[i] = i;
    }
    return @Enum(u8, .exhaustive, &names, &values);
}

/// What an app is handed in `onInit`: memory, I/O, the assets, and what it declared — the device,
/// audio, the clipboard, the gamepads, its canvases. A plain struct any host fills — the runtime for the app it runs, the editor
/// for the game it plays.
///
/// **The declaration decides which calls compile.** `ctx.gpu()` in an app declaring `.gpu = false` is
/// a compile error at that call, naming the declaration to change, and so are `ctx.audio()` in one
/// declaring `.audio = false`, `ctx.clipboard()` with no canvas and `ctx.canvas(.map)` with no `.map`. The type depends on the declaration alone — two
/// apps declaring the same things are handed the same type — and never on the platform.
pub fn Context(comptime declaration: Declaration) type {
    const Name = CanvasName(declaration);
    const has_canvases = declaration.canvases.len > 0;
    return struct {
        const Self = @This();

        allocator: std.mem.Allocator,
        io: std.Io,
        assets: Assets,
        /// The process environment, which `userConfigDir` reads.
        environ: *const std.process.Environ.Map,
        /// The command line the program was started with, after the executable's own name: what its
        /// host was started with. Empty where there was none.
        args: []const [:0]const u8,
        /// What the host provides of what was declared, read through `gpu`, `audio`, `clipboard` and
        /// `canvas`. The device when the app declared it.
        device: ?Gpu.Context,
        /// A view of the host's mixer when the app declared audio: rooted at a bus the host keeps,
        /// whatever the app makes and plays under it.
        mixer: ?Audio,
        /// The clipboard, which there is only where there is a canvas: the system's where the host runs on
        /// a window system, the host's own where it runs on none (a run with no window).
        system_clipboard: ?WindowSystem.Clipboard,
        /// The gamepads' motors, which there are only where there is a canvas: the window system's
        /// where the host runs on one, none where it runs on none.
        system_gamepads: ?WindowSystem.Gamepads,
        /// Each declared canvas, as its host provides it.
        canvases: std.enums.EnumArray(Name, WindowSystem.Canvas),

        /// A context of what a host provides, checked against the declaration: a device where the app
        /// declared one, a mixer where it declared audio, and a clipboard where it declared a canvas. How every host builds one, so a
        /// host that forgot either fails here, at the host, rather than in the app at its first
        /// `ctx.gpu()`.
        pub fn init(provided: Self) Self {
            if (comptime declaration.gpu) std.debug.assert(provided.device != null);
            if (comptime declaration.audio) std.debug.assert(provided.mixer != null);
            if (comptime has_canvases) std.debug.assert(provided.system_clipboard != null and provided.system_gamepads != null);
            return provided;
        }

        /// The device. A compile error in an app declaring `.gpu = false`.
        pub fn gpu(self: Self) Gpu.Context {
            if (comptime !declaration.gpu) @compileError("application: this app declares `.gpu = false`, so it is handed no device; declare `.gpu = true` to use one");
            return self.device.?;
        }

        /// Audio: sounds, voices, buses and the listener, as a view of the host's mixer rooted at a bus
        /// the host keeps (`Audio.master`). A compile error in an app declaring `.audio = false`.
        pub fn audio(self: Self) Audio {
            if (comptime !declaration.audio) @compileError("application: this app declares `.audio = false`, so it is handed no audio; declare `.audio = true` to play sounds");
            return self.mixer.?;
        }

        /// The clipboard: the system's, or the host's own where it has no window system. A compile error
        /// in an app declaring no canvas, since there is a clipboard only where there is a canvas.
        pub fn clipboard(self: Self) WindowSystem.Clipboard {
            if (comptime !has_canvases) @compileError("application: this app declares no canvas, so it has no clipboard; a clipboard comes with a canvas");
            return self.system_clipboard.?;
        }

        /// The gamepads' motors: the system's, or none where the host has no window system — every pad
        /// missing, as no pad is ever connected there. A compile error in an app declaring no canvas, since
        /// pads are heard only where there is a canvas. Reading a pad is `Input`'s.
        pub fn gamepads(self: Self) WindowSystem.Gamepads {
            if (comptime !has_canvases) @compileError("application: this app declares no canvas, so it has no gamepads; gamepads come with a canvas");
            return self.system_gamepads.?;
        }

        /// The canvas the app declared as `name` — `ctx.canvas(.main)`; a name it did not declare is a
        /// compile error. The name is the handle, and the canvas a plain value an app may keep. A
        /// literal, so the error is a sentence; a name chosen at run time — from `findCanvas` — picks its
        /// canvas through `switch`, one literal per branch.
        pub fn canvas(self: Self, comptime name: @EnumLiteral()) WindowSystem.Canvas {
            if (comptime !@hasField(Name, @tagName(name))) @compileError("application: this app declares no canvas ." ++ @tagName(name) ++ "; add it to `.canvases` in its declaration");
            return self.canvases.get(@field(Name, @tagName(name)));
        }

        /// Which declared canvas `event` is about, or `null` for one about none of them — `window_quit`,
        /// which names no window.
        pub fn findCanvas(self: Self, event: WindowSystem.Event) ?Name {
            const window = event.window() orelse return null;
            for (std.enums.values(Name)) |name| {
                if (self.canvases.get(name).id.eql(window)) return name;
            }
            return null;
        }

        /// Where this app keeps a user's settings — Application Support — as `<that>/<app>`. The
        /// directory is not created. Caller owns the path. `error.HomeNotFound` when `HOME` is unset.
        pub fn userConfigDir(self: Self, allocator: std.mem.Allocator, app: []const u8) paths.UserConfigDirError![]u8 {
            return paths.userConfigDir(allocator, self.environ, app);
        }
    };
}

/// Two canvases that only carry ids: `findCanvas` reads nothing else.
const two_canvases: Declaration = .{
    .canvases = &.{ .main, .map },
    .gpu = false,
    .audio = false,
    .time_step = hertz(60),
    .on_close = .quit,
    .reload_assets = false,
    .start_scene = false,
};

fn testCanvas(id: u32) WindowSystem.Canvas {
    return .{ .id = .{ .value = id }, .ctx = undefined, .vtab = undefined };
}

test "an event is mapped to the canvas it is about, and window_quit to none" {
    var ctx: Context(two_canvases) = undefined;
    ctx.canvases = .init(.{ .main = testCanvas(10), .map = testCanvas(11) });
    const pressed = core.Input.KeyAction.press;
    const on = struct {
        fn key(window: u32) WindowSystem.Event {
            return .{ .key = .{ .window = .{ .value = window }, .key = .a, .action = pressed, .mods = .{} } };
        }
    };
    const Name = CanvasName(two_canvases);
    try std.testing.expectEqual(@as(?Name, .map), ctx.findCanvas(on.key(11)));
    try std.testing.expectEqual(@as(?Name, .main), ctx.findCanvas(on.key(10)));
    try std.testing.expectEqual(@as(?Name, null), ctx.findCanvas(on.key(12)));
    try std.testing.expectEqual(@as(?Name, null), ctx.findCanvas(.window_quit));
}

test "a step in hertz is never the zero that seconds would be" {
    try std.testing.expectEqual(@as(i96, 16_666_666), hertz(60).toNanoseconds());
}
