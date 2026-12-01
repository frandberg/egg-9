const std = @import("std");
const vk = @import("vulkan");
const render_context = @import("recording/render_context.zig");
const RenderContext = render_context.RenderContext;
const per_frame_command_pool = @import("recording/per_frame_command_pool.zig");
const TransferContext = @import("transfer/TransferContext.zig");
const device = @import("device/device.zig");
const resource_manager_file = @import("resources/resource_manager.zig");
const ResourceManager = resource_manager_file.ResourceManager;
const GlobalTables = @import("resources/GlobalTables.zig");
const swapchain = @import("resources/swapchain.zig");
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
    // Every slot is real GPU memory (`src/vulkan/CLAUDE.md`, frame pacing).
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

        /// What `init` fails with: bringing the device up, its transfer context, global tables and
        /// command pool, and a table larger than the device binds.
        pub const InitError = VulkanCore.InitError || TransferContext.InitError || GlobalTables.InitError || per_frame_command_pool.CreateError || error{ TextureTableTooLarge, SamplerTableTooLarge };
        /// What `waitIdle` fails with: the device's own wait.
        pub const WaitIdleError = vk.DeviceWrapper.DeviceWaitIdleError;
        /// What adopting a surface fails with: its swapchain, out of memory, and a handle taken.
        pub const AdoptSurfaceError = std.mem.Allocator.Error || swapchain.InitError || error{SurfaceAlreadyExists};
        /// What `resizeSurface` fails with: no surface by that handle.
        pub const ResizeSurfaceError = error{MissingSurface};
        /// What `flushUploads` fails with: ending and submitting the upload batch.
        pub const FlushUploadsError = TransferContext.SubmitError;
        /// What `beginRendering` fails with: waiting for the frame slot, resetting its pool, and a
        /// frame already begun.
        pub const BeginRenderingError = render_context.BeginError;
        /// What `endRendering` fails with: ending the frame's command buffers, no frame begun, and a
        /// render pass left open.
        pub const EndRenderingError = render_context.EndError;
        /// What `submit` fails with: gathering the frame, asking the transfer queue, submitting, and no
        /// frame begun.
        pub const SubmitError = std.mem.Allocator.Error || vk.DeviceWrapper.GetSemaphoreCounterValueError || vk.DeviceWrapper.QueueSubmit2Error || error{NoActiveFrame};
        /// What `present` fails with: presenting, remaking a swapchain a resize left behind, and waiting
        /// for the queue before remaking it.
        pub const PresentError = swapchain.PresentError || swapchain.InitError || vk.DeviceWrapper.QueueWaitIdleError;

        pub fn init(
            allocator: std.mem.Allocator,
            loader: Loader,
            /// What the window system presenting through this backend needs; `null` for headless.
            wsi: ?Wsi,
            /// Which family uploads go on. The caller's to decide — the runtime reads it from the
            /// environment (`readTransferQueuePreference`); the backend never sees the environment.
            transfer_preference: Queue.TransferQueuePreference,
        ) InitError!VulkanBackend {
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
            self.core.device.deviceWaitIdle() catch |err| {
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

        /// Wait for everything submitted to finish, and destroy what was waiting for it: every
        /// resource destroyed outside the frame being recorded.
        pub fn waitIdle(self: *VulkanBackend) WaitIdleError!void {
            try self.core.device.deviceWaitIdle();
            self.releaseRetired();
        }

        /// The instance a window system creates its surfaces against.
        pub fn instance(self: *const VulkanBackend) vk.Instance {
            return self.core.instance.handle;
        }

        /// Take ownership of `surface`, made by a window system's integration against `instance()`,
        /// as `surface_handle`, `size` pixels large. Destroyed by this backend from here on, on
        /// failure included.
        pub fn adoptSurface(self: *VulkanBackend, surface: vk.SurfaceKHR, size: math.Size2Du, surface_handle: Gpu.Surface.Handle) AdoptSurfaceError!void {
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
        pub fn resizeSurface(self: *VulkanBackend, surface_handle: Gpu.Surface.Handle, size: math.Size2Du) ResizeSurfaceError!void {
            try self.resource_manager.resizeSurface(surface_handle, size);
        }

        /// The frame submission: render work plus presentation sync. Uploads are deliberately not
        /// part of it — they go to the transfer queue on their own schedule (`flushUploads`).
        pub fn submit(self: *VulkanBackend) SubmitError!void {
            errdefer self.cancelFrame();

            if (!gpu_config.rendering) return;

            // The frame submission has a fixed shape: the command buffers recorded this frame, one
            // wait/signal pair per swapchain being presented, and the upload dependency below.
            const arena = self.renderContext().frameAllocator() orelse return error.NoActiveFrame;

            var command_buffers: std.ArrayList(vk.CommandBuffer) = .empty;
            var wait_binary: std.ArrayList(Queue.BinaryWait) = .empty;
            var signal_binary: std.ArrayList(vk.Semaphore) = .empty;

            try self.renderContext().collectCommandBuffers(&command_buffers, arena);

            if (gpu_config.presentation) {
                try self.resource_manager.collectSwapchainSync(arena, &wait_binary, &signal_binary);
            }

            // A wait on what the transfer queue has already completed: free, and what makes its writes
            // visible to this queue — do not remove it (`src/vulkan/CLAUDE.md`, uploads).
            const transfer_queue = self.core.transferQueue();
            const completed = try transfer_queue.queryCompletedValue(self.core.device);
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
            self.resource_manager.resolveRetiredFrame(ticket.value);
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
            self.resource_manager.resolveRetiredFrame(self.core.graphicsQueue().pendingValue() - 1);
        }

        /// Submit any staged uploads to the transfer queue now. Independent of frames.
        pub fn flushUploads(self: *VulkanBackend) FlushUploadsError!void {
            self.lockUploads();
            defer self.unlockUploads();
            try self.transfer_ctx.submit(self.core.transferQueue());
        }

        pub fn beginRendering(self: *VulkanBackend) BeginRenderingError!rendering.Frame {
            try self.renderContext().begin();
            self.releaseRetired();
            return .{
                .ctx = self,
                .vtab = &frame_vtab,
            };
        }

        pub fn endRendering(self: *VulkanBackend) EndRenderingError!void {
            try self.renderContext().end();
        }

        pub fn present(self: *VulkanBackend) PresentError!void {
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

        /// Destroy what `handle` names once no unsubmitted upload can copy into it: an open batch is
        /// submitted first, so the copy is among the submissions the resource waits for. A batch that
        /// cannot be submitted leaks the resource rather than racing the copy.
        fn destroyAfterUploads(
            self: *VulkanBackend,
            handle: anytype,
            comptime destroy: fn (*ResourceManager(frames), @TypeOf(handle), resource_manager_file.Retire) void,
        ) void {
            {
                self.lockUploads();
                defer self.unlockUploads();

                if (self.transfer_ctx.hasPendingBatch()) {
                    self.transfer_ctx.submit(self.core.transferQueue()) catch |err| {
                        log.err("could not submit pending uploads before destroying {f}: {t}; leaking it rather than racing the copy", .{ handle, err });
                        return;
                    };
                }
                destroy(&self.resource_manager, handle, self.findRetire());
            }
            self.releaseRetired();
        }

        /// Destroy what `handle` names once no submission can name it.
        fn destroyRetiring(
            self: *VulkanBackend,
            handle: anytype,
            comptime destroy: fn (*ResourceManager(frames), @TypeOf(handle), resource_manager_file.Retire) void,
        ) void {
            destroy(&self.resource_manager, handle, self.findRetire());
            self.releaseRetired();
        }

        /// The submissions a resource destroyed now waits for: the newest on each queue, and the frame
        /// being recorded, if there is one — it may have named the resource, and is submitted later.
        fn findRetire(self: *VulkanBackend) resource_manager_file.Retire {
            const recording = gpu_config.rendering and self.render_ctx.currentFrameContext() != null;
            return .{
                .graphics = if (recording) null else self.core.graphicsQueue().pendingValue() - 1,
                .transfer = self.core.transferQueue().pendingValue() - 1,
            };
        }

        /// Destroy every queued resource whose submissions have finished. One whose queue cannot be
        /// asked stays queued, for the next time.
        fn releaseRetired(self: *VulkanBackend) void {
            const completed: resource_manager_file.Completed = .{
                .graphics = self.core.graphicsQueue().queryCompletedValue(self.core.device) catch |err| {
                    log.warn("destroyed resources kept: the graphics queue's progress is unknown: {t}", .{err});
                    return;
                },
                .transfer = self.core.transferQueue().queryCompletedValue(self.core.device) catch |err| {
                    log.warn("destroyed resources kept: the transfer queue's progress is unknown: {t}", .{err});
                    return;
                },
            };
            self.resource_manager.releaseRetired(completed);
        }

        /// A creation found no room: wait for the destroyed resources `holding` it whose frames were
        /// submitted, and release them. `false` when there are none, and waiting would free nothing.
        fn waitForRetired(self: *VulkanBackend, holding: resource_manager_file.Holding) Queue.WaitError!bool {
            const retire = self.resource_manager.findRetiredHolding(holding) orelse return false;
            const forever = std.math.maxInt(u64);
            const graphics: Queue.SubmissionTicket = .{ .semaphore = self.core.graphicsQueue().timelineSemaphore(), .value = retire.graphics.? };
            try graphics.wait(self.core.device, forever);
            const transfer: Queue.SubmissionTicket = .{ .semaphore = self.core.transferQueue().timelineSemaphore(), .value = retire.transfer };
            try transfer.wait(self.core.device, forever);
            self.releaseRetired();
            return true;
        }

        fn lockUploads(self: *VulkanBackend) void {
            while (!self.upload_lock.tryLock()) {
                std.atomic.spinLoopHint();
            }
        }

        fn unlockUploads(self: *VulkanBackend) void {
            self.upload_lock.unlock();
        }

        //############ Context interface ##########################################################################

        fn limits(ctx: *anyopaque) Gpu.Limits {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            return self.core.limits();
        }

        fn surfaceSize(ctx: *anyopaque, surface_handle: Gpu.Surface.Handle) !math.Size2Du {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            return try self.resource_manager.surfaceSize(surface_handle);
        }

        fn surfaceFormat(ctx: *anyopaque, surface_handle: Gpu.Surface.Handle) !Gpu.Format.Color {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            return try self.resource_manager.surfaceFormat(surface_handle);
        }

        fn createStaticBuffer(ctx: *anyopaque, binding: Gpu.Buffer.Binding, size: usize) !Gpu.Buffer.Handle {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const buffer_handle = Gpu.Buffer.Handle.next();
            try self.resource_manager.createStaticBuffer(buffer_handle, binding, size);
            return buffer_handle;
        }
        fn createDynamicBuffer(ctx: *anyopaque, binding: Gpu.Buffer.Binding, size: usize) !Gpu.Buffer.Handle {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const buffer_handle = Gpu.Buffer.Handle.next();
            try self.resource_manager.createDynamicBuffer(buffer_handle, binding, size);
            return buffer_handle;
        }

        fn gpuAddress(ctx: *anyopaque, buffer_handle: Gpu.Buffer.Handle) !u64 {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            return try self.resource_manager.gpuAddress(buffer_handle, null);
        }

        fn beginBufferWrite(ctx: *anyopaque, buffer_handle: Gpu.Buffer.Handle, offset: u64, size: usize) !Gpu.Buffer.WriteDesc {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.lockUploads();
            defer self.unlockUploads();

            return try self.resource_manager.beginBufferWrite(&self.transfer_ctx, buffer_handle, offset, size, null);
        }

        fn endBufferWrite(ctx: *anyopaque, write: Gpu.Buffer.WriteDesc) !void {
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
            self.destroyAfterUploads(buffer_handle, ResourceManager(frames).destroyBuffer);
        }

        fn createReadbackBuffer(ctx: *anyopaque, size: usize) !Gpu.Buffer.Handle {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const buffer_handle = Gpu.Buffer.Handle.next();
            try self.resource_manager.createReadbackBuffer(buffer_handle, size);
            return buffer_handle;
        }

        fn readbackBytes(ctx: *anyopaque, buffer_handle: Gpu.Buffer.Handle) ![]const u8 {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            return try self.resource_manager.readbackBytes(buffer_handle);
        }

        fn createTexture(ctx: *anyopaque, desc: Gpu.Texture.Desc) !Gpu.Texture.Handle {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const texture_handle = Gpu.Texture.Handle.next();
            self.resource_manager.createTexture(texture_handle, desc) catch |err| switch (err) {
                error.TextureTableFull => {
                    if (!try self.waitForRetired(.texture_elements)) return err;
                    try self.resource_manager.createTexture(texture_handle, desc);
                },
                else => return err,
            };
            return texture_handle;
        }

        fn beginTextureWrite(ctx: *anyopaque, texture_handle: Gpu.Texture.Handle, desc: Gpu.Texture.UploadDesc) !Gpu.Texture.WriteDesc {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.lockUploads();
            defer self.unlockUploads();

            return try self.resource_manager.beginTextureWrite(&self.transfer_ctx, texture_handle, desc);
        }

        fn endTextureWrite(ctx: *anyopaque, write: Gpu.Texture.WriteDesc) !void {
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

        fn textureIndex(ctx: *anyopaque, texture_handle: Gpu.Texture.Handle) !u32 {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            return try self.resource_manager.textureIndex(texture_handle);
        }

        fn destroyTexture(ctx: *anyopaque, texture_handle: Gpu.Texture.Handle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.destroyAfterUploads(texture_handle, ResourceManager(frames).destroyTexture);
        }

        fn createSampler(ctx: *anyopaque, desc: Gpu.Sampler.Desc) !Gpu.Sampler.Handle {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const sampler_handle = Gpu.Sampler.Handle.next();
            self.resource_manager.createSampler(sampler_handle, desc) catch |err| switch (err) {
                error.SamplerTableFull => {
                    if (!try self.waitForRetired(.sampler_elements)) return err;
                    try self.resource_manager.createSampler(sampler_handle, desc);
                },
                else => return err,
            };
            return sampler_handle;
        }

        fn samplerIndex(ctx: *anyopaque, sampler_handle: Gpu.Sampler.Handle) !u32 {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            return try self.resource_manager.samplerIndex(sampler_handle);
        }

        fn destroySampler(ctx: *anyopaque, sampler_handle: Gpu.Sampler.Handle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.destroyRetiring(sampler_handle, ResourceManager(frames).destroySampler);
        }

        fn createShaderDataLayout(ctx: *anyopaque, desc: Gpu.ShaderData.LayoutDesc) !Gpu.ShaderData.LayoutHandle {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const layout_handle = Gpu.ShaderData.LayoutHandle.next();
            try self.resource_manager.createShaderDataLayout(layout_handle, desc);
            return layout_handle;
        }

        fn destroyShaderDataLayout(ctx: *anyopaque, layout_handle: Gpu.ShaderData.LayoutHandle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.resource_manager.destroyShaderDataLayout(layout_handle);
        }

        fn createShaderDataSetPool(ctx: *anyopaque, desc: Gpu.ShaderData.SetPoolDesc) !Gpu.ShaderData.SetPoolHandle {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const pool_handle = Gpu.ShaderData.SetPoolHandle.next();
            try self.resource_manager.createShaderDataSetPool(pool_handle, desc);
            return pool_handle;
        }

        fn destroyShaderDataSetPool(ctx: *anyopaque, pool_handle: Gpu.ShaderData.SetPoolHandle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.destroyRetiring(pool_handle, ResourceManager(frames).destroyShaderDataSetPool);
        }

        fn allocateShaderDataSet(ctx: *anyopaque, pool_handle: Gpu.ShaderData.SetPoolHandle, layout_handle: Gpu.ShaderData.LayoutHandle) !Gpu.ShaderData.SetHandle {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const set_handle = Gpu.ShaderData.SetHandle.next();
            self.resource_manager.allocateShaderDataSet(set_handle, pool_handle, layout_handle) catch |err| switch (err) {
                error.ShaderDataSetPoolFull => {
                    if (!try self.waitForRetired(.shader_data_sets)) return err;
                    try self.resource_manager.allocateShaderDataSet(set_handle, pool_handle, layout_handle);
                },
                else => return err,
            };
            return set_handle;
        }

        fn writeShaderData(ctx: *anyopaque, set_handle: Gpu.ShaderData.SetHandle, writes: []const Gpu.ShaderData.Write) !void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            try self.resource_manager.writeShaderData(set_handle, writes);
        }

        fn freeShaderDataSet(ctx: *anyopaque, set_handle: Gpu.ShaderData.SetHandle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.destroyRetiring(set_handle, ResourceManager(frames).freeShaderDataSet);
        }

        fn createPipelineLayout(ctx: *anyopaque, desc: Gpu.PipelineLayout.Desc) !Gpu.PipelineLayout.Handle {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const layout_handle = Gpu.PipelineLayout.Handle.next();
            try self.resource_manager.createPipelineLayout(layout_handle, desc);
            return layout_handle;
        }

        fn destroyPipelineLayout(ctx: *anyopaque, layout_handle: Gpu.PipelineLayout.Handle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.resource_manager.destroyPipelineLayout(layout_handle);
        }

        fn createGraphicsPipeline(ctx: *anyopaque, desc: Gpu.Pipeline.GraphicsDesc) !Gpu.Pipeline.Handle {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const pipeline_handle = Gpu.Pipeline.Handle.next();
            try self.resource_manager.createGraphicsPipeline(pipeline_handle, desc);
            return pipeline_handle;
        }

        fn destroyPipeline(ctx: *anyopaque, pipeline_handle: Gpu.Pipeline.Handle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.destroyRetiring(pipeline_handle, ResourceManager(frames).destroyPipeline);
        }

        fn createOffscreenTarget(ctx: *anyopaque, desc: Gpu.OffscreenTarget.Desc) !Gpu.OffscreenTarget.Handle {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const target_handle = Gpu.OffscreenTarget.Handle.next();
            self.resource_manager.createOffscreenTarget(target_handle, desc) catch |err| switch (err) {
                error.TextureTableFull => {
                    if (!try self.waitForRetired(.texture_elements)) return err;
                    try self.resource_manager.createOffscreenTarget(target_handle, desc);
                },
                else => return err,
            };
            return target_handle;
        }

        fn destroyOffscreenTarget(ctx: *anyopaque, target_handle: Gpu.OffscreenTarget.Handle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.destroyRetiring(target_handle, ResourceManager(frames).destroyOffscreenTarget);
        }

        fn offscreenTargetSize(ctx: *anyopaque, target_handle: Gpu.OffscreenTarget.Handle) !math.Size2Du {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const target = self.resource_manager.getOffscreenTarget(target_handle) orelse return error.OffscreenTargetNotFound;
            return target.size;
        }

        fn flushUploadsFn(ctx: *anyopaque) !void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            try self.flushUploads();
        }

        fn pendingUploadTicket(ctx: *anyopaque) u64 {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            return self.core.transferQueue().pendingValue();
        }

        fn completedUploads(ctx: *anyopaque) !u64 {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            return try self.core.transferQueue().queryCompletedValue(self.core.device);
        }

        fn offscreenTargetFormat(ctx: *anyopaque, target_handle: Gpu.OffscreenTarget.Handle) !Gpu.Format {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const target = self.resource_manager.getOffscreenTarget(target_handle) orelse return error.OffscreenTargetNotFound;
            return target.format;
        }

        //############################### Frame Interface ############################################################

        fn frameCommandBuffer(ctx: *anyopaque) !rendering.CommandBuffer {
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
