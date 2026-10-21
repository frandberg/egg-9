const backend = @import("backend.zig");
pub const Backend = backend.Backend;
/// The scope of every line the backend logs, for a program's root to give `VulkanConfig.log_level`
/// (`std_options.log_scope_levels`).
pub const log_scope = backend.log_scope;
pub const Loader = @import("device/Loader.zig");
/// What a window system presenting through this backend supplies: see `Wsi.zig`.
pub const Wsi = @import("device/Wsi.zig");
/// Which queue family uploads are submitted on — `Backend.init` is handed it, and
/// `readTransferQueuePreference` reads it from `EGG9_TRANSFER_QUEUE` for whoever holds the
/// environment. See `device/Queue.zig`.
pub const TransferQueuePreference = @import("device/Queue.zig").TransferQueuePreference;
pub const readTransferQueuePreference = @import("device/Queue.zig").readTransferQueuePreference;
/// The headless device harness, for tests outside this module (`tests/rendering/golden.zig`). Test
/// builds only: anything else that names it is a compile error, so it can never reach an app.
pub const testing = if (@import("builtin").is_test) @import("tests/harness.zig") else @compileError("vulkan.testing is for test builds");

test {
    // Zig collects tests only from files the root pulls in for analysis — without this the
    // `test-gpu` binary builds, reports success and runs nothing. Every file under `src/vulkan/`,
    // whether it has tests today or not, following `src/engine/root.zig`: naming only the ones that
    // do is how a later test silently runs nowhere.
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
    _ = @import("resources/shader_data.zig");
    _ = @import("resources/swapchain.zig");
    _ = @import("resources/offscreen_target.zig");
    _ = @import("resources/Texture.zig");
    // The device tests. Their own files rather than beside the code: they reach nothing private, they
    // each exercise several of the files above, and in place they made up a quarter of
    // `render_context.zig`.
    _ = @import("tests/harness.zig");
    _ = @import("tests/bindless.zig");
    _ = @import("tests/buffer_address.zig");
    _ = @import("tests/buffers.zig");
    _ = @import("tests/frames.zig");
    _ = @import("tests/limits.zig");
    _ = @import("tests/readback.zig");
    _ = @import("tests/textures.zig");
}
