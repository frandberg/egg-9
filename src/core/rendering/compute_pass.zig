const Gpu = @import("../gpu/gpu.zig");

/// A resource a compute pass reads or writes.
pub const Resource = union(enum) {
    buffer: Gpu.Buffer.Handle,
    /// The recording frame's slot of an offscreen target.
    offscreen: Gpu.OffscreenTarget.Handle,
};

/// A compute pass: what it reads and writes besides what its dispatches reach through the global tables.
/// **Every buffer and target a shader reaches by address or table element and another pass of the frame
/// writes or reads must be named here**: the backend orders the passes of a frame by what they name, and
/// sees nothing a shader reaches otherwise.
pub const Desc = struct {
    reads: []const Resource = &.{},
    writes: []const Resource = &.{},
    /// The slot this pass's time on the GPU is recorded into, as a render pass's
    /// (`RenderPass.Desc.timed`).
    timed: ?Gpu.PassTimes.Slot = null,
};
