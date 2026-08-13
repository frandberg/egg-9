const std = @import("std");

const Renderer = @import("../renderer/Renderer.zig");
const WindowSystem = @import("../window_system/WindowSystem.zig");
const interface = @import("interface.zig");

pub fn applicationFor(comptime caps: interface.PlatformCapabilities, comptime App: type) interface.Application(caps) {
    const Thunks = GenThunks(caps, App);

    return .{
        .create = &Thunks.create,
        .destroy = &Thunks.destroy,
        .update = &Thunks.update,
        .additional_callbacks = additionalCallbacks(caps, App, Thunks),
    };
}

fn additionalCallbacks(comptime caps: interface.PlatformCapabilities, comptime App: type, comptime Thunks: type) interface.Application(caps).AdditionalCallbacks {
    var callbacks: interface.Application(caps).AdditionalCallbacks = undefined;

    if (caps.window_system) {
        callbacks.on_event = if (@hasDecl(App, "event")) &Thunks.onEvent else null;
    }
    if (caps.renderer) {
        callbacks.on_render = if (@hasDecl(App, "render")) &Thunks.onRender else null;
    }

    return callbacks;
}

fn GenThunks(comptime caps: interface.PlatformCapabilities, comptime App: type) type {
    return struct {
        fn app(state: *anyopaque) *App {
            return @ptrCast(@alignCast(state));
        }

        fn create(ctx: *interface.RuntimeContext(caps)) anyerror!*anyopaque {
            if (!@hasDecl(App, "init")) {
                @compileError("Application must declare init");
            }
            const state = try ctx.allocator.create(App);
            errdefer ctx.allocator.destroy(state);

            state.* = try App.init(ctx);
            return state;
        }

        fn destroy(state: *anyopaque, allocator: std.mem.Allocator) void {
            if (!@hasDecl(App, "deinit")) {
                @compileError("Application must declare deinit");
            }
            const application = app(state);
            application.deinit();
            allocator.destroy(application);
        }

        fn update(state: *anyopaque, time_step: std.Io.Duration) anyerror!void {
            if (!@hasDecl(App, "update")) {
                @compileError("Application must declare update");
            }
            try app(state).update(time_step);
        }

        fn onRender(state: *anyopaque, renderer: Renderer) anyerror!void {
            try app(state).render(renderer);
        }

        fn onEvent(state: *anyopaque, event: WindowSystem.Event) anyerror!bool {
            return try app(state).event(event);
        }
    };
}
