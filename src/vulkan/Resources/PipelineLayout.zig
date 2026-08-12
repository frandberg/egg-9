const std = @import("std");
const vk = @import("vulkan");

const engine_core = @import("core");

const Gfx = engine_core.Graphics;

handle: vk.PipelineLayout,
shader_constants: []const Gfx.ShaderConstants.Range,

const PipelineLayout = @This();

pub const Desc = struct {
    shader_data_layouts: []const vk.DescriptorSetLayout = &.{},
    shader_constants: []const Gfx.ShaderConstants.Range = &.{},
};

pub fn create(
    allocator: std.mem.Allocator,
    device: vk.DeviceProxy,
    desc: Desc,
    vk_allocator: ?*const vk.AllocationCallbacks,
) !PipelineLayout {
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

    const create_info = vk.PipelineLayoutCreateInfo{
        .set_layout_count = @intCast(desc.shader_data_layouts.len),
        .p_set_layouts = if (desc.shader_data_layouts.len == 0) null else desc.shader_data_layouts.ptr,
        .push_constant_range_count = @intCast(push_constant_ranges.len),
        .p_push_constant_ranges = if (push_constant_ranges.len == 0) null else push_constant_ranges.ptr,
    };

    const handle = try device.createPipelineLayout(&create_info, vk_allocator);
    errdefer device.destroyPipelineLayout(handle, vk_allocator);

    return .{
        .handle = handle,
        .shader_constants = shader_constants,
    };
}

pub fn destroy(self: PipelineLayout, allocator: std.mem.Allocator, device: vk.DeviceProxy, vk_allocator: ?*const vk.AllocationCallbacks) void {
    device.destroyPipelineLayout(self.handle, vk_allocator);
    allocator.free(self.shader_constants);
}

pub fn shaderConstantStages(self: *const PipelineLayout, offset: u32, size: u32) !vk.ShaderStageFlags {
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
