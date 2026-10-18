const event = @import("event.zig");
const window = @import("window.zig");
const cursor = @import("cursor.zig");

pub const Context = @import("Context.zig");
pub const Event = event.Event;
/// A place an app draws, as its host provides it. See the file.
pub const Output = @import("Output.zig");
/// The system clipboard's text.
pub const Clipboard = @import("Clipboard.zig");

pub const WindowHandle = window.Handle;
pub const WindowSpec = window.Spec;

/// The keys, buttons and modifiers its events carry are input's: `Input.Key` and the rest
/// (`input/keys.zig`).
pub const CursorMode = cursor.CursorMode;
pub const CursorShape = cursor.CursorShape;
