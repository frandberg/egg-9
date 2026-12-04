//! What every GPU backend is built from and no app sees: the queue of destroyed resources waiting for
//! their submissions, and the global tables' element allocator. Pure `std`, so each backend —
//! `vulkan_api`, `metal_api` — keeps the same rules by importing them.

const destruction_queue = @import("destruction_queue.zig");
pub const DestructionQueue = destruction_queue.DestructionQueue;
pub const Retire = destruction_queue.Retire;
pub const Completed = destruction_queue.Completed;
pub const TableIndices = @import("TableIndices.zig");

test {
    _ = @import("destruction_queue.zig");
    _ = @import("TableIndices.zig");
}
