//! What every GPU backend is built from and no app sees: the queue of destroyed resources waiting for
//! their submissions, the global tables' element allocator, the rules shader constants keep, and what a backend reads from SPIR-V. On
//! `core`'s vocabulary alone, so each backend — `vulkan_api`, `metal_api` — keeps the same rules by
//! importing them.

const destruction_queue = @import("destruction_queue.zig");
pub const DestructionQueue = destruction_queue.DestructionQueue;
pub const Retire = destruction_queue.Retire;
pub const Completed = destruction_queue.Completed;
pub const TableIndices = @import("TableIndices.zig");
pub const shader_constants = @import("shader_constants.zig");
pub const spirv = @import("spirv.zig");

test {
    _ = @import("destruction_queue.zig");
    _ = @import("TableIndices.zig");
    _ = @import("shader_constants.zig");
    _ = @import("spirv.zig");
}
