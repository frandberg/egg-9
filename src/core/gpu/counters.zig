//! Counters a frame's shaders add into on the GPU: a set of `u32` slots, zeroed for each frame that asks
//! for them (`rendering.CommandBuffer.countersAddress`) and read back once that frame has finished
//! (`Context.readCounters`) — what a choice made on the GPU, a cull keeping what it draws, reports to the
//! CPU without a stall.

const utils = @import("utils");

pub const Handle = utils.DistinctInt(.counters, u32);

pub const Desc = struct {
    /// How many counters, a `u32` each. At least one.
    count: u32,
};
