const engine = @import("egg-9");
const Application = @import("Application.zig");

pub const app_desc = engine.Application.Desc{
    .application = Application,
    .capabilities = Application.capabilities,
};
