const math = @import("math");
const window = @import("window.zig");
const input = @import("input.zig");

const WindowHandle = window.Handle;

pub const Event = union(enum) {
    window_quit: void,
    window_resized: struct {
        window: WindowHandle,
        size: math.Size2Du,
    },

    /// A key changed state, identified by physical position. For text, use `char_input` — see
    /// `input.Key`.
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

    /// Cursor position in pixels from the window's top-left. Meaningless under
    /// `CursorMode.captured`; read the delta instead.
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
};
