//! Vulkan presenting through GLFW: the one place the two concrete backends meet.
//!
//! Neither `vulkan_api` nor `glfw_api` imports the other. The Vulkan backend takes what presenting
//! needs as a `vulkan.Wsi` and adopts surfaces it is handed; this module builds both from GLFW, and
//! the runtime, which holds one of each backend, calls it. See `CLAUDE.md` beside this file.

const vk = @import("vulkan");
const glfw = @import("glfw");
const vulkan = @import("vulkan_api");

/// Hand GLFW the `vkGetInstanceProcAddr` of the Vulkan library the runtime opened.
///
/// **Before `glfw.init`.** GLFW reads this as an init hint: set afterwards it is ignored, and GLFW
/// opens `libvulkan` itself — which a macOS dist bundle, carrying only MoltenVK, does not have.
pub fn initLoader(get_instance_proc_addr: vk.PfnGetInstanceProcAddr) void {
    glfw.initVulkanLoader(get_instance_proc_addr);
}

/// What the Vulkan backend needs from GLFW to present: its surfaces' instance extensions, and a
/// presentation-support query. After `glfw.init`, which the extensions query needs.
pub fn wsi() !vulkan.Wsi {
    return .{
        .instance_extensions = try glfw.getRequiredInstanceExtensions(),
        .presentationSupport = &presentationSupport,
    };
}

fn presentationSupport(instance: vk.Instance, physical_device: vk.PhysicalDevice, queue_family: u32) bool {
    return glfw.getPhysicalDevicePresentationSupport(instance, physical_device, queue_family) catch false;
}

/// A surface for `window`, against `instance`, for `Backend.adoptSurface` to take over.
pub fn createSurface(window: *glfw.Window, instance: vk.Instance) !vk.SurfaceKHR {
    var surface: vk.SurfaceKHR = undefined;
    try glfw.createWindowSurface(instance, window, null, &surface);
    return surface;
}
