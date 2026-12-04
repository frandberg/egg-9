const std = @import("std");
const vk = @import("vulkan");
const math = @import("math");
const utils = @import("utils");

const device = @import("../device/device.zig");

const Queue = @import("../device/Queue.zig");
const vk_format = @import("format.zig");

const Image = @import("Image.zig");

/// How many swapchain images the engine can hold. Independent of frame pacing: the real count is
/// chosen by the driver from the surface's capabilities, so unlike `max_frames_in_flight` this one
/// genuinely is a ceiling with live-count bookkeeping behind it.
const max_swapchain_images = 8;

const Device = vk.DeviceProxy;
const log = std.log.scoped(.vulkan);
const assert = utils.assert;

/// A surface's swapchain, its images, and the sync objects pacing presentation.
///
/// Generic over `frames` (`VulkanConfig.max_frames_in_flight`) because the *pacing* arrays are one
/// entry per frame slot. `max_swapchain_images` is a different thing and a ceiling on purpose: the
/// driver chooses the image count, so `attachments` and `Semaphores.render_finished` are per *image*
/// with a live `image_count` behind them.
/// What making or remaking a swapchain fails with: asking the surface what it supports, Vulkan's
/// swapchain, images, views and semaphores, out of memory, and a surface wanting more images than a
/// swapchain keeps.
pub const InitError = std.mem.Allocator.Error || vk.InstanceWrapper.GetPhysicalDeviceSurfaceCapabilitiesKHRError || vk.InstanceWrapper.GetPhysicalDeviceSurfaceFormatsKHRError || vk.InstanceWrapper.GetPhysicalDeviceSurfacePresentModesKHRError || vk.DeviceWrapper.CreateSwapchainKHRError || vk.DeviceWrapper.GetSwapchainImagesKHRError || vk.DeviceWrapper.CreateImageViewError || vk.DeviceWrapper.CreateSemaphoreError || error{SwapchainImageCountTooLarge};

/// What acquiring an image fails with: waiting on its slot's last submission, Vulkan's acquire, and an
/// image the driver does not hand over.
pub const AcquireError = Queue.WaitError || vk.DeviceWrapper.AcquireNextImageKHRError || error{SwapchainImageUnavailable};

/// What presenting fails with: Vulkan's, and an image no frame was submitted to.
pub const PresentError = vk.DeviceWrapper.QueuePresentKHRError || error{SwapchainImageNotSubmitted};

pub fn Swapchain(comptime frames: u32) type {
    return struct {
        const Self = @This();

        swapchain: vk.SwapchainKHR,
        surface: vk.SurfaceKHR,

        format: vk.Format,
        size: math.Size2Du,

        attachments: [max_swapchain_images]Image,
        acquired_image: ?u32 = null,
        submission_tickets: [frames]?Queue.SubmissionTicket = @splat(null),
        frame_slot: usize = 0,

        image_count: u32,
        semaphores: Semaphores,

        dirty: bool = false,

        pub fn init(
            core_handles: *const device.Handles,
            surface: vk.SurfaceKHR,
            desired_size: math.Size2Du,
        ) InitError!Self {
            errdefer core_handles.instance.destroySurfaceKHR(surface, null);

            return .create(core_handles, surface, desired_size, null);
        }

        pub fn deinit(self: *const Self, core_handles: *const device.Handles) void {
            log.info("destroying swapchain", .{});

            self.destroySwapchainResources(core_handles);
            self.semaphores.deinit(core_handles.device, core_handles.vk_allocator);
            core_handles.instance.destroySurfaceKHR(self.surface, null);
        }

        pub fn reinit(
            self: *Self,
            core_handles: *const device.Handles,
        ) InitError!void {
            const old_swapchain = self.*;
            self.* = try .create(core_handles, self.surface, self.size, old_swapchain);
            (&old_swapchain).destroySwapchainResources(core_handles);
        }

        pub fn findAttachment(self: *Self, core_handles: *const device.Handles) AcquireError!?*Image {
            if (self.dirty) {
                return null;
            }

            if (self.acquired_image) |image_index| {
                return self.attachment(image_index);
            }

            if (self.submission_tickets[self.frame_slot]) |ticket| {
                try ticket.wait(core_handles.device, std.math.maxInt(u64));
                self.submission_tickets[self.frame_slot] = null;
            }
            const result = core_handles.device.acquireNextImageKHR(
                self.swapchain,
                std.math.maxInt(u64),
                self.semaphores.image_available[self.frame_slot],
                .null_handle,
            ) catch |err| switch (err) {
                // The resize signal, and expected: this frame skips the surface. Anything else — a
                // lost device or surface — is returned, never mistaken for a skipped frame.
                error.OutOfDateKHR => {
                    self.dirty = true;
                    return null;
                },
                else => return err,
            };

            switch (result.result) {
                .success => {},
                .suboptimal_khr => self.dirty = true,
                // `timeout` and `not_ready`, which an unbounded wait cannot produce.
                else => return error.SwapchainImageUnavailable,
            }
            self.acquired_image = result.image_index;

            return self.attachment(result.image_index);
        }

        pub fn hasAcquiredImage(self: *Self) bool {
            return self.acquired_image != null;
        }

        /// Contribute this swapchain's presentation sync to the frame's submission: wait until its image is
        /// available, and signal when rendering to it has finished.
        pub fn collectSync(
            self: *Self,
            allocator: std.mem.Allocator,
            waits: *std.ArrayList(Queue.BinaryWait),
            signals: *std.ArrayList(vk.Semaphore),
        ) std.mem.Allocator.Error!void {
            // No wait on this slot's previous submission here: an image is only acquired after
            // `findAttachment` has already waited for it and cleared the slot this same frame.
            const image_index = self.acquired_image orelse return;

            try waits.append(allocator, .{
                .semaphore = self.semaphores.image_available[self.frame_slot],
                .stage = .{ .color_attachment_output = true },
            });
            try signals.append(allocator, self.semaphores.render_finished[image_index]);
        }

        /// Record the ticket of the submission that rendered into this swapchain's acquired image.
        pub fn setSubmissionTicket(self: *Self, ticket: Queue.SubmissionTicket) void {
            if (self.acquired_image == null) return;
            self.submission_tickets[self.frame_slot] = ticket;
        }

        pub fn present(self: *Self, present_queue: Queue.Ref) PresentError!void {
            const image_index = self.acquired_image orelse return;

            if (self.submission_tickets[self.frame_slot] == null) return error.SwapchainImageNotSubmitted;

            const present_info = vk.PresentInfoKHR{
                .wait_semaphore_count = 1,
                .p_wait_semaphores = @ptrCast(&self.semaphores.render_finished[image_index]),
                .swapchain_count = 1,
                .p_swapchains = @ptrCast(&self.swapchain),
                .p_image_indices = @ptrCast(&image_index),
            };

            defer {
                self.acquired_image = null;
                self.frame_slot = (self.frame_slot + 1) % frames;
            }

            const result = present_queue.handle.presentKHR(&present_info) catch |err| switch (err) {
                // Not a failure: this is how the driver asks for the swapchain to be rebuilt, and it is the
                // ordinary path while a window is being resized. `dirty` already schedules that. Windows
                // reports it promptly here where MoltenVK tends to report `suboptimal_khr` below instead.
                error.OutOfDateKHR => {
                    self.dirty = true;
                    return;
                },
                // A lost device or surface: nothing presents again, so the caller hears of it.
                else => return err,
            };

            switch (result) {
                .success => {},
                .suboptimal_khr => self.dirty = true,
                else => unreachable, // The binding returns no other success code.
            }
        }

        pub fn resize(self: *Self, new_size: math.Size2Du) void {
            self.dirty = true;
            self.size = new_size;
        }

        fn attachment(self: *Self, image_index: u32) *Image {
            assert(image_index < self.image_count, "Invalid image index: {}, swapchain only has {} images", .{ image_index, self.image_count });
            return &self.attachments[image_index];
        }

        fn destroySwapchainResources(self: *const Self, core_handles: *const device.Handles) void {
            for (self.attachments[0..self.image_count]) |image| {
                core_handles.device.destroyImageView(image.view, core_handles.vk_allocator);
            }
            core_handles.device.destroySwapchainKHR(self.swapchain, core_handles.vk_allocator);
        }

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
        };

        fn create(
            core_handles: *const device.Handles,
            surface: vk.SurfaceKHR,
            desired_size: math.Size2Du,
            old_swapchain: ?Self,
        ) !Self {
            var alloc_buffer: [4096]u8 = undefined;
            var fba = std.heap.FixedBufferAllocator.init(&alloc_buffer);
            const support_info: SupportInfo = try .query(fba.allocator(), core_handles.instance, core_handles.physical_device, surface);
            // Only a presenting device has swapchains, and it always has a present queue.
            const present_queue = core_handles.present_queue.?;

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

            const surface_format = support_info.selectSurfaceFormat(&preferred_formats);
            const present_mode = support_info.selectPresentMode();

            // The swapchain's own policy, independent of frame pacing: mailbox needs a third image to
            // have something to replace, fifo does not.
            const max_image_count: u32 = if (present_mode == .mailbox_khr) 3 else 2;
            var image_count = support_info.capabilities.min_image_count + 1;

            if (support_info.capabilities.max_image_count != 0 and
                image_count > support_info.capabilities.max_image_count)
            {
                image_count = @min(support_info.capabilities.max_image_count, max_image_count);
            } else {
                image_count = @min(image_count, max_image_count);
            }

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
                .image_usage = .{ .color_attachment = true },
                .image_sharing_mode = sharing_mode,
                .queue_family_index_count = queue_family_count,
                .p_queue_family_indices = &queue_family_indices,
                .pre_transform = support_info.capabilities.current_transform,
                .composite_alpha = .{ .opaque_khr = true },
                .present_mode = present_mode,
                .clipped = .true,
                .old_swapchain = if (old_swapchain) |sc| sc.swapchain else .null_handle,
            };

            const swapchain = try core_handles.device.createSwapchainKHR(&create_info, core_handles.vk_allocator);
            errdefer core_handles.device.destroySwapchainKHR(swapchain, core_handles.vk_allocator);

            // `min_image_count` above is a *minimum*: the driver is free to create more. Ask for the real
            // count against the full buffer rather than against what we requested, or a driver that gives us
            // extra images returns `.incomplete` and we never see them.
            var images: [max_swapchain_images]vk.Image = undefined;
            var actual_image_count: u32 = max_swapchain_images;
            const result = try core_handles.device.getSwapchainImagesKHR(swapchain, &actual_image_count, &images);
            // `.incomplete` means the driver has more images than `max_swapchain_images` holds, so the
            // ones past the end would never get a view, a `render_finished` semaphore, or a layout
            // transition. An error, not an assert: ReleaseFast compiles an assert out and would leave
            // the truncated set in use.
            if (result != .success) return error.SwapchainImageCountTooLarge;

            var attachments: [max_swapchain_images]Image = undefined;
            var created_views: usize = 0;
            errdefer for (attachments[0..created_views]) |created| {
                core_handles.device.destroyImageView(created.view, core_handles.vk_allocator);
            };
            for (images[0..actual_image_count], 0..) |image, i| {
                attachments[i] = .{
                    .handle = image,
                    .view = try Image.createView(core_handles, image, surface_format.format, 1),
                    .format = surface_format.format,
                    .size = .{ .width = extent.width, .height = extent.height },
                    .last_usage = .undefined,
                };
                created_views += 1;
            }

            const semaphores = if (old_swapchain) |old_sc| old_sc.semaphores else try Semaphores.init(core_handles.device, core_handles.vk_allocator);
            const size: math.Size2Du = .{
                .width = extent.width,
                .height = extent.height,
            };

            log.info("created swapchain", .{});
            return .{
                .swapchain = swapchain,
                .semaphores = semaphores,
                .surface = surface,
                .attachments = attachments,
                .image_count = actual_image_count,
                .format = surface_format.format,
                .size = size,
            };
        }

        const Semaphores = struct {
            /// One per frame slot: signaled by `acquireNextImageKHR`, waited by that frame's submission.
            image_available: [frames]vk.Semaphore,
            /// One per swapchain *image*, not per frame slot: a `render_finished` semaphore must not be
            /// re-signaled while a present still waiting on it is pending, and presents are keyed by image
            /// index.
            render_finished: [max_swapchain_images]vk.Semaphore,

            /// Both arrays are filled to their ceiling rather than to the live counts. Semaphores are
            /// trivial objects, and a swapchain carries its semaphores across recreation (where the driver
            /// may hand back a different image count) — creating them all up front keeps every index valid
            /// for the swapchain's whole life. Growing the set mid-flight would risk replacing a semaphore
            /// a pending present still waits on, the hazard the carry-over exists to avoid.
            fn init(vk_device: Device, vk_allocator: ?*const vk.AllocationCallbacks) !Semaphores {
                const create_info: vk.SemaphoreCreateInfo = .{};

                var image_available: [frames]vk.Semaphore = undefined;
                var render_finished: [max_swapchain_images]vk.Semaphore = undefined;
                var available_created: usize = 0;
                var finished_created: usize = 0;
                errdefer {
                    for (image_available[0..available_created]) |semaphore| vk_device.destroySemaphore(semaphore, vk_allocator);
                    for (render_finished[0..finished_created]) |semaphore| vk_device.destroySemaphore(semaphore, vk_allocator);
                }
                for (&image_available) |*semaphore| {
                    semaphore.* = try vk_device.createSemaphore(&create_info, vk_allocator);
                    available_created += 1;
                }
                for (&render_finished) |*semaphore| {
                    semaphore.* = try vk_device.createSemaphore(&create_info, vk_allocator);
                    finished_created += 1;
                }

                return .{
                    .image_available = image_available,
                    .render_finished = render_finished,
                };
            }

            fn deinit(self: Semaphores, vk_device: Device, vk_allocator: ?*const vk.AllocationCallbacks) void {
                for (&self.image_available) |semaphore| {
                    vk_device.destroySemaphore(semaphore, vk_allocator);
                }
                for (&self.render_finished) |semaphore| {
                    vk_device.destroySemaphore(semaphore, vk_allocator);
                }
            }
        };
    };
}
