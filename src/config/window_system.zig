//! The window system a program asks for. Which one it is built on is its target's (`WindowSystemApi`).

/// The window systems a program can be built on, one at a time: its target's — Cocoa on macOS — never
/// the program's. The build reads this file too (`build/app/install.zig`), so the build and the runtime
/// name them alike.
pub const WindowSystemApi = enum { cocoa };

/// What a program asks of a window system: that it has one — `.window_system = .{}`. Which one runs is
/// the target's, so a program names none.
pub const WindowSystemConfig = struct {};
