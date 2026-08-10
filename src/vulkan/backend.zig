const std = @import("std");
const RenderContext = @import("renderer/RenderContext.zig");
const PresentContext = @import("PresentContext.zig");
const TransferContext = @import("TransferContext.zig");
const Core = @import("Core.zig");
const ResourceManager = @import("Resources/Manager.zig");
const engine = @import("engine");
const math = @import("math");
const Queue = @import("Queue.zig");
const utils = @import("utils");
const builtin = @import("builtin");

const assert = utils.assert;
const Renderer = engine.Renderer;

const wsi = @import("window_system_integration.zig");
const Gfx = engine.Graphics;
const default_staging_buffer_size = 16 * 1024 * 1024;

pub fn Backend(comptime config: Gfx.Config) type {
    if (!config.renderer and config.present) {
        @compileError("Vulkan presentation requires rendering to be enabled. Set config.renderer = true.");
    }
    return struct {
        allocator: std.mem.Allocator,
        core: Core,
        transfer_ctx: TransferContext,
        resource_manager: ResourceManager,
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
            const core_config = Core.Config{
                .enable_validation_layers = builtin.mode == .Debug or builtin.mode == .ReleaseSafe,
                .enable_rendering = config.renderer,
                .enable_presentation = config.present,
            };
            const core = try Core.init(core_config, present_support);
            errdefer core.deinit();

            const core_handles = core.handles();

            var transfer_ctx = try TransferContext.init(allocator, core_handles, default_staging_buffer_size);
            errdefer transfer_ctx.deinit();

            var resource_manager = ResourceManager.init(allocator, core_handles);
            errdefer resource_manager.deinit();

            const additional_caps = try AdditionalCapabilities(config).init(allocator, core_handles);
            errdefer additional_caps.deinit();

            return VulkanBackend{
                .allocator = allocator,
                .core = core,
                .transfer_ctx = transfer_ctx,
                .resource_manager = resource_manager,
                .additional_caps = additional_caps,
            };
        }

        pub fn deinit(self: *VulkanBackend) void {
            self.waitIdle() catch {};
            self.additional_caps.deinit();
            self.resource_manager.deinit();
            self.transfer_ctx.deinit();
            self.core.deinit();
        }

        pub fn waitIdle(self: *VulkanBackend) !void {
            try self.core.device.deviceWaitIdle();
        }

        pub fn createSurface(self: *VulkanBackend, surface_provider: wsi.SurfaceProvider, surface_handle: Gfx.SurfaceHandle) anyerror!void {
            if (!config.present) {
                @compileError("Surface creation requires presentation to be enabled in the graphics config.");
            }
            try self.presentContext().createSurface(surface_provider, surface_handle);
        }

        pub fn submit(self: *VulkanBackend) !void {
            errdefer if (config.renderer) self.renderContext().cancelFrame();

            var builder = Queue.SubmissionBuilder.init(self.allocator);
            defer builder.deinit();

            try self.transfer_ctx.flush(&builder);

            if (config.renderer) {
                const frame_index = self.renderContext().frame_index;
                try self.renderContext().submit(&builder);

                if (config.present) {
                    try self.presentContext().addActiveSwapchainSync(&builder, frame_index);
                }
            }

            try self.core.graphics_queue.submit(&builder);
        }

        pub fn beginRendering(self: *VulkanBackend) !Renderer {
            try self.renderContext().begin();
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

        pub fn graphicsContext(self: *VulkanBackend) Gfx.Context {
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

        //############ Context interface ################################################3

        fn destroySurface(ctx: *anyopaque, surface_handle: Gfx.SurfaceHandle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.presentContext().destroySurface(surface_handle);
        }

        fn surfaceSize(ctx: *anyopaque, surface_handle: Gfx.SurfaceHandle) !math.Size2Du {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            return try self.presentContext().surfaceSize(surface_handle);
        }

        fn resizeSurface(ctx: *anyopaque, surface_handle: Gfx.SurfaceHandle, size: math.Size2Du) !void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            try self.presentContext().resizeSurface(surface_handle, size);
        }

        fn createStaticBuffer(ctx: *anyopaque, buffer_handle: Gfx.Buffer.Handle, usage: Gfx.Buffer.Binding, size: usize) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            try self.resource_manager.createStaticBuffer(buffer_handle, usage, size);
            errdefer self.resource_manager.destroyBuffer(buffer_handle);
        }
        fn createDynamicBuffer(ctx: *anyopaque, buffer_handle: Gfx.Buffer.Handle, size: usize, usage: Gfx.Buffer.Binding) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            _ = try self.resource_manager.createDynamicBuffer(buffer_handle, usage, size);
        }

        fn uploadBuffer(ctx: *anyopaque, buffer_handle: Gfx.Buffer.Handle, offset: u64, size: usize, reader: *std.Io.Reader) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));

            if (self.resource_manager.mappedBufferMemory(buffer_handle) != null) {
                try self.resource_manager.uploadHostVisibleBuffer(buffer_handle, offset, size, reader);
                return;
            }

            const buffer = self.resource_manager.getBuffer(buffer_handle) orelse return error.BufferNotFound;
            try self.transfer_ctx.uploadBuffer(buffer, offset, size, reader);
        }

        fn destroyBuffer(ctx: *anyopaque, buffer_handle: Gfx.Buffer.Handle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            assert(!self.transfer_ctx.hasPendingBatch(), "Cannot destroy buffer {f} while transfer uploads are pending", .{buffer_handle});
            self.resource_manager.destroyBuffer(buffer_handle);
        }

        fn createTexture(ctx: *anyopaque, texture_handle: Gfx.Texture.Handle, desc: Gfx.Texture.Desc) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            try self.resource_manager.createTexture(texture_handle, desc);
        }

        fn uploadTexture(ctx: *anyopaque, texture_handle: Gfx.Texture.Handle, desc: Gfx.Texture.UploadDesc, reader: *std.Io.Reader) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            const texture = self.resource_manager.getTexture(texture_handle) orelse return error.TextureNotFound;
            try self.transfer_ctx.uploadTexture(texture, desc, reader);
        }

        fn destroyTexture(ctx: *anyopaque, texture_handle: Gfx.Texture.Handle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            assert(!self.transfer_ctx.hasPendingBatch(), "Cannot destroy texture {f} while transfer uploads are pending", .{texture_handle});
            self.resource_manager.destroyTexture(texture_handle);
        }

        fn createSampler(ctx: *anyopaque, sampler_handle: Gfx.Sampler.Handle, desc: Gfx.Sampler.Desc) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            try self.resource_manager.createSampler(sampler_handle, desc);
        }

        fn destroySampler(ctx: *anyopaque, sampler_handle: Gfx.Sampler.Handle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.resource_manager.destroySampler(sampler_handle);
        }

        fn createShaderDataLayout(ctx: *anyopaque, layout_handle: Gfx.ShaderData.LayoutHandle, desc: Gfx.ShaderData.LayoutDesc) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            try self.resource_manager.createShaderDataLayout(layout_handle, desc);
        }

        fn destroyShaderDataLayout(ctx: *anyopaque, layout_handle: Gfx.ShaderData.LayoutHandle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.resource_manager.destroyShaderDataLayout(layout_handle);
        }

        fn createShaderDataSet(ctx: *anyopaque, set_handle: Gfx.ShaderData.SetHandle, layout_handle: Gfx.ShaderData.LayoutHandle) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            try self.resource_manager.createShaderDataSet(set_handle, layout_handle);
        }

        fn writeShaderData(ctx: *anyopaque, set_handle: Gfx.ShaderData.SetHandle, writes: []const Gfx.ShaderData.Write) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            try self.resource_manager.writeShaderData(set_handle, writes);
        }

        fn destroyShaderDataSet(ctx: *anyopaque, set_handle: Gfx.ShaderData.SetHandle) void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.resource_manager.destroyShaderDataSet(set_handle);
        }

        fn createGraphicsPipeline(ctx: *anyopaque, pipeline_handle: Gfx.Pipeline.Handle, desc: Gfx.Pipeline.GraphicsDesc) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            try self.resource_manager.createGraphicsPipeline(pipeline_handle, desc);
        }

        fn destroyPipeline(ctx: *anyopaque, pipeline_handle: Gfx.Pipeline.Handle) void {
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

        fn bindPipeline(ctx: *anyopaque, pipeline_handle: Gfx.Pipeline.Handle) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.renderContext().bindPipeline(pipeline_handle);
        }

        fn bindVertexBuffer(ctx: *anyopaque, buffer_handle: Gfx.Buffer.Handle, offset: u64) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.renderContext().bindVertexBuffer(buffer_handle, offset);
        }

        fn bindIndexBuffer(ctx: *anyopaque, buffer_handle: Gfx.Buffer.Handle, offset: u64, index_type: Renderer.IndexType) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.renderContext().bindIndexBuffer(buffer_handle, offset, index_type);
        }

        fn bindShaderData(ctx: *anyopaque, slot: u32, set_handle: Gfx.ShaderData.SetHandle) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            self.renderContext().bindShaderData(set_handle, slot);
        }

        fn setShaderConstants(ctx: *anyopaque, offset: u32, bytes: []const u8) anyerror!void {
            const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
            try self.renderContext().setShaderConstants(offset, bytes);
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

        const ctx_vtab = Gfx.Context.VTab{
            .destroySurface = &destroySurface,
            .surfaceSize = &surfaceSize,
            .resizeSurface = &resizeSurface,
            .createStaticBuffer = &createStaticBuffer,
            .createDynamicBuffer = &createDynamicBuffer,
            .uploadBuffer = &uploadBuffer,
            .destroyBuffer = &destroyBuffer,
            .createTexture = &createTexture,
            .uploadTexture = &uploadTexture,
            .destroyTexture = &destroyTexture,
            .createSampler = &createSampler,
            .destroySampler = &destroySampler,
            .createShaderDataLayout = &createShaderDataLayout,
            .destroyShaderDataLayout = &destroyShaderDataLayout,
            .createShaderDataSet = &createShaderDataSet,
            .writeShaderData = &writeShaderData,
            .destroyShaderDataSet = &destroyShaderDataSet,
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
            .setShaderConstants = &setShaderConstants,
            .draw = &draw,
            .drawIndexed = &drawIndexed,
        };
    };
}

fn AdditionalCapabilities(comptime config: Gfx.Config) type {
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

        pub fn init(allocator: std.mem.Allocator, core_handles: Core.Handles) !Self {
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
