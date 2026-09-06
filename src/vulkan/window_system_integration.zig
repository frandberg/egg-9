const vk = @import("vulkan");
const math = @import("math");
const glfw = @import("glfw");

pub const GlfwWindow = glfw.Window;

pub const Loader = vk.PfnGetInstanceProcAddr;

pub const Api = enum {
    none,
    glfw,
};

pub fn init(comptime api: Api, loader: Loader) void {
    switch (api) {
        .none => {},
        .glfw => glfw.initVulkanLoader(loader),
    }
}

pub fn requiredInstanceExtensions(comptime api: Api) []const [*:0]const u8 {
    return switch (api) {
        .none => &.{},
        .glfw => glfw.getRequiredInstanceExtensions() catch @panic("Failed to get required instance extensions from GLFW"),
    };
}

pub fn checkPhysicalDevicePresentationSupport(comptime api: Api, instance: vk.Instance, physical_device: vk.PhysicalDevice, queue_family_index: u32) bool {
    return switch (api) {
        .none => false,
        .glfw => glfw.getPhysicalDevicePresentationSupport(instance, physical_device, queue_family_index) catch false,
    };
}

pub fn createSurfaceForGlfwWindow(window: *glfw.Window, instance: vk.Instance) !vk.SurfaceKHR {
    var surface: vk.SurfaceKHR = undefined;
    try glfw.createWindowSurface(instance, window, null, &surface);
    return surface;
}

pub fn framebufferSizeForGlfwWindow(window: *glfw.Window) math.Size2Du {
    const size = window.getFramebufferSize();
    return .{
        .width = @intCast(@max(size[0], 0)),
        .height = @intCast(@max(size[1], 0)),
    };
}
