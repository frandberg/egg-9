//! How a 3D scene is lit: the `Light` component and the `Environment`.

pub const Light = @import("Light.zig");
pub const Environment = @import("Environment.zig");

test {
    _ = @import("Light.zig");
    _ = @import("LightSet.zig");
    _ = @import("Environment.zig");
}
