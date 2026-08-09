const std = @import("std");
const vk = @import("vulkan");

const engine = @import("engine");
const vk_format = @import("../format.zig");

const Gfx = engine.Graphics;

handle: vk.Pipeline,
layout: vk.PipelineLayout,
shader_constants: []const Gfx.ShaderConstants.Range,

const Pipeline = @This();

pub fn createGraphics(
    allocator: std.mem.Allocator,
    device: vk.DeviceProxy,
    desc: Gfx.Pipeline.GraphicsDesc,
    shader_data_layouts: []const vk.DescriptorSetLayout,
    vk_allocator: ?*const vk.AllocationCallbacks,
) !Pipeline {
    if (desc.vertex_shader.code.len == 0) return error.MissingVertexShaderCode;
    if (desc.fragment_shader.code.len == 0) return error.MissingFragmentShaderCode;
    if (desc.color_formats.len == 0) return error.MissingColorFormat;
    if (desc.vertex_layout.attributes.len > 0 and desc.vertex_layout.stride == 0) return error.InvalidVertexStride;

    const shader_constants = try allocator.dupe(Gfx.ShaderConstants.Range, desc.shader_constants);
    errdefer allocator.free(shader_constants);

    const push_constant_ranges = try allocator.alloc(vk.PushConstantRange, desc.shader_constants.len);
    defer allocator.free(push_constant_ranges);
    for (desc.shader_constants, push_constant_ranges) |range, *out_range| {
        if (range.size == 0) return error.EmptyShaderConstantsRange;
        if (!range.visibility.vertex and !range.visibility.fragment) return error.EmptyShaderConstantsVisibility;
        out_range.* = .{
            .stage_flags = shaderStages(range.visibility),
            .offset = range.offset,
            .size = range.size,
        };
    }

    const vertex_shader = try createShaderModule(device, desc.vertex_shader, vk_allocator);
    defer device.destroyShaderModule(vertex_shader, vk_allocator);

    const fragment_shader = try createShaderModule(device, desc.fragment_shader, vk_allocator);
    defer device.destroyShaderModule(fragment_shader, vk_allocator);

    const layout_create_info = vk.PipelineLayoutCreateInfo{
        .set_layout_count = @intCast(shader_data_layouts.len),
        .p_set_layouts = if (shader_data_layouts.len == 0) null else shader_data_layouts.ptr,
        .push_constant_range_count = @intCast(push_constant_ranges.len),
        .p_push_constant_ranges = if (push_constant_ranges.len == 0) null else push_constant_ranges.ptr,
    };
    const layout = try device.createPipelineLayout(&layout_create_info, vk_allocator);
    errdefer device.destroyPipelineLayout(layout, vk_allocator);

    const color_formats = try allocator.alloc(vk.Format, desc.color_formats.len);
    defer allocator.free(color_formats);
    for (desc.color_formats, color_formats) |format, *out_format| {
        out_format.* = vk_format.toVulkanColor(format);
    }

    const vertex_attributes = try allocator.alloc(vk.VertexInputAttributeDescription, desc.vertex_layout.attributes.len);
    defer allocator.free(vertex_attributes);
    for (desc.vertex_layout.attributes, vertex_attributes) |attribute, *out_attribute| {
        out_attribute.* = .{
            .location = attribute.location,
            .binding = 0,
            .format = vk_format.toVulkanVertex(attribute.format),
            .offset = attribute.offset,
        };
    }

    const vertex_binding = vk.VertexInputBindingDescription{
        .binding = 0,
        .stride = desc.vertex_layout.stride,
        .input_rate = .vertex,
    };

    const vertex_input_state = vk.PipelineVertexInputStateCreateInfo{
        .vertex_binding_description_count = if (desc.vertex_layout.attributes.len == 0) 0 else 1,
        .p_vertex_binding_descriptions = if (desc.vertex_layout.attributes.len == 0) null else @ptrCast(&vertex_binding),
        .vertex_attribute_description_count = @intCast(vertex_attributes.len),
        .p_vertex_attribute_descriptions = if (vertex_attributes.len == 0) null else vertex_attributes.ptr,
    };

    const input_assembly_state = vk.PipelineInputAssemblyStateCreateInfo{
        .topology = .triangle_list,
        .primitive_restart_enable = .false,
    };

    const viewport_state = vk.PipelineViewportStateCreateInfo{
        .viewport_count = 1,
        .p_viewports = null,
        .scissor_count = 1,
        .p_scissors = null,
    };

    const rasterization_state = vk.PipelineRasterizationStateCreateInfo{
        .depth_clamp_enable = .false,
        .rasterizer_discard_enable = .false,
        .polygon_mode = .fill,
        .cull_mode = .{},
        .front_face = .counter_clockwise,
        .depth_bias_enable = .false,
        .depth_bias_constant_factor = 0,
        .depth_bias_clamp = 0,
        .depth_bias_slope_factor = 0,
        .line_width = 1,
    };

    const multisample_state = vk.PipelineMultisampleStateCreateInfo{
        .rasterization_samples = .{ .@"1_bit" = true },
        .sample_shading_enable = .false,
        .min_sample_shading = 0,
        .p_sample_mask = null,
        .alpha_to_coverage_enable = .false,
        .alpha_to_one_enable = .false,
    };

    const color_blend_attachments = try allocator.alloc(vk.PipelineColorBlendAttachmentState, desc.color_formats.len);
    defer allocator.free(color_blend_attachments);
    for (color_blend_attachments) |*attachment| {
        attachment.* = .{
            .blend_enable = .false,
            .src_color_blend_factor = .one,
            .dst_color_blend_factor = .zero,
            .color_blend_op = .add,
            .src_alpha_blend_factor = .one,
            .dst_alpha_blend_factor = .zero,
            .alpha_blend_op = .add,
            .color_write_mask = .{ .r_bit = true, .g_bit = true, .b_bit = true, .a_bit = true },
        };
    }

    const color_blend_state = vk.PipelineColorBlendStateCreateInfo{
        .logic_op_enable = .false,
        .logic_op = .copy,
        .attachment_count = @intCast(color_blend_attachments.len),
        .p_attachments = color_blend_attachments.ptr,
        .blend_constants = .{ 0, 0, 0, 0 },
    };

    const dynamic_states = [_]vk.DynamicState{ .viewport, .scissor };
    const dynamic_state = vk.PipelineDynamicStateCreateInfo{
        .dynamic_state_count = dynamic_states.len,
        .p_dynamic_states = &dynamic_states,
    };

    const rendering_info = vk.PipelineRenderingCreateInfo{
        .view_mask = 0,
        .color_attachment_count = @intCast(color_formats.len),
        .p_color_attachment_formats = color_formats.ptr,
        .depth_attachment_format = .undefined,
        .stencil_attachment_format = .undefined,
    };

    const shader_stages = [_]vk.PipelineShaderStageCreateInfo{
        .{
            .stage = .{ .vertex_bit = true },
            .module = vertex_shader,
            .p_name = desc.vertex_shader.entry_point.ptr,
        },
        .{
            .stage = .{ .fragment_bit = true },
            .module = fragment_shader,
            .p_name = desc.fragment_shader.entry_point.ptr,
        },
    };

    const pipeline_create_info = vk.GraphicsPipelineCreateInfo{
        .p_next = &rendering_info,
        .stage_count = shader_stages.len,
        .p_stages = &shader_stages,
        .p_vertex_input_state = &vertex_input_state,
        .p_input_assembly_state = &input_assembly_state,
        .p_viewport_state = &viewport_state,
        .p_rasterization_state = &rasterization_state,
        .p_multisample_state = &multisample_state,
        .p_depth_stencil_state = null,
        .p_color_blend_state = &color_blend_state,
        .p_dynamic_state = &dynamic_state,
        .layout = layout,
        .render_pass = .null_handle,
        .subpass = 0,
        .base_pipeline_handle = .null_handle,
        .base_pipeline_index = -1,
    };

    const pipeline_create_infos = [_]vk.GraphicsPipelineCreateInfo{pipeline_create_info};
    var pipelines: [1]vk.Pipeline = undefined;
    const result = try device.createGraphicsPipelines(.null_handle, pipeline_create_infos[0..], vk_allocator, pipelines[0..]);
    if (result != .success) return error.GraphicsPipelineIncomplete;

    return .{ .handle = pipelines[0], .layout = layout, .shader_constants = shader_constants };
}

pub fn destroy(self: Pipeline, allocator: std.mem.Allocator, device: vk.DeviceProxy, vk_allocator: ?*const vk.AllocationCallbacks) void {
    if (self.handle != .null_handle) {
        device.destroyPipeline(self.handle, vk_allocator);
    }
    device.destroyPipelineLayout(self.layout, vk_allocator);
    allocator.free(self.shader_constants);
}

pub fn shaderConstantStages(self: *const Pipeline, offset: u32, size: u32) !vk.ShaderStageFlags {
    const end = offset + size;
    var stages: vk.ShaderStageFlags = .{};
    var found = false;

    for (self.shader_constants) |range| {
        const range_end = range.offset + range.size;
        if (offset < range.offset or end > range_end) continue;
        stages = mergeStages(stages, shaderStages(range.visibility));
        found = true;
    }

    if (!found) return error.ShaderConstantsRangeNotFound;
    return stages;
}

fn createShaderModule(device: vk.DeviceProxy, shader: Gfx.Pipeline.ShaderCode, vk_allocator: ?*const vk.AllocationCallbacks) !vk.ShaderModule {
    const create_info = vk.ShaderModuleCreateInfo{
        .code_size = shader.code.len * @sizeOf(u32),
        .p_code = shader.code.ptr,
    };
    return try device.createShaderModule(&create_info, vk_allocator);
}

fn shaderStages(visibility: Gfx.ShaderData.Visibility) vk.ShaderStageFlags {
    return .{
        .vertex_bit = visibility.vertex,
        .fragment_bit = visibility.fragment,
    };
}

fn mergeStages(lhs: vk.ShaderStageFlags, rhs: vk.ShaderStageFlags) vk.ShaderStageFlags {
    return .{
        .vertex_bit = lhs.vertex_bit or rhs.vertex_bit,
        .fragment_bit = lhs.fragment_bit or rhs.fragment_bit,
    };
}
