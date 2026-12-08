const std = @import("std");
const vk = @import("vulkan");

const core = @import("core");
const vk_format = @import("format.zig");

const Gpu = core.Gpu;

handle: vk.Pipeline,
layout: Gpu.PipelineLayout.Handle,

const Pipeline = @This();

/// What `createGraphics` fails with: Vulkan's pipeline and shader module creation, out of memory, a
/// description missing a shader, every attachment format or a vertex stride, and a mesh shader, which
/// this backend does not run (`Gpu.Limits.mesh_shaders`).
pub const CreateGraphicsError = std.mem.Allocator.Error || vk.DeviceWrapper.CreateGraphicsPipelinesError || vk.DeviceWrapper.CreateShaderModuleError || error{ VertexShaderCodeMissing, FragmentShaderCodeMissing, AttachmentFormatMissing, VertexStrideInvalid, MeshShadersUnsupported };

pub fn createGraphics(
    allocator: std.mem.Allocator,
    device: vk.DeviceProxy,
    desc: Gpu.Pipeline.GraphicsDesc,
    vk_layout: vk.PipelineLayout,
    vk_allocator: ?*const vk.AllocationCallbacks,
) CreateGraphicsError!Pipeline {
    const vertices = switch (desc.primitives) {
        .vertices => |vertices| vertices,
        .mesh => return error.MeshShadersUnsupported,
    };
    if (vertices.shader.spirv.len == 0) return error.VertexShaderCodeMissing;
    if (desc.color_formats.len == 0 and desc.depth_format == null) return error.AttachmentFormatMissing;
    // A pipeline writing color needs a fragment shader to write it; one writing depth alone may have one, to discard.
    if (desc.fragment_shader) |fragment| {
        if (fragment.spirv.len == 0) return error.FragmentShaderCodeMissing;
    } else if (desc.color_formats.len > 0) return error.FragmentShaderCodeMissing;
    if (vertices.layout.attributes.len > 0 and vertices.layout.stride == 0) return error.VertexStrideInvalid;

    const vertex_shader = try createShaderModule(device, vertices.shader, vk_allocator);
    defer device.destroyShaderModule(vertex_shader, vk_allocator);

    const fragment_shader: ?vk.ShaderModule = if (desc.fragment_shader) |fragment| try createShaderModule(device, fragment, vk_allocator) else null;
    defer if (fragment_shader) |module| device.destroyShaderModule(module, vk_allocator);

    const color_formats = try allocator.alloc(vk.Format, desc.color_formats.len);
    defer allocator.free(color_formats);
    for (desc.color_formats, color_formats) |format, *out_format| {
        out_format.* = vk_format.toVulkanColor(format);
    }

    const vertex_attributes = try allocator.alloc(vk.VertexInputAttributeDescription, vertices.layout.attributes.len);
    defer allocator.free(vertex_attributes);
    for (vertices.layout.attributes, vertex_attributes) |attribute, *out_attribute| {
        out_attribute.* = .{
            .location = attribute.location,
            .binding = 0,
            .format = vk_format.vertexDataTypeToFormat(attribute.data_type),
            .offset = attribute.offset,
        };
    }

    const vertex_binding = vk.VertexInputBindingDescription{
        .binding = 0,
        .stride = vertices.layout.stride,
        .input_rate = .vertex,
    };

    const vertex_input_state = vk.PipelineVertexInputStateCreateInfo{
        .vertex_binding_description_count = if (vertices.layout.attributes.len == 0) 0 else 1,
        .p_vertex_binding_descriptions = if (vertices.layout.attributes.len == 0) null else @ptrCast(&vertex_binding),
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
        .cull_mode = switch (desc.cull_mode) {
            .none => .{},
            .front => .{ .front = true },
            .back => .{ .back = true },
        },
        .front_face = switch (desc.front_face) {
            .counter_clockwise => .counter_clockwise,
            .clockwise => .clockwise,
        },
        .depth_bias_enable = if (desc.depth_bias != null) .true else .false,
        .depth_bias_constant_factor = if (desc.depth_bias) |bias| bias.constant else 0,
        // A clamp of 0 is no clamp, which needs no device feature.
        .depth_bias_clamp = 0,
        .depth_bias_slope_factor = if (desc.depth_bias) |bias| bias.slope else 0,
        .line_width = 1,
    };

    const multisample_state = vk.PipelineMultisampleStateCreateInfo{
        .rasterization_samples = vk_format.samplesToVulkan(desc.samples),
        .sample_shading_enable = .false,
        .min_sample_shading = 0,
        .p_sample_mask = null,
        .alpha_to_coverage_enable = if (desc.alpha_to_coverage) .true else .false,
        .alpha_to_one_enable = .false,
    };

    const color_blend_attachments = try allocator.alloc(vk.PipelineColorBlendAttachmentState, desc.color_formats.len);
    defer allocator.free(color_blend_attachments);
    // One blend state covers every color attachment: Vulkan allows one per attachment, but
    // `GraphicsDesc` carries a single `blend`.
    for (color_blend_attachments) |*attachment| {
        attachment.* = if (desc.blend) |blend| .{
            .blend_enable = .true,
            .src_color_blend_factor = blendFactorToVk(blend.src_color),
            .dst_color_blend_factor = blendFactorToVk(blend.dst_color),
            .color_blend_op = blendOpToVk(blend.color_op),
            .src_alpha_blend_factor = blendFactorToVk(blend.src_alpha),
            .dst_alpha_blend_factor = blendFactorToVk(blend.dst_alpha),
            .alpha_blend_op = blendOpToVk(blend.alpha_op),
            .color_write_mask = .{ .r = true, .g = true, .b = true, .a = true },
        } else .{
            .blend_enable = .false,
            .src_color_blend_factor = .one,
            .dst_color_blend_factor = .zero,
            .color_blend_op = .add,
            .src_alpha_blend_factor = .one,
            .dst_alpha_blend_factor = .zero,
            .alpha_blend_op = .add,
            .color_write_mask = .{ .r = true, .g = true, .b = true, .a = true },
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
        .depth_attachment_format = if (desc.depth_format) |depth| vk_format.toVulkanDepth(depth) else .undefined,
        .stencil_attachment_format = .undefined,
    };

    const depth_stencil_state: ?vk.PipelineDepthStencilStateCreateInfo = if (desc.depth_state) |state| .{
        .depth_test_enable = if (state.test_enable) .true else .false,
        .depth_write_enable = if (state.write_enable) .true else .false,
        .depth_compare_op = compareOpToVk(state.compare_op),
        .depth_bounds_test_enable = .false,
        .stencil_test_enable = .false,
        .front = std.mem.zeroes(vk.StencilOpState),
        .back = std.mem.zeroes(vk.StencilOpState),
        .min_depth_bounds = 0,
        .max_depth_bounds = 1,
    } else null;

    const shader_stages = [_]vk.PipelineShaderStageCreateInfo{
        .{
            .stage = .{ .vertex = true },
            .module = vertex_shader,
            .p_name = vertices.shader.entry_point.ptr,
        },
        .{
            .stage = .{ .fragment = true },
            .module = fragment_shader orelse .null_handle,
            .p_name = if (desc.fragment_shader) |fragment| fragment.entry_point.ptr else "main",
        },
    };

    const pipeline_create_info = vk.GraphicsPipelineCreateInfo{
        .p_next = &rendering_info,
        .stage_count = if (fragment_shader != null) 2 else 1,
        .p_stages = &shader_stages,
        .p_vertex_input_state = &vertex_input_state,
        .p_input_assembly_state = &input_assembly_state,
        .p_viewport_state = &viewport_state,
        .p_rasterization_state = &rasterization_state,
        .p_multisample_state = &multisample_state,
        .p_depth_stencil_state = if (depth_stencil_state) |*state| state else null,
        .p_color_blend_state = &color_blend_state,
        .p_dynamic_state = &dynamic_state,
        .layout = vk_layout,
        .render_pass = .null_handle,
        .subpass = 0,
        .base_pipeline_handle = .null_handle,
        .base_pipeline_index = -1,
    };

    const pipeline_create_infos = [_]vk.GraphicsPipelineCreateInfo{pipeline_create_info};
    var pipelines: [1]vk.Pipeline = undefined;
    const result = try device.createGraphicsPipelines(.null_handle, pipeline_create_infos[0..], vk_allocator, pipelines[0..]);
    // Another success code needs `fail_on_pipeline_compile_required`, which is never set.
    std.debug.assert(result == .success);

    return .{ .handle = pipelines[0], .layout = desc.layout };
}

pub fn destroy(self: Pipeline, device: vk.DeviceProxy, vk_allocator: ?*const vk.AllocationCallbacks) void {
    device.destroyPipeline(self.handle, vk_allocator);
}

fn createShaderModule(device: vk.DeviceProxy, shader: Gpu.Pipeline.ShaderCode, vk_allocator: ?*const vk.AllocationCallbacks) !vk.ShaderModule {
    const create_info = vk.ShaderModuleCreateInfo{
        .code_size = shader.spirv.len * @sizeOf(u32),
        .p_code = shader.spirv.ptr,
    };
    return try device.createShaderModule(&create_info, vk_allocator);
}

fn compareOpToVk(op: Gpu.Pipeline.CompareOp) vk.CompareOp {
    return switch (op) {
        .never => .never,
        .less => .less,
        .equal => .equal,
        .less_or_equal => .less_or_equal,
        .greater => .greater,
        .not_equal => .not_equal,
        .greater_or_equal => .greater_or_equal,
        .always => .always,
    };
}

fn blendFactorToVk(factor: Gpu.Pipeline.BlendFactor) vk.BlendFactor {
    return switch (factor) {
        .zero => .zero,
        .one => .one,
        .src_color => .src_color,
        .one_minus_src_color => .one_minus_src_color,
        .dst_color => .dst_color,
        .one_minus_dst_color => .one_minus_dst_color,
        .src_alpha => .src_alpha,
        .one_minus_src_alpha => .one_minus_src_alpha,
        .dst_alpha => .dst_alpha,
        .one_minus_dst_alpha => .one_minus_dst_alpha,
        .src_alpha_saturate => .src_alpha_saturate,
    };
}

fn blendOpToVk(op: Gpu.Pipeline.BlendOp) vk.BlendOp {
    return switch (op) {
        .add => .add,
        .subtract => .subtract,
        .reverse_subtract => .reverse_subtract,
        .min => .min,
        .max => .max,
    };
}
