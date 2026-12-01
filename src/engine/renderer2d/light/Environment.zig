//! A scene's environment: how it is lit and how its light reaches the screen — the ambient level,
//! exposure, the tonemap and bloom. One per scene, in its settings (`scene2d.Settings.environment`), so
//! whatever shows the scene lights it alike; it is set on a renderer group
//! (`Renderer2D.setEnvironment`), as a world does from its scene.
//!
//! **Everything off by default, and off is exact.** No ambient means unlit — no light pass, lights
//! ignored; exposure 1 and `.none` leave the scene's colour as it was. A scene with no environment
//! draws exactly as this default does.

const math = @import("math");
const display = @import("../../render_parts/display.zig");

/// The light everything gets before any light adds to it, linear. `null` is unlit: no light pass, the
/// scene's colour as drawn.
ambient: ?math.Color = null,
/// What the scene's colour is multiplied by before the tonemap: brighter above 1, darker below.
exposure: f32 = 1,
/// How its light becomes a display's, 0 to 1 (`render_parts.Tonemap`).
tonemap: display.Tonemap = .none,
/// Bright light spilling into its surroundings, before the tonemap. `null` is none.
bloom: ?display.Bloom = null,
