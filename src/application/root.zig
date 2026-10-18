//! The contract between whoever runs an app and the app: what an app declares (`Declaration`, on its
//! own type), what it is handed (`Context`), what it may ask (`Request`), and how something runs one
//! (`Hosted`). The runtime is one host; the editor, playing a game, is another.
//!
//! Its own module, between `core` and the two sides of the contract — the runtime, and the programs
//! it runs. See `CLAUDE.md` beside this file.

const config = @import("config");
const interface = @import("interface.zig");
const checks = @import("check.zig");

/// What a program declares to the runtime: the app it runs, its platform, and its windows. See
/// `interface.zig`.
pub const Desc = interface.Desc;
/// The program's platform: a window system, a GPU backend and its tuning.
pub const Config = config.Config;
/// What an app declares about itself: its canvases, the device, its step, what closing means.
pub const Declaration = interface.Declaration;
pub const declarationOf = interface.declarationOf;
pub const hertz = interface.hertz;
pub const CanvasName = interface.CanvasName;
pub const hasCanvases = interface.hasCanvases;
/// What an app is handed in `onInit`.
pub const Context = interface.Context;
/// What `onUpdate` asks of the app's host.
pub const Request = interface.Request;
/// An app as something runs it. See `Hosted.zig`.
pub const Hosted = @import("Hosted.zig").Hosted;
/// Whether a type is an app, as a sentence; `validate` as a compile error.
pub const check = checks.check;
pub const validate = checks.validate;

test {
    // Zig collects tests only from files the root pulls in for analysis; a `pub const` alone is not
    // enough (root `CLAUDE.md`).
    _ = @import("interface.zig");
    _ = @import("check.zig");
    _ = @import("Hosted.zig");
    _ = @import("paths.zig");
}
