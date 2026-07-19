const std = @import("std");
const math = @import("math");
const vk = @import("vulkan");
const engine = @import("engine");
const utils = @import("utils");

const Gfx = engine.Graphics;
const FrameContext = @import("FrameContext.zig");
const Core = @import("Core.zig");
const ResourceManager = @import("../Resources/Manager.zig");
const Image = @import("../Resources/Image.zig");

const assert = utils.assert;

const State = struct {
    cmd_buffer: vk.CommandBufferProxy,
    resources: *const ResourceManager,
};

pub fn begin(
    core_handles: *const Core.Handles,
    resource_manager: *ResourceManager,
    frame: *FrameContext.Slot,
    frame_index: usize,
    desc: Gfx.RenderPass.Desc,
) anyerror!?Gfx.RenderPass {
    const allocator = frame.arena.allocator();
    const color_attachments = try allocator.alloc(vk.RenderingAttachmentInfo, desc.attachments.len);
    var color_attachment_count: usize = 0;
    var depth_attachment: ?vk.RenderingAttachmentInfo = null;
    var stencil_attachment: ?vk.RenderingAttachmentInfo = null;

    for (desc.attachments) |attachment_desc| {
        try validateAttachmentDesc(attachment_desc);

        const attachment = try acquireAttachment(core_handles, resource_manager, frame_index, attachment_desc.target) orelse return null;

        if (attachment.size.width != desc.size.width or attachment.size.height != desc.size.height) {
            return error.InvalidRenderPassSize;
        }

        const backend_usage = backendUsageFor(attachment_desc);
        attachment.transition(frame.cmd_buffer, backend_usage);

        const rendering_attachment = vk.RenderingAttachmentInfo{
            .image_view = attachment.view,
            .image_layout = imageLayoutFor(backend_usage),
            .resolve_mode = .{},
            .resolve_image_layout = .undefined,
            .load_op = loadOpFor(attachment_desc.clear_value),
            .store_op = .store,
            .clear_value = clearValueToVk(attachment_desc.clear_value),
        };

        switch (attachment_desc.usage) {
            .color => {
                color_attachments[color_attachment_count] = rendering_attachment;
                color_attachment_count += 1;
            },
            .depth => {
                if (depth_attachment != null) return error.MultipleDepthAttachments;
                depth_attachment = rendering_attachment;
            },
            .stencil => {
                if (stencil_attachment != null) return error.MultipleStencilAttachments;
                stencil_attachment = rendering_attachment;
            },
            .depth_stencil => {
                if (depth_attachment != null) return error.MultipleDepthAttachments;
                if (stencil_attachment != null) return error.MultipleStencilAttachments;
                depth_attachment = rendering_attachment;
                stencil_attachment = rendering_attachment;
            },
        }
    }

    const rendering_info = vk.RenderingInfo{
        .render_area = .{
            .offset = .{ .x = 0, .y = 0 },
            .extent = .{ .width = desc.size.width, .height = desc.size.height },
        },
        .layer_count = 1,
        .view_mask = 0,
        .color_attachment_count = @intCast(color_attachment_count),
        .p_color_attachments = if (color_attachment_count == 0) null else @ptrCast(color_attachments.ptr),
        .p_depth_attachment = if (depth_attachment) |*attachment| @ptrCast(attachment) else null,
        .p_stencil_attachment = if (stencil_attachment) |*attachment| @ptrCast(attachment) else null,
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

    const state = try allocator.create(State);
    state.* = .{
        .cmd_buffer = frame.cmd_buffer,
        .resources = resource_manager,
    };

    return .{
        .ctx = state,
        .vtab = &vtab,
    };
}

fn acquireAttachment(
    core_handles: *const Core.Handles,
    resource_manager: *ResourceManager,
    frame_index: usize,
    target: Gfx.RenderTarget,
) anyerror!?*Image {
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
fn setViewport(ctx: *anyopaque, viewport: math.Viewport) void {
    const state: *State = @ptrCast(@alignCast(ctx));

    const vk_viewport = vk.Viewport{
        .x = viewport.area.origin.x,
        .y = viewport.area.origin.y,
        .width = viewport.area.size.width,
        .height = viewport.area.size.height,
        .min_depth = viewport.depth.min,
        .max_depth = viewport.depth.max,
    };
    state.cmd_buffer.setViewport(0, &.{vk_viewport});
}

fn setScissor(ctx: *anyopaque, scissor: math.Recti) void {
    const state: *State = @ptrCast(@alignCast(ctx));

    state.cmd_buffer.setScissor(0, &.{vk.Rect2D{
        .offset = .{ .x = scissor.origin.x, .y = scissor.origin.y },
        .extent = .{ .width = scissor.size.width, .height = scissor.size.height },
    }});
}

fn bindPipeline(ctx: *anyopaque, pipeline_handle: Gfx.Pipeline.Handle) void {
    const state: *State = @ptrCast(@alignCast(ctx));
    const pipeline = state.resources.getPipeline(pipeline_handle) orelse {
        assert(false, "Pipeline not found: {f}", .{pipeline_handle});
        return;
    };

    state.cmd_buffer.bindPipeline(.graphics, pipeline.handle);
}

fn bindVertexBuffer(ctx: *anyopaque, buffer_handle: Gfx.Buffer.Handle, offset: u64) void {
    const state: *State = @ptrCast(@alignCast(ctx));
    const buffer = state.resources.getBuffer(buffer_handle) orelse {
        assert(false, "Vertex buffer not found: {f}", .{buffer_handle});
        return;
    };

    const buffers = [_]vk.Buffer{buffer.handle};
    const offsets = [_]vk.DeviceSize{offset};
    state.cmd_buffer.bindVertexBuffers(0, &buffers, &offsets);
}

fn bindIndexBuffer(ctx: *anyopaque, buffer_handle: Gfx.Buffer.Handle, offset: u64, index_type: Gfx.RenderPass.IndexType) void {
    const state: *State = @ptrCast(@alignCast(ctx));
    const buffer = state.resources.getBuffer(buffer_handle) orelse {
        assert(false, "Index buffer not found: {f}", .{buffer_handle});
        return;
    };

    state.cmd_buffer.bindIndexBuffer(buffer.handle, offset, indexTypeToVk(index_type));
}

fn draw(ctx: *anyopaque, vertex_count: u32, instance_count: u32, first_vertex: u32, first_instance: u32) void {
    const state: *State = @ptrCast(@alignCast(ctx));
    state.cmd_buffer.draw(vertex_count, instance_count, first_vertex, first_instance);
}

fn drawIndexed(ctx: *anyopaque, index_count: u32, instance_count: u32, first_index: u32, vertex_offset: i32, first_instance: u32) void {
    const state: *State = @ptrCast(@alignCast(ctx));
    state.cmd_buffer.drawIndexed(index_count, instance_count, first_index, vertex_offset, first_instance);
}

fn end(ctx: *anyopaque) void {
    const state: *State = @ptrCast(@alignCast(ctx));
    state.cmd_buffer.endRendering();
}

fn validateAttachmentDesc(attachment_desc: Gfx.RenderPass.Attachment) !void {
    switch (attachment_desc.usage) {
        .color => switch (attachment_desc.clear_value) {
            .none, .color => {},
            .depth_stencil => return error.InvalidAttachmentClearValue,
        },
        .depth, .stencil, .depth_stencil => switch (attachment_desc.clear_value) {
            .none, .depth_stencil => {},
            .color => return error.InvalidAttachmentClearValue,
        },
    }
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

fn loadOpFor(clear_value: Gfx.RenderPass.ClearValue) vk.AttachmentLoadOp {
    return switch (clear_value) {
        .none => .load,
        .color, .depth_stencil => .clear,
    };
}

fn clearValueToVk(clear_value: Gfx.RenderPass.ClearValue) vk.ClearValue {
    return switch (clear_value) {
        .none => .{ .color = .{ .float_32 = .{ 0, 0, 0, 0 } } },
        .color => |color| .{ .color = .{ .float_32 = color } },
        .depth_stencil => |value| .{ .depth_stencil = .{ .depth = value.depth, .stencil = value.stencil } },
    };
}

fn indexTypeToVk(index_type: Gfx.RenderPass.IndexType) vk.IndexType {
    return switch (index_type) {
        .u16 => .uint16,
        .u32 => .uint32,
    };
}

const vtab: Gfx.RenderPass.VTab = .{
    .setViewport = &setViewport,
    .setScissor = &setScissor,
    .bindPipeline = &bindPipeline,
    .bindVertexBuffer = &bindVertexBuffer,
    .bindIndexBuffer = &bindIndexBuffer,
    .draw = &draw,
    .drawIndexed = &drawIndexed,
    .end = &end,
};
