const std = @import("std");
const math = @import("math");
const glfw = @import("glfw");
const engine = @import("engine");
const Gfx = engine.Graphics;
const ws = @import("window_system_api");
const vk_api = @import("vulkan_api");

const SurfaceProvider = Gfx.wsi.SurfaceProvider;
const SurfaceHandle = Gfx.wsi.SurfaceHandle;

pub const vk = struct {
    pub const Instance = vk_api.wsi.Instance;
    pub const PhysicalDevice = vk_api.wsi.PhysicalDevice;
    pub const Surface = vk_api.wsi.Surface;

    pub const SurfaceProvider = vk_api.wsi.SurfaceProvider;
    pub const WsiSupport = vk_api.wsi.Support;
};

const log = std.log.scoped(.glfw_graphics_integration);

pub fn vulkanWsiSupport() vk.WsiSupport {
    var void_ctx: void = {};
    return .{
        .ctx = &void_ctx,
        .vtab = &.{
            .get_required_instance_extensions = &getRequiredInstanceExtensions,
            .get_physical_device_presentation_support = &getPhysicalDevicePresentationSupport,
        },
    };
}

pub fn vulkanSurfaceProvider(window: *glfw.Window) vk.SurfaceProvider {
    return .{
        .ctx = window,
        .vtab = &.{
            .create_surface = &createVulkanSurface,
            .get_size = &getSize,
        },
    };
}

fn createVulkanSurface(ctx: *anyopaque, instance: vk.Instance) anyerror!vk.Surface {
    const window: *glfw.Window = @ptrCast(ctx);
    var surface: vk.Surface = undefined;
    try glfw.createWindowSurface(instance, window, null, &surface);
    return surface;
}

fn getSize(ctx: *anyopaque) math.Size2Du {
    const window: *glfw.Window = @ptrCast(ctx);
    const size = window.getFramebufferSize();
    return .{
        .width = @intCast(size[0]),
        .height = @intCast(size[1]),
    };
}
fn getPhysicalDevicePresentationSupport(_: *anyopaque, instnace: vk.Instance, physical_device: vk.PhysicalDevice, family_index: u32) bool {
    return glfw.getPhysicalDevicePresentationSupport(instnace, physical_device, family_index) catch false;
}

fn getRequiredInstanceExtensions(_: *anyopaque) []const [*:0]const u8 {
    return glfw.getRequiredInstanceExtensions() catch &.{};
}
