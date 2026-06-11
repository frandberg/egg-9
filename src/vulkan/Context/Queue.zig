const std = @import("std");
const vk = @import("vulkan");

const vk_common = @import("../common.zig");

const wsi = @import("window_system_integration.zig");

handle: vk.QueueProxy,
family_index: u32,

pub const Queues = struct {
    graphics: ?Queue = null,
    present: ?Queue = null,
};
pub const FamilyIndices = RoleStruct(?u32);
pub const FamilyScore = RoleStruct(u32);
pub const Roles = RoleStruct(bool);

fn RoleStruct(comptime T: type) type {
    return struct {
        graphics: T,
        present: T,
    };
}

const Instance = vk.InstanceProxy;
const Device = vk.DeviceProxy;
const Queue = @This();

pub fn familyIsComplete(indices: FamilyIndices, required: Roles) bool {
    inline for (comptime std.meta.fieldNames(Roles)) |field| {
        if (@field(required, field) and @field(indices, field) == null) {
            return false;
        }
    }
    return true;
}

pub fn uniqueFamilyIndices(indices: FamilyIndices, required: Roles, allocator: std.mem.Allocator) ![]const u32 {
    var set: std.array_hash_map.Auto(u32, void) = .empty;
    defer set.deinit(allocator);

    inline for (comptime std.meta.fieldNames(Roles)) |field| {
        if (@field(required, field)) {
            if (@field(indices, field)) |index| {
                try set.put(allocator, index, {});
            }
        }
    }
    const indices_slice = try allocator.alloc(u32, set.keys().len);
    @memcpy(indices_slice, set.keys());
    return indices_slice;
}

pub fn getQueueHandles(
    device: Device,
    family_indices: FamilyIndices,
    queue_roles: Roles,
) Queues {
    var queues: Queues = .{};
    inline for (comptime std.meta.fieldNames(Roles)) |field| {
        if (@field(queue_roles, field)) {
            const family_index = @field(family_indices, field).?;
            const queue = device.getDeviceQueue(family_index, 0);
            @field(queues, field) = .{
                .handle = .init(queue, device.wrapper),
                .family_index = family_index,
            };
        }
    }
    return queues;
}

pub fn findFamilyIndices(
    allocator: std.mem.Allocator,
    instance: Instance,
    physical_device: vk.PhysicalDevice,
    wsi_support: wsi.Support,
) !FamilyIndices {
    const family_queue_roles = try getQueueFamilyRoles(
        allocator,
        instance,
        physical_device,
        wsi_support,
    );
    defer allocator.free(family_queue_roles);

    var best_indices: FamilyIndices = .{
        .graphics = null,
        .present = null,
    };
    var best_score: FamilyScore = .{
        .graphics = 0,
        .present = 0,
    };

    for (family_queue_roles, 0..) |queue_roles, i| {
        const score = calculateQueueFamilyScore(queue_roles);
        const index: u32 = @intCast(i);
        if (score.graphics > best_score.graphics) {
            best_score.graphics = score.graphics;
            best_indices.graphics = index;
        }
        if (score.present > best_score.present) {
            best_score.present = score.present;
            best_indices.present = index;
        }
    }
    return best_indices;
}

fn getQueueFamilyRoles(
    allocator: std.mem.Allocator,
    instance: Instance,
    physical_device: vk.PhysicalDevice,
    wsi_support: wsi.Support,
) ![]const Roles {
    var family_roles: std.ArrayList(Roles) = .empty;

    const queue_family_properties =
        try instance.getPhysicalDeviceQueueFamilyPropertiesAlloc(physical_device, allocator);
    defer allocator.free(queue_family_properties);

    for (queue_family_properties, 0..) |properties, index| {
        var roles: Roles = .{
            .graphics = false,
            .present = false,
        };
        if (properties.queue_flags.graphics_bit) {
            roles.graphics = true;
        }
        if (wsi_support.checkPhysicalDeviceSurfaceSupport(instance.handle, physical_device, @intCast(index))) {
            roles.present = true;
        }
        try family_roles.append(allocator, roles);
    }
    return family_roles.toOwnedSlice(allocator);
}

fn calculateQueueFamilyScore(capabilities: Roles) FamilyScore {
    var score = FamilyScore{
        .graphics = 0,
        .present = 0,
    };
    if (capabilities.graphics) {
        score.graphics += 1;
        if (capabilities.present) {
            score.graphics += 1;
            score.present += 1;
        }
    }
    if (capabilities.present) {
        score.present += 1;
    }
    return score;
}
