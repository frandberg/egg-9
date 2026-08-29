const vk = @import("vulkan");
const math = @import("math");

pub const Instance = vk.Instance;
pub const Surface = vk.SurfaceKHR;
pub const PhysicalDevice = vk.PhysicalDevice;

pub const Loader = vk.PfnGetInstanceProcAddr;

pub const SurfaceProvider = struct {
    ctx: *anyopaque,
    vtab: *const VTab,

    pub fn createSurface(self: SurfaceProvider, instance: Instance) !Surface {
        return self.vtab.create_surface(self.ctx, instance);
    }

    pub fn size(self: SurfaceProvider) math.Size2Du {
        return self.vtab.get_size(self.ctx);
    }

    pub const VTab = struct {
        create_surface: *const fn (ctx: *anyopaque, instance: Instance) anyerror!Surface,
        get_size: *const fn (ctx: *anyopaque) math.Size2Du,
    };
};

pub const Support = struct {
    ctx: *anyopaque,
    vtab: *const VTab,

    pub fn getRequiredInstanceExtensions(self: Support) []const [*:0]const u8 {
        return self.vtab.get_required_instance_extensions(self.ctx);
    }
    pub fn checkPhysicalDeviceSurfaceSupport(self: Support, instance: Instance, physical_device: PhysicalDevice, queue_family_index: u32) bool {
        return self.vtab.get_physical_device_presentation_support(self.ctx, instance, physical_device, queue_family_index);
    }

    pub const none = Support{
        .ctx = &{},
        .vtab = &.{
            .get_required_instance_extensions = &getRequiredInstanceExtensionsStub,
            .get_physical_device_presentation_support = &getPhysicalDevicePresentationSupport,
        },
    };

    pub const VTab = struct {
        get_required_instance_extensions: *const fn (ctx: *anyopaque) []const [*:0]const u8,
        get_physical_device_presentation_support: *const fn (ctx: *anyopaque, instance: Instance, physical_device: PhysicalDevice, queue_family_index: u32) bool,
    };

    fn getRequiredInstanceExtensionsStub(_: *anyopaque) []const [*:0]const u8 {
        return &.{};
    }

    fn getPhysicalDevicePresentationSupport(_: *anyopaque, _: Instance, _: PhysicalDevice, _: u32) bool {
        return false;
    }
};
