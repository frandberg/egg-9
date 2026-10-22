const math = @import("math");
const window = @import("window.zig");
const input = @import("../input/keys.zig");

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

    /// The window the event is about, or `null` for `window_quit`, which the window system reports for
    /// the program rather than for one window.
    pub fn window(self: Event) ?WindowHandle {
        return switch (self) {
            .window_quit => null,
            inline else => |payload| payload.window,
        };
    }

    /// The same event about `id` instead — for a host passing its own window's events to what it shows
    /// in that window, under the id it gave it. `window_quit` names no window and is returned as it is.
    pub fn retarget(self: Event, id: WindowHandle) Event {
        var moved = self;
        switch (moved) {
            .window_quit => {},
            inline else => |*payload| payload.window = id,
        }
        return moved;
    }
};
