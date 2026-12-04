const std = @import("std");
const vk = @import("vulkan");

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

/// What `create` fails with: Vulkan's, out of memory, and a constants range of no size or no stage.
pub const CreateError = std.mem.Allocator.Error || vk.DeviceWrapper.CreatePipelineLayoutError || error{ ShaderConstantsRangeEmpty, ShaderConstantsVisibilityEmpty };

/// What `findShaderConstantStages` refuses: a range the layout lacks, or one it does not cover.
pub const ConstantsError = error{ ShaderConstantsRangeNotFound, ShaderConstantsNotCovered };

pub fn create(
    allocator: std.mem.Allocator,
    device: vk.DeviceProxy,
    desc: Desc,
    vk_allocator: ?*const vk.AllocationCallbacks,
) CreateError!PipelineLayout {
    const shader_constants = try allocator.dupe(Gpu.ShaderConstants.Range, desc.shader_constants);
    errdefer allocator.free(shader_constants);

    const push_constant_ranges = try allocator.alloc(vk.PushConstantRange, desc.shader_constants.len);
    defer allocator.free(push_constant_ranges);
    for (desc.shader_constants, push_constant_ranges) |range, *out_range| {
        if (range.size == 0) return error.ShaderConstantsRangeEmpty;
        if (!range.visibility.vertex and !range.visibility.fragment) return error.ShaderConstantsVisibilityEmpty;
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
    return findStages(self.shader_constants, offset, size);
}

fn findStages(ranges: []const Gpu.ShaderConstants.Range, offset: u32, size: u32) !vk.ShaderStageFlags {
    const start: u64 = offset;
    const end: u64 = start + size;
    var visibility: Gpu.ShaderConstants.Visibility = .{};
    for (ranges) |range| {
        const range_end = @as(u64, range.offset) + range.size;
        if (range.offset >= end or range_end <= start) continue;
        visibility.vertex = visibility.vertex or range.visibility.vertex;
        visibility.fragment = visibility.fragment or range.visibility.fragment;
    }
    if (!visibility.vertex and !visibility.fragment) return error.ShaderConstantsRangeNotFound;

    if (visibility.vertex and !isCovered(ranges, .vertex, start, end)) return error.ShaderConstantsNotCovered;
    if (visibility.fragment and !isCovered(ranges, .fragment, start, end)) return error.ShaderConstantsNotCovered;
    return shaderStages(visibility);
}

/// Whether the ranges visible to `stage` cover every byte of `[start, end)` between them.
fn isCovered(ranges: []const Gpu.ShaderConstants.Range, comptime stage: std.meta.FieldEnum(Gpu.ShaderConstants.Visibility), start: u64, end: u64) bool {
    var covered_to = start;
    while (covered_to < end) {
        var reach = covered_to;
        for (ranges) |range| {
            if (!@field(range.visibility, @tagName(stage))) continue;
            const range_end = @as(u64, range.offset) + range.size;
            if (range.offset <= covered_to and range_end > reach) reach = range_end;
        }
        if (reach == covered_to) return false;
        covered_to = reach;
    }
    return true;
}

test "a push names every stage it overlaps, and each of those stages must cover all of it" {
    const vertex: Gpu.ShaderConstants.Visibility = .{ .vertex = true };
    const fragment: Gpu.ShaderConstants.Visibility = .{ .fragment = true };
    const both: Gpu.ShaderConstants.Visibility = .{ .vertex = true, .fragment = true };

    // Inside one range: its stages.
    const one = [_]Gpu.ShaderConstants.Range{.{ .offset = 0, .size = 16, .visibility = vertex }};
    try std.testing.expectEqual(vk.ShaderStageFlags{ .vertex = true }, try findStages(&one, 4, 8));

    // Inside one range that another overlaps: both stages, when the other covers the push too.
    const nested = [_]Gpu.ShaderConstants.Range{
        .{ .offset = 0, .size = 32, .visibility = vertex },
        .{ .offset = 8, .size = 8, .visibility = fragment },
    };
    try std.testing.expectEqual(vk.ShaderStageFlags{ .vertex = true, .fragment = true }, try findStages(&nested, 8, 8));
    // ...and refused when it does not: the fragment range covers only part of this push.
    try std.testing.expectError(error.ShaderConstantsNotCovered, findStages(&nested, 4, 8));

    // Across two ranges of the same stages: covered between them.
    const adjacent = [_]Gpu.ShaderConstants.Range{
        .{ .offset = 0, .size = 8, .visibility = both },
        .{ .offset = 8, .size = 8, .visibility = both },
    };
    try std.testing.expectEqual(vk.ShaderStageFlags{ .vertex = true, .fragment = true }, try findStages(&adjacent, 4, 8));

    // Past the last range, and outside every one.
    try std.testing.expectError(error.ShaderConstantsNotCovered, findStages(&one, 8, 16));
    try std.testing.expectError(error.ShaderConstantsRangeNotFound, findStages(&one, 16, 4));
}

/// The Vulkan stages a range of constants is read by.
fn shaderStages(visibility: Gpu.ShaderConstants.Visibility) vk.ShaderStageFlags {
    return .{
        .vertex = visibility.vertex,
        .fragment = visibility.fragment,
    };
}
