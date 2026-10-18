//! Whether a type is an app, as a sentence naming what is missing or mistyped. The runtime and every
//! host call the same methods, so a mismatch fails at the host's door with the exact signature
//! expected, not three generics deep.
//!
//! `check` returns the message rather than failing so it can be tested; `validate` is the compile
//! error, and what a host calls.

const std = @import("std");
const core = @import("core");
const interface = @import("interface.zig");

const Context = interface.Context;
const Request = interface.Request;

/// The message for the first thing `App` gets wrong, or `null` when it is an app.
pub fn check(comptime App: type) ?[]const u8 {
    const name = @typeName(App);
    if (@typeInfo(App) != .@"struct") return "application: an app is a struct type, not " ++ name;
    if (@hasDecl(App, "Output")) {
        if (@TypeOf(App.Output) != type or @typeInfo(App.Output) != .@"enum") {
            return "application: " ++ name ++ ".Output must be an enum, one tag per output the app draws to";
        }
        if (!@hasDecl(App, "needs")) {
            return "application: " ++ name ++ " declares outputs, so it must declare `pub const needs: application.Needs(@This())` with a window spec for each";
        }
    }
    if (@hasDecl(App, "needs") and @TypeOf(App.needs) != interface.Needs(App)) {
        return "application: " ++ name ++ ".needs must be an `application.Needs(@This())`";
    }
    const needs = interface.needsOf(App);

    if (checkMethod(App, "onInit", &.{ *App, Context(App) }, void, .fallible, "pub fn onInit(self: *Self, ctx: application.Context(Self)) !void")) |message| return message;
    if (checkMethod(App, "onDeinit", &.{*App}, void, .infallible, "pub fn onDeinit(self: *Self) void")) |message| return message;
    if (checkMethod(App, "onUpdate", &.{ *App, core.Input, std.Io.Duration }, Request, .fallible, "pub fn onUpdate(self: *Self, input: Input, time_step: std.Io.Duration) !application.Request")) |message| return message;
    if (@hasDecl(App, "onRender")) {
        if (checkMethod(App, "onRender", &.{ *App, core.rendering.Frame }, void, .fallible, "pub fn onRender(self: *Self, frame: rendering.Frame) !void")) |message| return message;
    }
    if (@hasDecl(App, "onEvent")) {
        if (checkMethod(App, "onEvent", &.{ *App, core.WindowSystem.Event }, void, .fallible, "pub fn onEvent(self: *Self, event: WindowSystem.Event) !void")) |message| return message;
    } else if (needs.on_close == .ask) {
        return "application: " ++ name ++ " asks before closing (`on_close = .ask`), so it must declare `pub fn onEvent(self: *Self, event: WindowSystem.Event) !void` to hear `window_quit`";
    }
    return null;
}

/// `check` as a compile error. Called by every host on the app type it runs.
pub fn validate(comptime App: type) void {
    if (comptime check(App)) |message| @compileError(message);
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

/// The whole interface, with an output and the optional methods.
const Complete = struct {
    pub const Output = enum { main };
    pub const needs: interface.Needs(@This()) = .{ .outputs = .{ .main = .{ .size = .{ .width = 1, .height = 1 }, .title = "t" } } };
    pub fn onInit(_: *Complete, _: Context(Complete)) !void {}
    pub fn onDeinit(_: *Complete) void {}
    pub fn onUpdate(_: *Complete, _: core.Input, _: std.Io.Duration) !Request {
        return .none;
    }
    pub fn onRender(_: *Complete, _: core.rendering.Frame) !void {}
    pub fn onEvent(_: *Complete, _: core.WindowSystem.Event) !void {}
};

test "an app with the whole interface passes the check" {
    try std.testing.expectEqual(@as(?[]const u8, null), comptime check(Complete));
}

test "an app with outputs but no needs is told to declare them" {
    const NoNeeds = struct {
        pub const Output = enum { main };
        pub fn onInit(_: *@This(), _: Context(@This())) !void {}
        pub fn onDeinit(_: *@This()) void {}
        pub fn onUpdate(_: *@This(), _: core.Input, _: std.Io.Duration) !Request {
            return .none;
        }
    };
    try expectNamed(comptime check(NoNeeds), "pub const needs: application.Needs(@This())");
}

test "an onInit that returns the app to be moved is rejected, by name" {
    const ByValue = struct {
        pub fn onInit(_: Context(@This())) !@This() {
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
        pub fn onInit(_: *@This(), _: Context(@This())) !void {}
        pub fn onDeinit(_: *@This()) !void {}
        pub fn onUpdate(_: *@This(), _: core.Input, _: std.Io.Duration) !Request {
            return .none;
        }
    };
    try expectNamed(comptime check(FallibleDeinit), ".onDeinit returns the wrong type");
}

test "an onUpdate that cannot ask its host anything is rejected, by name" {
    const NoRequest = struct {
        pub fn onInit(_: *@This(), _: Context(@This())) !void {}
        pub fn onDeinit(_: *@This()) void {}
        pub fn onUpdate(_: *@This(), _: core.Input, _: std.Io.Duration) !void {}
    };
    try expectNamed(comptime check(NoRequest), ".onUpdate returns the wrong type");
}

test "an onRender of the wrong shape is rejected, by name, though onRender is optional" {
    const OldRender = struct {
        pub fn onInit(_: *@This(), _: Context(@This())) !void {}
        pub fn onDeinit(_: *@This()) void {}
        pub fn onUpdate(_: *@This(), _: core.Input, _: std.Io.Duration) !Request {
            return .none;
        }
        pub fn onRender(_: *@This(), _: core.rendering.Frame, _: core.rendering.RenderTarget) !void {}
    };
    try expectNamed(comptime check(OldRender), ".onRender takes the wrong number of parameters");
}

test "an app asking before it closes is told it needs onEvent" {
    const Asks = struct {
        pub const needs: interface.Needs(@This()) = .{ .outputs = .{}, .on_close = .ask };
        pub fn onInit(_: *@This(), _: Context(@This())) !void {}
        pub fn onDeinit(_: *@This()) void {}
        pub fn onUpdate(_: *@This(), _: core.Input, _: std.Io.Duration) !Request {
            return .none;
        }
    };
    try expectNamed(comptime check(Asks), "must declare `pub fn onEvent");
}
