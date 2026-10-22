const std = @import("std");
const vk = @import("vulkan");
const RenderContext = @import("recording/render_context.zig").RenderContext;
const TransferContext = @import("transfer/TransferContext.zig");
const device = @import("device/device.zig");
const ResourceManager = @import("resources/resource_manager.zig").ResourceManager;
const core = @import("core");
const math = @import("math");
const Queue = @import("device/Queue.zig");
const utils = @import("utils");
const Loader = @import("device/Loader.zig");

const assert = utils.assert;
const log = std.log.scoped(.vulkan);

/// How much the backend logs unless a program says otherwise: warnings and errors. Below them is a
/// running commentary — the loader's layer callstack a line at a time, every device and swapchain made
/// and destroyed — that would drown a program's own log. Every line the backend logs, the driver's
/// included, is under the `vulkan` scope, so a program's root shows more with
/// `.log_scope_levels = &.{.{ .scope = .vulkan, .level = .info }}` in its `std_options`.
pub const default_log_scope_level: std.log.ScopeLevel = .{ .scope = .vulkan, .level = .warn };
const rendering = core.rendering;

const Wsi = @import("device/Wsi.zig");
const Gpu = core.Gpu;
const config = @import("config");
const GpuConfig = config.GpuConfig;

/// The Vulkan backend for `gpu_config`: its capabilities from the config's flags, its tuning from
/// `gpu_config.backend.vulkan`.
pub fn Backend(comptime gpu_config: GpuConfig) type {
    if (!gpu_config.rendering and gpu_config.presentation) {
        @compileError("Vulkan presentation requires rendering to be enabled. Set config.gpu.rendering = true.");
    }
    const cfg = gpu_config.backend.vulkan;
    // The depth multiplies real resources — `n` command pools, `n` images per offscreen target, `n`
    // whole allocations per dynamic buffer — so the bound stops a typo costing GPU memory. Depths
    // above 4 are already pathological for input latency.
    if (cfg.max_frames_in_flight < 1 or cfg.max_frames_in_flight > 8) {
        @compileError("VulkanConfig.max_frames_in_flight must be between 1 and 8.");
    }
    const frames = cfg.max_frames_in_flight;
    const VulkanCore = device.Core(gpu_config);

    return struct {
        allocator: std.mem.Allocator,
        core: VulkanCore,
        transfer_ctx: TransferContext,
        resource_manager: ResourceManager(frames),
        upload_lock: std.atomic.Mutex,
        render_ctx: if (gpu_config.rendering) RenderContext(frames) else void,

        const VulkanBackend = @This();

        pub fn init(
            allocator: std.mem.Allocator,
            loader: Loader,
            /// What the window system presenting through this backend needs; `null` for headless.
            wsi: ?Wsi,
            /// Which family uploads go on. The caller's to decide — the runtime reads it from the
            /// environment (`readTransferQueuePreference`); the backend never sees the environment.
            transfer_preference: Queue.TransferQueuePreference,
        ) !VulkanBackend {
            var vulkan_core = try VulkanCore.init(allocator, loader, wsi, transfer_preference);
            errdefer vulkan_core.deinit();

            const core_handles = vulkan_core.handles();

            var transfer_ctx = try TransferContext.init(allocator, core_handles, .{});
            errdefer transfer_ctx.deinit();

            // The global tables are sized here, once, and checked against what the device can bind:
            // asking for more would otherwise fail inside descriptor-set-layout creation, where the
            // numbers no longer appear.
            const device_limits = vulkan_core.limits();
            if (cfg.max_textures > device_limits.max_bindless_textures) return error.TextureTableTooLarge;
            if (cfg.max_samplers > device_limits.max_bindless_samplers) return error.SamplerTableTooLarge;
            var resource_manager = try ResourceManager(frames).init(allocator, core_handles, .{
                .textures = cfg.max_textures,
                .samplers = cfg.max_samplers,
            });
            errdefer resource_manager.deinit();

            var render_ctx: if (gpu_config.rendering) RenderContext(frames) else void = if (gpu_config.rendering)
                try RenderContext(frames).init(allocator, core_handles)
            else {};
            errdefer if (gpu_config.rendering) render_ctx.deinit();

            return VulkanBackend{
                .allocator = allocator,
                .core = vulkan_core,
                .transfer_ctx = transfer_ctx,
                .resource_manager = resource_manager,
                .upload_lock = .unlocked,
                .render_ctx = render_ctx,
            };
        }

        pub fn deinit(self: *VulkanBackend) void {
            self.waitIdle() catch |err| {
                log.err("failed to wait for device idle before teardown: {}", .{err});
            };
            self.lockUploads();
            defer self.unlockUploads();
            if (gpu_config.rendering) {
                self.render_ctx.deinit();
            }
            self.resource_manager.deinit();
            self.transfer_ctx.deinit();
            self.core.deinit();
        }

        pub fn waitIdle(self: *VulkanBackend) !void {
            try self.core.device.deviceWaitIdle();
        }

        /// The instance a window system creates its surfaces against.
        pub fn instance(self: *const VulkanBackend) vk.Instance {
            return self.core.instance.handle;
        }

        /// Take ownership of `surface`, made by a window system's integration against `instance()`,
        /// as `surface_handle`, `size` pixels large. Destroyed by this backend from here on, on
        /// failure included.
        pub fn adoptSurface(self: *VulkanBackend, surface: vk.SurfaceKHR, size: math.Size2Du, surface_handle: Gpu.Surface.Handle) !void {
            if (!gpu_config.presentation) {
                @compileError("Surface creation requires presentation to be enabled in the GPU config.");
            }
            try self.resource_manager.createSurface(surface_handle, surface, size);
        }

        /// Not on `Gpu.Context`: a surface is the presentation service's, which the runtime owns
        /// (`runtime/presentation/CanvasWindow.zig`), so an app holding the device cannot destroy or resize its
        /// host's. Waits for the device, like every destroy that frees what a frame may read.
        pub fn destroySurface(self: *VulkanBackend, surface_handle: Gpu.Surface.Handle) void {
            self.resource_manager.destroySurface(surface_handle);
        }

        /// The window behind `surface_handle` changed size. The runtime calls this on every
        /// `window_resized` (`Runtime.resizeSurfaces`, which says why that is the runtime's to do).
        pub fn resizeSurface(self: *VulkanBackend, surface_handle: Gpu.Surface.Handle, size: math.Size2Du) !void {
            try self.resource_manager.resizeSurface(surface_handle, size);
        }

        /// The frame submission: render work plus presentation sync. Uploads are deliberately not
        /// part of it — they go to the transfer queue on their own schedule (`flushUploads`).
        pub fn submit(self: *VulkanBackend) !void {
            errdefer self.cancelFrame();

            if (!gpu_config.rendering) return;

            // The frame submission has a fixed shape: the command buffers recorded this frame, one
            // wait/signal pair per swapchain being presented, and the upload dependency below.
            const arena = self.renderContext().frameAllocator() orelse return error.NoActiveFrame;

            var command_buffers: std.ArrayList(vk.CommandBuffer) = .empty;
            var wait_binary: std.ArrayList(Queue.BinaryWait) = .empty;
            var signal_binary: std.ArrayList(vk.Semaphore) = .empty;

            try self.renderContext().commandBuffers(&command_buffers, arena);

            if (gpu_config.presentation) {
                try self.resource_manager.collectSwapchainSync(arena, &wait_binary, &signal_binary);
            }

            // Uploads are gated per-resource: a frame only ever references resources whose transfers
            // have already completed. But "already completed" is not by itself a dependency the
            // device knows about — a semaphore signal makes writes available, and only a matching
            // wait makes them visible to another queue. So the frame waits on the transfer
            // timeline's completed value.
            //
            // It costs nothing: that value is signalled before the wait is even submitted, so the
            // wait is satisfied immediately. This is the correctness half of the residency gate,
            // not a scheduling dependency — do not remove it.
            const transfer_queue = self.core.transferQueue();
            const completed = try transfer_queue.completedValue(self.core.device);
            var wait_timeline: [1]Queue.TimelineWait = undefined;
            var timeline_waits: []const Queue.TimelineWait = &.{};
            if (completed > 0) {
                wait_timeline[0] = .{
                    .ticket = .{ .semaphore = transfer_queue.timelineSemaphore(), .value = completed },
                    .stage = .{ .all_commands = true },
                };
                timeline_waits = wait_timeline[0..1];
            }

            const ticket = try self.core.graphicsQueue().submit(self.allocator, .{
                .command_buffers = command_buffers.items,
                .wait_binary = wait_binary.items,
                .wait_timeline = timeline_waits,
                .signal_binary = signal_binary.items,
            });

            // Only after the submit succeeded does anything get a ticket; a failed submit leaves
            // every slot as it was, with nothing to un-cancel.
            self.renderContext().finishFrame(ticket);
            self.resource_manager.commitFrameUsages();
            if (gpu_config.presentation) {
                self.resource_manager.setSwapchainSubmissionTicket(ticket);
            }
        }

        /// Drop the open frame, as a failed `submit` does: nothing recorded in it runs, so every image
        /// it transitioned goes back to the usage the last submitted frame left it in.
        pub fn cancelFrame(self: *VulkanBackend) void {
            if (!gpu_config.rendering) return;
            self.renderContext().cancelFrame();
            self.resource_manager.restoreFrameUsages();
        }

        /// Submit any staged uploads to the transfer queue now. Independent of frames.
        pub fn flushUploads(self: *VulkanBackend) !void {
            self.lockUploads();
            defer self.unlockUploads();
            try self.transfer_ctx.submit(self.core.transferQueue());
        }

        pub fn beginRendering(self: *VulkanBackend) !rendering.Frame {
            try self.renderContext().begin();
            return .{
                .ctx = self,
                .vtab = &frame_vtab,
            };
        }

        pub fn endRendering(self: *VulkanBackend) !void {
            try self.renderContext().end();
        }

        pub fn present(self: *VulkanBackend) !void {
            if (!gpu_config.presentation) {
                @compileError("Presentation is not enabled in the GPU config.");
            }
            try self.resource_manager.presentSurfaces();
        }

        pub fn gpuContext(self: *VulkanBackend) Gpu.Context {
            return .{
                .ctx = self,
                .vtab = &ctx_vtab,
            };
        }

        fn renderContext(self: *VulkanBackend) *RenderContext(frames) {
            if (!gpu_config.rendering) {
                @compileError("RenderContext is not available because rendering is disabled in the configuration.");
            }
            return &self.render_ctx;
        }

        fn lockUploads(self: *VulkanBackend) void {
            while (!self.upload_lock.tryLock()) {
                std.atomic.spinLoopHint();
            }
        }

        fn unlockUploads(self: *VulkanBackend) void {
            self.upload_lock.unlock();
        }

        //############ Context interface ################################################3

        fn limits(ctx: *anyopaque) Gpu.Limits {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            return self.core.limits();
        }

        fn surfaceSize(ctx: *anyopaque, surface_handle: Gpu.Surface.Handle) anyerror!math.Size2Du {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            return try self.resource_manager.surfaceSize(surface_handle);
        }

        fn surfaceFormat(ctx: *anyopaque, surface_handle: Gpu.Surface.Handle) anyerror!Gpu.Format.Color {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            return try self.resource_manager.surfaceFormat(surface_handle);
        }

        fn createStaticBuffer(ctx: *anyopaque, binding: Gpu.Buffer.Binding, size: usize) anyerror!Gpu.Buffer.Handle {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const buffer_handle = Gpu.Buffer.Handle.next();
            try self.resource_manager.createStaticBuffer(buffer_handle, binding, size);
            return buffer_handle;
        }
        fn createDynamicBuffer(ctx: *anyopaque, binding: Gpu.Buffer.Binding, size: usize) anyerror!Gpu.Buffer.Handle {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const buffer_handle = Gpu.Buffer.Handle.next();
            try self.resource_manager.createDynamicBuffer(buffer_handle, binding, size);
            return buffer_handle;
        }

        fn gpuAddress(ctx: *anyopaque, buffer_handle: Gpu.Buffer.Handle) anyerror!u64 {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            return try self.resource_manager.gpuAddress(buffer_handle, null);
        }

        fn beginBufferWrite(ctx: *anyopaque, buffer_handle: Gpu.Buffer.Handle, offset: u64, size: usize) anyerror!Gpu.Buffer.WriteDesc {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.lockUploads();
            defer self.unlockUploads();

            return try self.resource_manager.beginBufferWrite(&self.transfer_ctx, buffer_handle, offset, size, null);
        }

        fn endBufferWrite(ctx: *anyopaque, write: Gpu.Buffer.WriteDesc) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.lockUploads();
            defer self.unlockUploads();

            try self.resource_manager.endBufferWrite(&self.transfer_ctx, write);
        }

        fn cancelBufferWrite(ctx: *anyopaque, write: Gpu.Buffer.WriteDesc) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.lockUploads();
            defer self.unlockUploads();

            self.resource_manager.cancelBufferWrite(&self.transfer_ctx, write);
        }

        fn destroyBuffer(ctx: *anyopaque, buffer_handle: Gpu.Buffer.Handle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.lockUploads();
            defer self.unlockUploads();

            // An unsubmitted batch may hold a copy into this buffer, and the destroy must not race it. A
            // caller can reach this legitimately — stage an upload, fail, unwind — so it is handled,
            // not asserted: submit the batch, and the device-idle wait inside the destroy covers it.
            if (self.transfer_ctx.hasPendingBatch()) {
                self.transfer_ctx.submit(self.core.transferQueue()) catch |err| {
                    log.err("could not submit pending uploads before destroying buffer {f}: {t}; leaking it rather than racing the copy", .{ buffer_handle, err });
                    return;
                };
            }
            self.resource_manager.destroyBuffer(buffer_handle);
        }

        fn createReadbackBuffer(ctx: *anyopaque, size: usize) anyerror!Gpu.Buffer.Handle {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const buffer_handle = Gpu.Buffer.Handle.next();
            try self.resource_manager.createReadbackBuffer(buffer_handle, size);
            return buffer_handle;
        }

        fn readbackBytes(ctx: *anyopaque, buffer_handle: Gpu.Buffer.Handle) anyerror![]const u8 {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            return try self.resource_manager.readbackBytes(buffer_handle);
        }

        fn createTexture(ctx: *anyopaque, desc: Gpu.Texture.Desc) anyerror!Gpu.Texture.Handle {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const texture_handle = Gpu.Texture.Handle.next();
            try self.resource_manager.createTexture(texture_handle, desc);
            return texture_handle;
        }

        fn beginTextureWrite(ctx: *anyopaque, texture_handle: Gpu.Texture.Handle, desc: Gpu.Texture.UploadDesc) anyerror!Gpu.Texture.WriteDesc {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.lockUploads();
            defer self.unlockUploads();

            return try self.resource_manager.beginTextureWrite(&self.transfer_ctx, texture_handle, desc);
        }

        fn endTextureWrite(ctx: *anyopaque, write: Gpu.Texture.WriteDesc) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.lockUploads();
            defer self.unlockUploads();

            try self.resource_manager.endTextureWrite(&self.transfer_ctx, write);
        }

        fn cancelTextureWrite(ctx: *anyopaque, write: Gpu.Texture.WriteDesc) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.lockUploads();
            defer self.unlockUploads();

            self.resource_manager.cancelTextureWrite(&self.transfer_ctx, write);
        }

        fn textureIndex(ctx: *anyopaque, texture_handle: Gpu.Texture.Handle) anyerror!u32 {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            return try self.resource_manager.textureIndex(texture_handle);
        }

        fn destroyTexture(ctx: *anyopaque, texture_handle: Gpu.Texture.Handle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.lockUploads();
            defer self.unlockUploads();

            // An unsubmitted batch may hold a copy into this texture, and the destroy must not race it. A
            // caller can reach this legitimately — stage an upload, fail, unwind — so it is handled,
            // not asserted: submit the batch, and the device-idle wait inside the destroy covers it.
            if (self.transfer_ctx.hasPendingBatch()) {
                self.transfer_ctx.submit(self.core.transferQueue()) catch |err| {
                    log.err("could not submit pending uploads before destroying texture {f}: {t}; leaking it rather than racing the copy", .{ texture_handle, err });
                    return;
                };
            }
            self.resource_manager.destroyTexture(texture_handle);
        }

        fn createSampler(ctx: *anyopaque, desc: Gpu.Sampler.Desc) anyerror!Gpu.Sampler.Handle {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const sampler_handle = Gpu.Sampler.Handle.next();
            try self.resource_manager.createSampler(sampler_handle, desc);
            return sampler_handle;
        }

        fn samplerIndex(ctx: *anyopaque, sampler_handle: Gpu.Sampler.Handle) anyerror!u32 {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            return try self.resource_manager.samplerIndex(sampler_handle);
        }

        fn destroySampler(ctx: *anyopaque, sampler_handle: Gpu.Sampler.Handle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.resource_manager.destroySampler(sampler_handle);
        }

        fn createShaderDataLayout(ctx: *anyopaque, desc: Gpu.ShaderData.LayoutDesc) anyerror!Gpu.ShaderData.LayoutHandle {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const layout_handle = Gpu.ShaderData.LayoutHandle.next();
            try self.resource_manager.createShaderDataLayout(layout_handle, desc);
            return layout_handle;
        }

        fn destroyShaderDataLayout(ctx: *anyopaque, layout_handle: Gpu.ShaderData.LayoutHandle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.resource_manager.destroyShaderDataLayout(layout_handle);
        }

        fn createShaderDataSetPool(ctx: *anyopaque, desc: Gpu.ShaderData.SetPoolDesc) anyerror!Gpu.ShaderData.SetPoolHandle {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const pool_handle = Gpu.ShaderData.SetPoolHandle.next();
            try self.resource_manager.createShaderDataSetPool(pool_handle, desc);
            return pool_handle;
        }

        fn destroyShaderDataSetPool(ctx: *anyopaque, pool_handle: Gpu.ShaderData.SetPoolHandle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.resource_manager.destroyShaderDataSetPool(pool_handle);
        }

        fn allocateShaderDataSet(ctx: *anyopaque, pool_handle: Gpu.ShaderData.SetPoolHandle, layout_handle: Gpu.ShaderData.LayoutHandle) anyerror!Gpu.ShaderData.SetHandle {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const set_handle = Gpu.ShaderData.SetHandle.next();
            try self.resource_manager.allocateShaderDataSet(set_handle, pool_handle, layout_handle);
            return set_handle;
        }

        fn writeShaderData(ctx: *anyopaque, set_handle: Gpu.ShaderData.SetHandle, writes: []const Gpu.ShaderData.Write) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            try self.resource_manager.writeShaderData(set_handle, writes);
        }

        fn freeShaderDataSet(ctx: *anyopaque, set_handle: Gpu.ShaderData.SetHandle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.resource_manager.freeShaderDataSet(set_handle);
        }

        fn createPipelineLayout(ctx: *anyopaque, desc: Gpu.PipelineLayout.Desc) anyerror!Gpu.PipelineLayout.Handle {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const layout_handle = Gpu.PipelineLayout.Handle.next();
            try self.resource_manager.createPipelineLayout(layout_handle, desc);
            return layout_handle;
        }

        fn destroyPipelineLayout(ctx: *anyopaque, layout_handle: Gpu.PipelineLayout.Handle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.resource_manager.destroyPipelineLayout(layout_handle);
        }

        fn createGraphicsPipeline(ctx: *anyopaque, desc: Gpu.Pipeline.GraphicsDesc) anyerror!Gpu.Pipeline.Handle {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const pipeline_handle = Gpu.Pipeline.Handle.next();
            try self.resource_manager.createGraphicsPipeline(pipeline_handle, desc);
            return pipeline_handle;
        }

        fn destroyPipeline(ctx: *anyopaque, pipeline_handle: Gpu.Pipeline.Handle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.resource_manager.destroyPipeline(pipeline_handle);
        }

        fn createOffscreenTarget(ctx: *anyopaque, desc: Gpu.OffscreenTarget.Desc) anyerror!Gpu.OffscreenTarget.Handle {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const target_handle = Gpu.OffscreenTarget.Handle.next();
            try self.resource_manager.createOffscreenTarget(target_handle, desc);
            return target_handle;
        }

        fn destroyOffscreenTarget(ctx: *anyopaque, target_handle: Gpu.OffscreenTarget.Handle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.resource_manager.destroyOffscreenTarget(target_handle);
        }

        fn offscreenTargetSize(ctx: *anyopaque, target_handle: Gpu.OffscreenTarget.Handle) anyerror!math.Size2Du {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const target = self.resource_manager.getOffscreenTarget(target_handle) orelse return error.OffscreenTargetNotFound;
            return target.size;
        }

        fn flushUploadsFn(ctx: *anyopaque) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            try self.flushUploads();
        }

        fn pendingUploadTicket(ctx: *anyopaque) u64 {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            return self.core.transferQueue().pendingValue();
        }

        fn completedUploads(ctx: *anyopaque) anyerror!u64 {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            return try self.core.transferQueue().completedValue(self.core.device);
        }

        fn offscreenTargetFormat(ctx: *anyopaque, target_handle: Gpu.OffscreenTarget.Handle) anyerror!Gpu.Format {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const target = self.resource_manager.getOffscreenTarget(target_handle) orelse return error.OffscreenTargetNotFound;
            return target.format;
        }

        //############################### Frame Interface ############################################################

        fn frameCommandBuffer(ctx: *anyopaque) anyerror!rendering.CommandBuffer {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            return try self.renderContext().commandBuffer(&self.resource_manager);
        }

        //##########################################################################################################

        const ctx_vtab = core.boundary.implement(Gpu.Context.VTab, .{
            .limits = &limits,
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
            .createShaderDataLayout = &createShaderDataLayout,
            .destroyShaderDataLayout = &destroyShaderDataLayout,
            .createShaderDataSetPool = &createShaderDataSetPool,
            .destroyShaderDataSetPool = &destroyShaderDataSetPool,
            .allocateShaderDataSet = &allocateShaderDataSet,
            .writeShaderData = &writeShaderData,
            .freeShaderDataSet = &freeShaderDataSet,
            .createPipelineLayout = &createPipelineLayout,
            .destroyPipelineLayout = &destroyPipelineLayout,
            .createGraphicsPipeline = &createGraphicsPipeline,
            .destroyPipeline = &destroyPipeline,
            .createOffscreenTarget = &createOffscreenTarget,
            .destroyOffscreenTarget = &destroyOffscreenTarget,
            .offscreenTargetSize = &offscreenTargetSize,
            .offscreenTargetFormat = &offscreenTargetFormat,
            .flushUploads = &flushUploadsFn,
            .pendingUploadTicket = &pendingUploadTicket,
            .completedUploads = &completedUploads,
        });

        const frame_vtab = core.boundary.implement(rendering.Frame.VTab, .{
            .commandBuffer = &frameCommandBuffer,
        });
    };
}
