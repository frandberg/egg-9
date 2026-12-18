const std = @import("std");

/// A linear RGBA color. Distinct from `Vec4f` by type, so a reflected inspector shows it as a color
/// rather than four unrelated numbers.
pub const Color = extern struct {
    r: f32,
    g: f32,
    b: f32,
    a: f32,

    pub const white: Color = .{ .r = 1.0, .g = 1.0, .b = 1.0, .a = 1.0 };
    pub const black: Color = .{ .r = 0.0, .g = 0.0, .b = 0.0, .a = 1.0 };
    pub const red: Color = .{ .r = 1.0, .g = 0.0, .b = 0.0, .a = 1.0 };
    pub const green: Color = .{ .r = 0.0, .g = 1.0, .b = 0.0, .a = 1.0 };
    pub const blue: Color = .{ .r = 0.0, .g = 0.0, .b = 1.0, .a = 1.0 };
    pub const yellow: Color = .{ .r = 1.0, .g = 1.0, .b = 0.0, .a = 1.0 };
    pub const magenta: Color = .{ .r = 1.0, .g = 0.0, .b = 1.0, .a = 1.0 };
    pub const turquoise: Color = .{ .r = 0.0, .g = 1.0, .b = 1.0, .a = 1.0 };

    /// The color an 8-bit sRGB picker or an image editor shows as `r, g, b`, with alpha `a` (which is
    /// linear already), as linear light — converted at compile time, so a color named in code reads as
    /// the numbers a person picked rather than their linear values worked out by hand.
    pub fn fromSrgb8(comptime r: u8, comptime g: u8, comptime b: u8, comptime a: u8) Color {
        return comptime converted: {
            // Three `pow`s use most of the default quota, which every comptime call in the caller's
            // scope shares: a struct naming a few colors as defaults would run out.
            @setEvalBranchQuota(10_000);
            break :converted .{
                .r = srgbToLinear(@as(f32, r) / 255),
                .g = srgbToLinear(@as(f32, g) / 255),
                .b = srgbToLinear(@as(f32, b) / 255),
                .a = @as(f32, a) / 255,
            };
        };
    }

    /// This color's channels encoded as sRGB (`linearToSrgb`, each clamped to `[0, 1]`), alpha as it
    /// is: the numbers a color picker or an 8-bit image shows for it.
    pub fn encodeSrgb(self: Color) Color {
        return .{ .r = linearToSrgb(self.r), .g = linearToSrgb(self.g), .b = linearToSrgb(self.b), .a = self.a };
    }

    /// The linear color whose sRGB encoding is `encoded`: `encodeSrgb`'s inverse within `[0, 1]`.
    pub fn decodeSrgb(encoded: Color) Color {
        return .{ .r = srgbToLinear(encoded.r), .g = srgbToLinear(encoded.g), .b = srgbToLinear(encoded.b), .a = encoded.a };
    }

    /// The four channels in order, as a clear value or a shader constant wants them.
    pub fn toArray(self: Color) [4]f32 {
        return .{ self.r, self.g, self.b, self.a };
    }
};

/// An sRGB-encoded channel in `[0, 1]` as linear light: the curve a GPU applies sampling an `_srgb`
/// texture, written once for the CPU — what averaging colors, as a mip level does, has to happen in.
/// Values outside `[0, 1]` are clamped.
pub fn srgbToLinear(encoded: f32) f32 {
    const c = @min(@max(encoded, 0.0), 1.0);
    return if (c <= 0.04045) c / 12.92 else std.math.pow(f32, (c + 0.055) / 1.055, 2.4);
}

/// A linear channel in `[0, 1]` encoded as sRGB: the inverse of `srgbToLinear`. Clamped likewise.
pub fn linearToSrgb(linear: f32) f32 {
    const c = @min(@max(linear, 0.0), 1.0);
    return if (c <= 0.0031308) c * 12.92 else 1.055 * std.math.pow(f32, c, 1.0 / 2.4) - 0.055;
}

test "the sRGB curve: mid-gray is 0.214 of the light, half the light encodes as 188 of 255" {
    try std.testing.expectApproxEqAbs(@as(f32, 0.2140), srgbToLinear(0.5), 0.0001);
    try std.testing.expectEqual(@as(f32, 188), @round(linearToSrgb(0.5) * 255));
    // The linear toe near black, and each end fixed.
    try std.testing.expectApproxEqAbs(@as(f32, 0.01 / 12.92), srgbToLinear(0.01), 1e-7);
    try std.testing.expectEqual(@as(f32, 0), srgbToLinear(0));
    try std.testing.expectApproxEqAbs(@as(f32, 1), linearToSrgb(1), 1e-6);
    for ([_]f32{ 0.0, 0.02, 0.2, 0.5, 0.9, 1.0 }) |x| try std.testing.expectApproxEqAbs(x, linearToSrgb(srgbToLinear(x)), 1e-5);
}

test "a color encoded as sRGB has each color channel encoded and alpha untouched, and decodes back" {
    const half: Color = .{ .r = 0.5, .g = 0.2140, .b = 0, .a = 0.5 };
    const shown = half.encodeSrgb();
    try std.testing.expectEqual(@as(f32, 188), @round(shown.r * 255));
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), shown.g, 0.0001);
    try std.testing.expectEqual(@as(f32, 0), shown.b);
    try std.testing.expectEqual(@as(f32, 0.5), shown.a);
    const back = Color.decodeSrgb(shown);
    try std.testing.expectApproxEqAbs(half.r, back.r, 1e-5);
    try std.testing.expectApproxEqAbs(half.g, back.g, 1e-5);
    try std.testing.expectEqual(half.a, back.a);
}

test "an 8-bit sRGB color is its channels decoded, alpha as it is" {
    const sky = Color.fromSrgb8(74, 128, 214, 255);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0685), sky.r, 0.0001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.2159), sky.g, 0.0001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.6724), sky.b, 0.0001);
    try std.testing.expectEqual(@as(f32, 1), sky.a);
    // Alpha is not a color channel: half is half, not sRGB 128's 0.216.
    try std.testing.expectApproxEqAbs(@as(f32, 128.0 / 255.0), Color.fromSrgb8(0, 0, 0, 128).a, 1e-6);
    try std.testing.expectEqual([4]f32{ sky.r, sky.g, sky.b, 1 }, sky.toArray());
}
