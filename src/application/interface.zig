const std = @import("std");
const builtin = @import("builtin");

const core = @import("core");
const config = @import("config");

const WindowSystem = core.WindowSystem;
const Gpu = core.Gpu;
const Assets = core.Assets;
const paths = @import("paths.zig");

/// What a program declares to the runtime — `app_desc` in its root: the app it runs, the platform it
/// runs it on (a window system, a GPU backend and its tuning), and what each canvas the app declared
/// becomes there — a window of that title and size.
///
/// **The windows are the program's, not the app's.** A title and a size are facts about one way of
/// running the app: the editor shows the same game's canvas as a panel it sizes itself, and a test
/// would give it a readable target with no title at all. They were declared on the app, and the
/// editor read a game's window size as its panel's first size; now it chooses its own.
///
/// **A plain type, not one made from the app.** It was `Desc(App)`, its `windows` a struct of one field
/// per declared canvas, so a missing window was Zig's own "missing struct field". That made the type
/// depend on the app, and the runtime, unable to name it, took `anytype` and checked by hand. Now the
/// app is a field and `windows` a list keyed by canvas name, which `validateDesc` checks against the
/// declaration with a sentence per mistake. Usable only at compile time, as `Declaration` is.
pub const Desc = struct {
    /// The app this program runs.
    app: type,
    platform: config.Config,
    /// One per canvas the app declared. A canvas without one, one for no canvas, or a canvas given two
    /// is a compile error (`validateDesc`).
    windows: []const Window,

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
pub const Request = enum {
    none,
    /// The app is finished: Escape, a quit menu, the last level won, a confirmed close.
    quit,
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
/// each host provides it its own way.
///
/// **Every field is written out; none has a default.** A default is a decision nobody reading the app
/// can see — `needs`, which this replaced, ran every app on the GPU at 60 Hz, quitting on close, unless
/// it said otherwise.
pub const Declaration = struct {
    /// The places the app draws, by name: `&.{.main}`, or `&.{ .main, .map }`. The name is the
    /// handle — `ctx.canvas(.main)` — and a name not listed here is a compile error. Empty for an app
    /// that draws nothing.
    canvases: []const @EnumLiteral(),
    /// Whether the app is handed the device (`Context.gpu`). An app drawing anything is; a headless one
    /// says `false`, and needs no GPU of the program's platform.
    gpu: bool,
    /// How long one `onUpdate` step is. The app's: its physics is tuned to its step. Write it as
    /// `application.hertz(60)`.
    time_step: std.Io.Duration,
    on_close: OnClose,
    /// Whether its host reads assets again when a build changes them, while it runs
    /// (`Assets.revision`). An app saying `true` builds again whatever it made from an asset — quads
    /// from an atlas, a parsed prefab — when the revision moves; one that builds them once at load
    /// says `false`, or it would draw destroyed textures.
    reload_assets: bool,
};

/// A step `rate` times a second, from nanoseconds: `fromSeconds(1 / 60)` is `0`, both operands being
/// comptime integers.
pub fn hertz(comptime rate: u32) std.Io.Duration {
    return .fromNanoseconds(@divTrunc(std.time.ns_per_s, rate));
}

/// `App`'s declaration. A sentence rather than Zig's own error when it has none: every type here is
/// made from it, so a missing one would otherwise fail inside the first of them.
pub fn declarationOf(comptime App: type) Declaration {
    if (!@hasDecl(App, "declaration")) @compileError("application: " ++ @typeName(App) ++ " must declare `pub const declaration: application.Declaration` — its canvases, whether it takes the GPU, its step, and what closing means");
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

/// What an app is handed in `onInit`: memory, I/O, the assets, and what it declared — the device, the
/// clipboard, its canvases. A plain struct any host fills — the runtime for the app it runs, the editor
/// for the game it plays — so nothing in it is the runtime's own type.
///
/// **One shape for every app; the declaration only decides which calls compile.** `ctx.gpu()` in an
/// app declaring `.gpu = false` is a compile error at that call, naming the declaration to change, and
/// so are `ctx.clipboard()` with no canvas and `ctx.canvas(.map)` with no `.map`. It was a type
/// generated per app, the device and the clipboard fields turning `void` when not declared — the type
/// changing shape under the app. A single opaque context could not do this: a call through a vtable
/// cannot tell which app it is in, and a `@compileError` behind a vtable entry fires when the table is
/// built, called or not.
///
/// **Generic over the declaration, not the app**, since that is all it checks: two apps declaring the
/// same things are handed the same type, and a test needs a declaration, not a fake app. Never over
/// the platform's `Config` either — a context that changed with the config made the same game a
/// different type under two configs (the reason `Game(config)` was undone).
pub fn Context(comptime declaration: Declaration) type {
    const Name = CanvasName(declaration);
    const has_canvases = declaration.canvases.len > 0;
    return struct {
        const Self = @This();

        allocator: std.mem.Allocator,
        io: std.Io,
        assets: Assets,
        /// For `userConfigDir`: the runtime reads the environment, an app asks for what it needs of it.
        environ: *const std.process.Environ.Map,
        /// What the host provides of what was declared, read through `gpu`, `clipboard` and `canvas`.
        /// The device when the app declared it.
        device: ?Gpu.Context,
        /// The system clipboard, which there is only where there is a window.
        system_clipboard: ?WindowSystem.Clipboard,
        /// Each declared canvas, as its host provides it.
        canvases: std.enums.EnumArray(Name, WindowSystem.Canvas),

        /// A context of what a host provides, checked against the declaration: a device where the app
        /// declared one, and a clipboard where it declared a canvas. How every host builds one, so a
        /// host that forgot either fails here, at the host, rather than in the app at its first
        /// `ctx.gpu()` — a panic inside an app for its host's mistake.
        pub fn init(provided: Self) Self {
            if (comptime declaration.gpu) std.debug.assert(provided.device != null);
            if (comptime has_canvases) std.debug.assert(provided.system_clipboard != null);
            return provided;
        }

        /// The device. A compile error in an app declaring `.gpu = false`.
        pub fn gpu(self: Self) Gpu.Context {
            if (comptime !declaration.gpu) @compileError("application: this app declares `.gpu = false`, so it is handed no device; declare `.gpu = true` to use one");
            return self.device.?;
        }

        /// The system clipboard. A compile error in an app declaring no canvas, since there is a clipboard
        /// only where there is a window.
        pub fn clipboard(self: Self) WindowSystem.Clipboard {
            if (comptime !has_canvases) @compileError("application: this app declares no canvas, so it has no clipboard; a clipboard comes with a window");
            return self.system_clipboard.?;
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

        /// Where this app keeps a user's settings — Application Support on macOS, `%APPDATA%` on
        /// Windows, `$XDG_CONFIG_HOME` or `~/.config` elsewhere — as `<that>/<app>`. Caller owns it.
        pub fn userConfigDir(self: Self, allocator: std.mem.Allocator, app: []const u8) ![]u8 {
            return paths.userConfigDir(allocator, builtin.os.tag, self.environ, app);
        }
    };
}

/// Two canvases that only carry ids: `findCanvas` reads nothing else.
const two_canvases: Declaration = .{
    .canvases = &.{ .main, .map },
    .gpu = false,
    .time_step = hertz(60),
    .on_close = .quit,
    .reload_assets = false,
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
