const std = @import("std");
const vk = @import("vulkan");
const gpu_parts = @import("gpu_parts");

const core = @import("core");

const Gpu = core.Gpu;

handle: vk.PipelineLayout,
shader_constants: []const Gpu.ShaderConstants.Range,

const PipelineLayout = @This();

pub const Desc = struct {
    /// The global tables' layouts: the textures set 0, the samplers set 1, and the layout's only sets.
    global_tables: [2]vk.DescriptorSetLayout,
    shader_constants: []const Gpu.ShaderConstants.Range = &.{},
};

/// What `create` fails with: Vulkan's, out of memory, a constants range of no size or no stage, and one
/// a mesh shader reads, which this backend does not run (`Gpu.Limits.mesh_shaders`).
pub const CreateError = std.mem.Allocator.Error || vk.DeviceWrapper.CreatePipelineLayoutError || gpu_parts.shader_constants.CheckError || error{MeshShadersUnsupported};

/// What `findShaderConstantStages` refuses: a range the layout lacks, or one it does not cover.
pub const ConstantsError = gpu_parts.shader_constants.FindError;

pub fn create(
    allocator: std.mem.Allocator,
    device: vk.DeviceProxy,
    desc: Desc,
    vk_allocator: ?*const vk.AllocationCallbacks,
) CreateError!PipelineLayout {
    try gpu_parts.shader_constants.checkRanges(desc.shader_constants);
    for (desc.shader_constants) |range| if (range.visibility.mesh) return error.MeshShadersUnsupported;
    const shader_constants = try allocator.dupe(Gpu.ShaderConstants.Range, desc.shader_constants);
    errdefer allocator.free(shader_constants);

    const push_constant_ranges = try allocator.alloc(vk.PushConstantRange, desc.shader_constants.len);
    defer allocator.free(push_constant_ranges);
    for (desc.shader_constants, push_constant_ranges) |range, *out_range| {
        out_range.* = .{
            .stage_flags = shaderStages(range.visibility),
            .offset = range.offset,
            .size = range.size,
        };
    }

    const create_info = vk.PipelineLayoutCreateInfo{
        .set_layout_count = desc.global_tables.len,
        .p_set_layouts = &desc.global_tables,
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

/// The stages a push of `size` bytes at `offset` names: every stage of every range it overlaps, as
/// `vkCmdPushConstants` requires — and each of those stages' ranges must cover the whole push.
pub fn findShaderConstantStages(self: *const PipelineLayout, offset: u32, size: u32) ConstantsError!vk.ShaderStageFlags {
    return shaderStages(try gpu_parts.shader_constants.findStages(self.shader_constants, offset, size));
}

/// The Vulkan stages a range of constants is read by.
fn shaderStages(visibility: Gpu.ShaderConstants.Visibility) vk.ShaderStageFlags {
    return .{
        .vertex = visibility.vertex,
        .fragment = visibility.fragment,
        .compute = visibility.compute,
    };
}
