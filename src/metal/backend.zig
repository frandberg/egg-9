const std = @import("std");
const darwin = @import("darwin");
const core = @import("core");
const math = @import("math");
const config = @import("config");
const Device = @import("device/Device.zig");
const Queue = @import("device/Queue.zig");
const resource_manager_file = @import("resources/resource_manager.zig");
const TransferContext = @import("transfer/TransferContext.zig");
const render_context = @import("recording/render_context.zig");

const quartzcore = darwin.quartzcore;
const metal = darwin.metal;
const objc = darwin.objc;
const Gpu = core.Gpu;
const rendering = core.rendering;
const GpuConfig = config.GpuConfig;
const log = std.log.scoped(.metal);

/// How much the backend logs unless a program says otherwise: warnings and errors. Every line the
/// backend logs is under the `metal` scope, so a program's root shows more with
/// `.log_scope_levels = &.{.{ .scope = .metal, .level = .info }}` in its `std_options`.
pub const default_log_scope_level: std.log.ScopeLevel = .{ .scope = .metal, .level = .warn };

/// The Metal backend for `gpu_config`: its capabilities, frame depth and tables from the config.
pub fn Backend(comptime gpu_config: GpuConfig) type {
    if (!gpu_config.rendering and gpu_config.presentation) {
        @compileError("Metal presentation requires rendering to be enabled. Set config.gpu.rendering = true.");
    }
    // Every slot is real GPU memory, as on Vulkan (`src/vulkan/CLAUDE.md`, frame pacing).
    if (gpu_config.max_frames_in_flight < 1 or gpu_config.max_frames_in_flight > 8) {
        @compileError("GpuConfig.max_frames_in_flight must be between 1 and 8.");
    }
    const frames = gpu_config.max_frames_in_flight;
    const ResourceManager = resource_manager_file.ResourceManager(frames);
    const RenderContext = render_context.RenderContext(frames);

    return struct {
        allocator: std.mem.Allocator,
        device: Device,
        graphics: Queue,
        /// Uploads, on a queue of their own: a load never waits for a frame, nor a frame for a load.
        transfer: Queue,
        resources: ResourceManager,
        transfer_ctx: TransferContext,
        render_ctx: RenderContext,
        upload_lock: std.atomic.Mutex = .unlocked,

        const MetalBackend = @This();

        /// What `init` fails with: the device, its queues and tables, and a global table it cannot hold
        /// or that holds nothing.
        pub const InitError = Device.InitError || ResourceManager.InitError || error{ TextureTableTooLarge, SamplerTableTooLarge, GlobalTableEmpty };
        /// What `waitIdle` fails with: a queue that never finishes.
        pub const WaitIdleError = Queue.WaitError;
        /// What adopting a surface fails with: out of memory, and a handle taken.
        pub const AdoptSurfaceError = std.mem.Allocator.Error || error{SurfaceAlreadyExists};
        /// What `resizeSurface` fails with: no surface by that handle.
        pub const ResizeSurfaceError = error{SurfaceMissing};
        /// What `flushUploads` fails with: out of memory.
        pub const FlushUploadsError = std.mem.Allocator.Error;
        /// What `beginRendering` fails with: the slot's last frame never finishing, a frame begun.
        pub const BeginRenderingError = render_context.BeginError;
        /// What `endRendering` fails with: no frame begun, and a render pass left open.
        pub const EndRenderingError = render_context.EndError;
        /// What `submit` fails with: no frame begun, and no command buffer to signal with.
        pub const SubmitError = error{ FrameInactive, OutOfDeviceMemory };
        /// What `present` fails with: nothing — a frame's drawables are presented by its submission.
        pub const PresentError = error{};

        /// The backend, made in place: what it hands out points into it.
        pub fn init(allocator: std.mem.Allocator) InitError!MetalBackend {
            var device = try Device.init();
            errdefer device.deinit();

            // Checked here, once, against what the device's argument buffers hold.
            if (gpu_config.max_textures == 0 or gpu_config.max_samplers == 0) return error.GlobalTableEmpty;
            const device_limits = device.limits();
            if (gpu_config.max_textures > device_limits.max_bindless_textures) return error.TextureTableTooLarge;
            if (gpu_config.max_samplers > device_limits.max_bindless_samplers) return error.SamplerTableTooLarge;

            var graphics = try Queue.init(device.device);
            errdefer graphics.deinit();
            var transfer = try Queue.init(device.device);
            errdefer transfer.deinit();
            var resources = try ResourceManager.init(allocator, device.device, .{ .textures = gpu_config.max_textures, .samplers = gpu_config.max_samplers });
            errdefer resources.deinit();
            // Every command buffer the graphics queue runs has what a shader reaches resident.
            graphics.queue.addResidencySet(resources.residency);

            return .{
                .allocator = allocator,
                .device = device,
                .graphics = graphics,
                .transfer = transfer,
                .resources = resources,
                .transfer_ctx = .init(allocator, device.device, .{}),
                .render_ctx = .init(allocator),
            };
        }

        pub fn deinit(self: *MetalBackend) void {
            self.render_ctx.cancel(&self.resources);
            self.transfer_ctx.submit(&self.transfer) catch |err| log.err("staged uploads dropped at teardown: {t}", .{err});
            self.graphics.waitIdle() catch |err| log.err("failed to wait for the graphics queue before teardown: {t}", .{err});
            self.transfer.waitIdle() catch |err| log.err("failed to wait for the transfer queue before teardown: {t}", .{err});
            self.render_ctx.deinit();
            self.transfer_ctx.deinit();
            self.resources.deinit();
            self.transfer.deinit();
            self.graphics.deinit();
            self.device.deinit();
        }

        pub fn limits(self: *const MetalBackend) Gpu.Limits {
            return self.device.limits();
        }

        /// Wait for everything submitted to finish, and destroy what was waiting for it.
        pub fn waitIdle(self: *MetalBackend) WaitIdleError!void {
            try self.graphics.waitIdle();
            try self.transfer.waitIdle();
            self.releaseRetired();
        }

        /// Take `layer`, a window's, as `surface_handle`, `size` pixels large: its drawables, handed over
        /// by a display link (`handDrawable`), are what a pass on the surface draws into.
        pub fn adoptSurface(self: *MetalBackend, layer: *quartzcore.MetalLayer, size: math.Size2Du, surface_handle: Gpu.Surface.Handle) AdoptSurfaceError!void {
            if (!gpu_config.presentation) @compileError("Surface creation requires presentation to be enabled in the GPU config.");
            try self.resources.createSurface(surface_handle, layer, size);
        }

        /// What `handDrawable` fails with: no surface by that handle.
        pub const HandDrawableError = error{SurfaceMissing};

        /// Take `drawable`, from a display link, as what the next frame draws `surface_handle` into, in
        /// place of one handed before and not yet drawn. Between frames.
        pub fn handDrawable(self: *MetalBackend, surface_handle: Gpu.Surface.Handle, drawable: *quartzcore.MetalDrawable) HandDrawableError!void {
            std.debug.assert(!self.render_ctx.isRecording());
            try self.resources.handDrawable(surface_handle, drawable);
        }

        /// Release every drawable handed over and not drawn, after the frame it was for: one kept keeps
        /// its layer a drawable short, and a display link stops calling once its layer has none to
        /// give. Between frames.
        pub fn dropHandedDrawables(self: *MetalBackend) void {
            std.debug.assert(!self.render_ctx.isRecording());
            self.resources.dropDrawables();
        }

        /// Not on `Gpu.Context`: a surface is the presentation service's, which the runtime owns.
        pub fn destroySurface(self: *MetalBackend, surface_handle: Gpu.Surface.Handle) void {
            self.resources.destroySurface(surface_handle);
        }

        /// The window behind `surface_handle` changed size.
        pub fn resizeSurface(self: *MetalBackend, surface_handle: Gpu.Surface.Handle, size: math.Size2Du) ResizeSurfaceError!void {
            try self.resources.resizeSurface(surface_handle, size);
        }

        pub fn beginRendering(self: *MetalBackend) BeginRenderingError!rendering.Frame {
            try self.render_ctx.begin(&self.graphics);
            self.releaseRetired();
            return .{ .ctx = self, .vtab = &frame_vtab };
        }

        pub fn endRendering(self: *MetalBackend) EndRenderingError!void {
            try self.render_ctx.end();
        }

        /// The frame submission: its command buffers in the order they were vended, presenting what it
        /// drew to. Uploads are not part of it — they go to the transfer queue on their own (`flushUploads`).
        pub fn submit(self: *MetalBackend) SubmitError!void {
            errdefer self.cancelFrame();
            const ticket = try self.render_ctx.submit(&self.graphics, &self.resources);
            self.resources.commitFrameUsages(ticket, self.render_ctx.frames_submitted - 1);
            self.resources.resolveRetiredFrame(ticket);
        }

        /// Drop the open frame, as a failed `submit` does: nothing recorded in it runs.
        pub fn cancelFrame(self: *MetalBackend) void {
            if (!self.render_ctx.isRecording()) return;
            self.render_ctx.cancel(&self.resources);
            self.resources.restoreFrameUsages();
            self.resources.resolveRetiredFrame(self.graphics.pendingValue() - 1);
        }

        /// Whether the frame showed anything on a surface: its submission presented its drawables, and
        /// a frame acquiring none — every window hidden, or no drawable handed — shows nothing.
        pub fn present(self: *MetalBackend) PresentError!bool {
            if (!gpu_config.presentation) @compileError("Presentation is not enabled in the GPU config.");
            return self.render_ctx.presented;
        }

        /// Commit any staged uploads to the transfer queue now. Independent of frames.
        pub fn flushUploads(self: *MetalBackend) FlushUploadsError!void {
            self.lockUploads();
            defer self.unlockUploads();
            try self.transfer_ctx.submit(&self.transfer);
        }

        pub fn gpuContext(self: *MetalBackend) Gpu.Context {
            return .{ .ctx = self, .vtab = &ctx_vtab };
        }

        /// Destroy what `handle` names once no uncommitted upload can copy into it: an open batch is
        /// committed first, so the copy is among the submissions the resource waits for.
        fn destroyAfterUploads(
            self: *MetalBackend,
            handle: anytype,
            comptime destroy: fn (*ResourceManager, @TypeOf(handle), resource_manager_file.Retire) void,
        ) void {
            {
                self.lockUploads();
                defer self.unlockUploads();
                if (self.transfer_ctx.hasPendingBatch()) {
                    self.transfer_ctx.submit(&self.transfer) catch |err| {
                        log.err("could not submit pending uploads before destroying {f}: {t}; leaking it rather than racing the copy", .{ handle, err });
                        return;
                    };
                }
                destroy(&self.resources, handle, self.findRetire());
            }
            self.releaseRetired();
        }

        /// Destroy what `handle` names once no submission can name it.
        fn destroyRetiring(
            self: *MetalBackend,
            handle: anytype,
            comptime destroy: fn (*ResourceManager, @TypeOf(handle), resource_manager_file.Retire) void,
        ) void {
            destroy(&self.resources, handle, self.findRetire());
            self.releaseRetired();
        }

        /// The submissions a resource destroyed now waits for: the newest on each queue, and the frame
        /// being recorded, if there is one — it may have named the resource, and is submitted later.
        fn findRetire(self: *MetalBackend) resource_manager_file.Retire {
            return .{
                .graphics = if (self.render_ctx.isRecording()) null else self.graphics.pendingValue() - 1,
                .transfer = self.transfer.pendingValue() - 1,
            };
        }

        fn releaseRetired(self: *MetalBackend) void {
            self.resources.releaseRetired(.{ .graphics = self.graphics.completedValue(), .transfer = self.transfer.completedValue() });
        }

        /// A creation found no room: wait for the destroyed resources `holding` it whose frames were
        /// submitted, and release them. `false` when there are none.
        fn waitForRetired(self: *MetalBackend, holding: resource_manager_file.Holding) Queue.WaitError!bool {
            const retire = self.resources.findRetiredHolding(holding) orelse return false;
            try self.graphics.wait(retire.graphics.?);
            try self.transfer.wait(retire.transfer);
            self.releaseRetired();
            return true;
        }

        fn lockUploads(self: *MetalBackend) void {
            while (!self.upload_lock.tryLock()) std.atomic.spinLoopHint();
        }

        fn unlockUploads(self: *MetalBackend) void {
            self.upload_lock.unlock();
        }

        fn from(ctx: *anyopaque) *MetalBackend {
            return @ptrCast(@alignCast(ctx));
        }

        //############ Context interface ##########################################################

        fn limitsFn(ctx: *anyopaque) Gpu.Limits {
            return from(ctx).device.limits();
        }

        fn surfaceSize(ctx: *anyopaque, handle: Gpu.Surface.Handle) !math.Size2Du {
            const surface = from(ctx).resources.getSurface(handle) orelse return error.SurfaceMissing;
            return surface.size;
        }

        fn surfaceFormat(ctx: *anyopaque, handle: Gpu.Surface.Handle) !Gpu.Format.Color {
            const surface = from(ctx).resources.getSurface(handle) orelse return error.SurfaceMissing;
            return surface.format;
        }

        fn createStaticBuffer(ctx: *anyopaque, binding: Gpu.Buffer.Binding, size: usize) !Gpu.Buffer.Handle {
            const handle = Gpu.Buffer.Handle.next();
            try from(ctx).resources.createStaticBuffer(handle, binding, size);
            return handle;
        }

        fn createDynamicBuffer(ctx: *anyopaque, binding: Gpu.Buffer.Binding, size: usize) !Gpu.Buffer.Handle {
            const handle = Gpu.Buffer.Handle.next();
            try from(ctx).resources.createDynamicBuffer(handle, binding, size);
            return handle;
        }

        fn gpuAddress(ctx: *anyopaque, handle: Gpu.Buffer.Handle) !u64 {
            return try from(ctx).resources.gpuAddress(handle, null);
        }

        fn beginBufferWrite(ctx: *anyopaque, handle: Gpu.Buffer.Handle, offset: u64, size: usize) !Gpu.Buffer.WriteDesc {
            const self = from(ctx);
            self.lockUploads();
            defer self.unlockUploads();
            return try self.resources.beginBufferWrite(&self.transfer_ctx, &self.transfer, handle, offset, size);
        }

        fn endBufferWrite(ctx: *anyopaque, write: Gpu.Buffer.WriteDesc) !void {
            const self = from(ctx);
            self.lockUploads();
            defer self.unlockUploads();
            try self.resources.endBufferWrite(&self.transfer_ctx, &self.transfer, write);
        }

        fn cancelBufferWrite(ctx: *anyopaque, write: Gpu.Buffer.WriteDesc) void {
            const self = from(ctx);
            self.lockUploads();
            defer self.unlockUploads();
            self.resources.cancelBufferWrite(&self.transfer_ctx, write);
        }

        fn destroyBuffer(ctx: *anyopaque, handle: Gpu.Buffer.Handle) void {
            from(ctx).destroyAfterUploads(handle, ResourceManager.destroyBuffer);
        }

        fn createReadbackBuffer(ctx: *anyopaque, size: usize) !Gpu.Buffer.Handle {
            const handle = Gpu.Buffer.Handle.next();
            try from(ctx).resources.createReadbackBuffer(handle, size);
            return handle;
        }

        /// Waits for both queues: there is no per-copy ticket, and a readback is not per frame.
        fn readbackBytes(ctx: *anyopaque, handle: Gpu.Buffer.Handle) ![]const u8 {
            const self = from(ctx);
            const bytes = try self.resources.readbackBytes(handle);
            self.graphics.waitIdle() catch return error.DeviceLost;
            return bytes;
        }

        fn createTexture(ctx: *anyopaque, desc: Gpu.Texture.Desc) !Gpu.Texture.Handle {
            const self = from(ctx);
            const handle = Gpu.Texture.Handle.next();
            self.resources.createTexture(handle, desc) catch |err| switch (err) {
                error.TextureTableFull => {
                    if (!(self.waitForRetired(.texture_elements) catch return error.DeviceLost)) return err;
                    try self.resources.createTexture(handle, desc);
                },
                else => return err,
            };
            return handle;
        }

        fn beginTextureWrite(ctx: *anyopaque, handle: Gpu.Texture.Handle, desc: Gpu.Texture.UploadDesc) !Gpu.Texture.WriteDesc {
            const self = from(ctx);
            self.lockUploads();
            defer self.unlockUploads();
            return try self.resources.beginTextureWrite(&self.transfer_ctx, &self.transfer, handle, desc);
        }

        fn endTextureWrite(ctx: *anyopaque, write: Gpu.Texture.WriteDesc) !void {
            const self = from(ctx);
            self.lockUploads();
            defer self.unlockUploads();
            try self.resources.endTextureWrite(&self.transfer_ctx, &self.transfer, write);
        }

        fn cancelTextureWrite(ctx: *anyopaque, write: Gpu.Texture.WriteDesc) void {
            const self = from(ctx);
            self.lockUploads();
            defer self.unlockUploads();
            self.resources.cancelTextureWrite(&self.transfer_ctx, write);
        }

        fn textureIndex(ctx: *anyopaque, handle: Gpu.Texture.Handle) !u32 {
            return try from(ctx).resources.textureIndex(handle);
        }

        fn destroyTexture(ctx: *anyopaque, handle: Gpu.Texture.Handle) void {
            from(ctx).destroyAfterUploads(handle, ResourceManager.destroyTexture);
        }

        fn createSampler(ctx: *anyopaque, desc: Gpu.Sampler.Desc) !Gpu.Sampler.Handle {
            const self = from(ctx);
            const handle = Gpu.Sampler.Handle.next();
            const anisotropy = self.device.limits().max_sampler_anisotropy;
            self.resources.createSampler(handle, desc, anisotropy) catch |err| switch (err) {
                error.SamplerTableFull => {
                    if (!(self.waitForRetired(.sampler_elements) catch return error.DeviceLost)) return err;
                    try self.resources.createSampler(handle, desc, anisotropy);
                },
                else => return err,
            };
            return handle;
        }

        fn samplerIndex(ctx: *anyopaque, handle: Gpu.Sampler.Handle) !u32 {
            return try from(ctx).resources.samplerIndex(handle);
        }

        fn destroySampler(ctx: *anyopaque, handle: Gpu.Sampler.Handle) void {
            from(ctx).destroyRetiring(handle, ResourceManager.destroySampler);
        }

        fn createPipelineLayout(ctx: *anyopaque, desc: Gpu.PipelineLayout.Desc) !Gpu.PipelineLayout.Handle {
            const handle = Gpu.PipelineLayout.Handle.next();
            try from(ctx).resources.createPipelineLayout(handle, desc);
            return handle;
        }

        fn destroyPipelineLayout(ctx: *anyopaque, handle: Gpu.PipelineLayout.Handle) void {
            from(ctx).resources.destroyPipelineLayout(handle);
        }

        fn createGraphicsPipeline(ctx: *anyopaque, desc: Gpu.Pipeline.GraphicsDesc) !Gpu.Pipeline.Handle {
            const handle = Gpu.Pipeline.Handle.next();
            try from(ctx).resources.createGraphicsPipeline(handle, desc);
            return handle;
        }

        fn createComputePipeline(ctx: *anyopaque, desc: Gpu.Pipeline.ComputeDesc) !Gpu.Pipeline.Handle {
            const self = from(ctx);
            const handle = Gpu.Pipeline.Handle.next();
            try self.resources.createComputePipeline(handle, desc);
            return handle;
        }

        fn destroyPipeline(ctx: *anyopaque, handle: Gpu.Pipeline.Handle) void {
            from(ctx).destroyRetiring(handle, ResourceManager.destroyPipeline);
        }

        fn createOffscreenTarget(ctx: *anyopaque, desc: Gpu.OffscreenTarget.Desc) !Gpu.OffscreenTarget.Handle {
            const self = from(ctx);
            const handle = Gpu.OffscreenTarget.Handle.next();
            self.resources.createOffscreenTarget(handle, desc) catch |err| switch (err) {
                error.TextureTableFull => {
                    if (!(self.waitForRetired(.texture_elements) catch return error.DeviceLost)) return err;
                    try self.resources.createOffscreenTarget(handle, desc);
                },
                else => return err,
            };
            return handle;
        }

        fn destroyOffscreenTarget(ctx: *anyopaque, handle: Gpu.OffscreenTarget.Handle) void {
            from(ctx).destroyRetiring(handle, ResourceManager.destroyOffscreenTarget);
        }

        fn offscreenTargetSize(ctx: *anyopaque, handle: Gpu.OffscreenTarget.Handle) !math.Size2Du {
            const target = from(ctx).resources.getOffscreenTarget(handle) orelse return error.OffscreenTargetNotFound;
            return target.size;
        }

        fn offscreenTargetFormat(ctx: *anyopaque, handle: Gpu.OffscreenTarget.Handle) !Gpu.Format {
            const target = from(ctx).resources.getOffscreenTarget(handle) orelse return error.OffscreenTargetNotFound;
            return target.format;
        }

        fn flushUploadsFn(ctx: *anyopaque) !void {
            try from(ctx).flushUploads();
        }

        fn pendingUploadTicket(ctx: *anyopaque) u64 {
            return from(ctx).transfer.pendingValue();
        }

        fn completedUploads(ctx: *anyopaque) !u64 {
            return from(ctx).transfer.completedValue();
        }

        fn createPassTimes(ctx: *anyopaque, desc: Gpu.PassTimes.Desc) !Gpu.PassTimes.Handle {
            const self = from(ctx);
            const counters = self.device.timestamps orelse return error.PassTimesUnsupported;
            const handle = Gpu.PassTimes.Handle.next();
            try self.resources.createPassTimes(handle, desc, counters);
            return handle;
        }

        fn destroyPassTimes(ctx: *anyopaque, handle: Gpu.PassTimes.Handle) void {
            from(ctx).destroyRetiring(handle, ResourceManager.destroyPassTimes);
        }

        fn createCounters(ctx: *anyopaque, desc: Gpu.Counters.Desc) !Gpu.Counters.Handle {
            const self = from(ctx);
            const handle = Gpu.Counters.Handle.next();
            try self.resources.createCounters(handle, desc);
            return handle;
        }

        fn destroyCounters(ctx: *anyopaque, handle: Gpu.Counters.Handle) void {
            from(ctx).destroyRetiring(handle, ResourceManager.destroyCounters);
        }

        /// The newest frame that asked for the set and has finished — a submitted one still on its slot,
        /// or the one kept when its slot was asked for again.
        fn readCounters(ctx: *anyopaque, handle: Gpu.Counters.Handle, out: []u32) !?u64 {
            const self = from(ctx);
            const set = self.resources.getCounters(handle) orelse return error.CountersNotFound;
            if (out.len != set.count) return error.CountersOutputInvalid;
            const completed = self.graphics.completedValue();
            var newest: ?usize = null;
            for (set.submitted, 0..) |submitted, frame_index| {
                const done = submitted orelse continue;
                if (done.ticket > completed) continue;
                if (newest == null or done.frame > set.submitted[newest.?].?.frame) newest = frame_index;
            }
            if (set.kept_frame != null and (newest == null or set.kept_frame.? > set.submitted[newest.?].?.frame)) {
                @memcpy(out, set.kept);
                return set.kept_frame.?;
            }
            const frame_index = newest orelse return null;
            @memcpy(out, set.values(frame_index));
            return set.submitted[frame_index].?.frame;
        }

        /// The newest frame that named a slot and has finished — a submitted one still on its slot, or
        /// the one kept when its slot was recorded again — each slot's time in the GPU's ticks made
        /// nanoseconds against the CPU's clock.
        fn readPassTimes(ctx: *anyopaque, handle: Gpu.PassTimes.Handle, out: []?std.Io.Duration) !?u64 {
            const self = from(ctx);
            const set = self.resources.getPassTimes(handle) orelse return error.PassTimesNotFound;
            if (out.len != set.count) return error.PassTimesOutputInvalid;
            const completed = self.graphics.completedValue();
            var newest: ?usize = null;
            for (set.submitted, 0..) |submitted, frame_index| {
                const done = submitted orelse continue;
                if (done.ticket > completed) continue;
                if (newest == null or done.frame > set.submitted[newest.?].?.frame) newest = frame_index;
            }
            const now = self.device.sampleClocks();
            const kept_is_newer = set.kept_frame != null and (newest == null or set.kept_frame.? > set.submitted[newest.?].?.frame);
            if (kept_is_newer) {
                for (out, set.kept) |*time, ticks| time.* = if (ticks) |t| .fromNanoseconds(self.device.ticksToNanoseconds(t, now)) else null;
                return set.kept_frame.?;
            }
            const frame_index = newest orelse return null;
            const ticks = try self.allocator.alloc(?u64, set.count);
            defer self.allocator.free(ticks);
            try set.readTicks(frame_index, ticks);
            for (out, ticks) |*time, slot| time.* = if (slot) |t| .fromNanoseconds(self.device.ticksToNanoseconds(t, now)) else null;
            return set.submitted[frame_index].?.frame;
        }

        //############ Frame interface ############################################################

        fn frameCommandBuffer(ctx: *anyopaque) !rendering.CommandBuffer {
            const self = from(ctx);
            return try self.render_ctx.commandBuffer(&self.graphics, &self.resources);
        }

        const ctx_vtab = core.boundary.implement(Gpu.Context.VTab, .{
            .limits = &limitsFn,
            .surfaceSize = &surfaceSize,
            .surfaceFormat = &surfaceFormat,
            .createStaticBuffer = &createStaticBuffer,
            .createDynamicBuffer = &createDynamicBuffer,
            .gpuAddress = &gpuAddress,
            .beginBufferWrite = &beginBufferWrite,
            .endBufferWrite = &endBufferWrite,
            .cancelBufferWrite = &cancelBufferWrite,
            .destroyBuffer = &destroyBuffer,
            .createReadbackBuffer = &createReadbackBuffer,
            .readbackBytes = &readbackBytes,
            .createTexture = &createTexture,
            .textureIndex = &textureIndex,
            .beginTextureWrite = &beginTextureWrite,
            .endTextureWrite = &endTextureWrite,
            .cancelTextureWrite = &cancelTextureWrite,
            .destroyTexture = &destroyTexture,
            .createSampler = &createSampler,
            .samplerIndex = &samplerIndex,
            .destroySampler = &destroySampler,
            .createPipelineLayout = &createPipelineLayout,
            .destroyPipelineLayout = &destroyPipelineLayout,
            .createGraphicsPipeline = &createGraphicsPipeline,
            .createComputePipeline = &createComputePipeline,
            .destroyPipeline = &destroyPipeline,
            .createOffscreenTarget = &createOffscreenTarget,
            .destroyOffscreenTarget = &destroyOffscreenTarget,
            .offscreenTargetSize = &offscreenTargetSize,
            .offscreenTargetFormat = &offscreenTargetFormat,
            .flushUploads = &flushUploadsFn,
            .pendingUploadTicket = &pendingUploadTicket,
            .completedUploads = &completedUploads,
            .createPassTimes = &createPassTimes,
            .destroyPassTimes = &destroyPassTimes,
            .readPassTimes = &readPassTimes,
            .createCounters = &createCounters,
            .destroyCounters = &destroyCounters,
            .readCounters = &readCounters,
        });

        const frame_vtab = core.boundary.implement(rendering.Frame.VTab, .{
            .commandBuffer = &frameCommandBuffer,
        });
    };
}
