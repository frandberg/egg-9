const std = @import("std");

const core = @import("core");
const interface = @import("interface.zig");

const Frame = core.rendering.Frame;
const WindowSystem = core.WindowSystem;

pub fn applicationFor(comptime config: interface.Config, comptime App: type) interface.Application(config) {
    const Thunks = GenThunks(config, App);

    return .{
        .create = &Thunks.create,
        .destroy = &Thunks.destroy,
        .update = &Thunks.update,
        .on_event = if (config.window_system != null)
            if (@hasDecl(App, "onEvent")) &Thunks.onEvent else null
        else {},
        .on_render = if (config.gpu != null and comptime config.gpu.?.enableRendering())
            (if (@hasDecl(App, "onRender")) &Thunks.onRender else null)
        else {},
    };
}

fn GenThunks(comptime config: interface.Config, comptime App: type) type {
    return struct {
        fn app(state: *anyopaque) *App {
            return @ptrCast(@alignCast(state));
        }

        /// The app is initialised where it will live: `onInit` fills the heap slot it is handed, so
        /// it may keep pointers into itself. It returned the app by value, copied here afterwards,
        /// which made any such pointer dangle with no error — see `CLAUDE.md` beside this file.
        fn create(ctx: *interface.RuntimeContext(config)) anyerror!*anyopaque {
            if (!@hasDecl(App, "onInit")) {
                @compileError("Application must declare onInit");
            }
            const OnInit = @TypeOf(App.onInit);
            if (@typeInfo(OnInit).@"fn".param_types.len != 2 or @typeInfo(OnInit).@"fn".param_types[0] != *App) {
                @compileError(@typeName(App) ++ ".onInit initialises the app where it lives: pub fn onInit(self: *" ++ @typeName(App) ++ ", ctx: *RuntimeContext) !void");
            }
            const state = try ctx.allocator.create(App);
            errdefer ctx.allocator.destroy(state);

            try App.onInit(state, ctx);
            return state;
        }

        fn destroy(state: *anyopaque, allocator: std.mem.Allocator) void {
            if (!@hasDecl(App, "onDeinit")) {
                @compileError("Application must declare onDeinit");
            }
            const application = app(state);
            application.onDeinit();
            allocator.destroy(application);
        }

        fn update(state: *anyopaque, time_step: std.Io.Duration) anyerror!void {
            if (!@hasDecl(App, "onUpdate")) {
                @compileError("Application must declare onUpdate");
            }
            try app(state).onUpdate(time_step);
        }

        fn onRender(state: *anyopaque, frame: Frame) anyerror!void {
            try app(state).onRender(frame);
        }

        fn onEvent(state: *anyopaque, event: WindowSystem.Event) anyerror!void {
            try app(state).onEvent(event);
        }
    };
}

/// An app that records where `onInit` ran and keeps a defaulted field.
const Probe = struct {
    address: usize,
    /// Undefined unless `onInit` writes the struct whole, as `CLAUDE.md` beside this file says to.
    defaulted: u32 = 7,

    pub fn onInit(self: *Probe, _: *interface.RuntimeContext(.{})) !void {
        self.* = .{ .address = @intFromPtr(self) };
    }
    pub fn onDeinit(_: *Probe) void {}
    pub fn onUpdate(_: *Probe, _: std.Io.Duration) !void {}
};

test "an app is initialised where it lives, defaults included" {
    const app = applicationFor(.{}, Probe);
    var ctx: interface.RuntimeContext(.{}) = undefined;
    ctx.allocator = std.testing.allocator;
    const state = try app.create(&ctx);
    defer app.destroy(state, std.testing.allocator);

    const probe: *Probe = @ptrCast(@alignCast(state));
    try std.testing.expectEqual(@intFromPtr(probe), probe.address);
    try std.testing.expectEqual(@as(u32, 7), probe.defaulted);
}
