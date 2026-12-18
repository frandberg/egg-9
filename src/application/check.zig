//! Whether a type is an app, and whether a program's `Desc` can be run, as a sentence naming what is
//! missing or mistyped. The runtime and every host call the same methods, so a mismatch fails at the
//! host's door with the exact signature expected, not three generics deep.
//!
//! `check` and `checkDesc` return the message rather than failing so they can be tested; `validate`
//! and `validateDesc` are the compile errors, and what a host calls.

const std = @import("std");
const core = @import("core");
const asset = @import("asset");
const interface = @import("interface.zig");

const Context = interface.Context;
const Request = interface.Request;
const Desc = interface.Desc;

/// The message for the first thing `App` gets wrong, or `null` when it is an app.
pub fn check(comptime App: type) ?[]const u8 {
    const name = @typeName(App);
    if (@typeInfo(App) != .@"struct") return "application: an app is a struct type, not " ++ name;
    const expected_declaration = "`pub const declaration: application.Declaration` — its canvases, whether it takes the GPU, its step, what closing means, whether it reloads assets and whether it starts on a scene";
    if (!@hasDecl(App, "declaration")) return "application: " ++ name ++ " must declare " ++ expected_declaration;
    if (@TypeOf(App.declaration) != interface.Declaration) return "application: " ++ name ++ ".declaration must be an " ++ expected_declaration;
    const declaration = App.declaration;
    for (declaration.canvases, 0..) |canvas, i| {
        for (declaration.canvases[0..i]) |earlier| {
            if (canvas == earlier) return "application: " ++ name ++ " declares the canvas ." ++ @tagName(canvas) ++ " twice — each name is one canvas";
        }
    }

    if (declaration.start_scene) {
        if (checkMethod(App, "onInit", &.{ *App, Context(declaration), asset.SceneHandle }, void, .fallible, "pub fn onInit(self: *Self, ctx: application.Context(declaration), start_scene: asset.SceneHandle) InitError!void`, since it declares `start_scene = true")) |message| return message;
    } else {
        if (checkMethod(App, "onInit", &.{ *App, Context(declaration) }, void, .fallible, "pub fn onInit(self: *Self, ctx: application.Context(declaration)) InitError!void")) |message| return message;
    }
    if (checkMethod(App, "onDeinit", &.{*App}, void, .infallible, "pub fn onDeinit(self: *Self) void")) |message| return message;
    if (checkMethod(App, "onUpdate", &.{ *App, core.Input, std.Io.Duration }, Request, .fallible, "pub fn onUpdate(self: *Self, input: Input, time_step: std.Io.Duration) UpdateError!application.Request")) |message| return message;
    if (@hasDecl(App, "onRender")) {
        if (checkMethod(App, "onRender", &.{ *App, core.rendering.Frame, f32 }, void, .fallible, "pub fn onRender(self: *Self, frame: rendering.Frame, step_fraction: f32) RenderError!void")) |message| return message;
    }
    if (@hasDecl(App, "onReload")) {
        if (checkMethod(App, "onReload", &.{*App}, void, .fallible, "pub fn onReload(self: *Self) ReloadError!void")) |message| return message;
    }
    if (@hasDecl(App, "onEvent")) {
        if (checkMethod(App, "onEvent", &.{ *App, core.WindowSystem.Event }, void, .fallible, "pub fn onEvent(self: *Self, event: WindowSystem.Event) EventError!void")) |message| return message;
    } else if (declaration.on_close == .ask) {
        return "application: " ++ name ++ " asks before closing (`on_close = .ask`), so it must declare `pub fn onEvent(self: *Self, event: WindowSystem.Event) EventError!void` to hear `window_quit`";
    }
    return null;
}

/// `check` as a compile error. Called by every host on the app type it runs.
pub fn validate(comptime App: type) void {
    if (comptime check(App)) |message| @compileError(message);
}

/// The message for the first thing a program's `desc` gets wrong — its app, then its windows: exactly
/// one for each canvas the app declares, then its start scene: one exactly when the app declares
/// `start_scene` — or `null` when the runtime can run it.
pub fn checkDesc(comptime desc: Desc) ?[]const u8 {
    if (check(desc.app)) |message| return message;
    const declaration = desc.app.declaration;
    for (desc.windows, 0..) |window, i| {
        const name = @tagName(window.canvas);
        for (desc.windows[0..i]) |earlier| {
            if (window.canvas == earlier.canvas) return "application: the program gives the canvas ." ++ name ++ " two windows — each canvas is one window";
        }
        for (declaration.canvases) |canvas| {
            if (window.canvas == canvas) break;
        } else return "application: the program gives a window to the canvas ." ++ name ++ ", which " ++ @typeName(desc.app) ++ " does not declare";
    }
    for (declaration.canvases) |canvas| {
        for (desc.windows) |window| {
            if (window.canvas == canvas) break;
        } else return "application: " ++ @typeName(desc.app) ++ " declares the canvas ." ++ @tagName(canvas) ++ ", so the program needs a window for it in `windows`";
    }
    if (declaration.start_scene and desc.start_scene == null) return "application: " ++ @typeName(desc.app) ++ " declares `start_scene = true`, so the program names the scene it starts on in `start_scene`";
    if (!declaration.start_scene and desc.start_scene != null) return "application: the program gives a start scene to " ++ @typeName(desc.app) ++ ", which declares `start_scene = false` and is handed none";
    return null;
}

/// `checkDesc` as a compile error. Called by the runtime on the program it runs.
pub fn validateDesc(comptime desc: Desc) void {
    if (comptime checkDesc(desc)) |message| @compileError(message);
}

fn checkMethod(
    comptime App: type,
    comptime name: []const u8,
    comptime params: []const type,
    comptime Payload: type,
    comptime failure: enum { fallible, infallible },
    comptime signature: []const u8,
) ?[]const u8 {
    const subject = "application: " ++ @typeName(App) ++ "." ++ name;
    const expected = " — an app declares `" ++ signature ++ "`";
    if (!@hasDecl(App, name)) return subject ++ " is missing" ++ expected;
    const info = switch (@typeInfo(@TypeOf(@field(App, name)))) {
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

// Fake apps for `check`. None of their methods is ever called — the check reads only types — which is
// what makes faking them harmless here, unlike `Gpu.Context` (root `CLAUDE.md`).

fn expectNamed(comptime message: ?[]const u8, comptime needle: []const u8) !void {
    const text = message orelse return error.TestExpectedMessage;
    if (std.mem.indexOf(u8, text, needle) == null) {
        std.debug.print("\"{s}\" does not name \"{s}\"\n", .{ text, needle });
        return error.TestMessageNamesWrongThing;
    }
}

/// A declaration with nothing in it beyond what a fake app needs to be one.
const headless: interface.Declaration = .{ .canvases = &.{}, .gpu = false, .audio = false, .time_step = interface.hertz(60), .on_close = .quit, .reload_assets = false, .start_scene = false };

/// The whole interface, with a canvas and the optional methods.
const Complete = struct {
    pub const declaration: interface.Declaration = .{ .canvases = &.{.main}, .gpu = true, .audio = false, .time_step = interface.hertz(60), .on_close = .quit, .reload_assets = false, .start_scene = false };
    pub fn onInit(_: *Complete, _: Context(declaration)) !void {}
    pub fn onDeinit(_: *Complete) void {}
    pub fn onUpdate(_: *Complete, _: core.Input, _: std.Io.Duration) !Request {
        return .none;
    }
    pub fn onRender(_: *Complete, _: core.rendering.Frame, _: f32) !void {}
    pub fn onEvent(_: *Complete, _: core.WindowSystem.Event) !void {}
    pub fn onReload(_: *Complete) !void {}
};

test "an app with the whole interface passes the check" {
    try std.testing.expectEqual(@as(?[]const u8, null), comptime check(Complete));
}

test "an app without a declaration is told to write one" {
    const Undeclared = struct {
        pub fn onDeinit(_: *@This()) void {}
    };
    try expectNamed(comptime check(Undeclared), "must declare `pub const declaration: application.Declaration`");
}

test "a canvas declared twice is refused, by name" {
    const Twice = struct {
        pub const declaration: interface.Declaration = .{ .canvases = &.{ .main, .map, .main }, .gpu = true, .audio = false, .time_step = interface.hertz(60), .on_close = .quit, .reload_assets = false, .start_scene = false };
    };
    try expectNamed(comptime check(Twice), "declares the canvas .main twice");
}

test "an onInit that returns the app to be moved is rejected, by name" {
    const ByValue = struct {
        pub const declaration = headless;
        pub fn onInit(_: Context(headless)) !@This() {
            return .{};
        }
        pub fn onDeinit(_: *@This()) void {}
        pub fn onUpdate(_: *@This(), _: core.Input, _: std.Io.Duration) !Request {
            return .none;
        }
    };
    try expectNamed(comptime check(ByValue), ".onInit takes the wrong number of parameters");
}

test "an onDeinit that can fail is rejected, by name" {
    const FallibleDeinit = struct {
        pub const declaration = headless;
        pub fn onInit(_: *@This(), _: Context(declaration)) !void {}
        pub fn onDeinit(_: *@This()) !void {}
        pub fn onUpdate(_: *@This(), _: core.Input, _: std.Io.Duration) !Request {
            return .none;
        }
    };
    try expectNamed(comptime check(FallibleDeinit), ".onDeinit returns the wrong type");
}

test "an onUpdate that cannot ask its host anything is rejected, by name" {
    const NoRequest = struct {
        pub const declaration = headless;
        pub fn onInit(_: *@This(), _: Context(declaration)) !void {}
        pub fn onDeinit(_: *@This()) void {}
        pub fn onUpdate(_: *@This(), _: core.Input, _: std.Io.Duration) !void {}
    };
    try expectNamed(comptime check(NoRequest), ".onUpdate returns the wrong type");
}

test "an onReload of the wrong shape is rejected, by name, though onReload is optional" {
    const ReloadWithFrame = struct {
        pub const declaration = headless;
        pub fn onInit(_: *@This(), _: Context(declaration)) !void {}
        pub fn onDeinit(_: *@This()) void {}
        pub fn onUpdate(_: *@This(), _: core.Input, _: std.Io.Duration) !Request {
            return .none;
        }
        pub fn onReload(_: *@This(), _: u32) !void {}
    };
    try expectNamed(comptime check(ReloadWithFrame), ".onReload takes the wrong number of parameters");
}

test "an onRender of the wrong shape is rejected, by name, though onRender is optional" {
    const OldRender = struct {
        pub const declaration = headless;
        pub fn onInit(_: *@This(), _: Context(declaration)) !void {}
        pub fn onDeinit(_: *@This()) void {}
        pub fn onUpdate(_: *@This(), _: core.Input, _: std.Io.Duration) !Request {
            return .none;
        }
        pub fn onRender(_: *@This(), _: core.rendering.Frame) !void {}
    };
    try expectNamed(comptime check(OldRender), ".onRender takes the wrong number of parameters");
}

test "an app asking before it closes is told it needs onEvent" {
    const Asks = struct {
        pub const declaration: interface.Declaration = .{ .canvases = &.{}, .gpu = false, .audio = false, .time_step = interface.hertz(60), .on_close = .ask, .reload_assets = false, .start_scene = false };
        pub fn onInit(_: *@This(), _: Context(declaration)) !void {}
        pub fn onDeinit(_: *@This()) void {}
        pub fn onUpdate(_: *@This(), _: core.Input, _: std.Io.Duration) !Request {
            return .none;
        }
    };
    try expectNamed(comptime check(Asks), "must declare `pub fn onEvent");
}

/// A window spec for the desc tests: `checkDesc` reads only which canvas each window is for.
const any_window: core.WindowSystem.WindowSpec = .{ .size = .{ .width = 1, .height = 1 }, .title = "" };

test "a program giving each declared canvas one window passes the check" {
    const desc: Desc = .{ .app = Complete, .platform = .{}, .windows = &.{.{ .canvas = .main, .spec = any_window }}, .start_scene = null };
    try std.testing.expectEqual(@as(?[]const u8, null), comptime checkDesc(desc));
}

test "a program missing a declared canvas's window is told which" {
    const desc: Desc = .{ .app = Complete, .platform = .{}, .windows = &.{}, .start_scene = null };
    try expectNamed(comptime checkDesc(desc), "declares the canvas .main, so the program needs a window for it");
}

test "a program giving a window to an undeclared canvas is refused, by name" {
    const desc: Desc = .{ .app = Complete, .platform = .{}, .windows = &.{
        .{ .canvas = .main, .spec = any_window },
        .{ .canvas = .map, .spec = any_window },
    }, .start_scene = null };
    try expectNamed(comptime checkDesc(desc), "gives a window to the canvas .map, which");
}

test "a program giving a canvas two windows is refused, by name" {
    const desc: Desc = .{ .app = Complete, .platform = .{}, .windows = &.{
        .{ .canvas = .main, .spec = any_window },
        .{ .canvas = .main, .spec = any_window },
    }, .start_scene = null };
    try expectNamed(comptime checkDesc(desc), "gives the canvas .main two windows");
}

/// A headless app starting on the scene its host names.
const Starting = struct {
    pub const declaration: interface.Declaration = .{ .canvases = &.{}, .gpu = false, .audio = false, .time_step = interface.hertz(60), .on_close = .quit, .reload_assets = false, .start_scene = true };
    pub fn onInit(_: *Starting, _: Context(declaration), _: asset.SceneHandle) !void {}
    pub fn onDeinit(_: *Starting) void {}
    pub fn onUpdate(_: *Starting, _: core.Input, _: std.Io.Duration) !Request {
        return .none;
    }
};

test "an app declaring a start scene, handed it in onInit, passes the check" {
    try std.testing.expectEqual(@as(?[]const u8, null), comptime check(Starting));
}

test "an app declaring a start scene whose onInit takes none is told the signature, and why" {
    const Unhanded = struct {
        pub const declaration = Starting.declaration;
        pub fn onInit(_: *@This(), _: Context(declaration)) !void {}
        pub fn onDeinit(_: *@This()) void {}
        pub fn onUpdate(_: *@This(), _: core.Input, _: std.Io.Duration) !Request {
            return .none;
        }
    };
    try expectNamed(comptime check(Unhanded), "start_scene: asset.SceneHandle) InitError!void`, since it declares `start_scene = true`");
}

test "an app declaring no start scene whose onInit takes one is refused, by name" {
    const Unasked = struct {
        pub const declaration = headless;
        pub fn onInit(_: *@This(), _: Context(declaration), _: asset.SceneHandle) !void {}
        pub fn onDeinit(_: *@This()) void {}
        pub fn onUpdate(_: *@This(), _: core.Input, _: std.Io.Duration) !Request {
            return .none;
        }
    };
    try expectNamed(comptime check(Unasked), ".onInit takes the wrong number of parameters");
}

test "a program running an app that starts on a scene names it, and one that does not names none" {
    const level = comptime asset.SceneHandle.fromInt(0x00000000_0000_4000_8000_00000000001e);
    try std.testing.expectEqual(@as(?[]const u8, null), comptime checkDesc(.{ .app = Starting, .platform = .{}, .windows = &.{}, .start_scene = level }));
    try expectNamed(comptime checkDesc(.{ .app = Starting, .platform = .{}, .windows = &.{}, .start_scene = null }), "declares `start_scene = true`, so the program names the scene it starts on");
    try expectNamed(comptime checkDesc(.{ .app = Complete, .platform = .{}, .windows = &.{.{ .canvas = .main, .spec = any_window }}, .start_scene = level }), "gives a start scene to");
}

test "a program's app is checked before its windows" {
    const Undeclared = struct {
        pub fn onDeinit(_: *@This()) void {}
    };
    const desc: Desc = .{ .app = Undeclared, .platform = .{}, .windows = &.{}, .start_scene = null };
    try expectNamed(comptime checkDesc(desc), "must declare `pub const declaration: application.Declaration`");
}
