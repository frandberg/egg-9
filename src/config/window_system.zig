//! The window system a program asks for, and each window system's tuning. Which one it is built on is
//! the build's choice (`WindowSystemApi`, `-Dwindow-system`).

/// The window systems a program can be built on, one at a time: the build's `-Dwindow-system`, never
/// the program's. The build reads this file too (`build/app/install.zig`), so the option and the
/// runtime name them alike. Cocoa is macOS's, and presents through Metal alone.
pub const WindowSystemApi = enum { glfw, cocoa };

/// What a program asks of a window system: that it has one, with each window system's tuning beside,
/// read only by its own — `.window_system = .{}`. Which one runs is the build's, so a program names none
/// and builds on either.
pub const WindowSystemConfig = struct {
    /// Read when the program is built on GLFW.
    glfw: GlfwConfig = .{},
};

pub const GlfwConfig = struct {};
