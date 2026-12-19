//! Cocoa: macOS's own window system behind `core.WindowSystem.Context` — windows, their input, the
//! cursor and the clipboard — and the application whose run loop calls a program (`src/cocoa/CLAUDE.md`).

pub const Backend = @import("Backend.zig");
/// The application: run until stopped, calling the program back.
pub const application = @import("application.zig");

test {
    // Every file is named, tests or not, so a test written later runs the day it is written.
    _ = @import("Backend.zig");
    _ = @import("Gamepads.zig");
    _ = @import("Window.zig");
    _ = @import("application.zig");
    _ = @import("keys.zig");
}
