const config = @import("config");
const interface = @import("interface.zig");

pub const reflect = @import("reflect.zig");

pub const Application = interface.Application;
pub const Config = config.Config;
pub const GraphicsApi = config.GraphicsApi;
pub const WindowSystemApi = config.WindowSystemApi;
pub const RuntimeContext = interface.RuntimeContext;
pub const RuntimeControls = interface.RuntimeControls;

pub const Desc = struct {
    application: type,
    config: Config,
};
