const std = @import("std");
const builtin = @import("builtin");
const vk = @import("vulkan");
const wsi = @import("window_system_integration.zig");

const vk_common = @import("../common.zig");
const Queue = @import("Queue.zig");
const SurfaceProvider = wsi.SurfaceProvider;

const VulkanContextCore = @This();

pub const Config = struct {
    app_name: [*:0]const u8,
    enable_validation_layers: bool = true,
    enable_rendering: bool = true,
    enable_presentation: bool = true,
};

vk_allocator: ?*const vk.AllocationCallbacks,
vkb: vk.BaseWrapper,
vki: vk.InstanceWrapper,
vkd: vk.DeviceWrapper,
instance: Instance,
debug_messenger: ?vk.DebugUtilsMessengerEXT,
physical_device: vk.PhysicalDevice,
device_info: PhysicalDeviceInfo,
memory_props: vk.PhysicalDeviceMemoryProperties,
device: Device,

graphics_queue: Queue,
present_queue: Queue,

const Instance = vk.InstanceProxy;
const Device = vk.DeviceProxy;
const log = std.log.scoped(.vulkan_context);
const assert = std.debug.assert;
const optimize_mode = builtin.mode;
const max_frames_in_flight = vk_common.max_frames_in_flight;

const vk_instance_proc_addr = @extern(
    vk.PfnGetInstanceProcAddr,
    .{
        .name = "vkGetInstanceProcAddr",
        .library_name = "vulkan",
    },
);

pub fn init(
    config: Config,
    wsi_support: wsi.Support,
) !VulkanContextCore {
    var arena_buffer: [40000]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&arena_buffer);
    const allocator = fba.allocator();

    const vkb = vk.BaseWrapper.load(vk_instance_proc_addr);

    var vki: vk.InstanceWrapper = undefined;
    const vk_allocator: ?*const vk.AllocationCallbacks = null;

    const enable_debug_messenger = config.enable_validation_layers;
    const instance = try createInstance(
        vkb,
        &vki,
        config.app_name,
        enable_debug_messenger,
        wsi_support,
        vk_allocator,
    );
    errdefer instance.destroyInstance(vk_allocator);
    log.info("Vulkan instance created", .{});

    std.debug.assert(vki.dispatch.vkGetDeviceProcAddr != null);

    const debug_messenger: ?vk.DebugUtilsMessengerEXT = if (enable_debug_messenger)
        try createDebugMessenger(instance, vk_allocator)
    else
        null;
    errdefer if (debug_messenger) |messenger|
        instance.destroyDebugUtilsMessengerEXT(messenger, vk_allocator);

    const physical_device = try pickPhysicalDevice(
        allocator,
        instance,
        wsi_support,
    );
    const device_info = try PhysicalDeviceInfo.get(
        allocator,
        instance,
        physical_device,
        wsi_support,
    );

    if (device_info.queue_family_indices.graphics == null and
        (config.enable_rendering or config.enable_presentation))
    {
        return error.NoGraphicsQueue;
    }
    if (device_info.queue_family_indices.present == null and config.enable_presentation) {
        return error.NoPresentQueue;
    }

    var vkd: vk.DeviceWrapper = undefined;

    const device = try createLogicalDevice(
        allocator,
        instance,
        &vkd,
        physical_device,
        device_info,
        config.enable_rendering,
        config.enable_presentation,
        vk_allocator,
    );
    errdefer device.destroyDevice(vk_allocator);
    log.info("Logical device created", .{});

    const queues = Queue.getQueueHandles(device, device_info.queue_family_indices, .{ .graphics = true, .present = true });

    const memory_info = instance.getPhysicalDeviceMemoryProperties(physical_device);

    return .{
        .vk_allocator = vk_allocator,
        .vkb = vkb,
        .vki = vki,
        .vkd = vkd,
        .instance = instance,
        .debug_messenger = debug_messenger,
        .physical_device = physical_device,
        .device_info = device_info,
        .device = device,
        .graphics_queue = queues.graphics,
        .present_queue = queues.present,
        .memory_props = memory_info,
    };
}
pub fn deinit(self: VulkanContextCore) void {
    self.device.destroyDevice(self.vk_allocator);
    log.info("Logical device destroyed", .{});

    if (self.debug_messenger) |messenger| {
        self.instance.destroyDebugUtilsMessengerEXT(messenger, self.vk_allocator);
    }

    self.instance.destroyInstance(self.vk_allocator);
    log.info("Vulkan instance destroyed", .{});
}

fn createInstance(
    vkb: vk.BaseWrapper,
    vki: *vk.InstanceWrapper,
    app_name: [*:0]const u8,
    enable_debug_messenger: bool,
    wsi_support: wsi.Support,
    vk_allocator: ?*const vk.AllocationCallbacks,
) !Instance {
    var extensions_buffer: [16][*:0]const u8 = undefined;
    var extensions: std.ArrayList([*:0]const u8) = .initBuffer(&extensions_buffer);

    try extensions.appendSliceBounded(wsi_support.getRequiredInstanceExtensions());

    if (enable_debug_messenger) {
        try extensions.appendBounded(vk.extensions.ext_debug_utils.name);
    }
    if (builtin.os.tag == .macos) {
        try extensions.appendBounded(vk.extensions.khr_portability_enumeration.name);
    }

    const app_info: vk.ApplicationInfo = .{
        .p_application_name = app_name,
        .application_version = @bitCast(vk.makeApiVersion(0, 0, 0, 0)),
        .p_engine_name = app_name,
        .engine_version = @bitCast(vk.makeApiVersion(0, 0, 0, 0)),
        .api_version = @bitCast(vk.API_VERSION_1_3),
    };
    const instance_flags: vk.InstanceCreateFlags = if (builtin.os.tag == .macos)
        vk.InstanceCreateFlags{ .enumerate_portability_bit_khr = true }
    else
        .{};

    const layers: []const [*:0]const u8 = if (enable_debug_messenger) &.{"VK_LAYER_KHRONOS_validation"} else &.{};

    const instance_create_info: vk.InstanceCreateInfo = .{
        .flags = instance_flags,
        .p_application_info = &app_info,

        .enabled_extension_count = @intCast(extensions.items.len),
        .pp_enabled_extension_names = extensions.items.ptr,

        .enabled_layer_count = @intCast(layers.len),
        .pp_enabled_layer_names = layers.ptr,
    };

    const instance_raw = try vkb.createInstance(&instance_create_info, vk_allocator);
    vki.* = vk.InstanceWrapper.load(instance_raw, vkb.dispatch.vkGetInstanceProcAddr.?);
    return vk.InstanceProxy.init(instance_raw, vki);
}

fn createDebugMessenger(instance: Instance, vk_allocator: ?*const vk.AllocationCallbacks) !vk.DebugUtilsMessengerEXT {
    const create_info: vk.DebugUtilsMessengerCreateInfoEXT = .{
        .message_severity = .{
            //.verbose_bit_ext = true,
            //   .info_bit_ext = true,
            .warning_bit_ext = true,
            .error_bit_ext = true,
        },
        .message_type = .{
            .general_bit_ext = true,
            .validation_bit_ext = true,
            .performance_bit_ext = true,
        },
        .pfn_user_callback = debugUtilsMessengerCallback,
        .p_user_data = null,
    };

    return instance.createDebugUtilsMessengerEXT(&create_info, vk_allocator);
}

const vk_log = std.log.scoped(.vulkan);
fn debugUtilsMessengerCallback(severity: vk.DebugUtilsMessageSeverityFlagsEXT, msg_type: vk.DebugUtilsMessageTypeFlagsEXT, callback_data: ?*const vk.DebugUtilsMessengerCallbackDataEXT, _: ?*anyopaque) callconv(.c) vk.Bool32 {
    const type_str = if (msg_type.general_bit_ext)
        "general"
    else if (msg_type.validation_bit_ext)
        "validation"
    else if (msg_type.performance_bit_ext)
        "performance"
    else if (msg_type.device_address_binding_bit_ext)
        "device addr"
    else
        "unknown";

    const message: [*c]const u8 = if (callback_data) |cb_data| cb_data.p_message else "NO MESSAGE!";

    const fmt_string = "[{s}]. Message:\n  {s}\n";

    if (severity.error_bit_ext) {
        vk_log.err(fmt_string, .{ type_str, message });
    } else if (severity.warning_bit_ext) {
        vk_log.warn(fmt_string, .{ type_str, message });
    } else if (severity.info_bit_ext) {
        vk_log.info(fmt_string, .{ type_str, message });
    } else if (severity.verbose_bit_ext) {
        vk_log.debug(fmt_string, .{ type_str, message });
    }
    return .false;
}

fn pickPhysicalDevice(arena: std.mem.Allocator, instance: Instance, wsi_support: wsi.Support) !vk.PhysicalDevice {
    const devices = try instance.enumeratePhysicalDevicesAlloc(arena);
    defer arena.free(devices);

    var best_score: u32 = 0;
    var best_index: ?usize = null;
    for (devices, 0..) |device, index| {
        const candidate = try PhysicalDeviceInfo.get(
            arena,
            instance,
            device,
            wsi_support,
        );
        const score = try scorePhysicalDevice(
            candidate,
        );
        if (score > best_score) {
            best_score = score;
            best_index = index;
        }
    }
    if (best_index) |index| {
        return devices[index];
    } else {
        return error.NoSuitablePhysicalDevice;
    }
}

pub const PhysicalDeviceInfo = struct {
    queue_family_indices: Queue.FamilyIndices,
    features: Features,
    properties: vk.PhysicalDeviceProperties,
    memory_props: vk.PhysicalDeviceMemoryProperties,

    fn get(allocator: std.mem.Allocator, instance: Instance, physical_device: vk.PhysicalDevice, wsi_support: wsi.Support) !PhysicalDeviceInfo {
        return .{
            .queue_family_indices = try Queue.findFamilyIndices(allocator, instance, physical_device, wsi_support),
            .features = try Features.getSupported(instance, physical_device),
            .properties = instance.getPhysicalDeviceProperties(physical_device),
            .memory_props = instance.getPhysicalDeviceMemoryProperties(physical_device),
        };
    }
};

fn scorePhysicalDevice(
    device_candidate: PhysicalDeviceInfo,
) !u32 {
    const queue_roles = Queue.Roles{
        .graphics = true,
        .present = true,
    };
    if (!Queue.familyIsComplete(device_candidate.queue_family_indices, queue_roles)) {
        return 0;
    }

    if (!device_candidate.features.dynamic_rendering) {
        return 0;
    }

    var score: u32 = 1;

    switch (device_candidate.properties.device_type) {
        .discrete_gpu => score += 1000,
        .integrated_gpu => score += 100,
        .virtual_gpu => score += 10,
        .cpu => score += 1,
        .other => {},
        _ => {},
    }

    return score;
}

fn createLogicalDevice(
    allocator: std.mem.Allocator,
    instance: Instance,
    vkd: *vk.DeviceWrapper,
    physical_device: vk.PhysicalDevice,
    info: PhysicalDeviceInfo,
    enalbe_rendering: bool,
    enable_presentation: bool,
    vk_allocator: ?*const vk.AllocationCallbacks,
) !Device {
    const indices = try Queue.uniqueFamilyIndices(info.queue_family_indices, allocator);
    defer allocator.free(indices);

    var queue_create_info_buffer: [2]vk.DeviceQueueCreateInfo = undefined;
    var queue_create_infos: std.ArrayList(vk.DeviceQueueCreateInfo) = .initBuffer(&queue_create_info_buffer);

    const queue_priority: f32 = 1.0;
    for (indices) |index| {
        const queue_create_info = vk.DeviceQueueCreateInfo{
            .queue_family_index = index,
            .queue_count = 1,
            .p_queue_priorities = @ptrCast(&queue_priority),
            .p_next = null,
        };
        try queue_create_infos.appendBounded(queue_create_info);
    }

    var extensions_buffer: [16][*:0]const u8 = undefined;
    var extensions: std.ArrayList([*:0]const u8) = .initBuffer(&extensions_buffer);

    const supported_extensions = try instance.enumerateDeviceExtensionPropertiesAlloc(physical_device, null, allocator);
    defer allocator.free(supported_extensions);

    var features_13 = vk.PhysicalDeviceVulkan13Features{
        .dynamic_rendering = if (enalbe_rendering) .true else .false,
        .synchronization_2 = .true,
    };
    const features: vk.PhysicalDeviceFeatures2 = .{
        .features = .{},
        .p_next = &features_13,
    };

    for (supported_extensions) |extension| {
        const extension_name = std.mem.span(@as([*:0]const u8, @ptrCast(&extension.extension_name)));

        if (std.mem.eql(u8, extension_name, vk.extensions.khr_swapchain.name) and enable_presentation) {
            try extensions.appendBounded(vk.extensions.khr_swapchain.name);
        }
        if (std.mem.eql(u8, extension_name, vk.extensions.khr_portability_subset.name) and builtin.os.tag == .macos) {
            try extensions.appendBounded(vk.extensions.khr_portability_subset.name);
        }
    }

    const create_info = vk.DeviceCreateInfo{
        .p_next = &features,
        .enabled_extension_count = @intCast(extensions.items.len),
        .pp_enabled_extension_names = extensions.items.ptr,
        .enabled_layer_count = 0,
        .pp_enabled_layer_names = null,
        .queue_create_info_count = @intCast(queue_create_infos.items.len),
        .p_queue_create_infos = queue_create_infos.items.ptr,
    };

    const device_raw = try instance.createDevice(
        physical_device,
        &create_info,
        vk_allocator,
    );

    vkd.* = vk.DeviceWrapper.load(device_raw, instance.wrapper.dispatch.vkGetDeviceProcAddr.?);
    return vk.DeviceProxy.init(device_raw, vkd);
}

pub const Features = struct {
    dynamic_rendering: bool = false,
    synchronization_2: bool = true,

    fn getSupported(instance: Instance, physical_device: vk.PhysicalDevice) !Features {
        var features_13: vk.PhysicalDeviceVulkan13Features = .{};

        var features_2 = vk.PhysicalDeviceFeatures2{
            .s_type = .physical_device_features_2,
            .p_next = &features_13,
            .features = .{},
        };

        instance.getPhysicalDeviceFeatures2(physical_device, &features_2);
        var suported_features: Features = .{};

        if (features_13.dynamic_rendering == .true) {
            suported_features.dynamic_rendering = true;
        } else {
            suported_features.dynamic_rendering = false;
        }
        if (features_13.synchronization_2 == .true) {
            suported_features.synchronization_2 = true;
        } else {
            suported_features.synchronization_2 = false;
        }
        return suported_features;
    }

    fn features2(self: Features, arena: std.mem.Allocator) !vk.PhysicalDeviceFeatures2 {
        var features13 = try arena.create(vk.PhysicalDeviceVulkan13Features);
        features13.* = .{};

        if (self.dynamic_rendering) {
            features13.dynamic_rendering = .true;
        } else {
            features13.dynamic_rendering = .false;
        }
        if (self.synchronization_2) {
            features13.synchronization_2 = .true;
        } else {
            features13.synchronization_2 = .false;
        }

        const features_2 = vk.PhysicalDeviceFeatures2{
            .s_type = .physical_device_features_2,
            .p_next = features13,
            .features = .{},
        };
        return features_2;
    }
};
