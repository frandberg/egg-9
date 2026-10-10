const backend = @import("backend.zig");
pub const Backend = backend.Backend;
pub const Loader = @import("Loader.zig");

test {
    // Zig collects tests only from files the root pulls in for analysis — without this the
    // `test-gpu` binary builds, reports success and runs nothing. Every file under `src/vulkan/`,
    // whether it has tests today or not, following `src/engine/root.zig`: naming only the ones that
    // do is how a later test silently runs nowhere.
    _ = @import("backend.zig");
    _ = @import("common.zig");
    _ = @import("core.zig");
    _ = @import("DynamicLibrary.zig");
    _ = @import("format.zig");
    _ = @import("Loader.zig");
    _ = @import("Queue.zig");
    _ = @import("testing.zig");
    _ = @import("TransferContext.zig");
    _ = @import("window_system_integration.zig");
    _ = @import("renderer/FrameContext.zig");
    _ = @import("renderer/RenderContext.zig");
    _ = @import("renderer/RenderPass.zig");
    _ = @import("Resources/Buffer.zig");
    _ = @import("Resources/CommandPool.zig");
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
}
