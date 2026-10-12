const std = @import("std");
const math = @import("math");
const Surface = @import("Surface.zig");
const Buffer = @import("Buffer.zig");
const PipelineLayout = @import("PipelineLayout.zig");
const OffscreenTarget = @import("OffscreenTarget.zig");
const Pipeline = @import("Pipeline.zig");
const Texture = @import("Texture.zig");
const Sampler = @import("Sampler.zig");
const ShaderData = @import("ShaderData.zig");
const Limits = @import("Limits.zig");
const fmt = @import("format.zig");
const Format = fmt.Format;

const Context = @This();

ctx: *anyopaque,
vtab: *const VTab,

/// # Destroying resources
///
/// **Seven `destroy*` calls stall the device; two do not, and the split is Vulkan's rule.** Anything
/// a submitted command can still refer to must outlive that command, and with no deferred-destruction
/// queue the only way to be sure is to wait for device idle: `destroyBuffer`, `destroyTexture`,
/// `destroyOffscreenTarget` and `destroySurface` own memory an in-flight frame may be reading, and
/// `destroyPipeline`, `destroySampler` and `destroyShaderDataSetPool` (whose sets are bound by that
/// frame) are named by its commands. `destroyPipelineLayout` and `destroyShaderDataLayout` do not
/// wait: a layout is consumed when commands are *recorded*, and nothing refers to it at execution.
///
/// The three in the middle used to be on the non-waiting side, on the argument that nothing reads
/// through them after recording. That holds for layouts and is false for the rest; on MoltenVK
/// destroying a pipeline under a pending frame loses the device. It went unseen because every
/// teardown happened to destroy a buffer or texture — which stalls — before it.
///
/// The consequence for a caller is a frame-time one, not a correctness one: destroying any of the
/// seven mid-frame costs a full pipeline drain. Do it at load and teardown boundaries, which is where
/// every caller does it today. An engine that evicts resources per frame needs the deferred queue
/// instead, and that is the change which retires this whole paragraph.
///
/// None of them fail. A resource that was never created, or was already destroyed, is logged and
/// ignored — handles are never reused (`DistinctInt.next()` is monotonic), so a stale one misses rather
/// than aliasing something live.
pub fn limits(self: Context) Limits {
    return self.vtab.limits(self.ctx);
}

pub fn destroySurface(self: Context, surface_handle: Surface.Handle) void {
    self.vtab.destroySurface(self.ctx, surface_handle);
}

pub fn surfaceSize(self: Context, surface_handle: Surface.Handle) !math.Size2Du {
    return try self.vtab.surfaceSize(self.ctx, surface_handle);
}

pub fn surfaceFormat(self: Context, surface_handle: Surface.Handle) !Format.Color {
    return try self.vtab.surfaceFormat(self.ctx, surface_handle);
}

/// Tell a surface its window changed size. Whoever created the surface owns this.
///
/// **Not optional, even though it looks it**, which is why this is spelled out. The swapchain rebuilds
/// itself whenever the driver says `OutOfDateKHR` or `suboptimal`, and on macOS, Windows and X11 it
/// picks the new extent out of `VkSurfaceCapabilitiesKHR.currentExtent`, so skipping this appears to
/// work — the only difference is that the rebuild is scheduled a frame later. On Wayland
/// `currentExtent` is `0xFFFFFFFF` by design and the surface has nothing to go on but the size it was
/// last told, so a caller that never calls this gets a swapchain that rebuilds at the original size
/// forever.
///
/// This had no caller at all until the sandbox gained one, which is how it came to be mistaken for
/// dead surface.
pub fn resizeSurface(self: Context, surface_handle: Surface.Handle, size: math.Size2Du) !void {
    try self.vtab.resizeSurface(self.ctx, surface_handle, size);
}

pub fn createStaticBuffer(self: Context, binding: Buffer.Binding, size: usize) !Buffer.Handle {
    const buffer_handle = Buffer.Handle.next();
    try self.vtab.createStaticBuffer(self.ctx, buffer_handle, binding, size);
    return buffer_handle;
}

pub fn createDynamicBuffer(self: Context, binding: Buffer.Binding, size: usize) !Buffer.Handle {
    const buffer_handle = Buffer.Handle.next();
    try self.vtab.createDynamicBuffer(self.ctx, buffer_handle, binding, size);
    return buffer_handle;
}

/// A static storage buffer's address, for a shader to read through a pointer
/// (`GL_EXT_buffer_reference`) rather than a descriptor. Stable for the buffer's lifetime.
///
/// A dynamic buffer is one allocation per frame slot and so has one address per slot; asking here
/// is `error.DynamicBufferNeedsFrameScopedWrite`, for the reason `beginBufferWrite` gives it — use
/// `CommandBuffer.gpuAddress`. Any binding but `.storage` is `error.BufferNotAddressable`.
pub fn gpuAddress(self: Context, buffer_handle: Buffer.Handle) !u64 {
    return try self.vtab.gpuAddress(self.ctx, buffer_handle);
}

pub fn beginBufferWrite(self: Context, buffer_handle: Buffer.Handle, offset: u64, size: usize) !Buffer.WriteDesc {
    return try self.vtab.beginBufferWrite(self.ctx, buffer_handle, offset, size);
}

pub fn endBufferWrite(self: Context, write: Buffer.WriteDesc) !void {
    try self.vtab.endBufferWrite(self.ctx, write);
}

pub fn cancelBufferWrite(self: Context, write: Buffer.WriteDesc) void {
    self.vtab.cancelBufferWrite(self.ctx, write);
}

pub fn uploadBuffer(self: Context, buffer_handle: Buffer.Handle, offset: u64, size: usize, reader: *std.Io.Reader) !void {
    const write = try self.beginBufferWrite(buffer_handle, offset, size);
    errdefer self.cancelBufferWrite(write);

    try reader.readSliceAll(write.bytes);
    try self.endBufferWrite(write);
}

pub fn uploadBufferSlice(self: Context, comptime T: type, buffer_handle: Buffer.Handle, offset: u64, values: []const T) !void {
    const bytes = std.mem.sliceAsBytes(values);
    const write = try self.beginBufferWrite(buffer_handle, offset, bytes.len);
    errdefer self.cancelBufferWrite(write);

    @memcpy(write.bytes, bytes);
    try self.endBufferWrite(write);
}

/// A buffer `CommandBuffer.copyOffscreenTargetToBuffer` copies into, for the CPU to read with
/// `readbackBytes`. Size it with `OffscreenTarget.readbackSize`. Destroyed with `destroyBuffer`.
pub fn createReadbackBuffer(self: Context, size: usize) !Buffer.Handle {
    const buffer_handle = Buffer.Handle.next();
    try self.vtab.createReadbackBuffer(self.ctx, buffer_handle, size);
    return buffer_handle;
}

/// What the last copy into a readback buffer wrote, valid until the next one.
///
/// **Stalls the device**, the same blunt instrument as the stalling `destroy*` calls: there is no
/// per-copy ticket to wait on, and a readback is a screenshot or a test, not a per-frame operation.
/// The copy must be in a frame that has already been submitted — one recorded into the frame still
/// recording has not run yet, and this cannot tell.
pub fn readbackBytes(self: Context, buffer_handle: Buffer.Handle) ![]const u8 {
    return try self.vtab.readbackBytes(self.ctx, buffer_handle);
}

pub fn destroyBuffer(self: Context, buffer_handle: Buffer.Handle) void {
    self.vtab.destroyBuffer(self.ctx, buffer_handle);
}

pub fn createTexture(self: Context, desc: Texture.Desc) !Texture.Handle {
    const texture_handle = Texture.Handle.next();
    try self.vtab.createTexture(self.ctx, texture_handle, desc);
    return texture_handle;
}

pub fn beginTextureWrite(self: Context, texture_handle: Texture.Handle, desc: Texture.UploadDesc) !Texture.WriteDesc {
    return try self.vtab.beginTextureWrite(self.ctx, texture_handle, desc);
}

pub fn endTextureWrite(self: Context, write: Texture.WriteDesc) !void {
    try self.vtab.endTextureWrite(self.ctx, write);
}

pub fn cancelTextureWrite(self: Context, write: Texture.WriteDesc) void {
    self.vtab.cancelTextureWrite(self.ctx, write);
}

pub fn uploadTextureSlice(self: Context, texture_handle: Texture.Handle, desc: Texture.UploadDesc, write_bytes: []const u8) !void {
    const write = try self.beginTextureWrite(texture_handle, desc);
    errdefer self.cancelTextureWrite(write);

    @memcpy(write.bytes, write_bytes);
    try self.endTextureWrite(write);
}

pub fn destroyTexture(self: Context, texture_handle: Texture.Handle) void {
    self.vtab.destroyTexture(self.ctx, texture_handle);
}

pub fn createSampler(self: Context, desc: Sampler.Desc) !Sampler.Handle {
    const sampler_handle = Sampler.Handle.next();
    try self.vtab.createSampler(self.ctx, sampler_handle, desc);
    return sampler_handle;
}

pub fn destroySampler(self: Context, sampler_handle: Sampler.Handle) void {
    self.vtab.destroySampler(self.ctx, sampler_handle);
}

pub fn createShaderDataLayout(self: Context, desc: ShaderData.LayoutDesc) !ShaderData.LayoutHandle {
    const layout_handle = ShaderData.LayoutHandle.next();
    try self.vtab.createShaderDataLayout(self.ctx, layout_handle, desc);
    return layout_handle;
}

pub fn destroyShaderDataLayout(self: Context, layout_handle: ShaderData.LayoutHandle) void {
    self.vtab.destroyShaderDataLayout(self.ctx, layout_handle);
}

pub fn createShaderDataSetPool(self: Context, desc: ShaderData.SetPoolDesc) !ShaderData.SetPoolHandle {
    const pool_handle = ShaderData.SetPoolHandle.next();
    try self.vtab.createShaderDataSetPool(self.ctx, pool_handle, desc);
    return pool_handle;
}

pub fn destroyShaderDataSetPool(self: Context, pool_handle: ShaderData.SetPoolHandle) void {
    self.vtab.destroyShaderDataSetPool(self.ctx, pool_handle);
}

/// Fails with `error.ShaderDataSetPoolFull` when the pool has no room left for this layout, rather
/// than reporting it as an absence: every caller wanted an error, and an optional only moved the
/// conversion out to them.
pub fn allocateShaderDataSet(self: Context, pool_handle: ShaderData.SetPoolHandle, layout_handle: ShaderData.LayoutHandle) !ShaderData.SetHandle {
    const set_handle = ShaderData.SetHandle.next();
    try self.vtab.allocateShaderDataSet(self.ctx, set_handle, pool_handle, layout_handle);
    return set_handle;
}

pub fn writeShaderData(self: Context, set_handle: ShaderData.SetHandle, writes: []const ShaderData.Write) !void {
    try self.vtab.writeShaderData(self.ctx, set_handle, writes);
}

/// Put every one of `target`'s per-frame images into a bindless binding, as one run.
///
/// An offscreen target is one image per frame in flight, so a single descriptor cannot name it —
/// which is why a plain `writeShaderData` rejects one. All of them go into the table instead, and
/// `CommandBuffer.offscreenTextureIndex` says which element the recording frame should sample.
///
/// **The backend chooses where.** A caller naming an element would have to know how many the run
/// consumes, and the frame depth is deliberately invisible up here. Idempotent, so this can be
/// called every frame without tracking anything.
pub fn writeOffscreenTarget(
    self: Context,
    set_handle: ShaderData.SetHandle,
    binding: u32,
    target: OffscreenTarget.Handle,
) !void {
    try self.vtab.writeOffscreenTarget(self.ctx, set_handle, binding, target);
}

pub fn freeShaderDataSet(self: Context, set_handle: ShaderData.SetHandle) void {
    self.vtab.freeShaderDataSet(self.ctx, set_handle);
}

pub fn createPipelineLayout(self: Context, desc: PipelineLayout.Desc) !PipelineLayout.Handle {
    const handle = PipelineLayout.Handle.next();
    try self.vtab.createPipelineLayout(self.ctx, handle, desc);
    return handle;
}

pub fn destroyPipelineLayout(self: Context, layout_handle: PipelineLayout.Handle) void {
    self.vtab.destroyPipelineLayout(self.ctx, layout_handle);
}

pub fn createGraphicsPipeline(self: Context, desc: Pipeline.GraphicsDesc) !Pipeline.Handle {
    const handle = Pipeline.Handle.next();
    try self.vtab.createGraphicsPipeline(self.ctx, handle, desc);
    return handle;
}

pub fn destroyPipeline(self: Context, pipeline_handle: Pipeline.Handle) void {
    self.vtab.destroyPipeline(self.ctx, pipeline_handle);
}

pub fn createOffscreenTarget(self: Context, desc: OffscreenTarget.Desc) !OffscreenTarget.Handle {
    const target_handle = OffscreenTarget.Handle.next();
    try self.vtab.createOffscreenTarget(self.ctx, target_handle, desc);
    return target_handle;
}

/// Submit everything staged so far to the transfer queue.
///
/// Uploads are not tied to frames: this is what actually sends them, and it can be called whenever
/// a group of loads is done. The runtime also calls it once per frame as a backstop so a staged
/// upload can never sit unsubmitted indefinitely — that is a deadline, not a dependency.
pub fn flushUploads(self: Context) !void {
    try self.vtab.flushUploads(self.ctx);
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
pub fn waitForUploads(self: Context, ticket: u64) !void {
    try self.flushUploads();
    while (ticket > try self.completedUploads()) std.atomic.spinLoopHint();
}

/// The highest upload ticket the GPU has finished. A resource whose ticket is at or below this is
/// resident and safe to use.
pub fn completedUploads(self: Context) !u64 {
    return try self.vtab.completedUploads(self.ctx);
}

pub fn destroyOffscreenTarget(self: Context, target_handle: OffscreenTarget.Handle) void {
    self.vtab.destroyOffscreenTarget(self.ctx, target_handle);
}

pub fn offscreenTargetSize(self: Context, target_handle: OffscreenTarget.Handle) !math.Size2Du {
    return try self.vtab.offscreenTargetSize(self.ctx, target_handle);
}

pub fn offscreenTargetFormat(self: Context, target_handle: OffscreenTarget.Handle) !Format {
    return try self.vtab.offscreenTargetFormat(self.ctx, target_handle);
}

pub const VTab = struct {
    limits: *const fn (*anyopaque) Limits,
    destroySurface: *const fn (*anyopaque, Surface.Handle) void,
    surfaceSize: *const fn (*anyopaque, Surface.Handle) anyerror!math.Size2Du,
    surfaceFormat: *const fn (*anyopaque, Surface.Handle) anyerror!Format.Color,
    resizeSurface: *const fn (*anyopaque, Surface.Handle, math.Size2Du) anyerror!void,
    createStaticBuffer: *const fn (*anyopaque, Buffer.Handle, Buffer.Binding, usize) anyerror!void,
    createDynamicBuffer: *const fn (*anyopaque, Buffer.Handle, Buffer.Binding, usize) anyerror!void,
    gpuAddress: *const fn (*anyopaque, Buffer.Handle) anyerror!u64,
    beginBufferWrite: *const fn (*anyopaque, Buffer.Handle, u64, usize) anyerror!Buffer.WriteDesc,
    endBufferWrite: *const fn (*anyopaque, Buffer.WriteDesc) anyerror!void,
    cancelBufferWrite: *const fn (*anyopaque, Buffer.WriteDesc) void,
    destroyBuffer: *const fn (*anyopaque, Buffer.Handle) void,
    createReadbackBuffer: *const fn (*anyopaque, Buffer.Handle, usize) anyerror!void,
    readbackBytes: *const fn (*anyopaque, Buffer.Handle) anyerror![]const u8,
    createTexture: *const fn (*anyopaque, Texture.Handle, Texture.Desc) anyerror!void,
    beginTextureWrite: *const fn (*anyopaque, Texture.Handle, Texture.UploadDesc) anyerror!Texture.WriteDesc,
    endTextureWrite: *const fn (*anyopaque, Texture.WriteDesc) anyerror!void,
    cancelTextureWrite: *const fn (*anyopaque, Texture.WriteDesc) void,
    destroyTexture: *const fn (*anyopaque, Texture.Handle) void,
    createSampler: *const fn (*anyopaque, Sampler.Handle, Sampler.Desc) anyerror!void,
    destroySampler: *const fn (*anyopaque, Sampler.Handle) void,
    createShaderDataLayout: *const fn (*anyopaque, ShaderData.LayoutHandle, ShaderData.LayoutDesc) anyerror!void,
    destroyShaderDataLayout: *const fn (*anyopaque, ShaderData.LayoutHandle) void,
    createShaderDataSetPool: *const fn (*anyopaque, ShaderData.SetPoolHandle, ShaderData.SetPoolDesc) anyerror!void,
    destroyShaderDataSetPool: *const fn (*anyopaque, ShaderData.SetPoolHandle) void,
    allocateShaderDataSet: *const fn (*anyopaque, ShaderData.SetHandle, ShaderData.SetPoolHandle, ShaderData.LayoutHandle) anyerror!void,
    writeShaderData: *const fn (*anyopaque, ShaderData.SetHandle, []const ShaderData.Write) anyerror!void,
    writeOffscreenTarget: *const fn (*anyopaque, ShaderData.SetHandle, u32, OffscreenTarget.Handle) anyerror!void,
    freeShaderDataSet: *const fn (*anyopaque, ShaderData.SetHandle) void,
    createPipelineLayout: *const fn (*anyopaque, PipelineLayout.Handle, PipelineLayout.Desc) anyerror!void,
    destroyPipelineLayout: *const fn (*anyopaque, PipelineLayout.Handle) void,
    createGraphicsPipeline: *const fn (*anyopaque, Pipeline.Handle, Pipeline.GraphicsDesc) anyerror!void,
    destroyPipeline: *const fn (*anyopaque, Pipeline.Handle) void,
    createOffscreenTarget: *const fn (*anyopaque, OffscreenTarget.Handle, OffscreenTarget.Desc) anyerror!void,
    destroyOffscreenTarget: *const fn (*anyopaque, OffscreenTarget.Handle) void,
    offscreenTargetSize: *const fn (*anyopaque, OffscreenTarget.Handle) anyerror!math.Size2Du,
    offscreenTargetFormat: *const fn (*anyopaque, OffscreenTarget.Handle) anyerror!Format,
    flushUploads: *const fn (*anyopaque) anyerror!void,
    pendingUploadTicket: *const fn (*anyopaque) u64,
    completedUploads: *const fn (*anyopaque) anyerror!u64,
};
