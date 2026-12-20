const std = @import("std");

pub const Format = union(enum) {
    color: Color,
    depth: Depth,
    stencil: Stencil,
    depth_stencil: DepthStencil,

    pub const Color = enum {
        r4g4_unorm_pack8,
        r4g4b4a4_unorm_pack16,
        b4g4r4a4_unorm_pack16,
        r5g6b5_unorm_pack16,
        b5g6r5_unorm_pack16,
        r5g5b5a1_unorm_pack16,
        b5g5r5a1_unorm_pack16,
        a1r5g5b5_unorm_pack16,

        r8_unorm,
        r8_snorm,
        r8_uscaled,
        r8_sscaled,
        r8_uint,
        r8_sint,
        r8_srgb,
        r8g8_unorm,
        r8g8_snorm,
        r8g8_uscaled,
        r8g8_sscaled,
        r8g8_uint,
        r8g8_sint,
        r8g8_srgb,
        r8g8b8_unorm,
        r8g8b8_snorm,
        r8g8b8_uscaled,
        r8g8b8_sscaled,
        r8g8b8_uint,
        r8g8b8_sint,
        r8g8b8_srgb,
        b8g8r8_unorm,
        b8g8r8_snorm,
        b8g8r8_uscaled,
        b8g8r8_sscaled,
        b8g8r8_uint,
        b8g8r8_sint,
        b8g8r8_srgb,
        r8g8b8a8_unorm,
        r8g8b8a8_snorm,
        r8g8b8a8_uscaled,
        r8g8b8a8_sscaled,
        r8g8b8a8_uint,
        r8g8b8a8_sint,
        r8g8b8a8_srgb,
        b8g8r8a8_unorm,
        b8g8r8a8_snorm,
        b8g8r8a8_uscaled,
        b8g8r8a8_sscaled,
        b8g8r8a8_uint,
        b8g8r8a8_sint,
        b8g8r8a8_srgb,
        a8b8g8r8_unorm_pack32,
        a8b8g8r8_snorm_pack32,
        a8b8g8r8_uscaled_pack32,
        a8b8g8r8_sscaled_pack32,
        a8b8g8r8_uint_pack32,
        a8b8g8r8_sint_pack32,
        a8b8g8r8_srgb_pack32,
        a2r10g10b10_unorm_pack32,
        a2r10g10b10_snorm_pack32,
        a2r10g10b10_uscaled_pack32,
        a2r10g10b10_sscaled_pack32,
        a2r10g10b10_uint_pack32,
        a2r10g10b10_sint_pack32,
        a2b10g10r10_unorm_pack32,
        a2b10g10r10_snorm_pack32,
        a2b10g10r10_uscaled_pack32,
        a2b10g10r10_sscaled_pack32,
        a2b10g10r10_uint_pack32,
        a2b10g10r10_sint_pack32,

        r16_unorm,
        r16_snorm,
        r16_uscaled,
        r16_sscaled,
        r16_uint,
        r16_sint,
        r16_sfloat,
        r16g16_unorm,
        r16g16_snorm,
        r16g16_uscaled,
        r16g16_sscaled,
        r16g16_uint,
        r16g16_sint,
        r16g16_sfloat,
        r16g16b16_unorm,
        r16g16b16_snorm,
        r16g16b16_uscaled,
        r16g16b16_sscaled,
        r16g16b16_uint,
        r16g16b16_sint,
        r16g16b16_sfloat,
        r16g16b16a16_unorm,
        r16g16b16a16_snorm,
        r16g16b16a16_uscaled,
        r16g16b16a16_sscaled,
        r16g16b16a16_uint,
        r16g16b16a16_sint,
        r16g16b16a16_sfloat,

        r32_uint,
        r32_sint,
        r32_sfloat,
        r32g32_uint,
        r32g32_sint,
        r32g32_sfloat,
        r32g32b32_uint,
        r32g32b32_sint,
        r32g32b32_sfloat,
        r32g32b32a32_uint,
        r32g32b32a32_sint,
        r32g32b32a32_sfloat,

        r64_uint,
        r64_sint,
        r64_sfloat,
        r64g64_uint,
        r64g64_sint,
        r64g64_sfloat,
        r64g64b64_uint,
        r64g64b64_sint,
        r64g64b64_sfloat,
        r64g64b64a64_uint,
        r64g64b64a64_sint,
        r64g64b64a64_sfloat,

        b10g11r11_ufloat_pack32,
        e5b9g9r9_ufloat_pack32,

        bc1_rgb_unorm_block,
        bc1_rgb_srgb_block,
        bc1_rgba_unorm_block,
        bc1_rgba_srgb_block,
        bc2_unorm_block,
        bc2_srgb_block,
        bc3_unorm_block,
        bc3_srgb_block,
        bc4_unorm_block,
        bc4_snorm_block,
        bc5_unorm_block,
        bc5_snorm_block,
        bc6h_ufloat_block,
        bc6h_sfloat_block,
        bc7_unorm_block,
        bc7_srgb_block,

        etc2_r8g8b8_unorm_block,
        etc2_r8g8b8_srgb_block,
        etc2_r8g8b8a1_unorm_block,
        etc2_r8g8b8a1_srgb_block,
        etc2_r8g8b8a8_unorm_block,
        etc2_r8g8b8a8_srgb_block,
        eac_r11_unorm_block,
        eac_r11_snorm_block,
        eac_r11g11_unorm_block,
        eac_r11g11_snorm_block,

        astc_4x4_unorm_block,
        astc_4x4_srgb_block,
        astc_5x4_unorm_block,
        astc_5x4_srgb_block,
        astc_5x5_unorm_block,
        astc_5x5_srgb_block,
        astc_6x5_unorm_block,
        astc_6x5_srgb_block,
        astc_6x6_unorm_block,
        astc_6x6_srgb_block,
        astc_8x5_unorm_block,
        astc_8x5_srgb_block,
        astc_8x6_unorm_block,
        astc_8x6_srgb_block,
        astc_8x8_unorm_block,
        astc_8x8_srgb_block,
        astc_10x5_unorm_block,
        astc_10x5_srgb_block,
        astc_10x6_unorm_block,
        astc_10x6_srgb_block,
        astc_10x8_unorm_block,
        astc_10x8_srgb_block,
        astc_10x10_unorm_block,
        astc_10x10_srgb_block,
        astc_12x10_unorm_block,
        astc_12x10_srgb_block,
        astc_12x12_unorm_block,
        astc_12x12_srgb_block,

        g8b8g8r8_422_unorm,
        b8g8r8g8_422_unorm,
        g8_b8_r8_3plane_420_unorm,
        g8_b8r8_2plane_420_unorm,
        g8_b8_r8_3plane_422_unorm,
        g8_b8r8_2plane_422_unorm,
        g8_b8_r8_3plane_444_unorm,
        r10x6_unorm_pack16,
        r10x6g10x6_unorm_2pack16,
        r10x6g10x6b10x6a10x6_unorm_4pack16,
        g10x6b10x6g10x6r10x6_422_unorm_4pack16,
        b10x6g10x6r10x6g10x6_422_unorm_4pack16,
        g10x6_b10x6_r10x6_3plane_420_unorm_3pack16,
        g10x6_b10x6r10x6_2plane_420_unorm_3pack16,
        g10x6_b10x6_r10x6_3plane_422_unorm_3pack16,
        g10x6_b10x6r10x6_2plane_422_unorm_3pack16,
        g10x6_b10x6_r10x6_3plane_444_unorm_3pack16,
        r12x4_unorm_pack16,
        r12x4g12x4_unorm_2pack16,
        r12x4g12x4b12x4a12x4_unorm_4pack16,
        g12x4b12x4g12x4r12x4_422_unorm_4pack16,
        b12x4g12x4r12x4g12x4_422_unorm_4pack16,
        g12x4_b12x4_r12x4_3plane_420_unorm_3pack16,
        g12x4_b12x4r12x4_2plane_420_unorm_3pack16,
        g12x4_b12x4_r12x4_3plane_422_unorm_3pack16,
        g12x4_b12x4r12x4_2plane_422_unorm_3pack16,
        g12x4_b12x4_r12x4_3plane_444_unorm_3pack16,
        g16b16g16r16_422_unorm,
        b16g16r16g16_422_unorm,
        g16_b16_r16_3plane_420_unorm,
        g16_b16r16_2plane_420_unorm,
        g16_b16_r16_3plane_422_unorm,
        g16_b16r16_2plane_422_unorm,
        g16_b16_r16_3plane_444_unorm,
        g8_b8r8_2plane_444_unorm,
        g10x6_b10x6r10x6_2plane_444_unorm_3pack16,
        g12x4_b12x4r12x4_2plane_444_unorm_3pack16,
        g16_b16r16_2plane_444_unorm,
        a4r4g4b4_unorm_pack16,
        a4b4g4r4_unorm_pack16,
        astc_4x4_sfloat_block,
        astc_5x4_sfloat_block,
        astc_5x5_sfloat_block,
        astc_6x5_sfloat_block,
        astc_6x6_sfloat_block,
        astc_8x5_sfloat_block,
        astc_8x6_sfloat_block,
        astc_8x8_sfloat_block,
        astc_10x5_sfloat_block,
        astc_10x6_sfloat_block,
        astc_10x8_sfloat_block,
        astc_10x10_sfloat_block,
        astc_12x10_sfloat_block,
        astc_12x12_sfloat_block,
        pvrtc1_2bpp_unorm_block_img,
        pvrtc1_4bpp_unorm_block_img,
        pvrtc2_2bpp_unorm_block_img,
        pvrtc2_4bpp_unorm_block_img,
        pvrtc1_2bpp_srgb_block_img,
        pvrtc1_4bpp_srgb_block_img,
        pvrtc2_2bpp_srgb_block_img,
        pvrtc2_4bpp_srgb_block_img,
        r16g16_sfixed5_nv,
        a1b5g5r5_unorm_pack16_khr,
        a8_unorm_khr,

        /// Whether writing to this format applies the sRGB encode in hardware — so a shader writing
        /// linear color must *not* encode it itself. Every pass that writes to a surface asks this.
        ///
        /// **`srgb` is matched as a whole name segment, wherever it falls**: `a8b8g8r8_srgb_pack32` is
        /// a legal surface format a swapchain can choose. Misread as linear, a format is encoded twice
        /// — by the shader and by the hardware — and the only symptom is a washed-out image.
        pub fn isSrgb(format: Color) bool {
            var segments = std.mem.splitScalar(u8, @tagName(format), '_');
            while (segments.next()) |segment| {
                if (std.mem.eql(u8, segment, "srgb")) return true;
            }
            return false;
        }

        /// Where red, green, blue and alpha each sit in a texel of a format of four 8-bit unsigned
        /// normalized channels, as a readback holds it: `.{ 0, 1, 2, 3 }` for RGBA, `.{ 2, 1, 0, 3 }`
        /// for BGRA. `null` for every other format. The bytes are as the format encodes them —
        /// sRGB-encoded in an `_srgb` format, as written in a `_unorm` one — so this reorders, never
        /// converts. A packed `a8b8g8r8` texel is a little-endian `u32`, red its lowest byte.
        pub fn rgba8Order(format: Color) ?[4]u2 {
            return switch (format) {
                .r8g8b8a8_unorm, .r8g8b8a8_srgb, .a8b8g8r8_unorm_pack32, .a8b8g8r8_srgb_pack32 => .{ 0, 1, 2, 3 },
                .b8g8r8a8_unorm, .b8g8r8a8_srgb => .{ 2, 1, 0, 3 },
                else => null,
            };
        }

        /// Bytes per texel, or `null` for a format without a whole number of bytes per texel — a
        /// compressed one, or one this list does not know: what a staged copy sizes its buffer by, and
        /// a readback its rows. The one place a texel's size is answered; the backend's uploads and
        /// `OffscreenTarget.computeReadbackSize` both ask it.
        pub fn texelSize(format: Color) ?usize {
            return switch (format) {
                .r4g4_unorm_pack8, .a8_unorm_khr => 1,
                .r4g4b4a4_unorm_pack16,
                .b4g4r4a4_unorm_pack16,
                .a4r4g4b4_unorm_pack16,
                .a4b4g4r4_unorm_pack16,
                .r5g6b5_unorm_pack16,
                .b5g6r5_unorm_pack16,
                .r5g5b5a1_unorm_pack16,
                .b5g5r5a1_unorm_pack16,
                .a1r5g5b5_unorm_pack16,
                .a1b5g5r5_unorm_pack16_khr,
                .r10x6_unorm_pack16,
                .r12x4_unorm_pack16,
                => 2,
                .a2r10g10b10_unorm_pack32,
                .a2r10g10b10_snorm_pack32,
                .a2r10g10b10_uscaled_pack32,
                .a2r10g10b10_sscaled_pack32,
                .a2r10g10b10_uint_pack32,
                .a2r10g10b10_sint_pack32,
                .a2b10g10r10_unorm_pack32,
                .a2b10g10r10_snorm_pack32,
                .a2b10g10r10_uscaled_pack32,
                .a2b10g10r10_sscaled_pack32,
                .a2b10g10r10_uint_pack32,
                .a2b10g10r10_sint_pack32,
                .b10g11r11_ufloat_pack32,
                .e5b9g9r9_ufloat_pack32,
                .r10x6g10x6_unorm_2pack16,
                .r12x4g12x4_unorm_2pack16,
                .r16g16_sfixed5_nv,
                => 4,
                .r10x6g10x6b10x6a10x6_unorm_4pack16, .r12x4g12x4b12x4a12x4_unorm_4pack16 => 8,
                .r8_unorm, .r8_snorm, .r8_uscaled, .r8_sscaled, .r8_uint, .r8_sint, .r8_srgb => 1,
                .r8g8_unorm, .r8g8_snorm, .r8g8_uscaled, .r8g8_sscaled, .r8g8_uint, .r8g8_sint, .r8g8_srgb => 2,
                .r8g8b8_unorm,
                .r8g8b8_snorm,
                .r8g8b8_uscaled,
                .r8g8b8_sscaled,
                .r8g8b8_uint,
                .r8g8b8_sint,
                .r8g8b8_srgb,
                .b8g8r8_unorm,
                .b8g8r8_snorm,
                .b8g8r8_uscaled,
                .b8g8r8_sscaled,
                .b8g8r8_uint,
                .b8g8r8_sint,
                .b8g8r8_srgb,
                => 3,
                .r8g8b8a8_unorm,
                .r8g8b8a8_snorm,
                .r8g8b8a8_uscaled,
                .r8g8b8a8_sscaled,
                .r8g8b8a8_uint,
                .r8g8b8a8_sint,
                .r8g8b8a8_srgb,
                .b8g8r8a8_unorm,
                .b8g8r8a8_snorm,
                .b8g8r8a8_uscaled,
                .b8g8r8a8_sscaled,
                .b8g8r8a8_uint,
                .b8g8r8a8_sint,
                .b8g8r8a8_srgb,
                .a8b8g8r8_unorm_pack32,
                .a8b8g8r8_snorm_pack32,
                .a8b8g8r8_uscaled_pack32,
                .a8b8g8r8_sscaled_pack32,
                .a8b8g8r8_uint_pack32,
                .a8b8g8r8_sint_pack32,
                .a8b8g8r8_srgb_pack32,
                => 4,
                .r16_unorm, .r16_snorm, .r16_uscaled, .r16_sscaled, .r16_uint, .r16_sint, .r16_sfloat => 2,
                .r16g16_unorm, .r16g16_snorm, .r16g16_uscaled, .r16g16_sscaled, .r16g16_uint, .r16g16_sint, .r16g16_sfloat => 4,
                .r16g16b16_unorm, .r16g16b16_snorm, .r16g16b16_uscaled, .r16g16b16_sscaled, .r16g16b16_uint, .r16g16b16_sint, .r16g16b16_sfloat => 6,
                .r16g16b16a16_unorm, .r16g16b16a16_snorm, .r16g16b16a16_uscaled, .r16g16b16a16_sscaled, .r16g16b16a16_uint, .r16g16b16a16_sint, .r16g16b16a16_sfloat => 8,
                .r32_uint, .r32_sint, .r32_sfloat => 4,
                .r32g32_uint, .r32g32_sint, .r32g32_sfloat => 8,
                .r32g32b32_uint, .r32g32b32_sint, .r32g32b32_sfloat => 12,
                .r32g32b32a32_uint, .r32g32b32a32_sint, .r32g32b32a32_sfloat => 16,
                .r64_uint, .r64_sint, .r64_sfloat => 8,
                .r64g64_uint, .r64g64_sint, .r64g64_sfloat => 16,
                .r64g64b64_uint, .r64g64b64_sint, .r64g64b64_sfloat => 24,
                .r64g64b64a64_uint, .r64g64b64a64_sint, .r64g64b64a64_sfloat => 32,
                // Block-compressed, subsampled (`_422`) and multi-planar formats: a texel is not a
                // whole number of bytes on its own.
                else => null,
            };
        }

        /// The smallest piece of the format with a whole number of bytes, or `null` for one whose
        /// pieces this list does not know: a texel for an uncompressed format (`texelSize`), a 4×4
        /// block for a BC one. What a texture write lays its rows out in — a row of blocks, as many
        /// rows as blocks down a level, a level's edge rounded up to whole blocks.
        pub fn texelBlock(format: Color) ?TexelBlock {
            if (format.texelSize()) |size| return .{ .width = 1, .height = 1, .bytes = size };
            return switch (format) {
                .bc1_rgb_unorm_block, .bc1_rgb_srgb_block, .bc1_rgba_unorm_block, .bc1_rgba_srgb_block, .bc4_unorm_block, .bc4_snorm_block => .{ .width = 4, .height = 4, .bytes = 8 },
                .bc2_unorm_block, .bc2_srgb_block, .bc3_unorm_block, .bc3_srgb_block, .bc5_unorm_block, .bc5_snorm_block, .bc6h_ufloat_block, .bc6h_sfloat_block, .bc7_unorm_block, .bc7_srgb_block => .{ .width = 4, .height = 4, .bytes = 16 },
                else => null,
            };
        }
    };

    /// A format's smallest whole piece (`Color.texelBlock`): `width` × `height` texels in `bytes`.
    pub const TexelBlock = struct {
        width: u32,
        height: u32,
        bytes: usize,

        /// The blocks across and down that cover `size`, each side rounded up to a whole block.
        pub fn countBlocks(self: TexelBlock, width: u32, height: u32) struct { u32, u32 } {
            return .{ std.math.divCeil(u32, width, self.width) catch unreachable, std.math.divCeil(u32, height, self.height) catch unreachable };
        }
    };

    pub const Depth = enum {
        d16_unorm,
        x8_d24_unorm_pack32,
        d32_sfloat,
    };

    pub const Stencil = enum {
        s8_uint,
    };

    pub const DepthStencil = enum {
        d16_unorm_s8_uint,
        d24_unorm_s8_uint,
        d32_sfloat_s8_uint,
    };
};

test "sRGB formats are recognized wherever the segment falls in the name" {
    // Suffix, the common case.
    try std.testing.expect(Format.Color.b8g8r8a8_srgb.isSrgb());
    try std.testing.expect(Format.Color.r8g8b8a8_srgb.isSrgb());
    // Not the suffix: a real surface format, which an `endsWith` test misses.
    try std.testing.expect(Format.Color.a8b8g8r8_srgb_pack32.isSrgb());
    // Mid-name, in the block-compressed families.
    try std.testing.expect(Format.Color.bc1_rgb_srgb_block.isSrgb());
    try std.testing.expect(Format.Color.astc_4x4_srgb_block.isSrgb());

    try std.testing.expect(!Format.Color.b8g8r8a8_unorm.isSrgb());
    try std.testing.expect(!Format.Color.r16g16b16a16_sfloat.isSrgb());
    // The linear twin of a format that is sRGB: a test answering `true` for every format fails here.
    try std.testing.expect(!Format.Color.r8g8b8a8_unorm.isSrgb());
}

test "a texel's size is its channels' bytes, and a compressed format has none" {
    try std.testing.expectEqual(@as(?usize, 4), Format.Color.r8g8b8a8_srgb.texelSize());
    try std.testing.expectEqual(@as(?usize, 4), Format.Color.a8b8g8r8_unorm_pack32.texelSize());
    try std.testing.expectEqual(@as(?usize, 8), Format.Color.r16g16b16a16_sfloat.texelSize());
    try std.testing.expectEqual(@as(?usize, 12), Format.Color.r32g32b32_sfloat.texelSize());
    try std.testing.expectEqual(@as(?usize, null), Format.Color.bc1_rgba_srgb_block.texelSize());
}

test "a texel of eight-bit channels is read as RGBA from its own order, and a texel of others is not" {
    // A BGRA texel's red is its third byte: an order that took the first would swap red and blue.
    try std.testing.expectEqual(@as(?[4]u2, .{ 2, 1, 0, 3 }), Format.Color.b8g8r8a8_srgb.rgba8Order());
    try std.testing.expectEqual(@as(?[4]u2, .{ 2, 1, 0, 3 }), Format.Color.b8g8r8a8_unorm.rgba8Order());
    try std.testing.expectEqual(@as(?[4]u2, .{ 0, 1, 2, 3 }), Format.Color.r8g8b8a8_srgb.rgba8Order());
    try std.testing.expectEqual(@as(?[4]u2, .{ 0, 1, 2, 3 }), Format.Color.a8b8g8r8_srgb_pack32.rgba8Order());
    // Four bytes a texel, but not of one byte a channel, or not normalized.
    try std.testing.expectEqual(@as(?[4]u2, null), Format.Color.a2b10g10r10_unorm_pack32.rgba8Order());
    try std.testing.expectEqual(@as(?[4]u2, null), Format.Color.r8g8b8a8_uint.rgba8Order());
    try std.testing.expectEqual(@as(?[4]u2, null), Format.Color.r16g16b16a16_sfloat.rgba8Order());
}

test "a texel block is a texel uncompressed, and four by four texels in BC's eight or sixteen bytes" {
    try std.testing.expectEqual(Format.TexelBlock{ .width = 1, .height = 1, .bytes = 4 }, Format.Color.r8g8b8a8_srgb.texelBlock().?);
    try std.testing.expectEqual(Format.TexelBlock{ .width = 1, .height = 1, .bytes = 1 }, Format.Color.r8_unorm.texelBlock().?);
    try std.testing.expectEqual(Format.TexelBlock{ .width = 4, .height = 4, .bytes = 16 }, Format.Color.bc7_srgb_block.texelBlock().?);
    try std.testing.expectEqual(Format.TexelBlock{ .width = 4, .height = 4, .bytes = 8 }, Format.Color.bc4_unorm_block.texelBlock().?);
    try std.testing.expectEqual(Format.TexelBlock{ .width = 4, .height = 4, .bytes = 8 }, Format.Color.bc1_rgb_srgb_block.texelBlock().?);
    try std.testing.expectEqual(@as(?Format.TexelBlock, null), Format.Color.astc_4x4_srgb_block.texelBlock());
    // A level's edge rounded up: 6×5 is 2×2 blocks, 1×1 one.
    const bc7 = Format.Color.bc7_unorm_block.texelBlock().?;
    try std.testing.expectEqual(.{ @as(u32, 2), @as(u32, 2) }, bc7.countBlocks(6, 5));
    try std.testing.expectEqual(.{ @as(u32, 1), @as(u32, 1) }, bc7.countBlocks(1, 1));
    try std.testing.expectEqual(.{ @as(u32, 6), @as(u32, 5) }, Format.Color.r8_unorm.texelBlock().?.countBlocks(6, 5));
}

test "a packed format's texel is its pack's bytes" {
    try std.testing.expectEqual(@as(?usize, 1), Format.Color.r4g4_unorm_pack8.texelSize());
    try std.testing.expectEqual(@as(?usize, 2), Format.Color.r5g6b5_unorm_pack16.texelSize());
    try std.testing.expectEqual(@as(?usize, 2), Format.Color.a1b5g5r5_unorm_pack16_khr.texelSize());
    try std.testing.expectEqual(@as(?usize, 4), Format.Color.a2b10g10r10_unorm_pack32.texelSize());
    try std.testing.expectEqual(@as(?usize, 4), Format.Color.b10g11r11_ufloat_pack32.texelSize());
    try std.testing.expectEqual(@as(?usize, 8), Format.Color.r12x4g12x4b12x4a12x4_unorm_4pack16.texelSize());
    try std.testing.expectEqual(@as(?usize, 32), Format.Color.r64g64b64a64_sfloat.texelSize());
    // Two texels share a block, and a planar format's texel spans planes: neither has a size.
    try std.testing.expectEqual(@as(?usize, null), Format.Color.g8b8g8r8_422_unorm.texelSize());
    try std.testing.expectEqual(@as(?usize, null), Format.Color.g8_b8r8_2plane_420_unorm.texelSize());
}
