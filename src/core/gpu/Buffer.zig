const utils = @import("utils");
const Write = @import("Write.zig");

pub const Handle = utils.DistinctInt(.buffer, u32);

pub const WriteHandle = Write.Handle;

pub const WriteDesc = struct {
    handle: WriteHandle,
    bytes: []u8,
};

pub const Binding = enum(u8) {
    vertex,
    index,
    uniform,
    /// Read and written by shaders, and **addressable**: `Context.gpuAddress` and
    /// `CommandBuffer.gpuAddress` hand out its address for a shader to dereference, which is how
    /// per-frame data reaches a shader without a descriptor — see `CommandBuffer.gpuAddress`.
    storage,
};
