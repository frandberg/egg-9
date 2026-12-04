const std = @import("std");
const builtin = @import("builtin");
const vk = @import("vulkan");
const vma = @import("vma");
const Loader = @import("Loader.zig");

const Wsi = @import("Wsi.zig");
const core = @import("core");
const config = @import("config");
const GpuConfig = config.GpuConfig;

const Queue = @import("Queue.zig");
const Limits = core.Gpu.Limits;

pub const Handles = struct {
    vk_allocator: ?*const vk.AllocationCallbacks,
    instance: Instance,
    physical_device: vk.PhysicalDevice,
    device: vk.DeviceProxy,
    graphics_queue: Queue.Ref,
    present_queue: ?Queue.Ref,
    /// Where uploads are submitted. Falls back to the graphics family where no dedicated transfer
    /// family exists, in which case `transfer_is_dedicated` is false and staged resources need no
    /// concurrent sharing.
    transfer_queue: Queue.Ref,
    transfer_is_dedicated: bool,
    /// The most anisotropy a sampler may ask for: 1 where the feature is off (`Features`).
    max_sampler_anisotropy: f32,
    /// Sub-allocates all device memory. Buffers and images are created through it rather than with
    /// one `vkAllocateMemory` each, which is what `maxMemoryAllocationCount` would otherwise cap.
    memory_allocator: vma.Allocator,

    /// How a resource written on the transfer queue and read on the graphics queue must be shared:
    /// concurrently across both families, not by a queue-family ownership transfer, whose acquire
    /// would have to be recorded into a graphics command buffer (`src/vulkan/CLAUDE.md`, uploads).
    ///
    /// Where transfers share the graphics family there is nothing to share, so this stays exclusive.
    pub fn sharingWithTransfer(self: *const Handles) Sharing {
        if (!self.transfer_is_dedicated) return .{};
        return .{
            .mode = .concurrent,
            .family_count = 2,
            .families = .{ self.graphics_queue.family_index, self.transfer_queue.family_index },
        };
    }
};

pub const Sharing = struct {
    mode: vk.SharingMode = .exclusive,
    family_count: u32 = 0,
    families: [2]u32 = .{ 0, 0 },

    pub fn indices(self: *const Sharing) ?[*]const u32 {
        return if (self.family_count == 0) null else &self.families;
    }
};

const DeviceRequirements = struct {
    queue_roles: Queue.Roles,
    features: Features,
};

const SelectedPhysicalDevice = struct {
    physical_device: vk.PhysicalDevice,
    device_info: PhysicalDeviceInfo,
};

const Instance = vk.InstanceProxy;
const Device = vk.DeviceProxy;
const log = std.log.scoped(.vulkan);

/// What bringing a device up fails with, whatever it presents to: the instance, the device and VMA,
/// out of memory, and a device that has no entry point or none suitable. A device that presents adds a
/// refusal of its own (`Core.InitError`).
pub const BaseInitError = std.mem.Allocator.Error || vma.Error || vk.BaseWrapper.CreateInstanceError || vk.InstanceWrapper.CreateDeviceError || error{ DeviceProcAddrNotFound, PhysicalDeviceUnsuitable };

pub fn Core(comptime gpu_config: GpuConfig) type {
    const cfg = gpu_config.backend.vulkan;
    return struct {
        /// What `init` fails with: `BaseInitError`, and when presenting, no window system to present
        /// through.
        pub const InitError = BaseInitError || (if (gpu_config.presentation) error{PresentationRequiresWindowSystemIntegration} else error{});

        gpa: std.mem.Allocator,
        vk_allocator: ?*const vk.AllocationCallbacks,
        // Heap-allocated: the proxies point at their tables, and this struct is copied by value
        // (`src/vulkan/CLAUDE.md`).
        vki: *vk.InstanceWrapper,
        vkd: *vk.DeviceWrapper,
        instance: Instance,
        debug_messenger: ?vk.DebugUtilsMessengerEXT,
        physical_device: vk.PhysicalDevice,
        device: Device,
        memory_allocator: vma.Allocator,
        queues: Queue.Queues(deriveQueueRoles(gpu_config)),
        /// Queried once, in `init`: the device's limits cannot change.
        device_limits: Limits,

        const VulkanCore = @This();

        pub fn init(
            gpa: std.mem.Allocator,
            loader: Loader,
            wsi: ?Wsi,
            transfer_preference: Queue.TransferQueuePreference,
        ) InitError!VulkanCore {
            if (gpu_config.presentation and wsi == null) {
                return error.PresentationRequiresWindowSystemIntegration;
            }
            // Scratch for device enumeration and creation, released when this returns. An arena, not a
            // fixed buffer: a real driver's extension list alone runs to ~50 KB per candidate.
            var arena_state = std.heap.ArenaAllocator.init(gpa);
            defer arena_state.deinit();
            const allocator = arena_state.allocator();

            const vkb = vk.BaseWrapper.load(loader.getInstanceProcAddr);

            const vki = try gpa.create(vk.InstanceWrapper);
            errdefer gpa.destroy(vki);
            const vk_allocator: ?*const vk.AllocationCallbacks = null;
            const requirements = deriveRequirements(gpu_config);

            // Validation layers are loaded by the Khronos loader; a dist build talks to MoltenVK
            // directly, so requesting them there fails instance creation with `LayerNotPresent`
            // rather than degrading. Drop them instead of shipping the layer.
            const enable_debug_messenger = cfg.enable_validation_layers and loader.has_loader;
            if (cfg.enable_validation_layers and !loader.has_loader) {
                log.warn("validation layers requested but no Vulkan loader is present; continuing without them", .{});
            }

            const instance = try createInstance(
                wsi,
                vkb,
                vki,
                "egg-9",
                enable_debug_messenger,
                loader.has_loader,
                vk_allocator,
            );
            errdefer instance.destroyInstance(vk_allocator);
            log.info("Vulkan instance created", .{});

            // The driver's to provide, so its absence is an error, not an assertion.
            if (vki.dispatch.vkGetDeviceProcAddr == null) return error.DeviceProcAddrNotFound;

            const debug_messenger: ?vk.DebugUtilsMessengerEXT = if (enable_debug_messenger)
                try createDebugMessenger(instance, vk_allocator)
            else
                null;
            errdefer if (debug_messenger) |messenger|
                instance.destroyDebugUtilsMessengerEXT(messenger, vk_allocator);

            const selected_device = try pickPhysicalDevice(
                wsi,
                allocator,
                instance,
                requirements,
                transfer_preference,
            );
            const physical_device = selected_device.physical_device;
            const device_info = selected_device.device_info;

            const vkd = try gpa.create(vk.DeviceWrapper);
            errdefer gpa.destroy(vkd);

            const device = try createLogicalDevice(
                allocator,
                instance,
                vkd,
                physical_device,
                device_info,
                requirements,
                vk_allocator,
            );
            errdefer device.destroyDevice(vk_allocator);
            log.info("Logical device created", .{});

            var queues = try Queue.collectQueueHandles(deriveQueueRoles(gpu_config), device, vk_allocator, device_info.queue_family_indices);
            errdefer queues.deinit(device, vk_allocator);

            log.info("queue families: graphics={}, transfer={} ({s})", .{
                queues.graphicsRef().family_index,
                queues.transferRef().family_index,
                if (queues.isTransferDedicated()) "dedicated" else "shared with graphics",
            });

            // After the device, destroyed before it. VMA resolves its own entry points from these
            // two, so nothing has to be linked statically — which is the whole reason this works
            // against a dlopened loader or a bare MoltenVK.
            const memory_allocator = try vma.Allocator.create(.{
                .instance = instance.handle,
                .physical_device = physical_device,
                .device = device.handle,
                .api_version = vk.API_VERSION_1_3,
                // Must agree with the device feature, which `deriveRequirements` always asks
                // for: VMA then allocates addressable buffers from memory flagged for it, and
                // without this flag `vkGetBufferDeviceAddress` on one of them is a validation error.
                .flags = .{ .buffer_device_address = true },
                .get_instance_proc_addr = vkb.dispatch.vkGetInstanceProcAddr.?,
                .get_device_proc_addr = vki.dispatch.vkGetDeviceProcAddr.?,
                .allocation_callbacks = vk_allocator,
            });
            errdefer memory_allocator.destroy();

            return .{
                .gpa = gpa,
                .vk_allocator = vk_allocator,
                .vki = vki,
                .vkd = vkd,
                .instance = instance,
                .debug_messenger = debug_messenger,
                .physical_device = physical_device,
                .device = device,
                .device_limits = queryLimits(instance, physical_device, device_info.features),
                .queues = queues,
                .memory_allocator = memory_allocator,
            };
        }

        pub fn deinit(self: *VulkanCore) void {
            self.queues.deinit(self.device, self.vk_allocator);

            // Before the device it was created from.
            self.memory_allocator.destroy();

            self.device.destroyDevice(self.vk_allocator);
            log.info("Logical device destroyed", .{});

            if (self.debug_messenger) |messenger| {
                self.instance.destroyDebugUtilsMessengerEXT(messenger, self.vk_allocator);
            }

            self.instance.destroyInstance(self.vk_allocator);
            log.info("Vulkan instance destroyed", .{});

            self.gpa.destroy(self.vkd);
            self.gpa.destroy(self.vki);
        }

        /// `Handles` deliberately carries no frame-pacing depth: that is comptime policy from
        /// `VulkanConfig`, and every per-frame type takes it as a comptime parameter instead.
        pub fn handles(self: *const VulkanCore) Handles {
            return .{
                .vk_allocator = self.vk_allocator,
                .instance = self.instance,
                .physical_device = self.physical_device,
                .device = self.device,
                .memory_allocator = self.memory_allocator,
                .graphics_queue = self.queues.graphicsRef(),
                .transfer_queue = self.queues.transferRef(),
                .transfer_is_dedicated = self.queues.isTransferDedicated(),
                .max_sampler_anisotropy = self.device_limits.max_sampler_anisotropy,
                .present_queue = if (gpu_config.presentation) self.queues.presentRef() else null,
            };
        }

        pub fn graphicsQueue(self: *VulkanCore) *Queue {
            return self.queues.graphics();
        }

        pub fn transferQueue(self: *VulkanCore) *Queue {
            return self.queues.transfer();
        }

        pub fn limits(self: *const VulkanCore) Limits {
            return self.device_limits;
        }
    };
}

/// The device's limits, queried once in `init`.
///
/// The update-after-bind sampled-image limit comes from `VkPhysicalDeviceDescriptorIndexingProperties`
/// rather than from `VkPhysicalDeviceLimits`, which is the whole point of reporting it: the ordinary
/// `maxPerStageDescriptorSampledImages` is 256 on an M4 Pro where the update-after-bind one is
/// 1,000,000, and a bindless table is bounded by the latter.
fn queryLimits(instance: Instance, physical_device: vk.PhysicalDevice, enabled: Features) Limits {
    var indexing: vk.PhysicalDeviceDescriptorIndexingProperties = undefined;
    indexing.s_type = .physical_device_descriptor_indexing_properties;
    indexing.p_next = null;
    var properties2: vk.PhysicalDeviceProperties2 = .{
        .properties = undefined,
        .p_next = &indexing,
    };
    instance.getPhysicalDeviceProperties2(physical_device, &properties2);
    const l = properties2.properties.limits;

    return .{
        .max_texture_2d_size = l.max_image_dimension_2d,
        .max_texture_array_layers = l.max_image_array_layers,
        // 1 where the feature is off: what a sampler may ask for, not what the hardware reports.
        .max_sampler_anisotropy = if (enabled.sampler_anisotropy) l.max_sampler_anisotropy else 1,
        .max_shader_constants_size = l.max_push_constants_size,
        // A binding has to satisfy the per-stage *and* the per-set bound, so the usable count is the
        // smaller of the two.
        .max_bindless_textures = @min(
            indexing.max_per_stage_descriptor_update_after_bind_sampled_images,
            indexing.max_descriptor_set_update_after_bind_sampled_images,
        ),
        .max_bindless_samplers = @min(
            indexing.max_per_stage_descriptor_update_after_bind_samplers,
            indexing.max_descriptor_set_update_after_bind_samplers,
        ),
        .min_uniform_buffer_offset_alignment = l.min_uniform_buffer_offset_alignment,
        .min_storage_buffer_offset_alignment = l.min_storage_buffer_offset_alignment,
        .max_uniform_buffer_range = l.max_uniform_buffer_range,
        .max_storage_buffer_range = l.max_storage_buffer_range,
    };
}

/// The queue roles `gpu_config` needs: what device selection requires and what `Queues` holds.
fn deriveQueueRoles(gpu_config: GpuConfig) Queue.Roles {
    return .{
        .graphics = true,
        .present = gpu_config.presentation,
        // Always: every device has a transfer-capable family, so this rules none out. Where no
        // dedicated family exists it resolves to the graphics family, and uploads still submit on
        // their own schedule — just without the parallelism.
        .transfer = true,
    };
}

fn createInstance(
    wsi: ?Wsi,
    vkb: vk.BaseWrapper,
    vki: *vk.InstanceWrapper,
    app_name: [*:0]const u8,
    enable_debug_messenger: bool,
    has_loader: bool,
    vk_allocator: ?*const vk.AllocationCallbacks,
) !Instance {
    var extensions_buffer: [16][*:0]const u8 = undefined;
    var extensions: std.ArrayList([*:0]const u8) = .initBuffer(&extensions_buffer);

    if (wsi) |window_system|
        try extensions.appendSliceBounded(window_system.instance_extensions);

    if (enable_debug_messenger) {
        try extensions.appendBounded(vk.extensions.ext_debug_utils.name);
    }
    // Portability *enumeration* is how the loader is told to report non-conformant drivers. With
    // MoltenVK opened directly there is no enumeration step and the extension does not exist, so
    // asking for it fails with `ExtensionNotPresent`. (Portability *subset*, the device extension
    // enabled further down, is MoltenVK's own and is unaffected.)
    const enumerate_portability = builtin.os.tag == .macos and has_loader;
    if (enumerate_portability) {
        try extensions.appendBounded(vk.extensions.khr_portability_enumeration.name);
    }

    const app_info: vk.ApplicationInfo = .{
        .p_application_name = app_name,
        .application_version = @bitCast(vk.makeApiVersion(0, 0, 0, 0)),
        .p_engine_name = app_name,
        .engine_version = @bitCast(vk.makeApiVersion(0, 0, 0, 0)),
        .api_version = @bitCast(vk.API_VERSION_1_3),
    };
    const instance_flags: vk.InstanceCreateFlags = if (enumerate_portability)
        vk.InstanceCreateFlags{ .enumerate_portability_khr = true }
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

fn deriveRequirements(gpu_config: GpuConfig) DeviceRequirements {
    return .{
        .queue_roles = deriveQueueRoles(gpu_config),
        .features = .{
            .dynamic_rendering = gpu_config.rendering,
            .synchronization_2 = true,
            .timeline_semaphore = true,
            // Always, headless included: the global tables are made with the device, and are
            // update-after-bind whether or not anything draws.
            .descriptor_indexing = true,
            .buffer_device_address = true,
        },
    };
}

/// Asks the driver for the messages the log would show and no others: the program's level for the
/// `vulkan` scope (`std_options`), so what it filters out is never sent.
fn createDebugMessenger(instance: Instance, vk_allocator: ?*const vk.AllocationCallbacks) !vk.DebugUtilsMessengerEXT {
    const create_info: vk.DebugUtilsMessengerCreateInfoEXT = .{
        .message_severity = findMessageSeverities(comptime findLeastLogged()),
        .message_type = .{
            .general_ext = true,
            .validation_ext = true,
            .performance_ext = true,
        },
        .pfn_user_callback = debugUtilsMessengerCallback,
        .p_user_data = null,
    };

    return instance.createDebugUtilsMessengerEXT(&create_info, vk_allocator);
}

/// The least severe level the log shows for the backend's scope.
fn findLeastLogged() std.log.Level {
    inline for ([_]std.log.Level{ .debug, .info, .warn }) |level| {
        if (std.log.logEnabled(level, .vulkan)) return level;
    }
    return .err;
}

/// The messenger's severities a log showing `least` and above shows: each is logged at the level beside
/// it (`debugUtilsMessengerCallback`), verbose as `debug`. Errors always.
fn findMessageSeverities(least: std.log.Level) vk.DebugUtilsMessageSeverityFlagsEXT {
    const shown = @backingInt(least);
    return .{
        .verbose_ext = shown >= @backingInt(std.log.Level.debug),
        .info_ext = shown >= @backingInt(std.log.Level.info),
        .warning_ext = shown >= @backingInt(std.log.Level.warn),
        .error_ext = true,
    };
}

test "the driver is asked for its messages at the log's level and above, never fewer than its errors" {
    const warn = findMessageSeverities(.warn);
    try std.testing.expect(warn.error_ext and warn.warning_ext and !warn.info_ext and !warn.verbose_ext);
    const err = findMessageSeverities(.err);
    try std.testing.expect(err.error_ext and !err.warning_ext);
    const debug = findMessageSeverities(.debug);
    try std.testing.expect(debug.error_ext and debug.warning_ext and debug.info_ext and debug.verbose_ext);
}

fn debugUtilsMessengerCallback(severity: vk.DebugUtilsMessageSeverityFlagsEXT, msg_type: vk.DebugUtilsMessageTypeFlagsEXT, callback_data: ?*const vk.DebugUtilsMessengerCallbackDataEXT, _: ?*anyopaque) callconv(.c) vk.Bool32 {
    const type_str = if (msg_type.general_ext)
        "general"
    else if (msg_type.validation_ext)
        "validation"
    else if (msg_type.performance_ext)
        "performance"
    else if (msg_type.device_address_binding_ext)
        "device addr"
    else
        "unknown";

    const message: [*c]const u8 = if (callback_data) |cb_data| cb_data.p_message else "NO MESSAGE!";

    const fmt_string = "[{s}]. Message:\n  {s}\n";

    if (severity.error_ext) {
        log.err(fmt_string, .{ type_str, message });
    } else if (severity.warning_ext) {
        log.warn(fmt_string, .{ type_str, message });
    } else if (severity.info_ext) {
        log.info(fmt_string, .{ type_str, message });
    } else if (severity.verbose_ext) {
        log.debug(fmt_string, .{ type_str, message });
    }
    return .false;
}

fn pickPhysicalDevice(
    wsi: ?Wsi,
    arena: std.mem.Allocator,
    instance: Instance,
    requirements: DeviceRequirements,
    transfer_preference: Queue.TransferQueuePreference,
) !SelectedPhysicalDevice {
    const devices = try instance.enumeratePhysicalDevicesAlloc(arena);
    defer arena.free(devices);

    var best_score: u32 = 0;
    var best_index: ?usize = null;
    var best_info: ?PhysicalDeviceInfo = null;
    for (devices, 0..) |device, index| {
        const candidate = try PhysicalDeviceInfo.get(
            wsi,
            arena,
            instance,
            device,
            transfer_preference,
        );
        const score = try scorePhysicalDevice(arena, instance, device, candidate, requirements);
        if (score > best_score) {
            best_score = score;
            best_index = index;
            best_info = candidate;
        }
    }
    if (best_index) |index| {
        return .{
            .physical_device = devices[index],
            .device_info = best_info.?,
        };
    } else {
        return error.PhysicalDeviceUnsuitable;
    }
}

fn scorePhysicalDevice(
    arena: std.mem.Allocator,
    instance: Instance,
    physical_device: vk.PhysicalDevice,
    device_candidate: PhysicalDeviceInfo,
    requirements: DeviceRequirements,
) !u32 {
    if (!Queue.hasEveryRole(device_candidate.queue_family_indices, requirements.queue_roles)) {
        return 0;
    }

    if (!device_candidate.features.satisfies(requirements.features)) {
        return 0;
    }

    if (requirements.queue_roles.present and
        !try hasDeviceExtension(arena, instance, physical_device, vk.extensions.khr_swapchain.name))
    {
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

fn hasDeviceExtension(
    arena: std.mem.Allocator,
    instance: Instance,
    physical_device: vk.PhysicalDevice,
    extension_name: [*:0]const u8,
) !bool {
    const supported_extensions = try instance.enumerateDeviceExtensionPropertiesAlloc(physical_device, null, arena);
    defer arena.free(supported_extensions);

    for (supported_extensions) |extension| {
        const supported_name = std.mem.span(@as([*:0]const u8, @ptrCast(&extension.extension_name)));
        if (std.mem.eql(u8, supported_name, std.mem.span(extension_name))) {
            return true;
        }
    }

    return false;
}

fn createLogicalDevice(
    allocator: std.mem.Allocator,
    instance: Instance,
    vkd: *vk.DeviceWrapper,
    physical_device: vk.PhysicalDevice,
    info: PhysicalDeviceInfo,
    requirements: DeviceRequirements,
    vk_allocator: ?*const vk.AllocationCallbacks,
) !Device {
    const indices = try Queue.collectUniqueFamilyIndices(info.queue_family_indices, requirements.queue_roles, allocator);
    defer allocator.free(indices);

    // Up to three families: graphics, a separate present family, and a dedicated transfer family.
    var queue_create_info_buffer: [3]vk.DeviceQueueCreateInfo = undefined;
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

    // What is required, and what is enabled wherever the device has it.
    var enabled = requirements.features;
    enabled.sampler_anisotropy = info.features.sampler_anisotropy;
    const features = try enabled.makeFeatures2(allocator);

    for (supported_extensions) |extension| {
        const extension_name = std.mem.span(@as([*:0]const u8, @ptrCast(&extension.extension_name)));

        if (std.mem.eql(u8, extension_name, vk.extensions.khr_swapchain.name) and requirements.queue_roles.present) {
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

pub const PhysicalDeviceInfo = struct {
    queue_family_indices: Queue.FamilyIndices,
    features: Features,
    properties: vk.PhysicalDeviceProperties,

    fn get(
        wsi: ?Wsi,
        allocator: std.mem.Allocator,
        instance: Instance,
        physical_device: vk.PhysicalDevice,
        transfer_preference: Queue.TransferQueuePreference,
    ) !PhysicalDeviceInfo {
        return .{
            .queue_family_indices = try Queue.findFamilyIndices(allocator, instance, physical_device, wsi, transfer_preference),
            .features = try Features.getSupported(instance, physical_device),
            .properties = instance.getPhysicalDeviceProperties(physical_device),
        };
    }
};

pub const Features = struct {
    dynamic_rendering: bool = true,
    synchronization_2: bool = true,
    timeline_semaphore: bool = true,
    /// The descriptor-indexing bits a bindless texture table needs, as one requirement because they
    /// are only ever wanted together. Without `descriptor_binding_sampled_image_update_after_bind`
    /// the table is capped by `maxPerStageDescriptorSampledImages` — 256 on an M4 Pro — rather than
    /// by `maxPerStageDescriptorUpdateAfterBindSampledImages`, which is 1,000,000 there.
    ///
    /// Required always, headless included — the global tables are made with the device: a device
    /// without them is not selected (`src/vulkan/CLAUDE.md`).
    descriptor_indexing: bool = true,
    /// `bufferDeviceAddress`, which is how per-frame data reaches a shader: a storage buffer's
    /// address pushed as a constant, read through `GL_EXT_buffer_reference`. Core in Vulkan 1.2 and
    /// offered by MoltenVK.
    ///
    /// Required always, headless included: a device without it is not selected
    /// (`src/vulkan/CLAUDE.md`).
    buffer_device_address: bool = true,
    /// Anisotropic filtering: a texture sampled at a steep angle stays sharp along it. Never required;
    /// enabled wherever the device has it, and where it does not, `Limits.max_sampler_anisotropy` is 1
    /// so no sampler asks for it (`Sampler.create`).
    sampler_anisotropy: bool = false,

    fn getSupported(instance: Instance, physical_device: vk.PhysicalDevice) !Features {
        var features_12: vk.PhysicalDeviceVulkan12Features = .{};
        var features_13: vk.PhysicalDeviceVulkan13Features = .{};

        features_12.p_next = &features_13;

        var features_2 = vk.PhysicalDeviceFeatures2{
            .s_type = .physical_device_features_2,
            .p_next = &features_12,
            .features = .{},
        };

        instance.getPhysicalDeviceFeatures2(physical_device, &features_2);
        var supported_features: Features = .{};

        if (features_13.dynamic_rendering == .true) {
            supported_features.dynamic_rendering = true;
        } else {
            supported_features.dynamic_rendering = false;
        }
        if (features_13.synchronization_2 == .true) {
            supported_features.synchronization_2 = true;
        } else {
            supported_features.synchronization_2 = false;
        }
        if (features_12.timeline_semaphore == .true) {
            supported_features.timeline_semaphore = true;
        } else {
            supported_features.timeline_semaphore = false;
        }
        supported_features.descriptor_indexing =
            features_12.runtime_descriptor_array == .true and
            features_12.descriptor_binding_partially_bound == .true and
            features_12.shader_sampled_image_array_non_uniform_indexing == .true and
            features_12.descriptor_binding_sampled_image_update_after_bind == .true and
            features_12.descriptor_binding_update_unused_while_pending == .true;
        supported_features.buffer_device_address = features_12.buffer_device_address == .true;
        supported_features.sampler_anisotropy = features_2.features.sampler_anisotropy == .true;
        return supported_features;
    }

    fn satisfies(self: Features, required: Features) bool {
        if (required.dynamic_rendering and !self.dynamic_rendering) {
            return false;
        }
        if (required.synchronization_2 and !self.synchronization_2) {
            return false;
        }
        if (required.timeline_semaphore and !self.timeline_semaphore) {
            return false;
        }
        if (required.descriptor_indexing and !self.descriptor_indexing) {
            return false;
        }
        if (required.buffer_device_address and !self.buffer_device_address) {
            return false;
        }
        if (required.sampler_anisotropy and !self.sampler_anisotropy) {
            return false;
        }
        return true;
    }

    fn makeFeatures2(self: Features, arena: std.mem.Allocator) !vk.PhysicalDeviceFeatures2 {
        var features12 = try arena.create(vk.PhysicalDeviceVulkan12Features);
        features12.* = .{};

        var features13 = try arena.create(vk.PhysicalDeviceVulkan13Features);
        features13.* = .{};

        features12.p_next = features13;

        if (self.timeline_semaphore) {
            features12.timeline_semaphore = .true;
        } else {
            features12.timeline_semaphore = .false;
        }

        const indexing: vk.Bool32 = if (self.descriptor_indexing) .true else .false;
        features12.runtime_descriptor_array = indexing;
        features12.descriptor_binding_partially_bound = indexing;
        features12.shader_sampled_image_array_non_uniform_indexing = indexing;
        features12.descriptor_binding_sampled_image_update_after_bind = indexing;
        features12.descriptor_binding_update_unused_while_pending = indexing;
        features12.buffer_device_address = if (self.buffer_device_address) .true else .false;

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
            .p_next = features12,
            .features = .{ .sampler_anisotropy = if (self.sampler_anisotropy) .true else .false },
        };
        return features_2;
    }
};
