const std = @import("std");
const builtin = @import("builtin");

const core = @import("core");
const config = @import("config");

const WindowSystem = core.WindowSystem;
const Gpu = core.Gpu;
const Assets = core.Assets;
const paths = @import("paths.zig");

pub const Config = config.Config;

/// What a program declares to the runtime — `app_desc` in its root: the app it runs, and the platform
/// it runs it on (a window system, a GPU backend and its tuning). What the app *needs* is not here: it
/// is declared on the app's own type (`Needs`), so every host can read it, not only the runtime.
pub const Desc = struct {
    application: type,
    config: Config,
};

/// What `onUpdate` asks of whoever runs the app. The app asks; its host decides what it means — the
/// runtime ends the program, the editor stops playing.
pub const Request = enum {
    none,
    /// The app is finished: Escape, a quit menu, the last level won, a confirmed close.
    quit,
};

/// What closing an output's window means.
pub const OnClose = enum {
    /// The program ends.
    quit,
    /// The app hears `window_quit` through `onEvent` and decides — asking about unsaved work, say —
    /// returning `.quit` from `onUpdate` once it agrees. An app asking needs an `onEvent`.
    ask,
};

/// The names an app gives its outputs: its `Output` enum, or none at all for an app without one.
pub fn OutputName(comptime App: type) type {
    return if (@hasDecl(App, "Output")) App.Output else enum {};
}

/// Whether `App` declares any output — and so a window, a surface and a clipboard to be handed.
pub fn hasOutputs(comptime App: type) bool {
    return @typeInfo(OutputName(App)).@"enum".field_names.len > 0;
}

/// What an app needs of whoever runs it, declared on its type as `pub const needs: Needs(@This())`.
/// The app never creates any of it: each host provides it its own way — the runtime as windows with
/// surfaces, the editor as panels of its UI.
pub fn Needs(comptime App: type) type {
    return struct {
        /// One per tag of the app's `Output` enum, each a hint for whoever provides it: the runtime
        /// makes a window of that size and title, a host showing it in its own UI may not. A tag
        /// without one, or one without a tag, is a compile error.
        outputs: std.enums.EnumFieldStruct(OutputName(App), WindowSystem.WindowSpec, null),
        /// Whether the app is handed the device (`Context.gpu`). An app drawing anything is; a headless
        /// one says `false`, and needs no GPU of the program's platform.
        gpu: bool = true,
        /// How long one `onUpdate` step is. The app's: a game's physics is tuned to its step. Built from
        /// nanoseconds — `fromSeconds(1 / 60)` is `0`, both operands being comptime integers.
        time_step: std.Io.Duration = .fromNanoseconds(@divTrunc(std.time.ns_per_s, 60)),
        on_close: OnClose = .quit,
    };
}

/// `App`'s declared needs, or the defaults for an app declaring none — which then has no outputs.
pub fn needsOf(comptime App: type) Needs(App) {
    if (@hasDecl(App, "needs")) return App.needs;
    if (hasOutputs(App)) @compileError(@typeName(App) ++ " declares outputs, so it must declare `pub const needs: application.Needs(@This())` with a window spec for each");
    return .{ .outputs = .{} };
}

/// What an app is handed in `onInit`: memory, I/O, the device, the assets, and what it declared. A
/// plain struct any host fills — the runtime for the app it runs, the editor for the game it plays —
/// so nothing in it is the runtime's own type.
///
/// **Generic over the app's own declarations, never the platform's `Config`.** The same app is one
/// type under every host; a context that changed with the config would make it a different type
/// under two configs differing in anything (the reason `Game(config)` was undone).
pub fn Context(comptime App: type) type {
    const Name = OutputName(App);
    const needs = needsOf(App);
    return struct {
        const Self = @This();

        allocator: std.mem.Allocator,
        io: std.Io,
        gpu: if (needs.gpu) Gpu.Context else void,
        assets: Assets,
        /// The system clipboard — there is one only where there is a window, so only for an app with
        /// outputs.
        clipboard: if (hasOutputs(App)) WindowSystem.Clipboard else void,
        /// Each declared output, as its host provides it. Read through `output`.
        outputs: std.enums.EnumArray(Name, WindowSystem.Output),
        /// For `userConfigDir`: the runtime reads the environment, an app asks for what it needs of it.
        environ: *const std.process.Environ.Map,

        /// The output the app declared as `name`. The tag is the handle: there is nothing to store and
        /// nothing to look up that can fail.
        pub fn output(self: Self, name: Name) WindowSystem.Output {
            return self.outputs.get(name);
        }

        /// Which declared output `event` is about, or `null` for one about none of them — `window_quit`,
        /// which names no window.
        pub fn outputOf(self: Self, event: WindowSystem.Event) ?Name {
            const window = event.window() orelse return null;
            for (std.enums.values(Name)) |name| {
                if (self.outputs.get(name).id.eql(window)) return name;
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

/// Two outputs that only carry ids: `outputOf` reads nothing else.
const TestApp = struct {
    pub const Output = enum { main, map };
    pub const needs: Needs(@This()) = .{ .outputs = .{
        .main = .{ .size = .{ .width = 1, .height = 1 }, .title = "main" },
        .map = .{ .size = .{ .width = 1, .height = 1 }, .title = "map" },
    } };
};

fn testOutput(id: u32) WindowSystem.Output {
    return .{ .id = .{ .value = id }, .ctx = undefined, .vtab = undefined };
}

test "an event is mapped to the output it is about, and window_quit to none" {
    var ctx: Context(TestApp) = undefined;
    ctx.outputs = .init(.{ .main = testOutput(10), .map = testOutput(11) });
    const pressed = core.Input.KeyAction.press;
    const on = struct {
        fn key(window: u32) WindowSystem.Event {
            return .{ .key = .{ .window = .{ .value = window }, .key = .a, .action = pressed, .mods = .{} } };
        }
    };
    try std.testing.expectEqual(@as(?TestApp.Output, .map), ctx.outputOf(on.key(11)));
    try std.testing.expectEqual(@as(?TestApp.Output, .main), ctx.outputOf(on.key(10)));
    try std.testing.expectEqual(@as(?TestApp.Output, null), ctx.outputOf(on.key(12)));
    try std.testing.expectEqual(@as(?TestApp.Output, null), ctx.outputOf(.window_quit));
}
