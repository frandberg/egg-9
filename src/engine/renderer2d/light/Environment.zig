//! A scene's environment: how it is lit and how its light reaches the screen — the ambient level,
//! exposure, the tonemap and bloom. One per scene, in its settings (`scene2d.Settings.environment`), so
//! whatever shows the scene lights it alike; it is set on a renderer group
//! (`Renderer2D.setEnvironment`), as a world does from its scene.
//!
//! **Everything off by default, and off is exact.** No ambient means unlit — no light pass, lights
//! ignored; exposure 1 and `.none` leave the scene's colour as it was. A scene with no environment
//! draws exactly as this default does.

const math = @import("math");

/// The light everything gets before any light adds to it, linear. `null` is unlit: no light pass, the
/// scene's colour as drawn.
ambient: ?math.Color = null,
/// What the scene's colour is multiplied by before the tonemap: brighter above 1, darker below.
exposure: f32 = 1,
tonemap: Tonemap = .none,
/// Bright light spilling into its surroundings, before the tonemap. `null` is none.
bloom: ?Bloom = null,

/// How scene-referred colour — any brightness — becomes display-referred, 0 to 1.
pub const Tonemap = enum(u8) {
    /// Clipped at 1: exactly the scene's colour where it is in range.
    none = 0,
    /// `x / (1 + x)` per channel: nothing clips, everything is compressed, and mid-tones darken.
    reinhard = 1,
    /// Narkowicz's fit of the ACES filmic curve: a toe, a shoulder, and more contrast than Reinhard.
    aces = 2,
};

pub const Bloom = struct {
    /// How bright light must be to bloom, in the scene's units: 1 is a white lit at full strength.
    threshold: f32 = 1,
    /// How much of the bloom is added back.
    intensity: f32 = 0.5,
};
