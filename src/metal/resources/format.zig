//! The core ↔ Metal format conversions: each Metal format question is answered once here.

const std = @import("std");
const darwin = @import("darwin");
const core = @import("core");

const metal = darwin.metal;
const Format = core.Gpu.Format;

/// The pixel format of `color`, or `null` for one Metal has no form of: the packed 16-bit, scaled,
/// three-channel and vendor formats among them.
pub fn toMetalColor(color: Format.Color) ?metal.PixelFormat {
    return switch (color) {
        .a8_unorm_khr => .a8_unorm,
        .r8_unorm => .r8_unorm,
        .r8_snorm => .r8_snorm,
        .r8_uint => .r8_uint,
        .r8_sint => .r8_sint,
        .r8_srgb => .r8_unorm_srgb,
        .r8g8_unorm => .rg8_unorm,
        .r8g8_snorm => .rg8_snorm,
        .r8g8_uint => .rg8_uint,
        .r8g8_sint => .rg8_sint,
        .r8g8_srgb => .rg8_unorm_srgb,
        .r8g8b8a8_unorm => .rgba8_unorm,
        .r8g8b8a8_snorm => .rgba8_snorm,
        .r8g8b8a8_uint => .rgba8_uint,
        .r8g8b8a8_sint => .rgba8_sint,
        .r8g8b8a8_srgb => .rgba8_unorm_srgb,
        .b8g8r8a8_unorm => .bgra8_unorm,
        .b8g8r8a8_srgb => .bgra8_unorm_srgb,
        .a2b10g10r10_unorm_pack32 => .rgb10_a2_unorm,
        .a2b10g10r10_uint_pack32 => .rgb10_a2_uint,
        .a2r10g10b10_unorm_pack32 => .bgr10_a2_unorm,
        .r16_unorm => .r16_unorm,
        .r16_snorm => .r16_snorm,
        .r16_uint => .r16_uint,
        .r16_sint => .r16_sint,
        .r16_sfloat => .r16_float,
        .r16g16_unorm => .rg16_unorm,
        .r16g16_snorm => .rg16_snorm,
        .r16g16_uint => .rg16_uint,
        .r16g16_sint => .rg16_sint,
        .r16g16_sfloat => .rg16_float,
        .r16g16b16a16_unorm => .rgba16_unorm,
        .r16g16b16a16_snorm => .rgba16_snorm,
        .r16g16b16a16_uint => .rgba16_uint,
        .r16g16b16a16_sint => .rgba16_sint,
        .r16g16b16a16_sfloat => .rgba16_float,
        .r32_uint => .r32_uint,
        .r32_sint => .r32_sint,
        .r32_sfloat => .r32_float,
        .r32g32_uint => .rg32_uint,
        .r32g32_sint => .rg32_sint,
        .r32g32_sfloat => .rg32_float,
        .r32g32b32a32_uint => .rgba32_uint,
        .r32g32b32a32_sint => .rgba32_sint,
        .r32g32b32a32_sfloat => .rgba32_float,
        .b10g11r11_ufloat_pack32 => .rg11_b10_float,
        .e5b9g9r9_ufloat_pack32 => .rgb9_e5_float,
        .bc1_rgba_unorm_block => .bc1_rgba,
        .bc1_rgba_srgb_block => .bc1_rgba_srgb,
        .bc2_unorm_block => .bc2_rgba,
        .bc2_srgb_block => .bc2_rgba_srgb,
        .bc3_unorm_block => .bc3_rgba,
        .bc3_srgb_block => .bc3_rgba_srgb,
        .bc4_unorm_block => .bc4_r_unorm,
        .bc4_snorm_block => .bc4_r_snorm,
        .bc5_unorm_block => .bc5_rg_unorm,
        .bc5_snorm_block => .bc5_rg_snorm,
        .bc6h_ufloat_block => .bc6_h_rgb_ufloat,
        .bc6h_sfloat_block => .bc6_h_rgb_float,
        .bc7_unorm_block => .bc7_rgba_unorm,
        .bc7_srgb_block => .bc7_rgba_unorm_srgb,
        else => null,
    };
}

/// The core format of a Metal color format a surface was given, `null` for one this file does not map.
pub fn fromMetalColor(pixel_format: metal.PixelFormat) ?Format.Color {
    inline for (comptime std.enums.values(Format.Color)) |color| {
        if (comptime toMetalColor(color)) |candidate| {
            if (candidate == pixel_format) return color;
        }
    }
    return null;
}

/// The pixel format of a depth format, `null` for one Apple's GPUs do not have: a 24-bit depth.
pub fn toMetalDepth(depth: Format.Depth) ?metal.PixelFormat {
    return switch (depth) {
        .d16_unorm => .depth16_unorm,
        .d32_sfloat => .depth32_float,
        .x8_d24_unorm_pack32 => null,
    };
}

/// The pixel format an attachment of `format` is made in; stencil is refused before anything asks.
pub fn toMetalAttachment(format: Format) ?metal.PixelFormat {
    return switch (format) {
        .color => |color| toMetalColor(color),
        .depth => |depth| toMetalDepth(depth),
        .stencil, .depth_stencil => null,
    };
}

test "every mapped color format comes back as itself" {
    inline for (comptime std.enums.values(Format.Color)) |color| {
        if (comptime toMetalColor(color)) |pixel_format| {
            try std.testing.expectEqual(color, fromMetalColor(pixel_format).?);
        }
    }
}

test "a sRGB format stays sRGB and a unorm one unorm" {
    try std.testing.expectEqual(metal.PixelFormat.bgra8_unorm_srgb, toMetalColor(.b8g8r8a8_srgb).?);
    try std.testing.expectEqual(metal.PixelFormat.rgba8_unorm, toMetalColor(.r8g8b8a8_unorm).?);
    try std.testing.expectEqual(null, toMetalColor(.r8g8b8_unorm));
}
