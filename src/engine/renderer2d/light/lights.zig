//! Light: the components that light a scene and say how its light reaches the screen. An app sets a
//! group's environment from a scene's `Environment` (`Renderer2D.setEnvironment`) and adds each
//! `Light` to the group (`Renderer2D.addLight`), or hands a light's `placeAt` to
//! `Renderer2D.drawLight` for one frame.

/// The environment component: ambient light, exposure, the tonemap, bloom.
pub const Environment = @import("Environment.zig");
/// The light component: a light at its entity, of a kind — a point light so far.
pub const Light = @import("Light.zig");

test {
    _ = @import("Environment.zig");
    _ = @import("Light.zig");
    _ = @import("LightSet.zig");
}
