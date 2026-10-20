//! Light: the components that light a scene and say how its light reaches the screen, and the passes
//! that draw it.
//!
//! **The renderer's, under it** (root `CLAUDE.md`, Structure), as sprites and text are: lighting is
//! something the renderer does to what it draws.

/// The environment component: ambient light, exposure, the tonemap, bloom.
pub const Environment = @import("Environment.zig");
/// The light component: a point light at its entity.
pub const Light = @import("Light.zig");

test {
    _ = @import("Environment.zig");
    _ = @import("Light.zig");
    _ = @import("LightPass.zig");
    _ = @import("BloomPass.zig");
}
