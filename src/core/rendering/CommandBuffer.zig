const math = @import("math");
const Gpu = @import("../gpu/gpu.zig");

const Buffer = Gpu.Buffer;
const Pipeline = Gpu.Pipeline;
const PipelineLayout = Gpu.PipelineLayout;
const RenderPass = @import("render_pass.zig");
const ComputePass = @import("compute_pass.zig");

const boundary = @import("../boundary/boundary.zig");

const CommandBuffer = @This();

/// What recording can fail with: the device's errors, and the recorder's own. One set, so an error
/// crosses a binary boundary by name (`core.boundary`).
pub const Error = Gpu.Context.Error || error{
    AttachmentUnavailable,
    SwapchainImageUnavailable,
    FrameAlreadyActive,
    FrameInactive,
    RenderPassSizeInvalid,
    RenderPassSamplesInvalid,
    ResolveTargetInvalid,
    ScissorInvalid,
    RenderPassInactive,
    RenderPassAlreadyActive,
    RenderPassStillActive,
    TargetNotColorAttachment,
    TargetNotDepthStencilAttachment,
    TargetIsBothAttachmentAndSampled,
    OffscreenTargetNeverRendered,
    SurfaceNeverRendered,
    OffscreenTargetNotReadable,
    OffscreenTargetNotSampled,
    ReadbackBufferTooSmall,
    ShaderConstantsRangeNotFound,
    ShaderConstantsNotCovered,
    BufferNotHostVisible,
    PipelineNotFound,
    PassTimesSlotOutOfRange,
    ComputePassInactive,
    ComputePassAlreadyActive,
    ComputePassStillActive,
    IndirectBufferInvalid,
    BufferRangeOutOfBounds,
    PipelineKindInvalid,
    PassTimesSlotRepeated,
};

ctx: *anyopaque,
vtab: *const VTab,

pub fn beginRenderPass(self: CommandBuffer, desc: RenderPass.Desc) Error!void {
    self.vtab.beginRenderPass(self.ctx, desc) catch |err| return boundary.receive(Error, err);
}

pub fn endRenderPass(self: CommandBuffer) void {
    self.vtab.endRenderPass(self.ctx);
}

/// Begin a compute pass: what follows is dispatched until `endComputePass`. One pass of either kind at
/// a time on a command buffer (`error.RenderPassAlreadyActive`, `error.ComputePassAlreadyActive`).
/// `error.ComputeUnsupported` where `Gpu.Limits.compute` is `false`.
pub fn beginComputePass(self: CommandBuffer, desc: ComputePass.Desc) Error!void {
    self.vtab.beginComputePass(self.ctx, desc) catch |err| return boundary.receive(Error, err);
}

pub fn endComputePass(self: CommandBuffer) void {
    self.vtab.endComputePass(self.ctx);
}

/// Run the bound compute pipeline in `x` by `y` by `z` groups, each of the size its shader declares.
/// Inside a compute pass (`error.ComputePassInactive`).
pub fn dispatch(self: CommandBuffer, x: u32, y: u32, z: u32) Error!void {
    self.vtab.dispatch(self.ctx, x, y, z) catch |err| return boundary.receive(Error, err);
}

/// Bind a pipeline for what follows: a graphics one inside a render pass, a compute one inside a
/// compute pass (`error.PipelineKindInvalid` for the other).
pub fn bindPipeline(self: CommandBuffer, pipeline: Pipeline.Handle) Error!void {
    self.vtab.bindPipeline(self.ctx, pipeline) catch |err| return boundary.receive(Error, err);
}

pub fn bindVertexBuffer(self: CommandBuffer, buffer: Buffer.Handle, offset: u64) Error!void {
    self.vtab.bindVertexBuffer(self.ctx, buffer, offset) catch |err| return boundary.receive(Error, err);
}

pub fn bindIndexBuffer(self: CommandBuffer, buffer: Buffer.Handle, offset: u64, index_type: IndexType) Error!void {
    self.vtab.bindIndexBuffer(self.ctx, buffer, offset, index_type) catch |err| return boundary.receive(Error, err);
}

/// The bindless table element naming `target`'s image for the frame being recorded.
///
/// An offscreen target is one image per frame slot, so sampling one means picking the right element
/// of the global texture table. A target created `sampled` holds a run of them, one per slot, from
/// creation; this says which is current, so a caller never sees a slot number or the frame depth.
/// Push the result as a shader constant and index the table with it. `error.OffscreenTargetNotSampled`
/// for a target that is not. On the recorder, not `Context`, because only the recorder knows the frame.
pub fn offscreenTextureIndex(self: CommandBuffer, target: Gpu.OffscreenTarget.Handle) Error!u32 {
    return self.vtab.offscreenTextureIndex(self.ctx, target) catch |err| return boundary.receive(Error, err);
}

/// The address of `buffer`'s allocation for the frame being recorded, for a shader to read through a
/// pointer. Push it as a shader constant.
///
/// **This is how per-frame data reaches a shader.** A dynamic buffer is one allocation per frame
/// slot, so no descriptor can name one; an address is a value, pushed fresh with each frame's draws,
/// so there is nothing to go stale and nothing to rewrite. A static buffer has one address and is
/// accepted here too.
///
/// Only `.storage` buffers are addressable (`error.BufferNotAddressable`).
pub fn gpuAddress(self: CommandBuffer, buffer: Buffer.Handle) Error!u64 {
    return self.vtab.gpuAddress(self.ctx, buffer) catch |err| return boundary.receive(Error, err);
}

/// The address of `counters`' slots for the frame being recorded, `u32`s in order, for a shader to add
/// into (`atomicAdd`) — zeroed the first time the frame asks, so what the frame's shaders add is read
/// once it has finished (`Context.readCounters`). Push it as a shader constant.
/// `error.CountersNotFound` for a set this device does not hold.
pub fn countersAddress(self: CommandBuffer, counters: Gpu.Counters.Handle) Error!u64 {
    return self.vtab.countersAddress(self.ctx, counters) catch |err| return boundary.receive(Error, err);
}

/// Begin writing `size` bytes at `offset` into the recording frame's slot of a dynamic buffer: fill
/// the returned `bytes` directly — they are the slot's mapped memory — then `endBufferWrite`, or
/// `cancelBufferWrite` on a failure in between. A buffer with no host mapping is
/// `error.BufferNotHostVisible`.
///
/// Only the recorder knows which slot is recording, so a dynamic buffer is written here and nowhere
/// else; an earlier frame may still be reading the other slots. Static buffers are written through
/// `Context.uploadBufferSlice`, on the transfer queue, not tied to a frame.
pub fn beginBufferWrite(self: CommandBuffer, buffer: Buffer.Handle, offset: u64, size: usize) Error!Buffer.WriteDesc {
    return self.vtab.beginBufferWrite(self.ctx, buffer, offset, size) catch |err| return boundary.receive(Error, err);
}

pub fn endBufferWrite(self: CommandBuffer, write: Buffer.WriteDesc) Error!void {
    self.vtab.endBufferWrite(self.ctx, write) catch |err| return boundary.receive(Error, err);
}

pub fn cancelBufferWrite(self: CommandBuffer, write: Buffer.WriteDesc) void {
    self.vtab.cancelBufferWrite(self.ctx, write);
}

/// Copy `target`'s image for this frame into a readback buffer, for `Context.readbackBytes` once the
/// frame has been submitted. Rows tightly packed, top row first — see `OffscreenTarget.computeReadbackSize`.
///
/// Outside a render pass: a copy is a transfer, and dynamic rendering forbids one between begin and
/// end. The target must have been created `readable` and rendered to earlier in this frame or before.
///
/// Here rather than on `Context` for the reason `offscreenTextureIndex` is: a target is one image per
/// frame slot, and only the recorder knows which one this frame drew into.
pub fn copyOffscreenTargetToBuffer(self: CommandBuffer, target: Gpu.OffscreenTarget.Handle, buffer: Buffer.Handle) Error!void {
    self.vtab.copyOffscreenTargetToBuffer(self.ctx, target, buffer) catch |err| return boundary.receive(Error, err);
}

/// Copy this frame's image of `surface` — what the frame presents there — into a readback buffer, for
/// `Context.readbackBytes` once the frame has been submitted. Rows tightly packed, top row first, in
/// the surface's format (`Context.surfaceFormat`): its channels in that format's order and encoding.
/// The buffer holds `OffscreenTarget.computeReadbackSize(size, .{ .color = format })` bytes for the
/// surface's `Context.surfaceSize`.
///
/// Outside a pass, as `copyOffscreenTargetToBuffer`, and after the passes that drew the surface this
/// frame: on this command buffer, or one vended after theirs, since a frame's buffers run in the order
/// they were vended. `error.SurfaceNeverRendered` when no pass of this frame drew the surface, whose
/// image is undefined until one does; `error.AttachmentUnavailable` when the frame has no image of it
/// — its window hidden or minimized, or no pixels — and shows nothing there.
pub fn copySurfaceToBuffer(self: CommandBuffer, surface: Gpu.Surface.Handle, buffer: Buffer.Handle) Error!void {
    self.vtab.copySurfaceToBuffer(self.ctx, surface, buffer) catch |err| return boundary.receive(Error, err);
}

/// Restrict the draws that follow to `rect`, in pixels from the attachment's top-left, until the next
/// call or the end of the render pass. `beginRenderPass` resets it to the whole render area, so a pass
/// that never calls this draws everywhere.
///
/// What a UI clips with: every ImGui draw command carries a clip rectangle. Negative origins are
/// `error.ScissorInvalid` rather than clamped — a caller computing one has a bug worth seeing — but
/// a rect extending past the attachment is legal and simply clips there.
pub fn setScissor(self: CommandBuffer, rect: math.Recti) Error!void {
    self.vtab.setScissor(self.ctx, rect) catch |err| return boundary.receive(Error, err);
}

/// Push `bytes` at `offset` into `layout`'s shader constants, for the draws that follow.
///
/// The push reaches every stage of every `PipelineLayout.Desc.shader_constants` range it overlaps, so
/// for each of those stages the ranges visible to it must cover all of it:
/// `error.ShaderConstantsNotCovered` otherwise, and `error.ShaderConstantsRangeNotFound` for a push
/// that overlaps no range.
pub fn setShaderConstants(self: CommandBuffer, layout: PipelineLayout.Handle, offset: u32, bytes: []const u8) Error!void {
    self.vtab.setShaderConstants(self.ctx, layout, offset, bytes) catch |err| return boundary.receive(Error, err);
}

pub fn draw(self: CommandBuffer, vertex_count: u32, instance_count: u32, first_vertex: u32, first_instance: u32) Error!void {
    self.vtab.draw(self.ctx, vertex_count, instance_count, first_vertex, first_instance) catch |err| return boundary.receive(Error, err);
}

/// What `drawIndirect` reads at its offset in its buffer: Vulkan's `VkDrawIndirectCommand` and Metal's
/// `MTLDrawPrimitivesIndirectArguments` alike.
pub const DrawIndirectArgs = extern struct {
    vertex_count: u32,
    instance_count: u32,
    first_vertex: u32,
    first_instance: u32,
};

/// What `drawIndexedIndirect` reads: Vulkan's `VkDrawIndexedIndirectCommand` and Metal's
/// `MTLDrawIndexedPrimitivesIndirectArguments` alike.
pub const DrawIndexedIndirectArgs = extern struct {
    index_count: u32,
    instance_count: u32,
    first_index: u32,
    vertex_offset: i32,
    first_instance: u32,
};

/// A draw whose arguments are read from `buffer` at `offset` when it runs (`DrawIndirectArgs`): what a
/// pass before it wrote, a compute pass's count among them. `buffer` is a `.storage` one holding the
/// arguments at `offset` (`error.IndirectBufferInvalid`); its recording frame's slot for a dynamic one.
/// `error.ComputeUnsupported` where `Gpu.Limits.compute` is `false`.
pub fn drawIndirect(self: CommandBuffer, buffer: Buffer.Handle, offset: u64) Error!void {
    self.vtab.drawIndirect(self.ctx, buffer, offset) catch |err| return boundary.receive(Error, err);
}

/// What `drawMeshIndirect` reads: Vulkan's `VkDrawMeshTasksIndirectCommandEXT` and Metal's
/// `MTLDispatchThreadgroupsIndirectArguments` alike — how many threadgroups run along each axis.
pub const DrawMeshIndirectArgs = extern struct {
    group_count_x: u32,
    group_count_y: u32,
    group_count_z: u32,
};

/// The bound mesh pipeline's threadgroups (`Pipeline.Primitives.mesh`), as many as `buffer` holds at
/// `offset` when the draw runs (`DrawMeshIndirectArgs`): what a pass before it wrote, a compute pass's
/// count among them. `buffer` is a `.storage` one holding the arguments at `offset`
/// (`error.IndirectBufferInvalid`); its recording frame's slot for a dynamic one. A pipeline bound
/// whose primitives are vertices is `error.PipelineKindInvalid`, as a mesh pipeline is to `draw` and
/// its kin, and none bound `error.PipelineNotFound`. `error.MeshShadersUnsupported` where
/// `Gpu.Limits.mesh_shaders` is `false`.
pub fn drawMeshIndirect(self: CommandBuffer, buffer: Buffer.Handle, offset: u64) Error!void {
    self.vtab.drawMeshIndirect(self.ctx, buffer, offset) catch |err| return boundary.receive(Error, err);
}

/// `drawIndirect` with the bound index buffer (`DrawIndexedIndirectArgs`).
pub fn drawIndexedIndirect(self: CommandBuffer, buffer: Buffer.Handle, offset: u64) Error!void {
    self.vtab.drawIndexedIndirect(self.ctx, buffer, offset) catch |err| return boundary.receive(Error, err);
}

/// `size` bytes of `buffer` from `offset` set to zero when the frame runs, before what is recorded
/// after it — a counter a dispatch adds to, cleared each frame. Outside any pass
/// (`error.RenderPassStillActive`, `error.ComputePassStillActive`); the range inside the buffer
/// (`error.BufferRangeOutOfBounds`). `error.ComputeUnsupported` where `Gpu.Limits.compute` is `false`.
pub fn clearBuffer(self: CommandBuffer, buffer: Buffer.Handle, offset: u64, size: u64) Error!void {
    self.vtab.clearBuffer(self.ctx, buffer, offset, size) catch |err| return boundary.receive(Error, err);
}

pub fn drawIndexed(self: CommandBuffer, index_count: u32, instance_count: u32, first_index: u32, vertex_offset: i32, first_instance: u32) Error!void {
    self.vtab.drawIndexed(self.ctx, index_count, instance_count, first_index, vertex_offset, first_instance) catch |err| return boundary.receive(Error, err);
}

pub const VTab = struct {
    beginRenderPass: *const fn (*anyopaque, RenderPass.Desc) Error!void,
    endRenderPass: *const fn (*anyopaque) void,
    bindPipeline: *const fn (*anyopaque, Pipeline.Handle) Error!void,
    bindVertexBuffer: *const fn (*anyopaque, Buffer.Handle, u64) Error!void,
    bindIndexBuffer: *const fn (*anyopaque, Buffer.Handle, u64, IndexType) Error!void,
    offscreenTextureIndex: *const fn (*anyopaque, Gpu.OffscreenTarget.Handle) Error!u32,
    gpuAddress: *const fn (*anyopaque, Buffer.Handle) Error!u64,
    countersAddress: *const fn (*anyopaque, Gpu.Counters.Handle) Error!u64,
    beginBufferWrite: *const fn (*anyopaque, Buffer.Handle, u64, usize) Error!Buffer.WriteDesc,
    endBufferWrite: *const fn (*anyopaque, Buffer.WriteDesc) Error!void,
    cancelBufferWrite: *const fn (*anyopaque, Buffer.WriteDesc) void,
    copyOffscreenTargetToBuffer: *const fn (*anyopaque, Gpu.OffscreenTarget.Handle, Buffer.Handle) Error!void,
    copySurfaceToBuffer: *const fn (*anyopaque, Gpu.Surface.Handle, Buffer.Handle) Error!void,
    setScissor: *const fn (*anyopaque, math.Recti) Error!void,
    setShaderConstants: *const fn (*anyopaque, PipelineLayout.Handle, u32, []const u8) Error!void,
    draw: *const fn (*anyopaque, u32, u32, u32, u32) Error!void,
    drawIndexed: *const fn (*anyopaque, u32, u32, u32, i32, u32) Error!void,
    beginComputePass: *const fn (*anyopaque, ComputePass.Desc) Error!void,
    endComputePass: *const fn (*anyopaque) void,
    dispatch: *const fn (*anyopaque, u32, u32, u32) Error!void,
    drawIndirect: *const fn (*anyopaque, Buffer.Handle, u64) Error!void,
    drawIndexedIndirect: *const fn (*anyopaque, Buffer.Handle, u64) Error!void,
    drawMeshIndirect: *const fn (*anyopaque, Buffer.Handle, u64) Error!void,
    clearBuffer: *const fn (*anyopaque, Buffer.Handle, u64, u64) Error!void,
};

pub const IndexType = enum {
    u16,
    u32,
};
