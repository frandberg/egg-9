//! Where a texture write's levels lie in its staging, and what a write may ask of its texture.

const std = @import("std");
const core = @import("core");
const math = @import("math");
const utils = @import("utils");

const Gpu = core.Gpu;

/// One level of a texture write: where its rows start in the staging, how far apart they are, and
/// its size in texels.
pub const Level = struct {
    offset: usize,
    row_pitch: usize,
    size: math.Size2Du,
};

/// A write's levels laid out in its staging, and the bytes they take.
pub const Layout = struct {
    levels: utils.BoundedArray(Level, Gpu.Texture.max_levels),
    texel_size: usize,
    /// What every level's offset is a multiple of, and so what the staging's start must be.
    alignment: usize,
    size: usize,
};

pub const LayOutError = error{ TextureUploadSizeInvalid, UploadOutOfBounds, MipLevelsInvalid, TextureUploadFormatUnsupported, TextureRowPitchInvalid };

/// `desc`'s levels laid out for a texture of `texture_size`, `mip_levels` and `format`: a chain is the
/// texture's whole size, tight; a region's rows as far apart as it says. Each level starts at a
/// multiple of both the texel's size and `offset_multiple`, what the backend's copy needs of a source
/// offset. Refused: a size of nothing (`error.TextureUploadSizeInvalid`) or past the texture
/// (`error.UploadOutOfBounds`), levels it lacks (`error.MipLevelsInvalid`), a format without whole
/// texels (`error.TextureUploadFormatUnsupported`), a pitch shorter than a row or not a whole number
/// of texels (`error.TextureRowPitchInvalid`).
pub fn layOut(texture_size: math.Size2Du, mip_levels: u32, format: Gpu.Format.Color, desc: Gpu.Texture.UploadDesc, offset_multiple: usize) LayOutError!Layout {
    const size: math.Size2Du, const level_count: u32, const pitch: ?usize = switch (desc) {
        .region => |region| .{ region.size, 1, region.bytes_per_row },
        .chain => |chain| .{ texture_size, chain.levels, null },
    };
    if (size.width == 0 or size.height == 0) return error.TextureUploadSizeInvalid;
    if (size.width > texture_size.width or size.height > texture_size.height) return error.UploadOutOfBounds;
    if (level_count == 0 or level_count > mip_levels) return error.MipLevelsInvalid;

    const texel_size = format.texelSize() orelse return error.TextureUploadFormatUnsupported;
    const alignment = texel_size / std.math.gcd(texel_size, offset_multiple) * offset_multiple;
    var layout: Layout = .{ .levels = .{}, .texel_size = texel_size, .alignment = alignment, .size = 0 };
    for (0..level_count) |level| {
        const level_size = Gpu.Texture.computeLevelSize(size, @intCast(level));
        const row_size = @as(usize, level_size.width) * texel_size;
        const row_pitch = pitch orelse row_size;
        if (row_pitch < row_size) return error.TextureRowPitchInvalid;
        if (row_pitch % texel_size != 0) return error.TextureRowPitchInvalid;
        layout.size = std.mem.alignForward(usize, layout.size, alignment);
        // `level_count` is at most `mip_levels`, which is at most `max_levels`.
        layout.levels.append(.{ .offset = layout.size, .row_pitch = row_pitch, .size = level_size }) catch unreachable;
        layout.size += row_pitch * @as(usize, level_size.height);
    }
    return layout;
}

test "a chain's levels follow each other tight, each at a multiple of the texel and the copy's" {
    // 6×4 RGBA8: 96 bytes, then 3×2 at 96 (a multiple of 4 and 4), then 1×1 at 120.
    const layout = try layOut(.{ .width = 6, .height = 4 }, 3, .r8g8b8a8_unorm, .{ .chain = .{ .levels = 3 } }, 4);
    try std.testing.expectEqual(@as(usize, 3), layout.levels.len);
    try std.testing.expectEqual(Level{ .offset = 0, .row_pitch = 24, .size = .{ .width = 6, .height = 4 } }, layout.levels.constSlice()[0]);
    try std.testing.expectEqual(Level{ .offset = 96, .row_pitch = 12, .size = .{ .width = 3, .height = 2 } }, layout.levels.constSlice()[1]);
    try std.testing.expectEqual(Level{ .offset = 120, .row_pitch = 4, .size = .{ .width = 1, .height = 1 } }, layout.levels.constSlice()[2]);
    try std.testing.expectEqual(@as(usize, 124), layout.size);
}

test "a level after one of odd bytes starts at the next multiple of both the texel and the copy's" {
    // R8 at 3×3, two levels: 9 bytes, then the 1×1 level at 12 — four for the copy — not 9.
    const layout = try layOut(.{ .width = 3, .height = 3 }, 2, .r8_unorm, .{ .chain = .{ .levels = 2 } }, 4);
    try std.testing.expectEqual(@as(usize, 12), layout.levels.constSlice()[1].offset);
    const tight = try layOut(.{ .width = 3, .height = 3 }, 2, .r8_unorm, .{ .chain = .{ .levels = 2 } }, 1);
    try std.testing.expectEqual(@as(usize, 9), tight.levels.constSlice()[1].offset);
}

test "a write the texture cannot take is refused by name" {
    const size: math.Size2Du = .{ .width = 4, .height = 4 };
    try std.testing.expectError(error.TextureUploadSizeInvalid, layOut(size, 1, .r8g8b8a8_unorm, .{ .region = .{ .size = .{ .width = 0, .height = 4 }, .bytes_per_row = 16 } }, 1));
    try std.testing.expectError(error.UploadOutOfBounds, layOut(size, 1, .r8g8b8a8_unorm, .{ .region = .{ .size = .{ .width = 5, .height = 4 }, .bytes_per_row = 20 } }, 1));
    try std.testing.expectError(error.MipLevelsInvalid, layOut(size, 2, .r8g8b8a8_unorm, .{ .chain = .{ .levels = 3 } }, 1));
    try std.testing.expectError(error.MipLevelsInvalid, layOut(size, 2, .r8g8b8a8_unorm, .{ .chain = .{ .levels = 0 } }, 1));
    try std.testing.expectError(error.TextureRowPitchInvalid, layOut(size, 1, .r8g8b8a8_unorm, .{ .region = .{ .size = size, .bytes_per_row = 12 } }, 1));
    try std.testing.expectError(error.TextureRowPitchInvalid, layOut(size, 1, .r8g8b8a8_unorm, .{ .region = .{ .size = size, .bytes_per_row = 18 } }, 1));
}
