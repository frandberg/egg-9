const graphics = @import("graphics");
pub const Context = @import("Context/Context.zig");
pub const wsi = @import("Context/window_system_integration.zig");

pub const api_id = graphics.ApiId.generate(.vulkan, @typeName(@This()));
