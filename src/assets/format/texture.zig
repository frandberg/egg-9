const std = @import("std");

/// How an image's values are encoded: `srgb` for colour an artist painted, decoded to linear light
/// when sampled; `linear` for data and for colour already linear.
pub const ColorSpace = enum {
    srgb,
    linear,
};

/// How the art is sampled when it is drawn larger or smaller than its pixels: `nearest` keeps pixel
/// art's texels hard-edged squares, `linear` blends them.
pub const Filter = enum {
    linear,
    nearest,
};

/// What a texture's metadata is refused with.
pub const ValidateError = error{InvalidPixelsPerUnit};

/// A scale is positive and finite: a zero would size everything to nothing, a negative mirror it.
pub fn validatePixelsPerUnit(pixels_per_unit: f32) ValidateError!void {
    if (!(pixels_per_unit > 0) or !std.math.isFinite(pixels_per_unit)) return error.InvalidPixelsPerUnit;
}

/// What `registry.json` stores for a texture. Plain data: field names are the JSON keys and
/// `std.json` derives both directions, so a field added here is in `registry.json` with no
/// serialization code to update.
pub const MetaData = struct {
    color_space: ColorSpace = .linear,
    /// How many of the image's pixels make one world unit: the scale it is drawn at, decided with the
    /// art rather than restated by every program that draws it. 100 by default, as in Unity's import
    /// settings; pixel art sets its grid (16 for a 16-pixel tile).
    pixels_per_unit: f32 = 100,
    /// How it is sampled — a property of the art, like its scale, so it is sampled the same in every
    /// program that draws it.
    filter: Filter = .linear,
    /// Whether it is loaded with mipmaps — every level down to 1×1, each the one above averaged in
    /// linear light — so it stays clean drawn smaller than its pixels. A property of the art, like its
    /// filter: off for an image only ever shown at its own size. On by default, since anything a camera
    /// can zoom out from wants them.
    mipmaps: bool = true,

    pub fn validate(self: MetaData) ValidateError!void {
        try validatePixelsPerUnit(self.pixels_per_unit);
    }

    // Compression is not supported: it is a format change *and* a pipeline change, so no field
    // declares it until something consumes it.
};
