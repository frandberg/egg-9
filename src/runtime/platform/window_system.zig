//! The window system the program is built on: one, chosen by the build (`-Dwindow-system`,
//! `install_options.window_system`), each window system's runtime part a file of its own in
//! `window_system/` — its backend, and the driver that runs the program on it. Every file has the same
//! declarations, which the runtime uses.

const install_options = @import("install_options");

const chosen = switch (install_options.window_system) {
    .glfw => @import("window_system/glfw.zig"),
    .cocoa => @import("window_system/cocoa.zig"),
};

/// The window system's backend: its windows, events, cursor and clipboard.
pub const Backend = chosen.Backend;
/// Runs a program on the window system from start to end: its driver.
pub const run = chosen.run;
