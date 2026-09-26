const std = @import("std");
const vk = @import("vulkan");
const engine_core = @import("core");

const core = @import("../core.zig");

const Gfx = engine_core.Graphics;

pub const Layout = struct {
    handle: vk.DescriptorSetLayout,
    bindings: []Gfx.ShaderData.Binding,

    pub fn create(allocator: std.mem.Allocator, core_handles: *const core.Handles, desc: Gfx.ShaderData.LayoutDesc) !Layout {
        const bindings = try allocator.dupe(Gfx.ShaderData.Binding, desc.bindings);
        errdefer allocator.free(bindings);

        const vk_bindings = try allocator.alloc(vk.DescriptorSetLayoutBinding, bindings.len);
        defer allocator.free(vk_bindings);

        // One entry per binding, non-bindless ones left empty. Mixing is legal and is what lets a
        // single sampler and a large texture array share one set.
        const binding_flags = try allocator.alloc(vk.DescriptorBindingFlags, bindings.len);
        defer allocator.free(binding_flags);

        var any_bindless = false;
        for (bindings, vk_bindings, binding_flags) |shader_binding, *out_binding, *out_flags| {
            if (!shader_binding.visibility.vertex and !shader_binding.visibility.fragment) return error.EmptyShaderDataVisibility;
            if (shader_binding.count == 0) return error.EmptyShaderDataBinding;
            out_binding.* = .{
                .binding = shader_binding.index,
                .descriptor_type = descriptorType(shader_binding.kind),
                .descriptor_count = shader_binding.count,
                .stage_flags = shaderStages(shader_binding.visibility),
                .p_immutable_samplers = null,
            };
            out_flags.* = if (shader_binding.bindless) .{
                // Entries may be left unwritten, written while the set is bound, and written while a
                // command buffer using the set is still pending. The three always travel together —
                // a large array is only useful if it can be sparse *and* filled as textures arrive.
                .partially_bound_bit = true,
                .update_after_bind_bit = true,
                .update_unused_while_pending_bit = true,
            } else .{};
            any_bindless = any_bindless or shader_binding.bindless;
        }

        const flags_info = vk.DescriptorSetLayoutBindingFlagsCreateInfo{
            .binding_count = @intCast(binding_flags.len),
            .p_binding_flags = binding_flags.ptr,
        };

        const create_info = vk.DescriptorSetLayoutCreateInfo{
            .binding_count = @intCast(vk_bindings.len),
            .p_bindings = vk_bindings.ptr,
            .p_next = if (any_bindless) &flags_info else null,
            // Required on the layout whenever any binding is update-after-bind, and the pool it is
            // allocated from must carry the matching flag or allocation fails validation.
            .flags = if (any_bindless) .{ .update_after_bind_pool_bit = true } else .{},
        };

        return .{
            .handle = try core_handles.device.createDescriptorSetLayout(&create_info, core_handles.vk_allocator),
            .bindings = bindings,
        };
    }

    pub fn destroy(self: Layout, allocator: std.mem.Allocator, core_handles: *const core.Handles) void {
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
    layout_handle: Gfx.ShaderData.LayoutHandle,
    pool_handle: Gfx.ShaderData.SetPoolHandle,
    usage: Gfx.ShaderData.SetPoolUsage,
    frame_index: ?usize,
    cost: Gfx.ShaderData.SetPoolCapacity,
};

/// Generic only because `transient` is: a persistent pool has no per-frame arrays.
pub fn SetPool(comptime frames: u32) type {
    return union(Gfx.ShaderData.SetPoolUsage) {
        persistent: PersistentSetPool,
        transient: TransientSetPool(frames),

        const Self = @This();

        pub fn create(allocator: std.mem.Allocator, core_handles: *const core.Handles, desc: Gfx.ShaderData.SetPoolDesc) !Self {
            if (desc.capacity.sets == 0) return error.EmptyShaderDataSetPool;
            return switch (desc.usage) {
                .persistent => .{ .persistent = try PersistentSetPool.create(allocator, core_handles, desc.capacity, desc.bindless) },
                .transient => .{ .transient = try TransientSetPool(frames).create(allocator, core_handles, desc.capacity, desc.bindless) },
            };
        }

        pub fn destroy(self: Self, core_handles: *const core.Handles) void {
            switch (self) {
                .persistent => |pool| pool.destroy(core_handles),
                .transient => |pool| pool.destroy(core_handles),
            }
        }
    };
}

pub const PersistentSetPool = struct {
    pool: vk.DescriptorPool,
    capacity: Gfx.ShaderData.SetPoolCapacity,
    used: Gfx.ShaderData.SetPoolCapacity = .{ .sets = 0 },

    pub fn create(
        allocator: std.mem.Allocator,
        core_handles: *const core.Handles,
        capacity: Gfx.ShaderData.SetPoolCapacity,
        bindless: bool,
    ) !PersistentSetPool {
        return .{
            .pool = try createDescriptorPool(allocator, core_handles, capacity, .{
                .free_descriptor_set_bit = true,
                .update_after_bind_bit = bindless,
            }),
            .capacity = capacity,
        };
    }

    pub fn destroy(self: PersistentSetPool, core_handles: *const core.Handles) void {
        core_handles.device.destroyDescriptorPool(self.pool, core_handles.vk_allocator);
    }

    pub fn allocate(self: *PersistentSetPool, core_handles: *const core.Handles, layout: *const Layout, cost: Gfx.ShaderData.SetPoolCapacity) !?vk.DescriptorSet {
        if (!hasCapacity(self.capacity, self.used, cost)) return null;
        const set = try allocateDescriptorSet(core_handles, self.pool, layout.handle);
        self.used.add(cost);
        return set;
    }

    pub fn free(self: *PersistentSetPool, core_handles: *const core.Handles, set: vk.DescriptorSet, cost: Gfx.ShaderData.SetPoolCapacity) void {
        const sets = [_]vk.DescriptorSet{set};
        core_handles.device.freeDescriptorSets(self.pool, &sets) catch return;
        self.used.sub(cost);
    }
};

/// One descriptor pool per frame slot, exactly `VulkanConfig.max_frames_in_flight` of them.
pub fn TransientSetPool(comptime frames: u32) type {
    return struct {
        pools: [frames]vk.DescriptorPool,
        capacity: Gfx.ShaderData.SetPoolCapacity,
        used: [frames]Gfx.ShaderData.SetPoolCapacity,

        const Self = @This();

        pub fn create(
            allocator: std.mem.Allocator,
            core_handles: *const core.Handles,
            capacity: Gfx.ShaderData.SetPoolCapacity,
            bindless: bool,
        ) !Self {
            var pools: [frames]vk.DescriptorPool = undefined;
            var initialized: usize = 0;
            errdefer for (pools[0..initialized]) |pool| {
                core_handles.device.destroyDescriptorPool(pool, core_handles.vk_allocator);
            };

            for (&pools) |*pool| {
                pool.* = try createDescriptorPool(allocator, core_handles, capacity, .{ .update_after_bind_bit = bindless });
                initialized += 1;
            }

            return .{
                .pools = pools,
                .capacity = capacity,
                .used = @splat(.{ .sets = 0 }),
            };
        }

        pub fn destroy(self: Self, core_handles: *const core.Handles) void {
            for (self.pools) |pool| {
                core_handles.device.destroyDescriptorPool(pool, core_handles.vk_allocator);
            }
        }

        pub fn allocate(self: *Self, core_handles: *const core.Handles, frame_index: usize, layout: *const Layout, cost: Gfx.ShaderData.SetPoolCapacity) !?vk.DescriptorSet {
            if (!hasCapacity(self.capacity, self.used[frame_index], cost)) return null;
            const set = try allocateDescriptorSet(core_handles, self.pools[frame_index], layout.handle);
            self.used[frame_index].add(cost);
            return set;
        }

        pub fn reset(self: *Self, core_handles: *const core.Handles, frame_index: usize) !void {
            try core_handles.device.resetDescriptorPool(self.pools[frame_index], .{});
            self.used[frame_index] = .{ .sets = 0 };
        }
    };
}

pub fn layoutCost(layout: *const Layout) Gfx.ShaderData.SetPoolCapacity {
    var cost = Gfx.ShaderData.SetPoolCapacity{ .sets = 1 };
    for (layout.bindings) |binding| {
        switch (binding.kind) {
            .uniform_buffer => cost.uniform_buffers += binding.count,
            .storage_buffer => cost.storage_buffers += binding.count,
            .texture => cost.textures += binding.count,
            .sampler => cost.samplers += binding.count,
            .texture_sampler => cost.texture_samplers += binding.count,
        }
    }
    return cost;
}

fn hasCapacity(capacity: Gfx.ShaderData.SetPoolCapacity, used: Gfx.ShaderData.SetPoolCapacity, cost: Gfx.ShaderData.SetPoolCapacity) bool {
    var remaining = capacity;
    if (!remaining.contains(used)) return false;
    remaining.sub(used);
    return remaining.contains(cost);
}

fn createDescriptorPool(allocator: std.mem.Allocator, core_handles: *const core.Handles, capacity: Gfx.ShaderData.SetPoolCapacity, flags: vk.DescriptorPoolCreateFlags) !vk.DescriptorPool {
    const pool_sizes = try descriptorPoolSizes(allocator, capacity);
    defer allocator.free(pool_sizes);

    const pool_create_info = vk.DescriptorPoolCreateInfo{
        .flags = flags,
        .max_sets = capacity.sets,
        .pool_size_count = @intCast(pool_sizes.len),
        .p_pool_sizes = if (pool_sizes.len == 0) null else pool_sizes.ptr,
    };

    return try core_handles.device.createDescriptorPool(&pool_create_info, core_handles.vk_allocator);
}

fn allocateDescriptorSet(core_handles: *const core.Handles, pool: vk.DescriptorPool, layout: vk.DescriptorSetLayout) !vk.DescriptorSet {
    const set_layouts = [_]vk.DescriptorSetLayout{layout};
    const alloc_info = vk.DescriptorSetAllocateInfo{
        .descriptor_pool = pool,
        .descriptor_set_count = 1,
        .p_set_layouts = &set_layouts,
    };

    var descriptor_set: vk.DescriptorSet = undefined;
    try core_handles.device.allocateDescriptorSets(&alloc_info, @ptrCast(&descriptor_set));
    return descriptor_set;
}

pub const ResolvedBufferRange = struct {
    buffer: vk.Buffer,
    offset: u64,
    size: u64,
};

pub const ResolvedTexture = struct {
    image_view: vk.ImageView,
    image_layout: vk.ImageLayout = .shader_read_only_optimal,
};

pub const ResolvedTextureSampler = struct {
    image_view: vk.ImageView,
    sampler: vk.Sampler,
    image_layout: vk.ImageLayout = .shader_read_only_optimal,
};

pub const ResolvedValue = union(Gfx.ShaderData.BindingKind) {
    uniform_buffer: ResolvedBufferRange,
    storage_buffer: ResolvedBufferRange,
    texture: ResolvedTexture,
    sampler: vk.Sampler,
    texture_sampler: ResolvedTextureSampler,
};

pub const ResolvedWrite = struct {
    binding: u32,
    array_element: u32 = 0,
    value: ResolvedValue,
};

pub fn writeSet(
    allocator: std.mem.Allocator,
    core_handles: *const core.Handles,
    set: *const Set,
    layout: *const Layout,
    writes: []const ResolvedWrite,
) !void {
    var arena_state = std.heap.ArenaAllocator.init(allocator);
    defer arena_state.deinit();

    const arena = arena_state.allocator();

    const descriptor_writes = try arena.alloc(vk.WriteDescriptorSet, writes.len);
    const buffer_infos = try arena.alloc(vk.DescriptorBufferInfo, writes.len);
    const image_infos = try arena.alloc(vk.DescriptorImageInfo, writes.len);

    for (writes, descriptor_writes, 0..) |write, *out_write, i| {
        const binding = layout.binding(write.binding) orelse return error.ShaderDataBindingNotFound;
        if (binding.kind != std.meta.activeTag(write.value)) return error.ShaderDataBindingKindMismatch;
        if (write.array_element >= binding.count) return error.ShaderDataArrayElementOutOfBounds;

        out_write.* = .{
            .dst_set = set.handle,
            .dst_binding = write.binding,
            .dst_array_element = write.array_element,
            .descriptor_count = 1,
            .descriptor_type = descriptorType(binding.kind),
            .p_image_info = undefined,
            .p_buffer_info = undefined,
            .p_texel_buffer_view = undefined,
        };

        switch (write.value) {
            .uniform_buffer, .storage_buffer => |range| {
                buffer_infos[i] = .{
                    .buffer = range.buffer,
                    .offset = range.offset,
                    .range = range.size,
                };
                out_write.p_buffer_info = @ptrCast(&buffer_infos[i]);
            },
            .texture => |texture| {
                image_infos[i] = .{
                    .sampler = .null_handle,
                    .image_view = texture.image_view,
                    .image_layout = texture.image_layout,
                };
                out_write.p_image_info = @ptrCast(&image_infos[i]);
            },
            .sampler => |sampler| {
                image_infos[i] = .{
                    .sampler = sampler,
                    .image_view = .null_handle,
                    .image_layout = .undefined,
                };
                out_write.p_image_info = @ptrCast(&image_infos[i]);
            },
            .texture_sampler => |pair| {
                image_infos[i] = .{
                    .sampler = pair.sampler,
                    .image_view = pair.image_view,
                    .image_layout = pair.image_layout,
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

fn descriptorPoolSizes(allocator: std.mem.Allocator, capacity: Gfx.ShaderData.SetPoolCapacity) ![]vk.DescriptorPoolSize {
    var sizes: std.ArrayList(vk.DescriptorPoolSize) = .empty;
    defer sizes.deinit(allocator);

    try appendPoolSize(allocator, &sizes, .uniform_buffer, capacity.uniform_buffers);
    try appendPoolSize(allocator, &sizes, .storage_buffer, capacity.storage_buffers);
    try appendPoolSize(allocator, &sizes, .sampled_image, capacity.textures);
    try appendPoolSize(allocator, &sizes, .sampler, capacity.samplers);
    try appendPoolSize(allocator, &sizes, .combined_image_sampler, capacity.texture_samplers);

    return try sizes.toOwnedSlice(allocator);
}

fn appendPoolSize(allocator: std.mem.Allocator, sizes: *std.ArrayList(vk.DescriptorPoolSize), desc_type: vk.DescriptorType, count: u32) !void {
    if (count == 0) return;
    try sizes.append(allocator, .{
        .type = desc_type,
        .descriptor_count = count,
    });
}
