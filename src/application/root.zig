//! The contract between an app and whatever runs it. An app is a struct type that declares what it
//! needs (`Declaration`), is handed it in `onInit` (`Context`), and asks its host for things through
//! what `onUpdate` returns (`Request`). Hosts run it as a `Hosted`: the runtime runs a program's app,
//! and the editor runs the game it plays in the same way. A game is written once for both.
//!
//! An app is these declarations on its type; `check` names any that is missing or mistyped, with the
//! signature it expected:
//!
//! ```zig
//! pub const declaration: application.Declaration = .{
//!     .canvases = &.{.main},
//!     .gpu = true,
//!     .time_step = application.hertz(60),
//!     .on_close = .quit,
//!     .reload_assets = false,
//! };
//! pub fn onInit(self: *Game, ctx: application.Context(declaration)) !void { ... }
//! pub fn onDeinit(self: *Game) void { ... }
//! pub fn onUpdate(self: *Game, input: Input, time_step: std.Io.Duration) !application.Request { ... }
//! // Optional:
//! pub fn onRender(self: *Game, frame: rendering.Frame) !void { ... }
//! // Optional, unless `on_close = .ask`:
//! pub fn onEvent(self: *Game, event: WindowSystem.Event) !void { ... }
//! ```
//!
//! **`onInit` initialises the app where it lives**, so the app may keep pointers into itself. `self`
//! is undefined memory on entry, so a field-by-field `onInit` silently drops every field's default:
//! build what can fail into locals with their `errdefer`s, then assign the struct whole, once —
//! `self.* = .{ ... }`, a literal, which applies the defaults — and never one that reads `self.x`,
//! since a result location may alias what it is built from.
//!
//! A program run by the runtime names its app, its platform and a window per canvas as
//! `pub const app_desc: application.Desc` in its root module.

const interface = @import("interface.zig");
const checks = @import("check.zig");

/// What a program declares to the runtime: the app it runs, its platform, and its windows.
pub const Desc = interface.Desc;
/// What an app declares about itself: its canvases, the device, its step, what closing means.
pub const Declaration = interface.Declaration;
pub const declarationOf = interface.declarationOf;
pub const hertz = interface.hertz;
pub const CanvasName = interface.CanvasName;
/// What an app is handed in `onInit`.
pub const Context = interface.Context;
/// What `onUpdate` asks of the app's host.
pub const Request = interface.Request;
/// An app as something runs it: the app, the input it reads, and when that input's edges are cleared.
pub const Hosted = @import("hosted.zig").Hosted;
/// Whether a type is an app, as a sentence; `validate` as a compile error.
pub const check = checks.check;
pub const validate = checks.validate;
/// Whether a program's `Desc` can be run — its app, and one window per declared canvas; `validateDesc`
/// as a compile error.
pub const checkDesc = checks.checkDesc;
pub const validateDesc = checks.validateDesc;
/// A game as a dynamic library its host loads: `library.exportGame`, and `library.GameApi`, what
/// crosses between the two binaries.
pub const library = @import("library.zig");

test {
    // Zig collects tests only from files the root pulls in for analysis; a `pub const` alone is not
    // enough (root `CLAUDE.md`).
    _ = @import("interface.zig");
    _ = @import("check.zig");
    _ = @import("hosted.zig");
    _ = @import("paths.zig");
    _ = @import("library.zig");
    _ = @import("state_layout.zig");
}
