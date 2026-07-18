const vk = @import("vulkan");
const Core = @import("../Context/Core.zig");

const utils = @import("utils");
const assert = utils.assert;

const Memory = @This();

handle: vk.DeviceMemory,
size: u64,
kind: Kind,

pub const Kind = enum {
    device_local,
    host_visible,

    fn flags(kind: Kind) vk.MemoryPropertyFlags {
        return switch (kind) {
            .device_local => .{ .device_local_bit = true },
            .host_visible => .{ .host_visible_bit = true, .host_coherent_bit = true },
        };
    }
};
pub fn alloc(core_handles: *const Core.Handles, req: vk.MemoryRequirements, kind: Kind) !Memory {
    const mem_type_index = findMemoryTypeIndex(core_handles, req, kind.flags()) orelse return error.NoSuitableMemoryTypeFound;

    const alloc_info = vk.MemoryAllocateInfo{
        .memory_type_index = mem_type_index,
        .allocation_size = req.size,
    };
    const handle = try core_handles.device.allocateMemory(&alloc_info, core_handles.vk_allocator);

    return Memory{
        .handle = handle,
        .size = req.size,
        .kind = kind,
    };
}

pub fn free(self: *const Memory, core_handles: *const Core.Handles) void {
    core_handles.device.freeMemory(self.handle, core_handles.vk_allocator);
}

pub fn map(self: *const Memory, device: vk.DeviceProxy, offset: u64, size: u64) ![]u8 {
    assert(offset + size <= self.size, "Trying to map outside of device memory range: device memory size {}, offset {}, map size {}, offset + size {}", .{ self.size, offset, size, size + offset });
    const mem =
        try device.mapMemory(self.handle, offset, size, .{}) orelse
        return error.FailedToMapMemory;

    const mem_bytes: [*]u8 = @ptrCast(mem);
    return mem_bytes[0..size];
}

pub fn unmap(self: *const Memory, device: vk.DeviceProxy) void {
    device.unmapMemory(self.handle);
}

fn findMemoryTypeIndex(core_handles: *const Core.Handles, req: vk.MemoryRequirements, props: vk.MemoryPropertyFlags) ?u32 {
    const device_mem_props = core_handles.instance.getPhysicalDeviceMemoryProperties(core_handles.physical_device);
    const count: usize = @intCast(device_mem_props.memory_type_count);
    for (device_mem_props.memory_types[0..count], 0..) |memory_type, i| {
        if (memoryTypeAllowed(i, req) and memory_type.property_flags.contains(props)) {
            return @intCast(i);
        }
    }
    return null;
}

fn memoryTypeAllowed(index: usize, requirements: vk.MemoryRequirements) bool {
    return (requirements.memory_type_bits & (@as(u32, 1) << @as(u5, @intCast(index)))) != 0;
}
