//! What every GPU backend is built from and no app sees: the queue of destroyed resources waiting for
//! their submissions, the global tables' element allocator, the rules shader constants keep, what a
//! backend reads from SPIR-V, and what the interface refuses of a write, a texture upload, a render pass
//! and an offscreen target. On `core`'s vocabulary alone, so each backend — `metal_api`, and those of
//! the vulkan-glfw branch — keeps the same rules by importing them.

const destruction_queue = @import("destruction_queue.zig");
pub const DestructionQueue = destruction_queue.DestructionQueue;
pub const Retire = destruction_queue.Retire;
pub const Completed = destruction_queue.Completed;
pub const Holding = destruction_queue.Holding;
pub const FrameReadings = @import("frame_readings.zig").FrameReadings;
pub const TableIndices = @import("TableIndices.zig");
pub const shader_constants = @import("shader_constants.zig");
pub const spirv = @import("spirv.zig");
pub const writes = @import("writes.zig");
pub const texture_upload = @import("texture_upload.zig");
pub const render_pass = @import("render_pass.zig");
pub const offscreen_target = @import("offscreen_target.zig");

test {
    _ = @import("destruction_queue.zig");
    _ = @import("frame_readings.zig");
    _ = @import("TableIndices.zig");
    _ = @import("shader_constants.zig");
    _ = @import("spirv.zig");
    _ = @import("writes.zig");
    _ = @import("texture_upload.zig");
    _ = @import("render_pass.zig");
    _ = @import("offscreen_target.zig");
}
