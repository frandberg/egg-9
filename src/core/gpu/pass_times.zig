//! A pass's time on the GPU: a set of slots, each filled by the render pass that names it
//! (`rendering.RenderPass.Desc.timed`), and read back once the frame that filled it has finished
//! (`Context.readPassTimes`). Per pass, because that is what every device can time: an Apple GPU
//! samples its clock only where a pass's stages begin and end, never between two draws.

const utils = @import("utils");

pub const Handle = utils.DistinctInt(.pass_times, u32);

pub const Desc = struct {
    /// How many passes a frame may time: one slot each. At least one.
    count: u32,
};

/// One pass's place in a set: what `RenderPass.Desc.timed` names. A slot is named by one pass a
/// frame at most.
pub const Slot = struct {
    times: Handle,
    index: u32,
};
