const std = @import("std");
const vk = @import("vulkan");
const engine_core = @import("core");

const Core = @import("../Core.zig");

const Gfx = engine_core.Graphics;

pub const Layout = struct {
    handle: vk.DescriptorSetLayout,
    bindings: []Gfx.ShaderData.Binding,

    pub fn create(allocator: std.mem.Allocator, core_handles: *const Core.Handles, desc: Gfx.ShaderData.LayoutDesc) !Layout {
        if (desc.bindings.len == 0) return error.EmptyShaderDataLayout;

        const bindings = try allocator.dupe(Gfx.ShaderData.Binding, desc.bindings);
        errdefer allocator.free(bindings);

        const vk_bindings = try allocator.alloc(vk.DescriptorSetLayoutBinding, bindings.len);
        defer allocator.free(vk_bindings);

        for (bindings, vk_bindings) |shader_binding, *out_binding| {
            if (!shader_binding.visibility.vertex and !shader_binding.visibility.fragment) return error.EmptyShaderDataVisibility;
            out_binding.* = .{
                .binding = shader_binding.index,
                .descriptor_type = descriptorType(shader_binding.kind),
                .descriptor_count = 1,
                .stage_flags = shaderStages(shader_binding.visibility),
                .p_immutable_samplers = null,
            };
        }

        const create_info = vk.DescriptorSetLayoutCreateInfo{
            .binding_count = @intCast(vk_bindings.len),
            .p_bindings = vk_bindings.ptr,
        };

        return .{
            .handle = try core_handles.device.createDescriptorSetLayout(&create_info, core_handles.vk_allocator),
            .bindings = bindings,
        };
    }

    pub fn destroy(self: Layout, allocator: std.mem.Allocator, core_handles: *const Core.Handles) void {
        core_handles.device.destroyDescriptorSetLayout(self.handle, core_handles.vk_allocator);
        allocator.free(self.bindings);
    }

    pub fn binding(self: *const Layout, index: u32) ?Gfx.ShaderData.Binding {
        for (self.bindings) |candidate| {
            if (candidate.index == index) return candidate;
        }
        return null;
    }
};

pub const Set = struct {
    handle: vk.DescriptorSet,
    pool: vk.DescriptorPool,
    layout_handle: Gfx.ShaderData.LayoutHandle,

    pub fn create(allocator: std.mem.Allocator, core_handles: *const Core.Handles, layout_handle: Gfx.ShaderData.LayoutHandle, layout: *const Layout) !Set {
        const pool_sizes = try descriptorPoolSizes(allocator, layout.bindings);
        defer allocator.free(pool_sizes);

        const pool_create_info = vk.DescriptorPoolCreateInfo{
            .max_sets = 1,
            .pool_size_count = @intCast(pool_sizes.len),
            .p_pool_sizes = pool_sizes.ptr,
        };

        const pool = try core_handles.device.createDescriptorPool(&pool_create_info, core_handles.vk_allocator);
        errdefer core_handles.device.destroyDescriptorPool(pool, core_handles.vk_allocator);

        const set_layouts = [_]vk.DescriptorSetLayout{layout.handle};
        const alloc_info = vk.DescriptorSetAllocateInfo{
            .descriptor_pool = pool,
            .descriptor_set_count = 1,
            .p_set_layouts = &set_layouts,
        };

        var descriptor_set: vk.DescriptorSet = undefined;
        try core_handles.device.allocateDescriptorSets(&alloc_info, @ptrCast(&descriptor_set));

        return .{
            .handle = descriptor_set,
            .pool = pool,
            .layout_handle = layout_handle,
        };
    }

    pub fn destroy(self: Set, core_handles: *const Core.Handles) void {
        core_handles.device.destroyDescriptorPool(self.pool, core_handles.vk_allocator);
    }
};

pub fn writeSet(
    allocator: std.mem.Allocator,
    core_handles: *const Core.Handles,
    set: *const Set,
    layout: *const Layout,
    writes: []const Gfx.ShaderData.Write,
    buffers: anytype,
    textures: anytype,
    samplers: anytype,
) !void {
    const descriptor_writes = try allocator.alloc(vk.WriteDescriptorSet, writes.len);
    defer allocator.free(descriptor_writes);
    const buffer_infos = try allocator.alloc(vk.DescriptorBufferInfo, writes.len);
    defer allocator.free(buffer_infos);
    const image_infos = try allocator.alloc(vk.DescriptorImageInfo, writes.len);
    defer allocator.free(image_infos);

    for (writes, descriptor_writes, 0..) |write, *out_write, i| {
        const binding = layout.binding(write.binding) orelse return error.ShaderDataBindingNotFound;
        if (binding.kind != std.meta.activeTag(write.value)) return error.ShaderDataBindingKindMismatch;

        out_write.* = .{
            .dst_set = set.handle,
            .dst_binding = write.binding,
            .dst_array_element = 0,
            .descriptor_count = 1,
            .descriptor_type = descriptorType(binding.kind),
            .p_image_info = undefined,
            .p_buffer_info = undefined,
            .p_texel_buffer_view = undefined,
        };

        switch (write.value) {
            .uniform_buffer, .storage_buffer => |range| {
                const buffer = buffers.getPtr(range.buffer) orelse return error.BufferNotFound;
                buffer_infos[i] = .{
                    .buffer = buffer.handle,
                    .offset = range.offset,
                    .range = range.size,
                };
                out_write.p_buffer_info = @ptrCast(&buffer_infos[i]);
            },
            .texture => |texture_handle| {
                const texture = textures.getPtr(texture_handle) orelse return error.TextureNotFound;
                image_infos[i] = .{
                    .sampler = .null_handle,
                    .image_view = texture.image.view,
                    .image_layout = .shader_read_only_optimal,
                };
                out_write.p_image_info = @ptrCast(&image_infos[i]);
            },
            .sampler => |sampler_handle| {
                const sampler = samplers.getPtr(sampler_handle) orelse return error.SamplerNotFound;
                image_infos[i] = .{
                    .sampler = sampler.handle,
                    .image_view = .null_handle,
                    .image_layout = .undefined,
                };
                out_write.p_image_info = @ptrCast(&image_infos[i]);
            },
            .texture_sampler => |pair| {
                const texture = textures.getPtr(pair.texture) orelse return error.TextureNotFound;
                const sampler = samplers.getPtr(pair.sampler) orelse return error.SamplerNotFound;
                image_infos[i] = .{
                    .sampler = sampler.handle,
                    .image_view = texture.image.view,
                    .image_layout = .shader_read_only_optimal,
                };
                out_write.p_image_info = @ptrCast(&image_infos[i]);
            },
        }
    }

    core_handles.device.updateDescriptorSets(descriptor_writes, null);
}

pub fn descriptorType(kind: Gfx.ShaderData.BindingKind) vk.DescriptorType {
    return switch (kind) {
        .uniform_buffer => .uniform_buffer,
        .storage_buffer => .storage_buffer,
        .texture => .sampled_image,
        .sampler => .sampler,
        .texture_sampler => .combined_image_sampler,
    };
}

fn shaderStages(visibility: Gfx.ShaderData.Visibility) vk.ShaderStageFlags {
    return .{
        .vertex_bit = visibility.vertex,
        .fragment_bit = visibility.fragment,
    };
}

fn descriptorPoolSizes(allocator: std.mem.Allocator, bindings: []const Gfx.ShaderData.Binding) ![]vk.DescriptorPoolSize {
    var sizes: std.ArrayList(vk.DescriptorPoolSize) = .empty;
    defer sizes.deinit(allocator);

    for (bindings) |binding| {
        const desc_type = descriptorType(binding.kind);
        var found = false;
        for (sizes.items) |*size| {
            if (size.type == desc_type) {
                size.descriptor_count += 1;
                found = true;
                break;
            }
        }
        if (!found) {
            try sizes.append(allocator, .{
                .type = desc_type,
                .descriptor_count = 1,
            });
        }
    }

    return try sizes.toOwnedSlice(allocator);
}
