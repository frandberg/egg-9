const std = @import("std");
const math = @import("math");
const vk = @import("vulkan");
const engine = @import("engine");
const utils = @import("utils");

const Gfx = engine.Graphics;
const Renderer = engine.Renderer;
const FrameContext = @import("FrameContext.zig");
const Core = @import("../Core.zig");
const ResourceManager = @import("../Resources/Manager.zig");
const Image = @import("../Resources/Image.zig");

const assert = utils.assert;
const RenderPass = @This();

cmd_buffer: vk.CommandBufferProxy,
resources: *const ResourceManager,

pub fn begin(
    core_handles: *const Core.Handles,
    resource_manager: *ResourceManager,
    frame: *FrameContext,
    frame_index: usize,
    desc: Renderer.RenderPass.Desc,
) !RenderPass {
    const allocator = frame.arena.allocator();
    const color_attachments = try allocator.alloc(vk.RenderingAttachmentInfo, desc.color_attachments.len);

    for (desc.color_attachments, 0..) |attachment, i| {
        const image = (try acquireAttachment(
            core_handles,
            resource_manager,
            frame_index,
            attachment.target,
        )) orelse
            std.debug.panic("Failed to acquire attachment from render target: {}", .{attachment.target});

        if (image.size.width != desc.size.width or image.size.height != desc.size.height) {
            return error.InvalidRenderPassSize;
        }

        image.transition(frame.cmd_buffer, .color_attachment);

        color_attachments[i] = vk.RenderingAttachmentInfo{
            .image_view = image.view,
            .image_layout = .color_attachment_optimal,
            .resolve_mode = .{},
            .resolve_image_layout = .undefined,
            .load_op = loadOpFor(.{ .color = attachment.clear_value }),
            .store_op = .store,
            .clear_value = clearValueToVk(.{ .color = attachment.clear_value }),
        };
    }

    assert(desc.depth_stencil_attachment == null, "depth and stencil attachments are not supported yet", .{});

    const render_area = vk.Rect2D{ .offset = vk.Offset2D{
        .x = 0,
        .y = 0,
    }, .extent = vk.Extent2D{
        .width = desc.size.width,
        .height = desc.size.height,
    } };

    const rendering_info = vk.RenderingInfo{
        .render_area = render_area,
        .layer_count = 1,
        .view_mask = 0,
        .color_attachment_count = @intCast(color_attachments.len),
        .p_color_attachments = if (color_attachments.len == 0) null else @ptrCast(color_attachments.ptr),
        .p_depth_attachment = null,
        .p_stencil_attachment = null,
    };

    frame.cmd_buffer.beginRendering(&rendering_info);

    const viewport: math.Viewport = desc.viewport orelse @as(math.Viewport, .{
        .area = .{
            .origin = .{ .x = 0, .y = 0 },
            .size = .{
                .width = @as(f32, @floatFromInt(desc.size.width)),
                .height = @as(f32, @floatFromInt(desc.size.height)),
            },
        },
        .depth = .{ .min = 0, .max = 1 },
    });

    const vk_viewport = vk.Viewport{
        .x = viewport.area.origin.x,
        .y = viewport.area.origin.y,
        .width = viewport.area.size.width,
        .height = viewport.area.size.height,
        .min_depth = viewport.depth.min,
        .max_depth = viewport.depth.max,
    };
    frame.cmd_buffer.setViewport(0, &.{vk_viewport});
    frame.cmd_buffer.setScissor(0, &.{vk.Rect2D{
        .offset = .{ .x = @intFromFloat(viewport.area.origin.x), .y = @intFromFloat(viewport.area.origin.y) },
        .extent = .{
            .width = @intFromFloat(viewport.area.size.width),
            .height = @intFromFloat(viewport.area.size.height),
        },
    }});

    return RenderPass{
        .cmd_buffer = frame.cmd_buffer,
        .resources = resource_manager,
    };
}

pub fn end(self: *const RenderPass) void {
    self.cmd_buffer.endRendering();
}

pub fn bindPipeline(self: *const RenderPass, pipeline_handle: Gfx.Pipeline.Handle) void {
    const pipeline = self.resources.getPipeline(pipeline_handle) orelse {
        assert(false, "Pipeline not found: {f}", .{pipeline_handle});
        return;
    };

    self.cmd_buffer.bindPipeline(.graphics, pipeline.handle);
}

pub fn bindVertexBuffer(self: *const RenderPass, buffer_handle: Gfx.Buffer.Handle, offset: u64) void {
    const buffer = self.resources.getBuffer(buffer_handle) orelse
        std.debug.panic("Vertex buffer not found: {f}", .{buffer_handle});

    const buffers = [_]vk.Buffer{buffer.handle};
    const offsets = [_]vk.DeviceSize{offset};
    self.cmd_buffer.bindVertexBuffers(0, &buffers, &offsets);
}

pub fn bindIndexBuffer(self: *const RenderPass, buffer_handle: Gfx.Buffer.Handle, offset: u64, index_type: Renderer.IndexType) void {
    const buffer = self.resources.getBuffer(buffer_handle) orelse
        std.debug.panic("Inddex buffer not found: {f}", .{buffer_handle});

    self.cmd_buffer.bindIndexBuffer(buffer.handle, offset, indexTypeToVk(index_type));
}

pub fn draw(self: *const RenderPass, vertex_count: u32, instance_count: u32, first_vertex: u32, first_instance: u32) void {
    self.cmd_buffer.draw(vertex_count, instance_count, first_vertex, first_instance);
}

pub fn drawIndexed(self: *const RenderPass, index_count: u32, instance_count: u32, first_index: u32, vertex_offset: i32, first_instance: u32) void {
    self.cmd_buffer.drawIndexed(index_count, instance_count, first_index, vertex_offset, first_instance);
}

fn acquireAttachment(
    core_handles: *const Core.Handles,
    resource_manager: *ResourceManager,
    frame_index: usize,
    target: Renderer.RenderTarget,
) !?*Image {
    return switch (target) {
        .surface => |surface| acquireSurfaceAttachment(core_handles, resource_manager, frame_index, surface),
    };
}

fn acquireSurfaceAttachment(
    core_handles: *const Core.Handles,
    resource_manager: *ResourceManager,
    frame_index: usize,
    surface_handle: Gfx.wsi.SurfaceHandle,
) anyerror!?*Image {
    const swapchain = resource_manager.getSwapchain(surface_handle) orelse return error.MissingSwapchain;
    return try swapchain.getAttachment(core_handles, frame_index);
}

fn backendUsageFor(attachment_desc: Gfx.RenderPass.Attachment) Image.Usage {
    return switch (attachment_desc.usage) {
        .color => .color_attachment,
        .depth, .depth_stencil => .depth_attachment,
        .stencil => .stencil_attachment,
    };
}

fn imageLayoutFor(usage: Image.Usage) vk.ImageLayout {
    return switch (usage) {
        .undefined => .undefined,
        .color_attachment => .color_attachment_optimal,
        .depth_attachment, .stencil_attachment => .depth_stencil_attachment_optimal,
        .present => .present_src_khr,
    };
}

fn loadOpFor(clear_value: Renderer.RenderPass.ClearValue) vk.AttachmentLoadOp {
    return switch (clear_value) {
        .none => .load,
        .color, .depth_stencil => .clear,
    };
}

fn clearValueToVk(clear_value: Renderer.RenderPass.ClearValue) vk.ClearValue {
    return switch (clear_value) {
        .none => .{ .color = .{ .float_32 = .{ 0, 0, 0, 0 } } },
        .color => |color| .{ .color = switch (color) {
            .float => |f| .{ .float_32 = f },
            .int => |i| .{ .int_32 = i },
            .uint => |u| .{ .uint_32 = u },
        } },
        .depth_stencil => |value| .{ .depth_stencil = .{ .depth = value.depth, .stencil = value.stencil } },
    };
}

fn indexTypeToVk(index_type: Renderer.IndexType) vk.IndexType {
    return switch (index_type) {
        .u16 => .uint16,
        .u32 => .uint32,
    };
}
