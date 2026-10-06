const engine = @import("egg-9");
const Application = @import("Application.zig");

pub const app_desc = engine.application.Desc{
    .application = Application,
    .config = Application.config,
};
