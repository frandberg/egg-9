//! Light: the components that light a scene and say how its light reaches the screen. An app sets
//! `Renderer2D.environment` from a scene's `Environment` and hands each `Light`'s `placeAt` to
//! `Renderer2D.drawLight` each frame.

/// The environment component: ambient light, exposure, the tonemap, bloom.
pub const Environment = @import("Environment.zig");
/// The light component: a light at its entity, of a kind — a point light so far.
pub const Light = @import("Light.zig");
/// Lights kept and drawn, each reached by a handle. See `LightSet.zig`.
pub const LightSet = @import("LightSet.zig");

test {
    _ = @import("Environment.zig");
    _ = @import("Light.zig");
    _ = @import("LightSet.zig");
}
