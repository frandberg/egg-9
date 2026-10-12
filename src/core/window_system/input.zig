//! Backend-agnostic input vocabulary.

/// A key by its *physical position*, named for the US layout.
///
/// Positional on purpose: a binding for WASD should be the same three-under-one-finger shape on
/// every layout, and it is what every window system reports. It is therefore the wrong thing to
/// build text from — on AZERTY this `a` is the key labelled Q. Text comes from `char_input`, which
/// carries the layout-resolved codepoint.
pub const Key = enum {
    unknown,
    space,
    apostrophe,
    comma,
    minus,
    period,
    slash,
    zero,
    one,
    two,
    three,
    four,
    five,
    six,
    seven,
    eight,
    nine,
    semicolon,
    equal,
    a,
    b,
    c,
    d,
    e,
    f,
    g,
    h,
    i,
    j,
    k,
    l,
    m,
    n,
    o,
    p,
    q,
    r,
    s,
    t,
    u,
    v,
    w,
    x,
    y,
    z,
    left_bracket,
    backslash,
    right_bracket,
    grave_accent,
    world_1,
    world_2,
    escape,
    enter,
    tab,
    backspace,
    insert,
    delete,
    right,
    left,
    down,
    up,
    page_up,
    page_down,
    home,
    end,
    caps_lock,
    scroll_lock,
    num_lock,
    print_screen,
    pause,
    f1,
    f2,
    f3,
    f4,
    f5,
    f6,
    f7,
    f8,
    f9,
    f10,
    f11,
    f12,
    f13,
    f14,
    f15,
    f16,
    f17,
    f18,
    f19,
    f20,
    f21,
    f22,
    f23,
    f24,
    f25,
    kp_0,
    kp_1,
    kp_2,
    kp_3,
    kp_4,
    kp_5,
    kp_6,
    kp_7,
    kp_8,
    kp_9,
    kp_decimal,
    kp_divide,
    kp_multiply,
    kp_subtract,
    kp_add,
    kp_enter,
    kp_equal,
    left_shift,
    left_control,
    left_alt,
    left_super,
    right_shift,
    right_control,
    right_alt,
    right_super,
    menu,
};

pub const KeyAction = enum {
    press,
    release,
    /// The window system's auto-repeat while a key is held. Distinct from `press` so text entry can
    /// honour it while a game action ignores it.
    repeat,
};

pub const MouseButton = enum {
    left,
    right,
    middle,
    four,
    five,
    six,
    seven,
    eight,
};

pub const Modifiers = packed struct {
    shift: bool = false,
    control: bool = false,
    alt: bool = false,
    /// Command on macOS, Windows key elsewhere.
    super: bool = false,
    caps_lock: bool = false,
    num_lock: bool = false,
};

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
