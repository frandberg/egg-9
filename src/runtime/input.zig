//! Adapts the runtime's `InputState` to `core.Input`.
//!
//! Same shape as `presentation.zig`: the state itself is runtime-owned, but `setCursorMode` has to
//! reach the window system, so the adapter holds the runtime rather than the state alone.

const std = @import("std");
const core = @import("core");
const math = @import("math");

const WindowSystem = core.WindowSystem;

pub fn create(comptime Runtime: type, comptime config: core.Config, runtime: *Runtime) core.Input {
    if (config.window_system == null) {
        @compileError("Input requires a window system to be enabled in the configuration.");
    }
    return .{
        .ctx = runtime,
        .vtab = &Adapter(Runtime).vtab,
    };
}

fn Adapter(comptime Runtime: type) type {
    return struct {
        const vtab = core.Input.VTab{
            .isKeyDown = &isKeyDown,
            .wasKeyPressed = &wasKeyPressed,
            .wasKeyReleased = &wasKeyReleased,
            .isMouseButtonDown = &isMouseButtonDown,
            .wasMouseButtonPressed = &wasMouseButtonPressed,
            .cursorPosition = &cursorPosition,
            .cursorDelta = &cursorDelta,
            .scrollDelta = &scrollDelta,
            .modifiers = &modifiers,
            .setCursorMode = &setCursorMode,
        };

        fn runtimeFrom(ctx: *anyopaque) *Runtime {
            return @ptrCast(@alignCast(ctx));
        }

        fn isKeyDown(ctx: *anyopaque, key: WindowSystem.Key) bool {
            return runtimeFrom(ctx).input_state.isKeyDown(key);
        }

        fn wasKeyPressed(ctx: *anyopaque, key: WindowSystem.Key) bool {
            return runtimeFrom(ctx).input_state.wasKeyPressed(key);
        }

        fn wasKeyReleased(ctx: *anyopaque, key: WindowSystem.Key) bool {
            return runtimeFrom(ctx).input_state.wasKeyReleased(key);
        }

        fn isMouseButtonDown(ctx: *anyopaque, button: WindowSystem.MouseButton) bool {
            return runtimeFrom(ctx).input_state.isMouseButtonDown(button);
        }

        fn wasMouseButtonPressed(ctx: *anyopaque, button: WindowSystem.MouseButton) bool {
            return runtimeFrom(ctx).input_state.wasMouseButtonPressed(button);
        }

        fn cursorPosition(ctx: *anyopaque) math.Vec2f {
            return runtimeFrom(ctx).input_state.cursor_position;
        }

        fn cursorDelta(ctx: *anyopaque) math.Vec2f {
            return runtimeFrom(ctx).input_state.cursor_delta;
        }

        fn scrollDelta(ctx: *anyopaque) math.Vec2f {
            return runtimeFrom(ctx).input_state.scroll_delta;
        }

        fn modifiers(ctx: *anyopaque) WindowSystem.Modifiers {
            return runtimeFrom(ctx).input_state.modifiers;
        }

        fn setCursorMode(ctx: *anyopaque, window: WindowSystem.WindowHandle, mode: WindowSystem.CursorMode) anyerror!void {
            const runtime = runtimeFrom(ctx);
            try runtime.window_system.context().setCursorMode(window, mode);
        }
    };
}
