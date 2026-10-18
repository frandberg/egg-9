const backend = @import("backend.zig");
pub const Backend = backend.Backend;
pub const Loader = @import("device/Loader.zig");
/// What a window system presenting through this backend supplies: see `Wsi.zig`.
pub const Wsi = @import("Wsi.zig");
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
    _ = @import("Wsi.zig");
    _ = @import("device/DynamicLibrary.zig");
    _ = @import("device/Loader.zig");
    _ = @import("device/core.zig");
    _ = @import("device/Queue.zig");
    _ = @import("renderer/CommandPool.zig");
    _ = @import("renderer/FrameContext.zig");
    _ = @import("renderer/RenderContext.zig");
    _ = @import("renderer/RenderPass.zig");
    _ = @import("transfer/TransferContext.zig");
    _ = @import("Resources/Buffer.zig");
    _ = @import("Resources/format.zig");
    _ = @import("Resources/GlobalTables.zig");
    _ = @import("Resources/Image.zig");
    _ = @import("Resources/Manager.zig");
    _ = @import("Resources/memory_usage.zig");
    _ = @import("Resources/Pipeline.zig");
    _ = @import("Resources/PipelineLayout.zig");
    _ = @import("Resources/Sampler.zig");
    _ = @import("Resources/ShaderData.zig");
    _ = @import("Resources/Swapchain.zig");
    _ = @import("Resources/Target.zig");
    _ = @import("Resources/Texture.zig");
    // The device tests. Their own files rather than beside the code: they reach nothing private, they
    // each exercise several of the files above, and in place they made up a quarter of
    // `RenderContext.zig`.
    _ = @import("tests/harness.zig");
    _ = @import("tests/bindless.zig");
    _ = @import("tests/buffer_address.zig");
    _ = @import("tests/buffers.zig");
    _ = @import("tests/frames.zig");
    _ = @import("tests/limits.zig");
    _ = @import("tests/readback.zig");
    _ = @import("tests/textures.zig");
}
