//! What presenting through a window system needs from it: the instance extensions its surfaces
//! require, and whether a queue family of a device can present to them.
//!
//! **Handed in, not looked up.** This module names no window system: the integration that pairs one
//! with this backend (`vulkan_glfw_integration`) fills this in, and creates surfaces from its own
//! windows for `Backend.adoptSurface`. `null` where it is taken means headless — no surface
//! extensions, no present queue.

const vk = @import("vulkan");

instance_extensions: []const [*:0]const u8,
supportsPresentation: *const fn (instance: vk.Instance, physical_device: vk.PhysicalDevice, queue_family: u32) bool,
