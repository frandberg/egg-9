const std = @import("std");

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

/// A scale is positive and finite: a zero would size everything to nothing, a negative mirror it.
pub fn validatePixelsPerUnit(pixels_per_unit: f32) !void {
    if (!(pixels_per_unit > 0) or !std.math.isFinite(pixels_per_unit)) return error.InvalidPixelsPerUnit;
}

/// Plain data: field names are the JSON keys and `std.json` derives both directions, so adding a
/// field here adds it to `registry.json` with no serialization code to update.
pub const MetaData = struct {
    color_space: ColorSpace = .linear,
    /// How many of the image's pixels make one world unit: the scale it is drawn at, decided with the
    /// art rather than restated by every program that draws it. 100 by default, as in Unity's import
    /// settings; pixel art sets its grid (16 for a 16-pixel tile).
    pixels_per_unit: f32 = 100,
    /// How it is sampled — a property of the art, like its scale, so it is sampled the same in every
    /// program that draws it.
    filter: Filter = .linear,

    pub fn validate(self: MetaData) !void {
        try validatePixelsPerUnit(self.pixels_per_unit);
    }

    // Anticipated, not supported: adding either is a format change *and* a pipeline change, so
    // they stay commented until something consumes them. `ops.echoEntry` and `args.parseValue`
    // already handle `bool`, so `generate_mipmaps` needs no tool work.
    // compression: Compression  — no such type yet
    // generate_mipmaps: bool
};
