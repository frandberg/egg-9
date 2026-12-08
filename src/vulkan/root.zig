const backend = @import("backend.zig");
pub const Backend = backend.Backend;
pub const default_log_scope_level = backend.default_log_scope_level;
pub const Loader = @import("device/Loader.zig");
/// What a window system presenting through this backend supplies: see `Wsi.zig`.
pub const Wsi = @import("device/Wsi.zig");
/// Which queue family uploads are submitted on — `Backend.init` is handed it, and
/// `readTransferQueuePreference` reads it from `EGG9_TRANSFER_QUEUE` for whoever holds the
/// environment. See `device/Queue.zig`.
pub const TransferQueuePreference = @import("device/Queue.zig").TransferQueuePreference;
pub const readTransferQueuePreference = @import("device/Queue.zig").readTransferQueuePreference;
/// The headless device harness, for tests outside this module (`tests/rendering/renderer2d.zig`). Test
/// builds only: anything else that names it is a compile error, so it can never reach an app.
pub const testing = if (@import("builtin").is_test) @import("tests/harness.zig") else @compileError("vulkan.testing is for test builds");

test {
    // Zig collects tests only from files the root pulls in for analysis — without this the
    // `test-gpu` binary builds, reports success and runs nothing. Every file under `src/vulkan/` is
    // named, tests or not, so a test written later runs the day it is written.
    _ = @import("backend.zig");
    _ = @import("device/Wsi.zig");
    _ = @import("device/Loader.zig");
    _ = @import("device/device.zig");
    _ = @import("device/Queue.zig");
    _ = @import("recording/per_frame_command_pool.zig");
    _ = @import("recording/FrameContext.zig");
    _ = @import("recording/render_context.zig");
    _ = @import("recording/render_pass.zig");
    _ = @import("transfer/TransferContext.zig");
    _ = @import("resources/Buffer.zig");
    _ = @import("resources/format.zig");
    _ = @import("resources/GlobalTables.zig");
    _ = @import("resources/Image.zig");
    _ = @import("resources/resource_manager.zig");
    _ = @import("resources/memory_usage.zig");
    _ = @import("resources/Pipeline.zig");
    _ = @import("resources/PipelineLayout.zig");
    _ = @import("resources/Sampler.zig");
    _ = @import("resources/swapchain.zig");
    _ = @import("resources/offscreen_target.zig");
    _ = @import("resources/Texture.zig");
    // The device tests, in files of their own: they reach nothing private and each exercises several
    // of the files above (root `CLAUDE.md`, `### Testing`).
    _ = @import("tests/harness.zig");
    _ = @import("tests/bindless.zig");
    _ = @import("tests/buffer_address.zig");
    _ = @import("tests/buffers.zig");
    _ = @import("tests/compute.zig");
    _ = @import("tests/counters.zig");
    _ = @import("tests/mesh_shaders.zig");
    _ = @import("tests/frames.zig");
    _ = @import("tests/handles.zig");
    _ = @import("tests/limits.zig");
    _ = @import("tests/multisample.zig");
    _ = @import("tests/pass_times.zig");
    _ = @import("tests/pipelines.zig");
    _ = @import("tests/readback.zig");
    _ = @import("tests/startup.zig");
    _ = @import("tests/targets.zig");
    _ = @import("tests/textures.zig");
    _ = @import("tests/transfer.zig");
}
