//! Light: the components that light a scene and say how its light reaches the screen. The passes that
//! draw it are the renderer's, beside its others (`LightPass`, `BloomPass`, `PostPass`).
//!
//! **The renderer's, under it** (root `CLAUDE.md`, Structure), as sprites and text are: lighting is
//! something the renderer does to what it draws.

/// The environment component: ambient light, exposure, the tonemap, bloom.
pub const Environment = @import("Environment.zig");
/// The light component: a light at its entity, of a kind — a point light so far.
pub const Light = @import("Light.zig");

test {
    _ = @import("Environment.zig");
    _ = @import("Light.zig");
}
