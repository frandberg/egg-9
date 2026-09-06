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
        .on_event = if (caps.window_system)
            if (@hasDecl(App, "onEvent")) &Thunks.onEvent else null
        else {},
        .on_render = if (caps.renderer)
            if (@hasDecl(App, "onRender")) &Thunks.onRender else null
        else {},
    };
}

fn GenThunks(comptime caps: interface.PlatformCapabilities, comptime App: type) type {
    return struct {
        fn app(state: *anyopaque) *App {
            return @ptrCast(@alignCast(state));
        }

        fn create(ctx: *interface.RuntimeContext(caps)) anyerror!*anyopaque {
            if (!@hasDecl(App, "onInit")) {
                @compileError("Application must declare onInit");
            }
            const state = try ctx.allocator.create(App);
            errdefer ctx.allocator.destroy(state);

            state.* = try App.onInit(ctx);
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

        fn onRender(state: *anyopaque, renderer: Renderer) anyerror!void {
            try app(state).onRender(renderer);
        }

        fn onEvent(state: *anyopaque, event: WindowSystem.Event) anyerror!bool {
            return try app(state).onEvent(event);
        }
    };
}
