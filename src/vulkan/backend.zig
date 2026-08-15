const std = @import("std");
const RenderContext = @import("renderer/RenderContext.zig");
const PresentContext = @import("PresentContext.zig");
const TransferContext = @import("TransferContext.zig");
const core = @import("core.zig");
const ResourceManager = @import("Resources/Manager.zig");
const engine_core = @import("core");
const math = @import("math");
const Queue = @import("Queue.zig");
const utils = @import("utils");
const builtin = @import("builtin");

const assert = utils.assert;
const Renderer = engine_core.Renderer;

const wsi = @import("window_system_integration.zig");
const Graphics = engine_core.Graphics;

pub fn Backend(comptime config: Graphics.Config) type {
    if (!config.renderer and config.present) {
        @compileError("Vulkan presentation requires rendering to be enabled. Set config.renderer = true.");
    }
    const core_config = core.Config{
        .enable_validation_layers = builtin.mode == .Debug or builtin.mode == .ReleaseSafe,
        .enable_rendering = config.renderer,
        .enable_presentation = config.present,
    };
    const VulkanCore = core.Core(core_config);

    return struct {
        allocator: std.mem.Allocator,
        core: VulkanCore,
        transfer_ctx: TransferContext,
        resource_manager: ResourceManager,
        upload_lock: std.atomic.Mutex,
        additional_caps: AdditionalCapabilities(config),

        const VulkanBackend = @This();

        pub fn init(allocator: std.mem.Allocator) !VulkanBackend {
            if (config.present) {
                @compileError("Vulkan presentation requires present support. Use initWithPresentSupport.");
            }
            return initInternal(allocator, .none);
        }

        pub fn initWithPresentSupport(allocator: std.mem.Allocator, present_support: wsi.Support) !VulkanBackend {
            return initInternal(allocator, present_support);
        }

        fn initInternal(allocator: std.mem.Allocator, present_support: wsi.Support) !VulkanBackend {
            var vulkan_core = try VulkanCore.init(present_support);
            errdefer vulkan_core.deinit();

            const core_handles = vulkan_core.handles();

            var transfer_ctx = try TransferContext.init(allocator, core_handles, .{});
            errdefer transfer_ctx.deinit();

            var resource_manager = ResourceManager.init(allocator, core_handles);
            errdefer resource_manager.deinit();

            const additional_caps = try AdditionalCapabilities(config).init(allocator, core_handles);
            errdefer additional_caps.deinit();

            return VulkanBackend{
                .allocator = allocator,
                .core = vulkan_core,
                .transfer_ctx = transfer_ctx,
                .resource_manager = resource_manager,
                .upload_lock = .unlocked,
                .additional_caps = additional_caps,
            };
        }

        pub fn deinit(self: *VulkanBackend) void {
            self.waitIdle() catch {};
            self.lockUploads();
            defer self.unlockUploads();
            self.additional_caps.deinit();
            self.resource_manager.deinit();
            self.transfer_ctx.deinit();
            self.core.deinit();
        }

        pub fn waitIdle(self: *VulkanBackend) !void {
            try self.core.device.deviceWaitIdle();
        }

        pub fn createSurface(self: *VulkanBackend, surface_provider: wsi.SurfaceProvider, surface_handle: Graphics.SurfaceHandle) anyerror!void {
            if (!config.present) {
                @compileError("Surface creation requires presentation to be enabled in the graphics config.");
            }
            try self.presentContext().createSurface(surface_provider, surface_handle);
        }

        pub fn submit(self: *VulkanBackend) !void {
            errdefer if (config.renderer) self.renderContext().cancelFrame();

            var builder = Queue.SubmissionBuilder.init(self.allocator);
            defer builder.deinit();

            {
                self.lockUploads();
                defer self.unlockUploads();
                try self.transfer_ctx.flush(&builder);
            }

            if (config.renderer) {
                //const frame_index = self.renderContext().frame_index;
                try self.renderContext().submit(&builder);

                if (config.present) {
                    try self.presentContext().addActiveSwapchainSync(&builder);
                }
            }

            try self.core.graphicsQueue().submit(&builder);
        }

        pub fn beginRendering(self: *VulkanBackend) !Renderer {
            try self.renderContext().begin(&self.resource_manager);
            return .{
                .ctx = self,
                .vtab = &renderer_vtab,
            };
        }

        pub fn endRendering(self: *VulkanBackend) !void {
            try self.renderContext().end();
        }

        pub fn present(self: *VulkanBackend) !void {
            if (!config.present) {
                @compileError("Presentation is not enabled in the graphics config.");
            }
            try self.presentContext().present();
        }

        pub fn graphicsContext(self: *VulkanBackend) Graphics.Context {
            return .{
                .ctx = self,
                .vtab = &ctx_vtab,
            };
        }

        fn renderContext(self: *VulkanBackend) *RenderContext {
            if (!config.renderer) {
                @compileError("RenderContext is not available because rendering is disabled in the configuration.");
            }
            return &self.additional_caps.caps.render_ctx;
        }

        fn presentContext(self: *VulkanBackend) *PresentContext {
            if (!config.present) {
                @compileError("PresentContext is not available because presentation is disabled in the configuration.");
            }
            return &self.additional_caps.caps.present_ctx;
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

        fn limits(ctx: *anyopaque) Graphics.Limits {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            return self.core.limits();
        }

        fn destroySurface(ctx: *anyopaque, surface_handle: Graphics.SurfaceHandle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.presentContext().destroySurface(surface_handle);
        }

        fn surfaceSize(ctx: *anyopaque, surface_handle: Graphics.SurfaceHandle) anyerror!math.Size2Du {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            return try self.presentContext().surfaceSize(surface_handle);
        }

        fn surfaceFormat(ctx: *anyopaque, surface_handle: Graphics.SurfaceHandle) anyerror!Graphics.Format.Color {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            return try self.presentContext().surfaceFormat(surface_handle);
        }

        fn resizeSurface(ctx: *anyopaque, surface_handle: Graphics.SurfaceHandle, size: math.Size2Du) !void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            try self.presentContext().resizeSurface(surface_handle, size);
        }

        fn createStaticBuffer(ctx: *anyopaque, buffer_handle: Graphics.Buffer.Handle, usage: Graphics.Buffer.Binding, size: usize) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            try self.resource_manager.createStaticBuffer(buffer_handle, usage, size);
        }
        fn createDynamicBuffer(ctx: *anyopaque, buffer_handle: Graphics.Buffer.Handle, usage: Graphics.Buffer.Binding, size: usize) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            try self.resource_manager.createDynamicBuffer(buffer_handle, usage, size);
        }

        fn beginBufferWrite(ctx: *anyopaque, buffer_handle: Graphics.Buffer.Handle, offset: u64, size: usize) anyerror!Graphics.Buffer.WriteDesc {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.lockUploads();
            defer self.unlockUploads();

            return try self.resource_manager.beginBufferWrite(&self.transfer_ctx, buffer_handle, offset, size);
        }

        fn endBufferWrite(ctx: *anyopaque, write: Graphics.Buffer.WriteDesc) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.lockUploads();
            defer self.unlockUploads();

            try self.resource_manager.endBufferWrite(&self.transfer_ctx, write);
        }

        fn cancelBufferWrite(ctx: *anyopaque, write: Graphics.Buffer.WriteDesc) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.lockUploads();
            defer self.unlockUploads();

            self.resource_manager.cancelBufferWrite(&self.transfer_ctx, write);
        }

        fn destroyBuffer(ctx: *anyopaque, buffer_handle: Graphics.Buffer.Handle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.lockUploads();
            defer self.unlockUploads();

            assert(!self.transfer_ctx.hasPendingBatch(), "Cannot destroy buffer {f} while transfer uploads are pending", .{buffer_handle});
            self.resource_manager.destroyBuffer(buffer_handle);
        }

        fn createTexture(ctx: *anyopaque, texture_handle: Graphics.Texture.Handle, desc: Graphics.Texture.Desc) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            try self.resource_manager.createTexture(texture_handle, desc);
        }

        fn beginTextureWrite(ctx: *anyopaque, texture_handle: Graphics.Texture.Handle, desc: Graphics.Texture.UploadDesc) anyerror!Graphics.Texture.WriteDesc {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.lockUploads();
            defer self.unlockUploads();

            return try self.resource_manager.beginTextureWrite(&self.transfer_ctx, texture_handle, desc);
        }

        fn endTextureWrite(ctx: *anyopaque, write: Graphics.Texture.WriteDesc) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.lockUploads();
            defer self.unlockUploads();

            try self.resource_manager.endTextureWrite(&self.transfer_ctx, write);
        }

        fn cancelTextureWrite(ctx: *anyopaque, write: Graphics.Texture.WriteDesc) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.lockUploads();
            defer self.unlockUploads();

            self.resource_manager.cancelTextureWrite(&self.transfer_ctx, write);
        }

        fn destroyTexture(ctx: *anyopaque, texture_handle: Graphics.Texture.Handle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.lockUploads();
            defer self.unlockUploads();

            assert(!self.transfer_ctx.hasPendingBatch(), "Cannot destroy texture {f} while transfer uploads are pending", .{texture_handle});
            self.resource_manager.destroyTexture(texture_handle);
        }

        fn createSampler(ctx: *anyopaque, sampler_handle: Graphics.Sampler.Handle, desc: Graphics.Sampler.Desc) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            try self.resource_manager.createSampler(sampler_handle, desc);
        }

        fn destroySampler(ctx: *anyopaque, sampler_handle: Graphics.Sampler.Handle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.resource_manager.destroySampler(sampler_handle);
        }

        fn createShaderDataLayout(ctx: *anyopaque, layout_handle: Graphics.ShaderData.LayoutHandle, desc: Graphics.ShaderData.LayoutDesc) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            try self.resource_manager.createShaderDataLayout(layout_handle, desc);
        }

        fn destroyShaderDataLayout(ctx: *anyopaque, layout_handle: Graphics.ShaderData.LayoutHandle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.resource_manager.destroyShaderDataLayout(layout_handle);
        }

        fn createShaderDataSetPool(ctx: *anyopaque, pool_handle: Graphics.ShaderData.SetPoolHandle, desc: Graphics.ShaderData.SetPoolDesc) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            try self.resource_manager.createShaderDataSetPool(pool_handle, desc);
        }

        fn destroyShaderDataSetPool(ctx: *anyopaque, pool_handle: Graphics.ShaderData.SetPoolHandle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.resource_manager.destroyShaderDataSetPool(pool_handle);
        }

        fn allocateShaderDataSet(ctx: *anyopaque, set_handle: Graphics.ShaderData.SetHandle, pool_handle: Graphics.ShaderData.SetPoolHandle, layout_handle: Graphics.ShaderData.LayoutHandle) anyerror!bool {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            return try self.resource_manager.allocateShaderDataSet(set_handle, pool_handle, layout_handle);
        }

        fn writeShaderData(ctx: *anyopaque, set_handle: Graphics.ShaderData.SetHandle, writes: []const Graphics.ShaderData.Write) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            try self.resource_manager.writeShaderData(set_handle, writes);
        }

        fn freeShaderDataSet(ctx: *anyopaque, set_handle: Graphics.ShaderData.SetHandle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.resource_manager.freeShaderDataSet(set_handle);
        }

        fn createPipelineLayout(ctx: *anyopaque, layout_handle: Graphics.PipelineLayout.Handle, desc: Graphics.PipelineLayout.Desc) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            try self.resource_manager.createPipelineLayout(layout_handle, desc);
        }

        fn destroyPipelineLayout(ctx: *anyopaque, layout_handle: Graphics.PipelineLayout.Handle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.resource_manager.destroyPipelineLayout(layout_handle);
        }

        fn createGraphicsPipeline(ctx: *anyopaque, pipeline_handle: Graphics.Pipeline.Handle, desc: Graphics.Pipeline.GraphicsDesc) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            try self.resource_manager.createGraphicsPipeline(pipeline_handle, desc);
        }

        fn destroyPipeline(ctx: *anyopaque, pipeline_handle: Graphics.Pipeline.Handle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.resource_manager.destroyPipeline(pipeline_handle);
        }

        //############################### Renderer Interface #########################################################

        fn beginRenderPass(ctx: *anyopaque, desc: Renderer.RenderPass.Desc) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const present_context: ?*PresentContext = if (config.present) self.presentContext() else null;
            try self.renderContext().beginRenderPass(&self.resource_manager, present_context, desc);
        }

        fn endRenderPass(ctx: *anyopaque) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.renderContext().endRenderPass();
        }

        fn bindPipeline(ctx: *anyopaque, pipeline_handle: Graphics.Pipeline.Handle) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.renderContext().bindPipeline(pipeline_handle);
        }

        fn bindVertexBuffer(ctx: *anyopaque, buffer_handle: Graphics.Buffer.Handle, offset: u64) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.renderContext().bindVertexBuffer(buffer_handle, offset);
        }

        fn bindIndexBuffer(ctx: *anyopaque, buffer_handle: Graphics.Buffer.Handle, offset: u64, index_type: Renderer.IndexType) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.renderContext().bindIndexBuffer(buffer_handle, offset, index_type);
        }

        fn bindShaderData(ctx: *anyopaque, layout_handle: Graphics.PipelineLayout.Handle, slot: u32, set_handle: Graphics.ShaderData.SetHandle) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.renderContext().bindShaderData(layout_handle, set_handle, slot);
        }

        fn allocateTransientShaderDataSet(ctx: *anyopaque, set_handle: Graphics.ShaderData.SetHandle, pool_handle: Graphics.ShaderData.SetPoolHandle, layout_handle: Graphics.ShaderData.LayoutHandle) anyerror!bool {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const frame_ctx_idx = self.renderContext().frame_ctx_idx orelse return error.NoActiveFrame;
            return try self.resource_manager.allocateTransientShaderDataSet(set_handle, pool_handle, layout_handle, frame_ctx_idx);
        }

        fn writeRendererShaderData(ctx: *anyopaque, set_handle: Graphics.ShaderData.SetHandle, writes: []const Graphics.ShaderData.Write) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            try self.resource_manager.writeShaderData(set_handle, writes);
        }

        fn setShaderConstants(ctx: *anyopaque, layout_handle: Graphics.PipelineLayout.Handle, offset: u32, bytes: []const u8) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            try self.renderContext().setShaderConstants(layout_handle, offset, bytes);
        }

        fn draw(ctx: *anyopaque, vertex_count: u32, instance_count: u32, first_vertex: u32, first_instance: u32) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.renderContext().draw(vertex_count, instance_count, first_vertex, first_instance);
        }

        fn drawIndexed(ctx: *anyopaque, index_count: u32, instance_count: u32, first_index: u32, vertex_offset: i32, first_instance: u32) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.renderContext().drawIndexed(index_count, instance_count, first_index, vertex_offset, first_instance);
        }

        //##########################################################################################################

        const ctx_vtab = Graphics.Context.VTab{
            .limits = &limits,
            .destroySurface = &destroySurface,
            .surfaceSize = &surfaceSize,
            .surfaceFormat = &surfaceFormat,
            .resizeSurface = &resizeSurface,
            .createStaticBuffer = &createStaticBuffer,
            .createDynamicBuffer = &createDynamicBuffer,
            .beginBufferWrite = &beginBufferWrite,
            .endBufferWrite = &endBufferWrite,
            .cancelBufferWrite = &cancelBufferWrite,
            .destroyBuffer = &destroyBuffer,
            .createTexture = &createTexture,
            .beginTextureWrite = &beginTextureWrite,
            .endTextureWrite = &endTextureWrite,
            .cancelTextureWrite = &cancelTextureWrite,
            .destroyTexture = &destroyTexture,
            .createSampler = &createSampler,
            .destroySampler = &destroySampler,
            .createShaderDataLayout = &createShaderDataLayout,
            .destroyShaderDataLayout = &destroyShaderDataLayout,
            .createShaderDataSetPool = &createShaderDataSetPool,
            .destroyShaderDataSetPool = &destroyShaderDataSetPool,
            .allocateShaderDataSet = &allocateShaderDataSet,
            .writeShaderData = &writeShaderData,
            .freeShaderDataSet = &freeShaderDataSet,
            .createPipelineLayout = createPipelineLayout,
            .destroyPipelineLayout = destroyPipelineLayout,
            .createGraphicsPipeline = createGraphicsPipeline,
            .destroyPipeline = destroyPipeline,
        };

        const renderer_vtab = Renderer.VTab{
            .beginRenderPass = &beginRenderPass,
            .endRenderPass = &endRenderPass,
            .bindPipeline = &bindPipeline,
            .bindVertexBuffer = &bindVertexBuffer,
            .bindIndexBuffer = &bindIndexBuffer,
            .bindShaderData = &bindShaderData,
            .allocateTransientShaderDataSet = &allocateTransientShaderDataSet,
            .writeShaderData = &writeRendererShaderData,
            .setShaderConstants = &setShaderConstants,
            .draw = &draw,
            .drawIndexed = &drawIndexed,
        };
    };
}

fn AdditionalCapabilities(comptime config: Graphics.Config) type {
    var field_count: comptime_int = 0;
    if (config.renderer) field_count += 1;
    if (config.present) field_count += 1;

    var field_names_buffer: [field_count][]const u8 = undefined;
    var field_names = std.ArrayList([]const u8).initBuffer(&field_names_buffer);
    var field_types_buffer: [field_count]type = undefined;
    var field_types = std.ArrayList(type).initBuffer(&field_types_buffer);

    if (config.renderer) {
        field_names.appendBounded("render_ctx") catch unreachable;
        field_types.appendBounded(RenderContext) catch unreachable;
    }

    if (config.present) {
        field_names.appendBounded("present_ctx") catch unreachable;
        field_types.appendBounded(PresentContext) catch unreachable;
    }

    const field_attribs = [_]std.builtin.Type.StructField.Attributes{.{}} ** field_count;

    const Caps = @Struct(
        .auto,
        null,
        &field_names_buffer,
        &field_types_buffer,
        &field_attribs,
    );

    return struct {
        caps: Caps,

        const Self = @This();

        pub fn init(allocator: std.mem.Allocator, core_handles: core.Handles) !Self {
            var caps: Caps = undefined;

            if (config.renderer) {
                caps.render_ctx = try RenderContext.init(allocator, core_handles);
            }

            if (config.present) {
                caps.present_ctx = PresentContext.init(allocator, core_handles);
            }

            return Self{
                .caps = caps,
            };
        }

        pub fn deinit(self: *Self) void {
            if (config.renderer) {
                self.caps.render_ctx.deinit();
            }
            if (config.present) {
                self.caps.present_ctx.deinit();
            }
        }
    };
}
