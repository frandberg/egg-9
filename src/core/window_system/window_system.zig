//! The window-system interface: windows, their events, sizes and cursor, the clipboard and the
//! gamepads' motors. The keys,
//! buttons and modifiers its events carry are input's (`Input.Key` and the rest).

const event = @import("event.zig");
const window = @import("window.zig");
const cursor = @import("cursor.zig");

pub const Context = @import("Context.zig");
pub const Event = event.Event;
/// A place an app draws, as its host provides it.
pub const Canvas = @import("Canvas.zig");
/// The clipboard's text, as the host provides it.
pub const Clipboard = @import("Clipboard.zig");
/// The gamepads' motors, as the host provides them.
pub const Gamepads = @import("Gamepads.zig");

pub const WindowHandle = window.Handle;
pub const WindowSpec = window.Spec;

pub const CursorMode = cursor.CursorMode;
pub const CursorShape = cursor.CursorShape;
