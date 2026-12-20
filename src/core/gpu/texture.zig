const std = @import("std");
const math = @import("math");
const utils = @import("utils");
const TextureImage = @import("asset").TextureImage;
const fmt = @import("format.zig");
const Format = fmt.Format;
const Write = @import("write.zig");

pub const Handle = utils.DistinctInt(.texture, u32);

/// The most mip levels a texture may have: a full chain for a side of 2^15, past any device's limit.
pub const max_levels = 16;

pub const Desc = struct {
    size: math.Size2Du,
    format: Format.Color,
    /// Mip levels, level 0 the full size and each the one before halved (`computeLevelSize`). One is no
    /// mipmaps; a full chain is `countLevels(size)`. Never more than `countLevels(size)`.
    mip_levels: u32 = 1,
};

/// What a write fills: a region of level 0, or a mip chain whole. A union, so a chain with a row
/// pitch, or one covering less than its texture, cannot be asked for.
pub const UploadDesc = union(enum) {
    region: Region,
    chain: Chain,

    /// Level 0's texels in `size`, from the texture's origin.
    pub const Region = struct {
        size: math.Size2Du,
        /// The row pitch; `null` is tight.
        bytes_per_row: ?usize = null,
    };

    /// Levels `0..levels`, each whole and tight: level 0 is the texture's size, each after it halved
    /// (`computeLevelSize`).
    pub const Chain = struct {
        levels: u32,
    };
};

/// Where one level's texels go in a write, row by row: a row is a row of the format's texel blocks
/// (`Format.Color.texelBlock`) — a row of texels uncompressed, four rows of texels in a BC format.
pub const Level = struct {
    bytes: []u8,
    bytes_per_row: usize,
    /// The rows `bytes` holds: the level's height in blocks, rounded up.
    rows: u32,
    size: math.Size2Du,
};

pub const WriteDesc = struct {
    handle: Write.Handle,
    /// Each level the write fills, level 0 first.
    levels: utils.BoundedArray(Level, max_levels),
};

/// Level `level`'s size for a level-0 `size`: each side halved per level, never below 1 — the chain a
/// baked texture holds (`asset.TextureImage.computeLevelSize`), so a file's levels are a texture's.
pub fn computeLevelSize(size: math.Size2Du, level: u32) math.Size2Du {
    const level_size = TextureImage.computeLevelSize(.{ .w = size.width, .h = size.height }, level);
    return .{ .width = level_size.w, .height = level_size.h };
}

/// The levels of a full chain for `size`, down to 1×1: `floor(log2(max(w, h))) + 1`.
pub fn countLevels(size: math.Size2Du) u32 {
    return TextureImage.countLevels(.{ .w = size.width, .h = size.height });
}

test "a chain halves each side to 1, the longer side setting its length" {
    const page: math.Size2Du = .{ .width = 160, .height = 40 };
    try std.testing.expectEqual(@as(u32, 8), countLevels(page));
    try std.testing.expectEqual(math.Size2Du{ .width = 80, .height = 20 }, computeLevelSize(page, 1));
    try std.testing.expectEqual(math.Size2Du{ .width = 10, .height = 2 }, computeLevelSize(page, 4));
    try std.testing.expectEqual(math.Size2Du{ .width = 5, .height = 1 }, computeLevelSize(page, 5));
    try std.testing.expectEqual(math.Size2Du{ .width = 1, .height = 1 }, computeLevelSize(page, 7));
    try std.testing.expectEqual(@as(u32, 1), countLevels(.{ .width = 1, .height = 1 }));
    try std.testing.expectEqual(@as(u32, 5), countLevels(.{ .width = 16, .height = 3 }));
}
