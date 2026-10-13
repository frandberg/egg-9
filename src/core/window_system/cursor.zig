//! The pointer over a window: how it looks and whether it is free. Window-system vocabulary, since
//! both act on a window; the keys and buttons a window reports are input's (`input/keys.zig`).

/// What the pointer looks like over a window. The standard set every desktop window system offers —
/// GLFW's standard cursors, which map onto the platform's own — so a UI can say "this is a text field"
/// or "this edge resizes" the way native applications do.
pub const CursorShape = enum {
    arrow,
    /// The I-beam, over editable text.
    text,
    crosshair,
    /// A pointing hand, over something clickable.
    hand,
    resize_ew,
    resize_ns,
    resize_nesw,
    resize_nwse,
    resize_all,
    not_allowed,
};

pub const CursorMode = enum {
    /// Visible, and free to leave the window.
    normal,
    /// Hidden while over the window, but still positioned normally.
    hidden,
    /// Hidden and locked to the window, giving unbounded relative motion. What mouse-look wants;
    /// `cursorPosition` stops being meaningful and `cursorDelta` is what to read.
    captured,
};
