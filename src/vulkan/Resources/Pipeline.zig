const vk = @import("vulkan");
const engine = @import("engine");

const Core = @import("../Context/Core.zig");
const format = @import("../format.zig");

const Pipeline = @This();
const Gfx = engine.Graphics;

handle: vk.Pipeline,
layout: vk.PipelineLayout,

pub fn create(core_handles: *const Core.Handles, desc: Gfx.Pipeline.Desc) !Pipeline {
    const vertex_shader = try createShaderModule(core_handles, desc.vertex_shader);
    defer core_handles.device.destroyShaderModule(vertex_shader, core_handles.vk_allocator);

    const fragment_shader = try createShaderModule(core_handles, desc.fragment_shader);
    defer core_handles.device.destroyShaderModule(fragment_shader, core_handles.vk_allocator);

    const layout = try core_handles.device.createPipelineLayout(&.{}, core_handles.vk_allocator);
    errdefer core_handles.device.destroyPipelineLayout(layout, core_handles.vk_allocator);

    const entry_point = "main";
    const stages = [_]vk.PipelineShaderStageCreateInfo{
        .{
            .stage = .{ .vertex_bit = true },
            .module = vertex_shader,
            .p_name = entry_point,
        },
        .{
            .stage = .{ .fragment_bit = true },
            .module = fragment_shader,
            .p_name = entry_point,
        },
    };

    const vertex_input = vk.PipelineVertexInputStateCreateInfo{};
    const input_assembly = vk.PipelineInputAssemblyStateCreateInfo{
        .topology = .triangle_list,
        .primitive_restart_enable = .false,
    };
    const viewport_state = vk.PipelineViewportStateCreateInfo{
        .viewport_count = 1,
        .scissor_count = 1,
    };
    const rasterization = vk.PipelineRasterizationStateCreateInfo{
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
    const multisample = vk.PipelineMultisampleStateCreateInfo{
        .rasterization_samples = .{ .@"1_bit" = true },
        .sample_shading_enable = .false,
        .min_sample_shading = 0,
        .alpha_to_coverage_enable = .false,
        .alpha_to_one_enable = .false,
    };
    const color_blend_attachment = vk.PipelineColorBlendAttachmentState{
        .blend_enable = .false,
        .src_color_blend_factor = .one,
        .dst_color_blend_factor = .zero,
        .color_blend_op = .add,
        .src_alpha_blend_factor = .one,
        .dst_alpha_blend_factor = .zero,
        .alpha_blend_op = .add,
        .color_write_mask = .{
            .r_bit = true,
            .g_bit = true,
            .b_bit = true,
            .a_bit = true,
        },
    };
    const color_blend = vk.PipelineColorBlendStateCreateInfo{
        .logic_op_enable = .false,
        .logic_op = .clear,
        .attachment_count = 1,
        .p_attachments = @ptrCast(&color_blend_attachment),
        .blend_constants = .{ 0, 0, 0, 0 },
    };
    const dynamic_states = [_]vk.DynamicState{ .viewport, .scissor };
    const dynamic_state = vk.PipelineDynamicStateCreateInfo{
        .dynamic_state_count = @intCast(dynamic_states.len),
        .p_dynamic_states = &dynamic_states,
    };
    const color_format = format.toVulkan(desc.color_format);
    const rendering = vk.PipelineRenderingCreateInfo{
        .view_mask = 0,
        .color_attachment_count = 1,
        .p_color_attachment_formats = @ptrCast(&color_format),
        .depth_attachment_format = .undefined,
        .stencil_attachment_format = .undefined,
    };

    const create_info = vk.GraphicsPipelineCreateInfo{
        .p_next = &rendering,
        .stage_count = @intCast(stages.len),
        .p_stages = &stages,
        .p_vertex_input_state = &vertex_input,
        .p_input_assembly_state = &input_assembly,
        .p_viewport_state = &viewport_state,
        .p_rasterization_state = &rasterization,
        .p_multisample_state = &multisample,
        .p_color_blend_state = &color_blend,
        .p_dynamic_state = &dynamic_state,
        .layout = layout,
        .render_pass = .null_handle,
        .subpass = 0,
        .base_pipeline_handle = .null_handle,
        .base_pipeline_index = -1,
    };

    var pipelines: [1]vk.Pipeline = undefined;
    const result = try core_handles.device.createGraphicsPipelines(.null_handle, &.{create_info}, core_handles.vk_allocator, &pipelines);
    if (result != .success) return error.CreateGraphicsPipelineFailed;

    return .{
        .handle = pipelines[0],
        .layout = layout,
    };
}

pub fn destroy(self: *const Pipeline, core_handles: *const Core.Handles) void {
    core_handles.device.destroyPipeline(self.handle, core_handles.vk_allocator);
    core_handles.device.destroyPipelineLayout(self.layout, core_handles.vk_allocator);
}

fn createShaderModule(core_handles: *const Core.Handles, spirv: []const u32) !vk.ShaderModule {
    return try core_handles.device.createShaderModule(&.{
        .code_size = spirv.len * @sizeOf(u32),
        .p_code = spirv.ptr,
    }, core_handles.vk_allocator);
}
