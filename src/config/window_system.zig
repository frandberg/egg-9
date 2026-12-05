//! The window system a program asks for, and each window system's tuning. Which one it is built on is
//! its target's (`WindowSystemApi`).

/// The window systems a program can be built on, one at a time: its target's — Cocoa on macOS, through
/// Metal alone, and GLFW elsewhere, through Vulkan — never the program's. The build reads this file too
/// (`build/app/install.zig`), so the build and the runtime name them alike.
pub const WindowSystemApi = enum { glfw, cocoa };

/// What a program asks of a window system: that it has one, with each window system's tuning beside,
/// read only by its own — `.window_system = .{}`. Which one runs is the target's, so a program names none
/// and builds on either.
pub const WindowSystemConfig = struct {
    /// Read when the program is built on GLFW.
    glfw: GlfwConfig = .{},
};

pub const GlfwConfig = struct {};
