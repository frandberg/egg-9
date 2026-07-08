const std = @import("std");
const math = @import("math");
const glfw = @import("glfw");
const engine = @import("engine");
const Gfx = engine.Graphics;
const ws = @import("window_system_api");
const vk_api = @import("vulkan_api");

const SurfaceProvider = Gfx.wsi.SurfaceProvider;
const SurfaceHandle = Gfx.wsi.SurfaceHandle;

const vk = struct {
    const Instance = vk_api.wsi.Instance;
    const PhysicalDevice = vk_api.wsi.PhysicalDevice;
    const Surface = vk_api.wsi.Surface;

    const Context = vk_api.Context;
    const SurfaceProvider = vk_api.wsi.SurfaceProvider;
    const WsiSupport = vk_api.wsi.Support;

    const api_id = vk_api.Context.vulkan_api_id;
};

const log = std.log.scoped(.glfw_graphics_integration);
const noop_ctx: u8 = 0;

pub fn windowSurfaceProvider(window: *glfw.Window) SurfaceProvider {
    return .{
        .ctx = window,
        .vtab = &.{
            .create_surface = &createSurface,
        },
    };
}

pub fn vulkanWsiSupport() vk.WsiSupport {
    return .{
        .ctx = @constCast(&noop_ctx),
        .vtab = &.{
            .get_required_instance_extensions = &getRequiredInstanceExtensions,
            .get_physical_device_presentation_support = &getPhysicalDevicePresentationSupport,
        },
    };
}

fn createSurface(ctx: *anyopaque, gfx_ctx: Gfx.Context, handle: SurfaceHandle) anyerror!void {
    const window: *glfw.Window = @ptrCast(ctx);
    const gfx_api_id = gfx_ctx.api();
    if (gfx_api_id.eql(vk.api_id)) {
        const vk_ctx: *vk.Context = @ptrCast(@alignCast(gfx_ctx.ctx));
        try vk_ctx.createSurface(vulkanSurfaceProvider(window), handle);
    }
}

fn createVulkanSurface(ctx: *anyopaque, instance: vk.Instance) anyerror!vk.Surface {
    const window: *glfw.Window = @ptrCast(ctx);
    var surface: vk_api.wsi.Surface = undefined;
    try glfw.createWindowSurface(instance, window, null, &surface);
    return surface;
}

fn vulkanSurfaceProvider(window: *glfw.Window) vk.SurfaceProvider {
    return .{
        .ctx = window,
        .vtab = &.{
            .create_surface = &createVulkanSurface,
            .get_size = &getSize,
        },
    };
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
