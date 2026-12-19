const math = @import("math");
const window = @import("window.zig");
const input = @import("../input/keys.zig");
const Gamepad = @import("../input/gamepad.zig");

const WindowHandle = window.Handle;

pub const Event = union(enum) {
    window_quit: void,
    /// The window's **framebuffer** changed size: `size` is in pixels, which is what a surface or a
    /// render target is sized in. On a high-DPI display this is larger than the window's size in
    /// screen coordinates by `content_scale` — see `Context.framebufferSize` and `windowSize`.
    window_resized: struct {
        window: WindowHandle,
        size: math.Size2Du,
    },

    /// The window moved to a display with a different scale, or the display's scale changed. Text and
    /// UI sized in points should be re-rasterized at the new scale to stay sharp.
    window_content_scale_changed: struct {
        window: WindowHandle,
        scale: math.Vec2f,
    },

    /// A key changed state, identified by physical position. For text, use `char_input` — see
    /// `Input.Key`.
    key: struct {
        window: WindowHandle,
        key: input.Key,
        action: input.KeyAction,
        mods: input.Modifiers,
    },

    /// One layout-resolved character. Fires only for keys that produce text, already accounting for
    /// modifiers and dead keys, so it is what a text field should read.
    char_input: struct {
        window: WindowHandle,
        codepoint: u21,
    },

    mouse_button: struct {
        window: WindowHandle,
        button: input.MouseButton,
        action: input.KeyAction,
        mods: input.Modifiers,
    },

    /// Cursor position from the window's top-left, in **screen coordinates** — the space of
    /// `Context.windowSize`, not of the framebuffer. On a high-DPI display the two differ by the
    /// content scale, so mapping a cursor onto a render target multiplies by
    /// `framebufferSize / windowSize`. Meaningless under `CursorMode.captured`; read the delta instead.
    cursor_moved: struct {
        window: WindowHandle,
        position: math.Vec2f,
    },

    /// The window gained or lost keyboard focus.
    ///
    /// Matters for correctness, not just presentation: no window system reports a key released while
    /// the window is unfocused, so anything tracking held keys has to treat losing focus as
    /// everything coming up.
    window_focus_changed: struct {
        window: WindowHandle,
        focused: bool,
    },

    /// Scroll offset for this event, not an absolute position. `y` is the usual wheel axis.
    scrolled: struct {
        window: WindowHandle,
        delta: math.Vec2f,
    },

    /// A gamepad connected, reported once with what it is. Pads already connected when the window
    /// system starts are reported connected then. About no window: a pad is the program's, heard while
    /// the program is in front.
    gamepad_connected: struct {
        gamepad: Gamepad.Handle,
        info: Gamepad.Info,
    },

    /// A gamepad went: unplugged, out of range, switched off. Its handle names nothing after this.
    gamepad_disconnected: struct {
        gamepad: Gamepad.Handle,
    },

    /// A gamepad's button pressed or released — never repeated.
    gamepad_button: struct {
        gamepad: Gamepad.Handle,
        button: Gamepad.Button,
        action: input.KeyAction,
    },

    /// A gamepad's axis at a new value: a stick from -1 to 1, +y up, a trigger from 0 to 1.
    gamepad_axis: struct {
        gamepad: Gamepad.Handle,
        axis: Gamepad.Axis,
        value: f32,
    },

    /// The window the event is about, or `null` for one about none: `window_quit`, which the window
    /// system reports for the program rather than for one window, and a gamepad's.
    pub fn window(self: Event) ?WindowHandle {
        return switch (self) {
            .window_quit, .gamepad_connected, .gamepad_disconnected, .gamepad_button, .gamepad_axis => null,
            inline else => |payload| payload.window,
        };
    }

    /// The same event about `id` instead — for a host passing its own window's events to what it shows
    /// in that window, under the id it gave it. An event about no window is returned as it is.
    pub fn retarget(self: Event, id: WindowHandle) Event {
        var moved = self;
        switch (moved) {
            .window_quit, .gamepad_connected, .gamepad_disconnected, .gamepad_button, .gamepad_axis => {},
            inline else => |*payload| payload.window = id,
        }
        return moved;
    }
};
