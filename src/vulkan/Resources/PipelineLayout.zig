const std = @import("std");
const vk = @import("vulkan");

const engine_core = @import("core");

const Gpu = engine_core.Gpu;

handle: vk.PipelineLayout,
shader_constants: []const Gpu.ShaderConstants.Range,
/// Whether set 0 is the global tables, which binding the pipeline then binds too.
global_tables: bool,

const PipelineLayout = @This();

pub const Desc = struct {
    shader_data_layouts: []const vk.DescriptorSetLayout = &.{},
    shader_constants: []const Gpu.ShaderConstants.Range = &.{},
    global_tables: bool = false,
};

pub fn create(
    allocator: std.mem.Allocator,
    device: vk.DeviceProxy,
    desc: Desc,
    vk_allocator: ?*const vk.AllocationCallbacks,
) !PipelineLayout {
    const shader_constants = try allocator.dupe(Gpu.ShaderConstants.Range, desc.shader_constants);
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
        .global_tables = desc.global_tables,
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

fn shaderStages(visibility: Gpu.ShaderData.Visibility) vk.ShaderStageFlags {
    return .{
        .vertex = visibility.vertex,
        .fragment = visibility.fragment,
    };
}

fn mergeStages(lhs: vk.ShaderStageFlags, rhs: vk.ShaderStageFlags) vk.ShaderStageFlags {
    return .{
        .vertex = lhs.vertex or rhs.vertex,
        .fragment = lhs.fragment or rhs.fragment,
    };
}
