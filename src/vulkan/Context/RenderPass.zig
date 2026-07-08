const std = @import("std");
const math = @import("math");
const vk = @import("vulkan");
const engine = @import("engine");
const utils = @import("utils");

const Gfx = engine.Graphics;
const Frame = @import("Frame.zig");
const ContextCore = @import("ContextCore.zig");
const ResourceManager = @import("../Resources/Manager.zig");
const Attachment = @import("../Resources/Attachment.zig");

const assert = utils.assert;

pub fn begin(
    core: *const ContextCore,
    resource_manager: *ResourceManager,
    frame: *Frame,
    frame_index: usize,
    desc: Gfx.RenderPassDesc,
) anyerror!?Gfx.RenderPass {
    if (frame.current_render_pass != null) {
        return error.RenderPassAlreadyActive;
    }

    const allocator = frame.arena.allocator();
    const color_attachments = try allocator.alloc(vk.RenderingAttachmentInfo, desc.attachments.len);
    var color_attachment_count: usize = 0;
    var depth_attachment: ?vk.RenderingAttachmentInfo = null;
    var stencil_attachment: ?vk.RenderingAttachmentInfo = null;

    for (desc.attachments) |attachment_desc| {
        try validateAttachmentDesc(attachment_desc);

        const attachment = try acquireAttachment(core, resource_manager, frame, frame_index, attachment_desc.target) orelse return null;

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

    frame.current_render_pass = .{
        .cmd_buffer = frame.cmd_buffer,
    };

    return .{
        .ctx = frame,
        .vtab = &vtab,
    };
}

fn acquireAttachment(
    core: *const ContextCore,
    resource_manager: *ResourceManager,
    frame: *Frame,
    frame_index: usize,
    target: Gfx.RenderTarget,
) anyerror!?*Attachment {
    return switch (target) {
        .surface => |surface| acquireSurfaceAttachment(core, resource_manager, frame, frame_index, surface),
    };
}

fn acquireSurfaceAttachment(
    core: *const ContextCore,
    resource_manager: *ResourceManager,
    frame: *Frame,
    frame_index: usize,
    surface_handle: Gfx.wsi.SurfaceHandle,
) anyerror!?*Attachment {
    const swapchain = resource_manager.getSwapchain(surface_handle) orelse return error.MissingSwapchain;
    return try swapchain.getAttachment(core, frame, frame_index);
}
fn setViewport(ctx: *anyopaque, viewport: math.Viewport) void {
    const frame: *Frame = @ptrCast(@alignCast(ctx));
    const pass = frame.current_render_pass orelse {
        assert(false, "No active render pass", .{});
        return;
    };

    const vk_viewport = vk.Viewport{
        .x = viewport.area.origin.x,
        .y = viewport.area.origin.y,
        .width = viewport.area.size.width,
        .height = viewport.area.size.height,
        .min_depth = viewport.depth.min,
        .max_depth = viewport.depth.max,
    };
    pass.cmd_buffer.setViewport(0, &.{vk_viewport});
}

fn setScissor(ctx: *anyopaque, scissor: math.Recti) void {
    const frame: *Frame = @ptrCast(@alignCast(ctx));
    const pass = frame.current_render_pass orelse {
        assert(false, "No active render pass", .{});
        return;
    };

    pass.cmd_buffer.setScissor(0, &.{vk.Rect2D{
        .offset = .{ .x = scissor.origin.x, .y = scissor.origin.y },
        .extent = .{ .width = scissor.size.width, .height = scissor.size.height },
    }});
}

fn draw(ctx: *anyopaque, vertex_count: u32, instance_count: u32, first_vertex: u32, first_instance: u32) void {
    const frame: *Frame = @ptrCast(@alignCast(ctx));
    const pass = frame.current_render_pass orelse {
        assert(false, "No active render pass", .{});
        return;
    };
    pass.cmd_buffer.draw(vertex_count, instance_count, first_vertex, first_instance);
}

fn end(ctx: *anyopaque) void {
    const frame: *Frame = @ptrCast(@alignCast(ctx));
    const pass = frame.current_render_pass orelse {
        assert(false, "No active render pass", .{});
        return;
    };

    pass.cmd_buffer.endRendering();
    frame.current_render_pass = null;
}

fn validateAttachmentDesc(attachment_desc: Gfx.RenderPassAttachment) !void {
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

fn backendUsageFor(attachment_desc: Gfx.RenderPassAttachment) Attachment.Usage {
    return switch (attachment_desc.usage) {
        .color => .color_attachment,
        .depth, .depth_stencil => .depth_attachment,
        .stencil => .stencil_attachment,
    };
}

fn imageLayoutFor(usage: Attachment.Usage) vk.ImageLayout {
    return switch (usage) {
        .undefined => .undefined,
        .color_attachment => .color_attachment_optimal,
        .depth_attachment, .stencil_attachment => .depth_stencil_attachment_optimal,
        .present => .present_src_khr,
    };
}

fn loadOpFor(clear_value: Gfx.RenderPassClearValue) vk.AttachmentLoadOp {
    return switch (clear_value) {
        .none => .load,
        .color, .depth_stencil => .clear,
    };
}

fn clearValueToVk(clear_value: Gfx.RenderPassClearValue) vk.ClearValue {
    return switch (clear_value) {
        .none => .{ .color = .{ .float_32 = .{ 0, 0, 0, 0 } } },
        .color => |color| .{ .color = .{ .float_32 = color } },
        .depth_stencil => |value| .{ .depth_stencil = .{ .depth = value.depth, .stencil = value.stencil } },
    };
}

const vtab: Gfx.RenderPass.VTab = .{
    .setViewport = &setViewport,
    .setScissor = &setScissor,
    .draw = &draw,
    .end = &end,
};
