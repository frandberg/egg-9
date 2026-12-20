//! Where a texture write's levels lie in its staging, and what a write may ask of its texture.

const std = @import("std");
const core = @import("core");
const math = @import("math");
const utils = @import("utils");

const Gpu = core.Gpu;

/// One level of a texture write: where its rows start in the staging, how far apart they are, how many
/// there are — a row being a row of the format's texel blocks — and its size in texels.
pub const Level = struct {
    offset: usize,
    row_pitch: usize,
    rows: u32,
    size: math.Size2Du,
};

/// A write's levels laid out in its staging, and the bytes they take.
pub const Layout = struct {
    levels: utils.BoundedArray(Level, Gpu.Texture.max_levels),
    block: Gpu.Format.TexelBlock,
    /// What every level's offset is a multiple of, and so what the staging's start must be.
    alignment: usize,
    size: usize,
};

pub const LayOutError = error{ TextureUploadSizeInvalid, UploadOutOfBounds, MipLevelsInvalid, TextureUploadFormatUnsupported, TextureRowPitchInvalid };

/// `desc`'s levels laid out for a texture of `texture_size`, `mip_levels` and `format`, in rows of the
/// format's texel blocks (`Format.Color.texelBlock`): a chain is the texture's whole size, tight; a
/// region's rows as far apart as it says. Each level starts at a multiple of both the block's size and
/// `offset_multiple`, what the backend's copy needs of a source offset. Refused: a size of nothing, or
/// not whole blocks short of the texture's edge (`error.TextureUploadSizeInvalid`), past the texture
/// (`error.UploadOutOfBounds`), levels it lacks (`error.MipLevelsInvalid`), a format whose blocks
/// this does not know (`error.TextureUploadFormatUnsupported`), a pitch shorter than a row or not a
/// whole number of blocks (`error.TextureRowPitchInvalid`).
pub fn layOut(texture_size: math.Size2Du, mip_levels: u32, format: Gpu.Format.Color, desc: Gpu.Texture.UploadDesc, offset_multiple: usize) LayOutError!Layout {
    const size: math.Size2Du, const level_count: u32, const pitch: ?usize = switch (desc) {
        .region => |region| .{ region.size, 1, region.bytes_per_row },
        .chain => |chain| .{ texture_size, chain.levels, null },
    };
    if (size.width == 0 or size.height == 0) return error.TextureUploadSizeInvalid;
    if (size.width > texture_size.width or size.height > texture_size.height) return error.UploadOutOfBounds;
    if (level_count == 0 or level_count > mip_levels) return error.MipLevelsInvalid;

    const block = format.texelBlock() orelse return error.TextureUploadFormatUnsupported;
    // A region of part of a block would leave the rest of the block's texels to guess.
    if (size.width % block.width != 0 and size.width != texture_size.width) return error.TextureUploadSizeInvalid;
    if (size.height % block.height != 0 and size.height != texture_size.height) return error.TextureUploadSizeInvalid;
    const alignment = block.bytes / std.math.gcd(block.bytes, offset_multiple) * offset_multiple;
    var layout: Layout = .{ .levels = .{}, .block = block, .alignment = alignment, .size = 0 };
    for (0..level_count) |level| {
        const level_size = Gpu.Texture.computeLevelSize(size, @intCast(level));
        const across, const rows = block.countBlocks(level_size.width, level_size.height);
        const row_size = @as(usize, across) * block.bytes;
        const row_pitch = pitch orelse row_size;
        if (row_pitch < row_size) return error.TextureRowPitchInvalid;
        if (row_pitch % block.bytes != 0) return error.TextureRowPitchInvalid;
        layout.size = std.mem.alignForward(usize, layout.size, alignment);
        // `level_count` is at most `mip_levels`, which is at most `max_levels`.
        layout.levels.append(.{ .offset = layout.size, .row_pitch = row_pitch, .rows = rows, .size = level_size }) catch unreachable;
        layout.size += row_pitch * @as(usize, rows);
    }
    return layout;
}

test "a chain's levels follow each other tight, each at a multiple of the texel and the copy's" {
    // 6×4 RGBA8: 96 bytes, then 3×2 at 96 (a multiple of 4 and 4), then 1×1 at 120.
    const layout = try layOut(.{ .width = 6, .height = 4 }, 3, .r8g8b8a8_unorm, .{ .chain = .{ .levels = 3 } }, 4);
    try std.testing.expectEqual(@as(usize, 3), layout.levels.len);
    try std.testing.expectEqual(Level{ .offset = 0, .row_pitch = 24, .rows = 4, .size = .{ .width = 6, .height = 4 } }, layout.levels.constSlice()[0]);
    try std.testing.expectEqual(Level{ .offset = 96, .row_pitch = 12, .rows = 2, .size = .{ .width = 3, .height = 2 } }, layout.levels.constSlice()[1]);
    try std.testing.expectEqual(Level{ .offset = 120, .row_pitch = 4, .rows = 1, .size = .{ .width = 1, .height = 1 } }, layout.levels.constSlice()[2]);
    try std.testing.expectEqual(@as(usize, 124), layout.size);
}

test "a BC chain's levels are rows of whole blocks, a level's edge rounded up" {
    // BC7 at 6×5, three levels: 2×2 blocks of 16 bytes (rows of 32, two of them), then 3×2 in one block,
    // then 1×1 in one block — each level a block at least.
    const layout = try layOut(.{ .width = 6, .height = 5 }, 3, .bc7_srgb_block, .{ .chain = .{ .levels = 3 } }, 4);
    try std.testing.expectEqual(Level{ .offset = 0, .row_pitch = 32, .rows = 2, .size = .{ .width = 6, .height = 5 } }, layout.levels.constSlice()[0]);
    try std.testing.expectEqual(Level{ .offset = 64, .row_pitch = 16, .rows = 1, .size = .{ .width = 3, .height = 2 } }, layout.levels.constSlice()[1]);
    try std.testing.expectEqual(Level{ .offset = 80, .row_pitch = 16, .rows = 1, .size = .{ .width = 1, .height = 1 } }, layout.levels.constSlice()[2]);
    try std.testing.expectEqual(@as(usize, 96), layout.size);
    // BC4's blocks are 8 bytes: a level after an odd number of them starts at the copy's multiple.
    const bc4 = try layOut(.{ .width = 12, .height = 4 }, 2, .bc4_unorm_block, .{ .chain = .{ .levels = 2 } }, 16);
    try std.testing.expectEqual(@as(usize, 32), bc4.levels.constSlice()[1].offset);
}

test "a BC region is whole blocks, or reaches the texture's edge" {
    const size: math.Size2Du = .{ .width = 10, .height = 6 };
    _ = try layOut(size, 1, .bc7_unorm_block, .{ .region = .{ .size = .{ .width = 8, .height = 4 } } }, 1);
    _ = try layOut(size, 1, .bc7_unorm_block, .{ .region = .{ .size = size } }, 1);
    try std.testing.expectError(error.TextureUploadSizeInvalid, layOut(size, 1, .bc7_unorm_block, .{ .region = .{ .size = .{ .width = 6, .height = 4 } } }, 1));
    try std.testing.expectError(error.TextureUploadSizeInvalid, layOut(size, 1, .bc7_unorm_block, .{ .region = .{ .size = .{ .width = 8, .height = 5 } } }, 1));
    // A pitch of a block and a half.
    try std.testing.expectError(error.TextureRowPitchInvalid, layOut(size, 1, .bc7_unorm_block, .{ .region = .{ .size = size, .bytes_per_row = 56 } }, 1));
    try std.testing.expectError(error.TextureUploadFormatUnsupported, layOut(size, 1, .astc_4x4_unorm_block, .{ .region = .{ .size = size } }, 1));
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
