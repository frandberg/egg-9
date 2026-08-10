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
const PresentContext = @import("../PresentContext.zig");
const Image = @import("../Resources/Image.zig");

const assert = utils.assert;
const RenderPass = @This();

pub const AcquiredAttachment = struct {
    image: *Image,
    final_usage: Image.Usage,
};

cmd_buffer: vk.CommandBufferProxy,
resources: *const ResourceManager,
active_pipeline_layout: ?vk.PipelineLayout = null,
active_pipeline: ?Gfx.Pipeline.Handle = null,

pub fn begin(
    core_handles: *const Core.Handles,
    resource_manager: *ResourceManager,
    present_context: ?*PresentContext,
    frame: *FrameContext,
    frame_index: usize,
    desc: Renderer.RenderPass.Desc,
) !RenderPass {
    const allocator = frame.arena.allocator();
    const color_attachments = try allocator.alloc(vk.RenderingAttachmentInfo, desc.color_attachments.len);

    for (desc.color_attachments, 0..) |attachment, i| {
        const acquired_attachment = (try acquireAttachment(
            core_handles,
            resource_manager,
            present_context,
            frame_index,
            attachment.target,
        )) orelse
            std.debug.panic("Failed to acquire attachment from render target: {}", .{attachment.target});

        if (acquired_attachment.image.size.width != desc.size.width or acquired_attachment.image.size.height != desc.size.height) {
            return error.InvalidRenderPassSize;
        }

        try frame.addTarget(acquired_attachment.image, acquired_attachment.final_usage);
        acquired_attachment.image.transition(frame.cmd_buffer, .color_attachment);

        color_attachments[i] = vk.RenderingAttachmentInfo{
            .image_view = acquired_attachment.image.view,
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

pub fn bindPipeline(self: *RenderPass, pipeline_handle: Gfx.Pipeline.Handle) void {
    const pipeline = self.resources.getPipeline(pipeline_handle) orelse {
        assert(false, "Pipeline not found: {f}", .{pipeline_handle});
        return;
    };

    self.cmd_buffer.bindPipeline(.graphics, pipeline.handle);
    self.active_pipeline_layout = pipeline.layout;
    self.active_pipeline = pipeline_handle;
}

pub fn bindShaderData(self: *const RenderPass, set_handle: Gfx.ShaderData.SetHandle, slot: u32) void {
    const pipeline_layout = self.active_pipeline_layout orelse @panic("Cannot bind shader data before binding a pipeline");
    const set = self.resources.getShaderDataSet(set_handle) orelse {
        assert(false, "Shader data set not found: {f}", .{set_handle});
        return;
    };

    self.cmd_buffer.bindDescriptorSets(.graphics, pipeline_layout, slot, &.{set.handle}, &.{});
}

pub fn setShaderConstants(self: *const RenderPass, offset: u32, bytes: []const u8) !void {
    if (bytes.len == 0) return;
    const pipeline_layout = self.active_pipeline_layout orelse return error.NoActivePipeline;
    const pipeline_handle = self.active_pipeline orelse return error.NoActivePipeline;
    const pipeline = self.resources.getPipeline(pipeline_handle) orelse return error.PipelineNotFound;
    const size: u32 = @intCast(bytes.len);
    const stages = try pipeline.shaderConstantStages(offset, size);
    self.cmd_buffer.pushConstants(pipeline_layout, stages, offset, size, bytes.ptr);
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
    present_context: ?*PresentContext,
    frame_index: usize,
    target: Renderer.RenderTarget,
) !?AcquiredAttachment {
    _ = core_handles;
    _ = resource_manager;
    return switch (target) {
        .surface => |surface| acquireSurfaceAttachment(present_context, frame_index, surface),
    };
}

fn acquireSurfaceAttachment(
    present_context: ?*PresentContext,
    frame_index: usize,
    surface_handle: Gfx.SurfaceHandle,
) anyerror!?AcquiredAttachment {
    const present = present_context orelse return error.PresentationNotEnabled;
    const attachment = try present.acquireSurfaceAttachment(surface_handle, frame_index) orelse return null;
    return .{ .image = attachment.image, .final_usage = attachment.final_usage };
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
