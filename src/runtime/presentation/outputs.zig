//! A window and its surface as an app's `core.WindowSystem.Output`: what the runtime hands an app for
//! each output it declared. The output's id is the window's handle, so the events the window system
//! reports for it name it already; its target is the surface the runtime made for that window.

const core = @import("core");
const math = @import("math");

const WindowSystem = core.WindowSystem;
const WindowHandle = WindowSystem.WindowHandle;
const RenderTarget = core.rendering.RenderTarget;

/// `window` as an output. `runtime` must outlive it, and must have made a surface for the window
/// before the output's target is asked for.
pub fn output(comptime Runtime: type, runtime: *Runtime, window: WindowHandle) WindowSystem.Output {
    return .{ .id = window, .ctx = runtime, .vtab = &Adapter(Runtime).vtab };
}

fn Adapter(comptime Runtime: type) type {
    return struct {
        const vtab = WindowSystem.Output.VTab{
            .target = &target,
            .framebuffer_size = &framebufferSize,
            .window_size = &windowSize,
            .content_scale = &contentScale,
            .set_cursor_mode = &setCursorMode,
            .set_cursor_shape = &setCursorShape,
        };

        fn runtimeOf(ctx: *anyopaque) *Runtime {
            return @ptrCast(@alignCast(ctx));
        }

        fn windowSystem(ctx: *anyopaque) WindowSystem.Context {
            return runtimeOf(ctx).window_system.context();
        }

        fn target(ctx: *anyopaque, window: WindowHandle) anyerror!RenderTarget {
            var surfaces = runtimeOf(ctx).surfaces.of(window);
            return .{ .surface = surfaces.next() orelse return error.NoTarget };
        }

        fn framebufferSize(ctx: *anyopaque, window: WindowHandle) anyerror!math.Size2Du {
            return windowSystem(ctx).framebufferSize(window);
        }

        fn windowSize(ctx: *anyopaque, window: WindowHandle) anyerror!math.Size2Du {
            return windowSystem(ctx).windowSize(window);
        }

        fn contentScale(ctx: *anyopaque, window: WindowHandle) anyerror!math.Vec2f {
            return windowSystem(ctx).contentScale(window);
        }

        fn setCursorMode(ctx: *anyopaque, window: WindowHandle, mode: WindowSystem.CursorMode) anyerror!void {
            return windowSystem(ctx).setCursorMode(window, mode);
        }

        fn setCursorShape(ctx: *anyopaque, window: WindowHandle, shape: WindowSystem.CursorShape) anyerror!void {
            return windowSystem(ctx).setCursorShape(window, shape);
        }
    };
}
