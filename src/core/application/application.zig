const interface = @import("interface.zig");

pub const reflect = @import("reflect.zig");

pub const Application = interface.Application;
pub const PlatformCapabilities = interface.PlatformCapabilities;
pub const RuntimeContext = interface.RuntimeContext;
pub const RuntimeControls = interface.RuntimeControls;

pub const Desc = struct {
    application: type,
    capabilities: PlatformCapabilities,
};
