const std = @import("std");
const vk = @import("vulkan");
const math = @import("math");
const utils = @import("utils");

const Core = @import("../Core.zig");

const wsi = @import("../window_system_integration.zig");
const Queue = @import("../Queue.zig");
const vk_format = @import("../format.zig");

const vulkan_common = @import("../common.zig");

const Image = @import("Image.zig");

const max_frames_in_flight = vulkan_common.max_frames_in_flight;
const Swapchain = @This();

const Instance = vk.InstanceProxy;
const Device = vk.DeviceProxy;
const log = std.log.scoped(.vk_swapchain);
const assert = utils.assert;

swapchain: vk.SwapchainKHR,
surface: vk.SurfaceKHR,

format: vk.Format,
present_mode: vk.PresentModeKHR,
size: math.Size2Du,

present_queue: Queue.Ref,

attachments: [max_frames_in_flight]Image,
tickets: [max_frames_in_flight]?PresentTicket = .{null} ** max_frames_in_flight,
submission_trackers: [max_frames_in_flight]Queue.SubmissionTracker = .{Queue.SubmissionTracker{}} ** max_frames_in_flight,

image_count: u32,
semaphores: Semaphores,

dirty: bool = false,

pub fn init(
    core_handles: *const Core.Handles,
    surface_provider: wsi.SurfaceProvider,
) !Swapchain {
    const surface = try surface_provider.createSurface(core_handles.instance.handle);
    const desired_size = surface_provider.size();
    errdefer core_handles.instance.destroySurfaceKHR(surface, null);

    return .create(core_handles, surface, desired_size, null);
}

pub fn deinit(self: *const Swapchain, core_handles: *const Core.Handles) void {
    log.info("destroying swapchain", .{});

    self.destroySwapchainResources(core_handles);
    self.semaphores.deinit(core_handles.device, core_handles.vk_allocator);
    core_handles.instance.destroySurfaceKHR(self.surface, null);
}

pub fn reinit(
    self: *Swapchain,
    core_handles: *const Core.Handles,
    desired_size: math.Size2Du,
) !void {
    const old_swapchain = self.*;
    self.* = try .create(core_handles, self.surface, desired_size, old_swapchain);
    (&old_swapchain).destroySwapchainResources(core_handles);
}

pub fn getAttachment(self: *Swapchain, core_handles: *const Core.Handles, frame_index: usize) !?*Image {
    const index = frame_index % max_frames_in_flight;
    if (self.tickets[index]) |ticket| return self.attachment(ticket.image_index);

    if (self.dirty) {
        try self.recreateIfDrained(core_handles);
        return null;
    }

    const result = core_handles.device.acquireNextImageKHR(
        self.swapchain,
        std.math.maxInt(u64),
        self.semaphores.image_available[index],
        .null_handle,
    ) catch |err| switch (err) {
        error.OutOfDateKHR => {
            self.dirty = true;
            return null;
        },
        else => return err,
    };

    switch (result.result) {
        .success => {},
        .suboptimal_khr => self.dirty = true,
        else => {
            self.dirty = true;
            return null;
        },
    }
    self.tickets[index] = .{
        .image_index = result.image_index,
    };

    return attachment(self, result.image_index);
}

pub fn activeAttachment(self: *Swapchain, frame_index: usize) ?*Image {
    const index = frame_index % max_frames_in_flight;
    const ticket = self.tickets[index] orelse return null;
    return self.attachment(ticket.image_index);
}

fn recreateIfDrained(self: *Swapchain, core_handles: *const Core.Handles) !void {
    if (!self.dirty) return;

    if (!(try self.isEmpty(core_handles))) return;

    try self.reinit(core_handles, self.size);
    self.dirty = false;
}

pub fn addSync(self: *Swapchain, core_handles: *const Core.Handles, builder: *Queue.SubmissionBuilder, frame_index: usize) !void {
    const index = frame_index % max_frames_in_flight;
    if (self.tickets[index] == null) return;

    const tracker = &self.submission_trackers[index];
    if (!(try tracker.retireIfComplete(core_handles.device))) return error.SwapchainFrameStillSubmitted;
    try tracker.beginRecording();
    errdefer tracker.cancel();

    try builder.addBinaryWait(.{
        .semaphore = self.semaphores.image_available[index],
        .stage = .{ .color_attachment_output_bit = true },
    });
    try builder.addBinarySignal(self.semaphores.render_finished[index]);
    try builder.trackSubmission(tracker);
}

pub fn present(self: *Swapchain, core_handles: *const Core.Handles) !void {
    var presented = false;

    for (&self.tickets, 0..) |*maybe_ticket, index| {
        const ticket = maybe_ticket.* orelse continue;
        const tracker = &self.submission_trackers[index];
        if (tracker.state != .submitted) return error.SwapchainImageNotSubmitted;

        const present_info = vk.PresentInfoKHR{
            .wait_semaphore_count = 1,
            .p_wait_semaphores = @ptrCast(&self.semaphores.render_finished[index]),
            .swapchain_count = 1,
            .p_swapchains = @ptrCast(&self.swapchain),
            .p_image_indices = @ptrCast(&ticket.image_index),
        };

        const result = self.present_queue.handle.presentKHR(&present_info) catch |err| switch (err) {
            error.OutOfDateKHR => {
                self.dirty = true;
                maybe_ticket.* = null;
                try self.recreateIfDrained(core_handles);
                return;
            },
            else => {
                maybe_ticket.* = null;
                return err;
            },
        };

        switch (result) {
            .success => {},
            .suboptimal_khr => self.dirty = true,
            else => {
                self.dirty = true;
                log.err("failed to present swapchain image: {}", .{result});
                maybe_ticket.* = null;
                try self.recreateIfDrained(core_handles);
                return error.PresentFailed;
            },
        }

        maybe_ticket.* = null;
        presented = true;
    }

    if (presented and self.dirty) try self.recreateIfDrained(core_handles);
    if (!presented and self.dirty) try self.recreateIfDrained(core_handles);
}

pub fn resize(self: *Swapchain, new_size: math.Size2Du) void {
    self.dirty = true;
    self.size = new_size;
}

fn attachment(self: *Swapchain, image_index: u32) *Image {
    assert(image_index < self.image_count, "Invalid image index: {}, swapchain only has {} images", .{ image_index, self.image_count });
    return &self.attachments[image_index];
}

fn destroySwapchainResources(self: *const Swapchain, core_handles: *const Core.Handles) void {
    core_handles.device.destroySwapchainKHR(self.swapchain, core_handles.vk_allocator);
    for (self.attachments[0..self.image_count]) |att| {
        core_handles.device.destroyImageView(att.view, core_handles.vk_allocator);
    }
}

fn isEmpty(self: *Swapchain, core_handles: *const Core.Handles) !bool {
    for (&self.tickets) |maybe_ticket| {
        if (maybe_ticket != null) return false;
    }

    for (&self.submission_trackers) |*tracker| {
        if (!(try tracker.retireIfComplete(core_handles.device))) return false;
    }

    return true;
}

const PresentTicket = struct {
    image_index: u32,
};

const SupportInfo = struct {
    capabilities: vk.SurfaceCapabilitiesKHR,
    formats: []const vk.SurfaceFormatKHR,
    present_modes: []const vk.PresentModeKHR,

    fn query(allocator: std.mem.Allocator, instance: vk.InstanceProxy, physical_device: vk.PhysicalDevice, surface: vk.SurfaceKHR) !SupportInfo {
        const capabilities = try instance.getPhysicalDeviceSurfaceCapabilitiesKHR(physical_device, surface);
        const formats = try instance.getPhysicalDeviceSurfaceFormatsAllocKHR(physical_device, surface, allocator);
        const present_modes = try instance.getPhysicalDeviceSurfacePresentModesAllocKHR(physical_device, surface, allocator);

        return .{
            .capabilities = capabilities,
            .formats = formats,
            .present_modes = present_modes,
        };
    }

    fn selectSurfaceFormat(self: SupportInfo, preferred_formats: []const vk.SurfaceFormatKHR) vk.SurfaceFormatKHR {
        for (preferred_formats) |pref_format| {
            for (self.formats) |avail_format| {
                if (avail_format.format == pref_format.format and avail_format.color_space == pref_format.color_space) {
                    return avail_format;
                }
            }
        }
        return self.formats[0];
    }

    fn selectPresentMode(self: SupportInfo) vk.PresentModeKHR {
        for (self.present_modes) |available_mode| {
            if (available_mode == .mailbox_khr) {
                return .mailbox_khr;
            }
        }
        return .fifo_khr;
    }

    fn release(self: SupportInfo, allocator: std.mem.Allocator) void {
        allocator.free(self.formats);
        allocator.free(self.present_modes);
    }
};

fn create(
    core_handles: *const Core.Handles,
    surface: vk.SurfaceKHR,
    desired_size: math.Size2Du,
    old_swapchain: ?Swapchain,
) !Swapchain {
    var alloc_buffer: [4096]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&alloc_buffer);
    const support_info: SupportInfo = try .query(fba.allocator(), core_handles.instance, core_handles.physical_device, surface);
    const present_queue = core_handles.present_queue orelse return error.MissingPresentQueue;

    var sharing_mode: vk.SharingMode = .exclusive;
    var queue_family_indices: [2]u32 = .{ present_queue.family_index, 0 };
    var queue_family_count: u32 = 1;

    if (core_handles.graphics_queue.family_index != present_queue.family_index) {
        sharing_mode = .concurrent;
        queue_family_indices[1] = core_handles.graphics_queue.family_index;
        queue_family_count = 2;
    }

    const preferred_formats = [_]vk.SurfaceFormatKHR{
        .{ .format = vk_format.toVulkanColor(.b8g8r8a8_srgb), .color_space = .srgb_nonlinear_khr },
        .{ .format = vk_format.toVulkanColor(.r8g8b8a8_srgb), .color_space = .srgb_nonlinear_khr },
    };

    // const preferred_present_modes = [_]vk.PresentModeKHR{
    //     .mailbox_khr,
    //     .immediate_khr,
    // };
    const surface_format = support_info.selectSurfaceFormat(&preferred_formats);
    const present_mode = support_info.selectPresentMode();

    var image_count = support_info.capabilities.min_image_count + 1;
    if (support_info.capabilities.max_image_count != 0 and
        image_count > support_info.capabilities.max_image_count)
    {
        image_count = @min(support_info.capabilities.max_image_count, max_frames_in_flight);
    }
    image_count = @min(image_count, max_frames_in_flight);

    const extent =
        if (support_info.capabilities.current_extent.width != std.math.maxInt(u32))
            support_info.capabilities.current_extent
        else
            vk.Extent2D{
                .width = std.math.clamp(
                    desired_size.width,
                    support_info.capabilities.min_image_extent.width,
                    support_info.capabilities.max_image_extent.width,
                ),
                .height = std.math.clamp(
                    desired_size.height,
                    support_info.capabilities.min_image_extent.height,
                    support_info.capabilities.max_image_extent.height,
                ),
            };

    const create_info = vk.SwapchainCreateInfoKHR{
        .surface = surface,
        .min_image_count = image_count,
        .image_format = surface_format.format,
        .image_color_space = surface_format.color_space,
        .image_extent = extent,
        .image_array_layers = 1,
        .image_usage = .{ .color_attachment_bit = true },
        .image_sharing_mode = sharing_mode,
        .queue_family_index_count = queue_family_count,
        .p_queue_family_indices = &queue_family_indices,
        .pre_transform = support_info.capabilities.current_transform,
        .composite_alpha = .{ .opaque_bit_khr = true },
        .present_mode = present_mode,
        .clipped = .true,
        .old_swapchain = if (old_swapchain) |sc| sc.swapchain else .null_handle,
    };

    const swapchain = try core_handles.device.createSwapchainKHR(&create_info, core_handles.vk_allocator);

    var images: [max_frames_in_flight]vk.Image = undefined;
    const result = try core_handles.device.getSwapchainImagesKHR(swapchain, &image_count, &images);
    assert(result == .success, "failed to acquire swapchain image: {s}\n", .{@tagName(result)});

    var attachments: [max_frames_in_flight]Image = undefined;
    for (images[0..image_count], 0..) |image, i| {
        const view_create_info: vk.ImageViewCreateInfo = .{
            .image = image,
            .view_type = .@"2d",
            .format = surface_format.format,
            .components = .{
                .r = .identity,
                .g = .identity,
                .b = .identity,
                .a = .identity,
            },
            .subresource_range = .{
                .aspect_mask = .{ .color_bit = true },
                .base_mip_level = 0,
                .level_count = 1,
                .base_array_layer = 0,
                .layer_count = 1,
            },
        };
        attachments[i] = .{
            .handle = image,
            .view = try core_handles.device.createImageView(&view_create_info, core_handles.vk_allocator),
            .format = surface_format.format,
            .size = .{ .width = extent.width, .height = extent.height },
            .last_usage = .undefined,
        };
    }

    const semaphores = if (old_swapchain) |old_sc| old_sc.semaphores else try Semaphores.init(core_handles.device, core_handles.vk_allocator);
    const size: math.Size2Du = .{
        .width = extent.width,
        .height = extent.height,
    };

    log.info("created swapchain", .{});
    return .{
        .present_mode = present_mode,
        .swapchain = swapchain,
        .semaphores = semaphores,
        .present_queue = present_queue,
        .surface = surface,
        .attachments = attachments,
        .image_count = image_count,
        .format = surface_format.format,
        .size = size,
    };
}

const Semaphores = struct {
    image_available: [max_frames_in_flight]vk.Semaphore,
    render_finished: [max_frames_in_flight]vk.Semaphore,

    fn init(device: Device, vk_allocator: ?*const vk.AllocationCallbacks) !Semaphores {
        const create_info: vk.SemaphoreCreateInfo = .{};

        var image_available: [max_frames_in_flight]vk.Semaphore = undefined;
        var render_finished: [max_frames_in_flight]vk.Semaphore = undefined;
        for (0..max_frames_in_flight) |i| {
            image_available[i] = try device.createSemaphore(&create_info, vk_allocator);
            render_finished[i] = try device.createSemaphore(&create_info, vk_allocator);
        }

        return .{
            .image_available = image_available,
            .render_finished = render_finished,
        };
    }

    fn deinit(self: Semaphores, device: Device, vk_allocator: ?*const vk.AllocationCallbacks) void {
        for (&self.image_available, &self.render_finished) |image_available, render_finished| {
            device.destroySemaphore(image_available, vk_allocator);
            device.destroySemaphore(render_finished, vk_allocator);
        }
    }
};
