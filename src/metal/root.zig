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
    _ = @import("device/Queue.zig");
    _ = @import("recording/render_context.zig");
    _ = @import("resources/format.zig");
    _ = @import("resources/GlobalTables.zig");
    _ = @import("resources/Pipeline.zig");
    _ = @import("resources/ComputePipeline.zig");
    _ = @import("resources/resource_manager.zig");
    _ = @import("transfer/TransferContext.zig");
    _ = @import("tests/harness.zig");
    _ = @import("tests/bindless.zig");
    _ = @import("tests/buffer_address.zig");
    _ = @import("tests/buffers.zig");
    _ = @import("tests/compute.zig");
    _ = @import("tests/counters.zig");
    _ = @import("tests/mesh_shaders.zig");
    _ = @import("tests/frames.zig");
    _ = @import("tests/handles.zig");
    _ = @import("tests/indirect.zig");
    _ = @import("tests/multisample.zig");
    _ = @import("tests/pass_times.zig");
    _ = @import("tests/pipelines.zig");
    _ = @import("tests/readback.zig");
    _ = @import("tests/startup.zig");
    _ = @import("tests/targets.zig");
    _ = @import("tests/textures.zig");
    _ = @import("tests/transfer.zig");
}
