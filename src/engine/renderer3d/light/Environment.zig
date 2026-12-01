//! A 3D scene's environment: the light everything gets before any light adds to it, and how its light
//! reaches a display — bloom, exposure and the tonemap. One per scene, in its settings; set on a renderer group
//! (`Renderer3D.setEnvironment`), as a world does from its scene.

const math = @import("math");
const display = @import("../../render_parts/display.zig");

/// The light every surface gets from all around, linear, before any light adds to it: a surface's
/// colour times this, darkened by its occlusion. A dim grey, so a scene with no lights is seen.
ambient: math.Color = .{ .r = 0.2, .g = 0.2, .b = 0.2, .a = 1 },
/// What the scene's colour is multiplied by before the tonemap: brighter above 1, darker below.
exposure: f32 = 1,
/// How its light becomes a display's, 0 to 1 (`render_parts.Tonemap`).
tonemap: display.Tonemap = .none,
/// Bright light spilling into its surroundings, before exposure and the tonemap. `null` is none.
bloom: ?display.Bloom = null,
