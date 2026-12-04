//! The Metal backend: `core`'s GPU interface on Metal, through darwin-zig's bindings
//! (`src/metal/CLAUDE.md`).

const backend = @import("backend.zig");
pub const Backend = backend.Backend;
pub const default_log_scope_level = backend.default_log_scope_level;
/// The headless device harness, for tests outside this module. Test builds only: anything else that
/// names it is a compile error, so it can never reach an app.
pub const testing = if (@import("builtin").is_test) @import("tests/harness.zig") else @compileError("metal.testing is for test builds");

test {
    // Every file under `src/metal/` is named, tests or not, so a test written later runs the day it is
    // written (root `CLAUDE.md`, `### Testing`).
    _ = @import("backend.zig");
    _ = @import("device/Device.zig");
    _ = @import("tests/harness.zig");
    _ = @import("tests/startup.zig");
}
