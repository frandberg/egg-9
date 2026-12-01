//! How a renderer's scene-referred light — any brightness — reaches a display: the tonemap that brings
//! it to 0..1, and bloom spilling the brightest into its surroundings. What every renderer's
//! environment says of it, in the same terms (`color.glsl` numbers the tonemaps alike).

/// How scene-referred colour — any brightness — becomes display-referred, 0 to 1.
pub const Tonemap = enum(u8) {
    /// Clipped at 1: exactly the scene's colour where it is in range.
    none = 0,
    /// `x / (1 + x)` per channel: nothing clips, everything is compressed, and mid-tones darken.
    reinhard = 1,
    /// Narkowicz's fit of the ACES filmic curve: a toe, a shoulder, and more contrast than Reinhard.
    aces = 2,
};

/// Bright light spilling into its surroundings, before the tonemap.
pub const Bloom = struct {
    /// How bright light must be to bloom, in the scene's units: 1 is a white lit at full strength.
    threshold: f32 = 1,
    /// How much of the bloom is added back.
    intensity: f32 = 0.5,
};
