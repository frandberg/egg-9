const engine = @import("engine");
const Gfx = engine.Graphics;
pub const Context = @import("Context/Context.zig");
pub const wsi = @import("Context/window_system_integration.zig");

pub const api_id = Gfx.ApiId.generate(.vulkan, @typeName(@This()));
