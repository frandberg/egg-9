//! The GPU device: buffers, textures, samplers, shader data, pipelines and offscreen targets, uploads
//! on the transfer queue and readback. Everything here is independent of frames; what needs the
//! frame being recorded is on `rendering.CommandBuffer`.
//!
//! # Destroying resources
//!
//! **Seven calls that destroy wait for the device to go idle**, because a submitted command may still
//! refer to what they destroy: `destroyBuffer`, `destroyTexture` and `destroyOffscreenTarget` free
//! memory an in-flight frame may be reading, and `destroyPipeline`, `destroySampler`,
//! `destroyShaderDataSetPool` and `freeShaderDataSet` (the sets that frame binds) are named by its
//! commands. `destroyPipelineLayout` and `destroyShaderDataLayout` do not wait: a layout is consumed
//! when commands are recorded. A wait costs a full pipeline drain, so destroy at load and teardown
//! boundaries, not every frame.
//!
//! `writeShaderData` waits too when it writes a binding that is not `bindless`, which must not change
//! under a submitted frame binding its set. Neither wait covers the frame still being recorded: a set
//! it has bound is not written or freed until it is submitted.
//!
//! None of them fail. A resource that was never created, or was already destroyed, is logged as an
//! error and ignored. Handles are never reused, so a stale one misses rather than aliasing something
//! live.
//!
//! # Handles
//!
//! **The implementation mints the handle a `create*` returns**, one counter per handle type in the
//! binary that keeps the resources, so handles stay unique when a game loaded as a library calls its
//! host's device (`src/core/CLAUDE.md`).

const std = @import("std");
const math = @import("math");
const Surface = @import("surface.zig");
const Buffer = @import("buffer.zig");
const PipelineLayout = @import("pipeline_layout.zig");
const OffscreenTarget = @import("offscreen_target.zig");
const Pipeline = @import("pipeline.zig");
const Texture = @import("texture.zig");
const Sampler = @import("sampler.zig");
const ShaderData = @import("shader_data.zig");
const Limits = @import("Limits.zig");
const fmt = @import("format.zig");
const Format = fmt.Format;

const boundary = @import("../boundary/boundary.zig");

const Context = @This();

/// What the device's calls can fail with: one set for the interface, so an error crosses a binary
/// boundary by name (`core.boundary`). A backend's own errors past these — Vulkan's extension results —
/// arrive as `error.Unexpected`, their names logged where they happened.
pub const Error = error{
    OutOfMemory,
    OutOfHostMemory,
    OutOfDeviceMemory,
    DeviceLost,
    MemoryMapFailed,
    BufferAlreadyExists,
    BufferNotAddressable,
    BufferNotFound,
    BufferNotReadable,
    DynamicBufferNeedsFrameScopedWrite,
    CapacityExceeded,
    EmptyUpload,
    UploadOutOfBounds,
    UploadTooLarge,
    StagingBufferNotMapped,
    StagingMemoryBudgetExceeded,
    NoAvailableTransferBatchSlot,
    InvalidWriteKind,
    StaleHandle,
    InvalidHandle,
    TextureAlreadyExists,
    TextureNotFound,
    TextureTableFull,
    TextureAlreadyWritten,
    InvalidMipLevels,
    InvalidTextureRowPitch,
    InvalidTextureSize,
    InvalidTextureUploadSize,
    UnsupportedTextureUploadFormat,
    UnsupportedFormat,
    FormatNotSupported,
    UsageNotSupported,
    SamplerAlreadyExists,
    SamplerNotFound,
    SamplerTableFull,
    ShaderDataLayoutAlreadyExists,
    ShaderDataLayoutNotFound,
    ShaderDataSetPoolAlreadyExists,
    ShaderDataSetPoolFull,
    ShaderDataSetPoolNotFound,
    ShaderDataSetAlreadyExists,
    ShaderDataSetNotFound,
    ShaderDataArrayElementOutOfBounds,
    ShaderDataBindingKindMismatch,
    ShaderDataBindingNotFound,
    EmptyShaderDataBinding,
    EmptyShaderDataVisibility,
    EmptyShaderConstantsRange,
    EmptyShaderConstantsVisibility,
    PipelineLayoutAlreadyExists,
    PipelineLayoutNotFound,
    PipelineAlreadyExists,
    GraphicsPipelineIncomplete,
    MissingColorFormat,
    MissingFragmentShaderCode,
    MissingVertexShaderCode,
    InvalidVertexStride,
    OffscreenTargetAlreadyExists,
    OffscreenTargetNotFound,
    InvalidOffscreenTargetSize,
    StencilNotSupported,
    ReadbackFormatUnsupported,
    MissingSurface,
    Unexpected,
};

ctx: *anyopaque,
vtab: *const VTab,

pub fn limits(self: Context) Limits {
    return self.vtab.limits(self.ctx);
}

pub fn surfaceSize(self: Context, surface_handle: Surface.Handle) Error!math.Size2Du {
    return self.vtab.surfaceSize(self.ctx, surface_handle) catch |err| return boundary.receive(Error, err);
}

pub fn surfaceFormat(self: Context, surface_handle: Surface.Handle) Error!Format.Color {
    return self.vtab.surfaceFormat(self.ctx, surface_handle) catch |err| return boundary.receive(Error, err);
}

pub fn createStaticBuffer(self: Context, binding: Buffer.Binding, size: usize) Error!Buffer.Handle {
    return self.vtab.createStaticBuffer(self.ctx, binding, size) catch |err| return boundary.receive(Error, err);
}

pub fn createDynamicBuffer(self: Context, binding: Buffer.Binding, size: usize) Error!Buffer.Handle {
    return self.vtab.createDynamicBuffer(self.ctx, binding, size) catch |err| return boundary.receive(Error, err);
}

/// A static storage buffer's address, for a shader to read through a pointer
/// (`GL_EXT_buffer_reference`) rather than a descriptor. Stable for the buffer's lifetime.
///
/// A dynamic buffer is one allocation per frame slot and so has one address per slot; asking here
/// is `error.DynamicBufferNeedsFrameScopedWrite`, for the reason `beginBufferWrite` gives it — use
/// `CommandBuffer.gpuAddress`. Any binding but `.storage` is `error.BufferNotAddressable`.
pub fn gpuAddress(self: Context, buffer_handle: Buffer.Handle) Error!u64 {
    return self.vtab.gpuAddress(self.ctx, buffer_handle) catch |err| return boundary.receive(Error, err);
}

/// Begin a staged write of `size` bytes at `offset` into a static buffer: fill the returned `bytes`,
/// then `endBufferWrite`, or `cancelBufferWrite` on a failure in between. The copy runs on the
/// transfer queue, not tied to a frame. A dynamic buffer is
/// `error.DynamicBufferNeedsFrameScopedWrite`: write it through `CommandBuffer.beginBufferWrite`.
pub fn beginBufferWrite(self: Context, buffer_handle: Buffer.Handle, offset: u64, size: usize) Error!Buffer.WriteDesc {
    return self.vtab.beginBufferWrite(self.ctx, buffer_handle, offset, size) catch |err| return boundary.receive(Error, err);
}

pub fn endBufferWrite(self: Context, write: Buffer.WriteDesc) Error!void {
    self.vtab.endBufferWrite(self.ctx, write) catch |err| return boundary.receive(Error, err);
}

pub fn cancelBufferWrite(self: Context, write: Buffer.WriteDesc) void {
    self.vtab.cancelBufferWrite(self.ctx, write);
}

pub fn uploadBuffer(self: Context, buffer_handle: Buffer.Handle, offset: u64, size: usize, reader: *std.Io.Reader) (Error || std.Io.Reader.Error)!void {
    const write = try self.beginBufferWrite(buffer_handle, offset, size);
    errdefer self.cancelBufferWrite(write);

    try reader.readSliceAll(write.bytes);
    try self.endBufferWrite(write);
}

pub fn uploadBufferSlice(self: Context, comptime T: type, buffer_handle: Buffer.Handle, offset: u64, values: []const T) Error!void {
    const bytes = std.mem.sliceAsBytes(values);
    const write = try self.beginBufferWrite(buffer_handle, offset, bytes.len);
    errdefer self.cancelBufferWrite(write);

    @memcpy(write.bytes, bytes);
    try self.endBufferWrite(write);
}

/// A buffer `CommandBuffer.copyOffscreenTargetToBuffer` copies into, for the CPU to read with
/// `readbackBytes`. Size it with `OffscreenTarget.computeReadbackSize`. Destroyed with `destroyBuffer`.
pub fn createReadbackBuffer(self: Context, size: usize) Error!Buffer.Handle {
    return self.vtab.createReadbackBuffer(self.ctx, size) catch |err| return boundary.receive(Error, err);
}

/// What the last copy into a readback buffer wrote, valid until the next one.
///
/// **Stalls the device**, the same blunt instrument as the stalling `destroy*` calls: there is no
/// per-copy ticket to wait on, and a readback is a screenshot or a test, not a per-frame operation.
/// The copy must be in a frame that has already been submitted — one recorded into the frame still
/// recording has not run yet, and this cannot tell.
pub fn readbackBytes(self: Context, buffer_handle: Buffer.Handle) Error![]const u8 {
    return self.vtab.readbackBytes(self.ctx, buffer_handle) catch |err| return boundary.receive(Error, err);
}

pub fn destroyBuffer(self: Context, buffer_handle: Buffer.Handle) void {
    self.vtab.destroyBuffer(self.ctx, buffer_handle);
}

pub fn createTexture(self: Context, desc: Texture.Desc) Error!Texture.Handle {
    return self.vtab.createTexture(self.ctx, desc) catch |err| return boundary.receive(Error, err);
}

/// Begin the staged write that fills a texture: fill each level's `bytes`, then `endTextureWrite`, or
/// `cancelTextureWrite` on a failure in between. The copy runs on the transfer queue, not tied to a
/// frame; the texture is safe to sample once `completedUploads` reaches the ticket that covers it.
///
/// **A texture is written once.** A second write, or a second begun while the first is open, is
/// `error.TextureAlreadyWritten`: by then frames may be sampling it, and a copy on the transfer queue
/// cannot be ordered against them. To change what a texture holds, create another.
pub fn beginTextureWrite(self: Context, texture_handle: Texture.Handle, desc: Texture.UploadDesc) Error!Texture.WriteDesc {
    return self.vtab.beginTextureWrite(self.ctx, texture_handle, desc) catch |err| return boundary.receive(Error, err);
}

pub fn endTextureWrite(self: Context, write: Texture.WriteDesc) Error!void {
    self.vtab.endTextureWrite(self.ctx, write) catch |err| return boundary.receive(Error, err);
}

pub fn cancelTextureWrite(self: Context, write: Texture.WriteDesc) void {
    self.vtab.cancelTextureWrite(self.ctx, write);
}

/// Level 0's texels in `size`, as tight rows, in one call. A mip chain is written through
/// `beginTextureWrite`, one slice per level.
pub fn uploadTextureSlice(self: Context, texture_handle: Texture.Handle, size: math.Size2Du, write_bytes: []const u8) Error!void {
    const write = try self.beginTextureWrite(texture_handle, .{ .region = .{ .size = size } });
    errdefer self.cancelTextureWrite(write);

    @memcpy(write.levels.constSlice()[0].bytes, write_bytes);
    try self.endTextureWrite(write);
}

/// The texture's element in the device's global texture table: what a shader indexes
/// `u_textures[]` with (`src/core/gpu/bindless.glsl`). Assigned at `createTexture`, stable until
/// `destroyTexture`, and the same for every pipeline — there is one table per device, not one per
/// render system. Push it as a shader constant or store it in per-draw data.
pub fn textureIndex(self: Context, texture_handle: Texture.Handle) Error!u32 {
    return self.vtab.textureIndex(self.ctx, texture_handle) catch |err| return boundary.receive(Error, err);
}

pub fn destroyTexture(self: Context, texture_handle: Texture.Handle) void {
    self.vtab.destroyTexture(self.ctx, texture_handle);
}

pub fn createSampler(self: Context, desc: Sampler.Desc) Error!Sampler.Handle {
    return self.vtab.createSampler(self.ctx, desc) catch |err| return boundary.receive(Error, err);
}

/// The sampler's element in the device's global sampler table, `u_samplers[]`. As `textureIndex`.
pub fn samplerIndex(self: Context, sampler_handle: Sampler.Handle) Error!u32 {
    return self.vtab.samplerIndex(self.ctx, sampler_handle) catch |err| return boundary.receive(Error, err);
}

pub fn destroySampler(self: Context, sampler_handle: Sampler.Handle) void {
    self.vtab.destroySampler(self.ctx, sampler_handle);
}

pub fn createShaderDataLayout(self: Context, desc: ShaderData.LayoutDesc) Error!ShaderData.LayoutHandle {
    return self.vtab.createShaderDataLayout(self.ctx, desc) catch |err| return boundary.receive(Error, err);
}

pub fn destroyShaderDataLayout(self: Context, layout_handle: ShaderData.LayoutHandle) void {
    self.vtab.destroyShaderDataLayout(self.ctx, layout_handle);
}

pub fn createShaderDataSetPool(self: Context, desc: ShaderData.SetPoolDesc) Error!ShaderData.SetPoolHandle {
    return self.vtab.createShaderDataSetPool(self.ctx, desc) catch |err| return boundary.receive(Error, err);
}

pub fn destroyShaderDataSetPool(self: Context, pool_handle: ShaderData.SetPoolHandle) void {
    self.vtab.destroyShaderDataSetPool(self.ctx, pool_handle);
}

/// Fails with `error.ShaderDataSetPoolFull` when the pool has no room left for this layout.
pub fn allocateShaderDataSet(self: Context, pool_handle: ShaderData.SetPoolHandle, layout_handle: ShaderData.LayoutHandle) Error!ShaderData.SetHandle {
    return self.vtab.allocateShaderDataSet(self.ctx, pool_handle, layout_handle) catch |err| return boundary.receive(Error, err);
}

/// Write `writes` into a set. **Waits for the device to go idle** when any of them names a binding
/// that is not `bindless` (see Destroying resources); a bindless element may be written while frames
/// use the set, as long as none of them samples that element.
pub fn writeShaderData(self: Context, set_handle: ShaderData.SetHandle, writes: []const ShaderData.Write) Error!void {
    self.vtab.writeShaderData(self.ctx, set_handle, writes) catch |err| return boundary.receive(Error, err);
}

/// Give a set back to its pool. **Waits for the device to go idle**, like the stalling `destroy*`
/// calls.
pub fn freeShaderDataSet(self: Context, set_handle: ShaderData.SetHandle) void {
    self.vtab.freeShaderDataSet(self.ctx, set_handle);
}

pub fn createPipelineLayout(self: Context, desc: PipelineLayout.Desc) Error!PipelineLayout.Handle {
    return self.vtab.createPipelineLayout(self.ctx, desc) catch |err| return boundary.receive(Error, err);
}

pub fn destroyPipelineLayout(self: Context, layout_handle: PipelineLayout.Handle) void {
    self.vtab.destroyPipelineLayout(self.ctx, layout_handle);
}

pub fn createGraphicsPipeline(self: Context, desc: Pipeline.GraphicsDesc) Error!Pipeline.Handle {
    return self.vtab.createGraphicsPipeline(self.ctx, desc) catch |err| return boundary.receive(Error, err);
}

pub fn destroyPipeline(self: Context, pipeline_handle: Pipeline.Handle) void {
    self.vtab.destroyPipeline(self.ctx, pipeline_handle);
}

pub fn createOffscreenTarget(self: Context, desc: OffscreenTarget.Desc) Error!OffscreenTarget.Handle {
    return self.vtab.createOffscreenTarget(self.ctx, desc) catch |err| return boundary.receive(Error, err);
}

/// Submit everything staged so far to the transfer queue.
///
/// Uploads are not tied to frames: this is what actually sends them, and it can be called whenever
/// a group of loads is done. The runtime also calls it once per frame as a backstop so a staged
/// upload can never sit unsubmitted indefinitely — that is a deadline, not a dependency.
pub fn flushUploads(self: Context) Error!void {
    self.vtab.flushUploads(self.ctx) catch |err| return boundary.receive(Error, err);
}

/// The upload ticket covering everything staged up to now, including work not yet submitted.
///
/// Record it against a resource, then compare with `completedUploads` to know when the GPU has
/// actually finished the copy. Monotonic.
///
/// It names the *next* submission, so read it before `flushUploads`, not after: read after, it names
/// a submission nothing has staged, and waiting for it never returns.
pub fn pendingUploadTicket(self: Context) u64 {
    return self.vtab.pendingUploadTicket(self.ctx);
}

/// Block until the GPU has finished every upload up to `ticket`, flushing first so the batch holding
/// it is actually submitted. For startup and other blocking paths only — a frame must not spin here;
/// it compares `completedUploads` against the ticket and draws something else meanwhile.
pub fn waitForUploads(self: Context, ticket: u64) Error!void {
    try self.flushUploads();
    while (ticket > try self.completedUploads()) std.atomic.spinLoopHint();
}

/// The highest upload ticket the GPU has finished. A resource whose ticket is at or below this is
/// resident and safe to use.
pub fn completedUploads(self: Context) Error!u64 {
    return self.vtab.completedUploads(self.ctx) catch |err| return boundary.receive(Error, err);
}

pub fn destroyOffscreenTarget(self: Context, target_handle: OffscreenTarget.Handle) void {
    self.vtab.destroyOffscreenTarget(self.ctx, target_handle);
}

pub fn offscreenTargetSize(self: Context, target_handle: OffscreenTarget.Handle) Error!math.Size2Du {
    return self.vtab.offscreenTargetSize(self.ctx, target_handle) catch |err| return boundary.receive(Error, err);
}

pub fn offscreenTargetFormat(self: Context, target_handle: OffscreenTarget.Handle) Error!Format {
    return self.vtab.offscreenTargetFormat(self.ctx, target_handle) catch |err| return boundary.receive(Error, err);
}

pub const VTab = struct {
    limits: *const fn (*anyopaque) Limits,
    surfaceSize: *const fn (*anyopaque, Surface.Handle) Error!math.Size2Du,
    surfaceFormat: *const fn (*anyopaque, Surface.Handle) Error!Format.Color,
    createStaticBuffer: *const fn (*anyopaque, Buffer.Binding, usize) Error!Buffer.Handle,
    createDynamicBuffer: *const fn (*anyopaque, Buffer.Binding, usize) Error!Buffer.Handle,
    gpuAddress: *const fn (*anyopaque, Buffer.Handle) Error!u64,
    beginBufferWrite: *const fn (*anyopaque, Buffer.Handle, u64, usize) Error!Buffer.WriteDesc,
    endBufferWrite: *const fn (*anyopaque, Buffer.WriteDesc) Error!void,
    cancelBufferWrite: *const fn (*anyopaque, Buffer.WriteDesc) void,
    destroyBuffer: *const fn (*anyopaque, Buffer.Handle) void,
    createReadbackBuffer: *const fn (*anyopaque, usize) Error!Buffer.Handle,
    readbackBytes: *const fn (*anyopaque, Buffer.Handle) Error![]const u8,
    createTexture: *const fn (*anyopaque, Texture.Desc) Error!Texture.Handle,
    beginTextureWrite: *const fn (*anyopaque, Texture.Handle, Texture.UploadDesc) Error!Texture.WriteDesc,
    endTextureWrite: *const fn (*anyopaque, Texture.WriteDesc) Error!void,
    cancelTextureWrite: *const fn (*anyopaque, Texture.WriteDesc) void,
    textureIndex: *const fn (*anyopaque, Texture.Handle) Error!u32,
    destroyTexture: *const fn (*anyopaque, Texture.Handle) void,
    createSampler: *const fn (*anyopaque, Sampler.Desc) Error!Sampler.Handle,
    samplerIndex: *const fn (*anyopaque, Sampler.Handle) Error!u32,
    destroySampler: *const fn (*anyopaque, Sampler.Handle) void,
    createShaderDataLayout: *const fn (*anyopaque, ShaderData.LayoutDesc) Error!ShaderData.LayoutHandle,
    destroyShaderDataLayout: *const fn (*anyopaque, ShaderData.LayoutHandle) void,
    createShaderDataSetPool: *const fn (*anyopaque, ShaderData.SetPoolDesc) Error!ShaderData.SetPoolHandle,
    destroyShaderDataSetPool: *const fn (*anyopaque, ShaderData.SetPoolHandle) void,
    allocateShaderDataSet: *const fn (*anyopaque, ShaderData.SetPoolHandle, ShaderData.LayoutHandle) Error!ShaderData.SetHandle,
    writeShaderData: *const fn (*anyopaque, ShaderData.SetHandle, []const ShaderData.Write) Error!void,
    freeShaderDataSet: *const fn (*anyopaque, ShaderData.SetHandle) void,
    createPipelineLayout: *const fn (*anyopaque, PipelineLayout.Desc) Error!PipelineLayout.Handle,
    destroyPipelineLayout: *const fn (*anyopaque, PipelineLayout.Handle) void,
    createGraphicsPipeline: *const fn (*anyopaque, Pipeline.GraphicsDesc) Error!Pipeline.Handle,
    destroyPipeline: *const fn (*anyopaque, Pipeline.Handle) void,
    createOffscreenTarget: *const fn (*anyopaque, OffscreenTarget.Desc) Error!OffscreenTarget.Handle,
    destroyOffscreenTarget: *const fn (*anyopaque, OffscreenTarget.Handle) void,
    offscreenTargetSize: *const fn (*anyopaque, OffscreenTarget.Handle) Error!math.Size2Du,
    offscreenTargetFormat: *const fn (*anyopaque, OffscreenTarget.Handle) Error!Format,
    flushUploads: *const fn (*anyopaque) Error!void,
    pendingUploadTicket: *const fn (*anyopaque) u64,
    completedUploads: *const fn (*anyopaque) Error!u64,
};
