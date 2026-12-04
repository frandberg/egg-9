//! What presenting Vulkan through GLFW takes: the loader handed to GLFW, what the backend needs to
//! present (`vulkan.Wsi`), and surfaces from GLFW's windows.

const vk = @import("vulkan");
const glfw = @import("glfw");
const vulkan = @import("vulkan_api");

/// What `wsi` and `createSurface` fail with: GLFW's own errors.
pub const Error = glfw.Error;

/// Hand GLFW the `vkGetInstanceProcAddr` of the Vulkan library the runtime opened.
///
/// **Before `glfw.init`.** GLFW reads this as an init hint: set afterwards it is ignored, and GLFW
/// opens `libvulkan` itself — which a macOS dist bundle, carrying only MoltenVK, does not have.
pub fn initLoader(get_instance_proc_addr: vk.PfnGetInstanceProcAddr) void {
    glfw.initVulkanLoader(get_instance_proc_addr);
}

/// What the Vulkan backend needs from GLFW to present: its surfaces' instance extensions, and a
/// presentation-support query. After `glfw.init`, which the extensions query needs.
pub fn wsi() Error!vulkan.Wsi {
    return .{
        .instance_extensions = try glfw.getRequiredInstanceExtensions(),
        .supportsPresentation = &supportsPresentation,
    };
}

fn supportsPresentation(instance: vk.Instance, physical_device: vk.PhysicalDevice, queue_family: u32) bool {
    return glfw.getPhysicalDevicePresentationSupport(instance, physical_device, queue_family) catch false;
}

/// A surface for `window`, against `instance`, for `Backend.adoptSurface` to take over.
pub fn createSurface(window: *glfw.Window, instance: vk.Instance) Error!vk.SurfaceKHR {
    var surface: vk.SurfaceKHR = undefined;
    try glfw.createWindowSurface(instance, window, null, &surface);
    return surface;
}
