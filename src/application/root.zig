//! The contract between an app and whatever runs it. An app is a struct type that declares what it
//! needs (`Declaration`), is handed it in `onInit` (`Context`), and asks its host for things through
//! what `onUpdate` returns (`Request`) — to quit, or to have the next frame written as a PNG
//! (`Request.capture`). Hosts run it as a `Hosted`: the runtime runs a program's app,
//! and the editor runs the game it plays in the same way. A game is written once for both.
//!
//! An app is these declarations on its type; `check` names any that is missing or mistyped, with the
//! signature it expected:
//!
//! ```zig
//! pub const declaration: application.Declaration = .{
//!     .canvases = &.{.main},
//!     .gpu = true,
//!     .audio = false,
//!     .time_step = application.hertz(60),
//!     .on_close = .quit,
//!     .reload_assets = false,
//!     .start_scene = true,
//! };
//! // With `start_scene = false`, `onInit` takes no third parameter.
//! pub fn onInit(self: *Game, ctx: application.Context(declaration), start_scene: asset.SceneHandle) InitError!void { ... }
//! pub fn onDeinit(self: *Game) void { ... }
//! pub fn onUpdate(self: *Game, input: Input, time_step: std.Io.Duration) UpdateError!application.Request { ... }
//! // Optional:
//! pub fn onRender(self: *Game, frame: rendering.Frame, step_fraction: f32) RenderError!void { ... }
//! // Optional, unless `on_close = .ask`:
//! pub fn onEvent(self: *Game, event: WindowSystem.Event) EventError!void { ... }
//! ```
//!
//! **Each callback names its error set**, exactly what it can return (`pub const InitError = …`), as
//! every public function does; a host passes it on as it is (`Hosted`'s `StartError` and the rest).
//!
//! **`onInit` initializes the app where it lives**, so the app may keep pointers into itself. On
//! entry every field that has a default holds it, and every other field is undefined until `onInit`
//! sets it. Build what can fail into locals with their `errdefer`s, then assign them — field by field,
//! or the struct whole, `self.* = .{ ... }`, a literal that never reads `self.x`, since a result
//! location may alias what it is built from.
//!
//! **An app declaring `start_scene` is handed the scene it starts on**, which its host chooses, and
//! loads it itself; one it has no use for is its to refuse, as an error from `onInit`.
//!
//! A program run by the runtime names its app, its platform, a window per canvas and the scene it
//! starts on as `pub const app_desc: application.Desc` in its root module.

const interface = @import("interface.zig");
const checks = @import("check.zig");

/// What a program declares to the runtime: the app it runs, its platform, its windows and the scene it
/// starts on.
pub const Desc = interface.Desc;
/// What an app declares about itself: its canvases, the device, audio, its step, what closing means,
/// whether it reloads assets and whether it starts on a scene.
pub const Declaration = interface.Declaration;
/// `onInit`'s third parameter, the scene an app starts on: `asset.SceneHandle`, or `void` for an app
/// declaring no start scene.
pub const StartScene = interface.StartScene;
pub const declarationOf = interface.declarationOf;
pub const hertz = interface.hertz;
pub const CanvasName = interface.CanvasName;
/// What an app is handed in `onInit`.
pub const Context = interface.Context;
/// What `onUpdate` asks of the app's host.
pub const Request = interface.Request;
/// What a host does with `Request.capture`: `capture.Captures`, the paths asked for, and
/// `capture.writePng`, a frame read back written as a PNG.
pub const capture = @import("capture.zig");
/// An app as something runs it: the app, the input it reads, and when that input's edges are cleared.
pub const Hosted = @import("hosted.zig").Hosted;
/// Whether a type is an app, as a sentence; `validate` as a compile error.
pub const check = checks.check;
pub const validate = checks.validate;
/// Whether a program's `Desc` can be run — its app, one window per declared canvas, and a start scene
/// exactly when the app declares one; `validateDesc` as a compile error.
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
    _ = @import("capture.zig");
}
