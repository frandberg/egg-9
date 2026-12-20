//! The GPU device: buffers, textures, samplers, pipelines and offscreen targets, uploads
//! on the transfer queue and readback. Everything here is independent of frames; what needs the
//! frame being recorded is on `rendering.CommandBuffer`.
//!
//! # Destroying resources
//!
//! **A destroy returns at once and never waits for the device.** The handle stops naming anything
//! there and then; what it named is freed once no submitted work can still use it — the frames in
//! flight, the frame being recorded once it is submitted, and the uploads copying into it. So a
//! resource may be destroyed at any time, in the middle of a frame that drew with it included, and
//! unloading as a game plays costs no stall. Until then it still holds its memory, and a texture or
//! sampler its element of the global table: a creation that finds the table full waits for the
//! destroyed resources holding elements, and fails only when they are waiting for the frame being
//! recorded. `destroyPipelineLayout` frees at once: a layout is consumed when commands are recorded.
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
const Limits = @import("Limits.zig");
const PassTimes = @import("pass_times.zig");
const Counters = @import("counters.zig");
const fmt = @import("format.zig");
const Format = fmt.Format;

const boundary = @import("../boundary/boundary.zig");

const Context = @This();

/// What the device's calls can fail with: one set for the interface, so an error crosses a binary
/// boundary by name (`core.boundary`). A backend's own errors past these — a driver's own results —
/// arrive as `error.Unexpected`, their names logged where they happened.
pub const Error = error{
    OutOfMemory,
    OutOfHostMemory,
    OutOfDeviceMemory,
    DeviceLost,
    MemoryMapFailed,
    BufferNotAddressable,
    BufferNotFound,
    BufferNotReadable,
    DynamicBufferNeedsFrameScopedWrite,
    CapacityExceeded,
    UploadEmpty,
    UploadOutOfBounds,
    UploadTooLarge,
    StagingMemoryBudgetExceeded,
    TransferBatchSlotsFull,
    WriteKindInvalid,
    HandleStale,
    HandleInvalid,
    TextureNotFound,
    TextureTableFull,
    TextureAlreadyWritten,
    MipLevelsInvalid,
    TextureRowPitchInvalid,
    TextureSizeInvalid,
    TextureUploadSizeInvalid,
    TextureUploadFormatUnsupported,
    FormatUnsupported,
    FormatNotSupported,
    SamplerNotFound,
    SamplerTableFull,
    ShaderConstantsRangeEmpty,
    ShaderConstantsVisibilityEmpty,
    PipelineLayoutNotFound,
    AttachmentFormatMissing,
    FragmentShaderCodeMissing,
    VertexShaderCodeMissing,
    VertexStrideInvalid,
    MeshShadersUnsupported,
    MeshShaderCodeMissing,
    MeshShaderInvalid,
    OffscreenTargetNotFound,
    OffscreenTargetSizeInvalid,
    StencilUnsupported,
    MultisampledReadUnsupported,
    PassTimesUnsupported,
    ComputeUnsupported,
    ComputeShaderCodeMissing,
    ComputeShaderInvalid,
    PassTimesCountInvalid,
    PassTimesNotFound,
    PassTimesOutputInvalid,
    CountersUnsupported,
    CountersCountInvalid,
    CountersNotFound,
    CountersOutputInvalid,
    ReadbackFormatUnsupported,
    SurfaceMissing,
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

/// A buffer `CommandBuffer.copyOffscreenTargetToBuffer` or `copySurfaceToBuffer` copies into, for the
/// CPU to read with `readbackBytes`. Size it with `OffscreenTarget.computeReadbackSize`. Destroyed with
/// `destroyBuffer`.
pub fn createReadbackBuffer(self: Context, size: usize) Error!Buffer.Handle {
    return self.vtab.createReadbackBuffer(self.ctx, size) catch |err| return boundary.receive(Error, err);
}

/// What the last copy into a readback buffer wrote, valid until the next one.
///
/// **Stalls the device**: there is no per-copy ticket to wait on, and a readback is a screenshot or
/// a test, not a per-frame operation.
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
/// Each level is laid out in rows of the format's texel blocks (`Format.Color.texelBlock`, `Level.rows`):
/// a row of texels for an uncompressed format, a row of 4×4 blocks for a BC one, a level's edge rounded
/// up to whole blocks. A format whose blocks the interface does not know — ASTC, ETC — is
/// `error.TextureUploadFormatUnsupported`, and a region that is not whole blocks short of the
/// texture's edge `error.TextureUploadSizeInvalid`.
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

/// Level 0's texels in `size`, as tight rows of the format's blocks, in one call. A mip chain is written through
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

pub fn createPipelineLayout(self: Context, desc: PipelineLayout.Desc) Error!PipelineLayout.Handle {
    return self.vtab.createPipelineLayout(self.ctx, desc) catch |err| return boundary.receive(Error, err);
}

pub fn destroyPipelineLayout(self: Context, layout_handle: PipelineLayout.Handle) void {
    self.vtab.destroyPipelineLayout(self.ctx, layout_handle);
}

/// A graphics pipeline: its primitives' stage — vertices or a mesh shader's (`Pipeline.Primitives`, each
/// refusal there) — and the fragments it writes. Destroyed with `destroyPipeline`.
pub fn createGraphicsPipeline(self: Context, desc: Pipeline.GraphicsDesc) Error!Pipeline.Handle {
    return self.vtab.createGraphicsPipeline(self.ctx, desc) catch |err| return boundary.receive(Error, err);
}

/// A compute pipeline, dispatched in groups of the size its shader declares (`local_size`), read from
/// its SPIR-V. `error.ComputeUnsupported` where `Limits.compute` is `false`;
/// `error.ComputeShaderCodeMissing` for a shader with no code for the backend, and
/// `error.ComputeShaderInvalid` for SPIR-V declaring no group size. Destroyed with `destroyPipeline`.
pub fn createComputePipeline(self: Context, desc: Pipeline.ComputeDesc) Error!Pipeline.Handle {
    return self.vtab.createComputePipeline(self.ctx, desc) catch |err| return boundary.receive(Error, err);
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

/// A set of `desc.count` slots a frame's render passes record their time on the GPU into, one per
/// pass that names it (`RenderPass.Desc.timed`). It keeps one set of slots per frame in flight, so
/// recording never waits for a frame before it to be read. `error.PassTimesUnsupported` where
/// `Limits.pass_times` is `false`; `error.PassTimesCountInvalid` for a count of 0.
pub fn createPassTimes(self: Context, desc: PassTimes.Desc) Error!PassTimes.Handle {
    return self.vtab.createPassTimes(self.ctx, desc) catch |err| return boundary.receive(Error, err);
}

pub fn destroyPassTimes(self: Context, times_handle: PassTimes.Handle) void {
    self.vtab.destroyPassTimes(self.ctx, times_handle);
}

/// Each slot's time in the newest frame whose submission has finished, into `out`, one element per
/// slot (`error.PassTimesOutputInvalid` for another length): how long its pass ran on the GPU, from
/// its first stage starting to its last ending, or `null` for a slot no pass of that frame named.
/// Returns that frame's number, counted from the device's first; `null`, and `out` untouched, while
/// no frame that named a slot of `times` has finished. Never waits: a frame is read a frame or more
/// after it was recorded.
pub fn readPassTimes(self: Context, times_handle: PassTimes.Handle, out: []?std.Io.Duration) Error!?u64 {
    return self.vtab.readPassTimes(self.ctx, times_handle, out) catch |err| return boundary.receive(Error, err);
}

/// A set of `desc.count` counters a frame's shaders add into (`CommandBuffer.countersAddress`). It keeps
/// one set of slots per frame in flight, so a frame never waits for one before it to be read.
/// `error.CountersUnsupported` where `Limits.counters` is `false`; `error.CountersCountInvalid` for a
/// count of 0.
pub fn createCounters(self: Context, desc: Counters.Desc) Error!Counters.Handle {
    return self.vtab.createCounters(self.ctx, desc) catch |err| return boundary.receive(Error, err);
}

pub fn destroyCounters(self: Context, counters_handle: Counters.Handle) void {
    self.vtab.destroyCounters(self.ctx, counters_handle);
}

/// Each counter's value in the newest frame whose submission has finished and that asked for them,
/// into `out`, one element per counter (`error.CountersOutputInvalid` for another length): what its
/// shaders added from zero. Returns that frame's number, counted from the device's first; `null`, and
/// `out` untouched, while no such frame has finished. Never waits: a frame is read a frame or more
/// after it was recorded. `error.CountersNotFound` for a set this device does not hold.
pub fn readCounters(self: Context, counters_handle: Counters.Handle, out: []u32) Error!?u64 {
    return self.vtab.readCounters(self.ctx, counters_handle, out) catch |err| return boundary.receive(Error, err);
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
    createPipelineLayout: *const fn (*anyopaque, PipelineLayout.Desc) Error!PipelineLayout.Handle,
    destroyPipelineLayout: *const fn (*anyopaque, PipelineLayout.Handle) void,
    createGraphicsPipeline: *const fn (*anyopaque, Pipeline.GraphicsDesc) Error!Pipeline.Handle,
    createComputePipeline: *const fn (*anyopaque, Pipeline.ComputeDesc) Error!Pipeline.Handle,
    destroyPipeline: *const fn (*anyopaque, Pipeline.Handle) void,
    createOffscreenTarget: *const fn (*anyopaque, OffscreenTarget.Desc) Error!OffscreenTarget.Handle,
    destroyOffscreenTarget: *const fn (*anyopaque, OffscreenTarget.Handle) void,
    offscreenTargetSize: *const fn (*anyopaque, OffscreenTarget.Handle) Error!math.Size2Du,
    offscreenTargetFormat: *const fn (*anyopaque, OffscreenTarget.Handle) Error!Format,
    flushUploads: *const fn (*anyopaque) Error!void,
    pendingUploadTicket: *const fn (*anyopaque) u64,
    completedUploads: *const fn (*anyopaque) Error!u64,
    createPassTimes: *const fn (*anyopaque, PassTimes.Desc) Error!PassTimes.Handle,
    destroyPassTimes: *const fn (*anyopaque, PassTimes.Handle) void,
    readPassTimes: *const fn (*anyopaque, PassTimes.Handle, []?std.Io.Duration) Error!?u64,
    createCounters: *const fn (*anyopaque, Counters.Desc) Error!Counters.Handle,
    destroyCounters: *const fn (*anyopaque, Counters.Handle) void,
    readCounters: *const fn (*anyopaque, Counters.Handle, []u32) Error!?u64,
};
