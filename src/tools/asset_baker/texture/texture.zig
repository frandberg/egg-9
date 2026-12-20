//! An image baked into an `asset.TextureImage`: decoded (`image.zig`), its mip levels made
//! (`mipmaps.zig`) and, for color, compressed (`bc7.zig`), every level in one buffer, as the loader
//! uploads them. What every image the runtime
//! loads goes through — a texture, an atlas's page and normal map, a font's page, a mesh's pages.

const std = @import("std");
const asset = @import("asset");

const bc7 = @import("bc7.zig");
const image = @import("image.zig");
const mipmaps = @import("mipmaps.zig");

const TextureImage = asset.TextureImage;

pub const Texels = mipmaps.Texels;

/// How many mip levels a texture is baked with: none below level 0, a full chain, or as many as a page's
/// padding keeps what is packed in it apart (`asset.AtlasLayout.countMipLevels`,
/// `asset.FontLayout.countMipLevels`).
pub const Mips = union(enum) {
    none,
    full,
    atlas: *const asset.AtlasLayout,
    font: *const asset.FontLayout,

    fn count(self: Mips, size: TextureImage.Size) u32 {
        const full = TextureImage.countLevels(size);
        return switch (self) {
            .none => 1,
            .full => full,
            .atlas => |layout| layout.countMipLevels(full),
            .font => |layout| layout.countMipLevels(full),
        };
    }
};

/// What baking decoded pixels fails with: a side longer than a texture may have, and out of memory.
pub const PixelsError = std.mem.Allocator.Error || error{ImageSizeUnsupported};
/// What baking an image file fails with: decoding it, and what baking its pixels does.
pub const BakeError = image.DecodeError || PixelsError;

/// The texture an image file — a PNG or a JPEG — bakes to, its texels in `allocator`: decoded as
/// `texels` are, four bytes a texel for color and one for a distance, mipped as `mips` says, and
/// stored as `compression` says — color alone: a distance is never compressed.
pub fn bake(allocator: std.mem.Allocator, encoded: []const u8, texels: Texels, mips: Mips, compression: asset.texture.Compression) BakeError!TextureImage {
    var decoded = switch (texels) {
        .color => try image.decodeRgba8(allocator, encoded),
        .distance => try image.decodeR8(allocator, encoded),
    };
    defer decoded.deinit(allocator);
    return bakePixels(allocator, decoded.pixels, decoded.size, texels, mips, compression);
}

/// The texture pixels already decoded bake to — tight rows, top first, as `texels` are — in
/// `allocator`. The levels are made from the pixels before any is compressed: a compressed level
/// cannot be filtered.
pub fn bakePixels(allocator: std.mem.Allocator, pixels: []const u8, size: TextureImage.Size, texels: Texels, mips: Mips, compression: asset.texture.Compression) PixelsError!TextureImage {
    std.debug.assert(texels == .color or compression == .none);
    const format = texels.format();
    std.debug.assert(pixels.len == @as(usize, size.w) * size.h * format.block().bytes);
    if (size.w == 0 or size.h == 0 or size.w > TextureImage.max_side or size.h > TextureImage.max_side) return error.ImageSizeUnsupported;
    const levels = mips.count(size);
    const chain = try allocator.alloc(u8, TextureImage.countBytes(format, size, levels));
    @memcpy(chain[0..pixels.len], pixels);
    mipmaps.makeLevels(chain, size, texels, levels);
    const levels_made: TextureImage = .{ .format = format, .size = size, .levels = levels, .texels = chain };
    switch (compression) {
        .none => return levels_made,
        .bc7 => {
            defer allocator.free(chain);
            return bc7.compress(allocator, levels_made);
        },
    }
}

test "an image is baked as its texels say, mipped as asked, a texture the format reads back" {
    // A 4×4 PNG of one opaque gray: every level the same gray, so a level made from the wrong bytes, or
    // a chain cut short, shows.
    const zigimg = @import("zigimg");
    const gray: [16 * 4]u8 = @splat(200);
    var source = try zigimg.Image.fromRawPixels(std.testing.allocator, 4, 4, &gray, .rgba32);
    defer source.deinit(std.testing.allocator);
    var write_buffer: [zigimg.io.DEFAULT_BUFFER_SIZE]u8 = undefined;
    const png = try source.writeToMemory(std.testing.allocator, &write_buffer, .{ .png = .{} });

    const cases = [_]struct { texels: Texels, mips: Mips, format: TextureImage.Format, levels: u32, texel: []const u8 }{
        .{ .texels = .{ .color = .srgb }, .mips = .full, .format = .rgba8_srgb, .levels = 3, .texel = &.{ 200, 200, 200, 200 } },
        .{ .texels = .{ .color = .linear }, .mips = .none, .format = .rgba8_unorm, .levels = 1, .texel = &.{ 200, 200, 200, 200 } },
        .{ .texels = .distance, .mips = .full, .format = .r8_unorm, .levels = 3, .texel = &.{200} },
    };
    for (cases) |case| {
        const baked = try bake(std.testing.allocator, png, case.texels, case.mips, .none);
        defer std.testing.allocator.free(baked.texels);
        var written: std.Io.Writer.Allocating = .init(std.testing.allocator);
        defer written.deinit();
        try baked.write(&written.writer);
        const read = try TextureImage.parse(written.written());
        try std.testing.expectEqual(case.format, read.format);
        try std.testing.expectEqual(TextureImage.Size{ .w = 4, .h = 4 }, read.size);
        try std.testing.expectEqual(case.levels, read.levels);
        // The last level, 1×1 for a full chain: the gray, alpha and all — weighted by an alpha of 200
        // it is still 200.
        const last = read.level(read.levels - 1);
        var at: usize = 0;
        while (at < last.len) : (at += case.texel.len) try std.testing.expectEqualSlices(u8, case.texel, last[at..][0..case.texel.len]);
    }
}

test "an atlas page is mipped no deeper than its frames' padding allows" {
    // Two 4×4 frames 4 pixels apart on a 16×4 page: half the gap is 2 pixels, so two levels of a full
    // five.
    const frames = [_]asset.AtlasLayout.Frame{
        .{ .filename = "a", .frame = .{ .x = 0, .y = 0, .w = 4, .h = 4 } },
        .{ .filename = "b", .frame = .{ .x = 8, .y = 0, .w = 4, .h = 4 } },
    };
    const layout: asset.AtlasLayout = .{ .frames = &frames, .meta = .{ .image = "page.png", .size = .{ .w = 16, .h = 4 } } };
    const page: [16 * 4 * 4]u8 = @splat(255);
    const baked = try bakePixels(std.testing.allocator, &page, .{ .w = 16, .h = 4 }, .{ .color = .srgb }, .{ .atlas = &layout }, .none);
    defer std.testing.allocator.free(baked.texels);
    try std.testing.expectEqual(@as(u32, 2), baked.levels);
}

test "an image of no texels, or longer than a texture may be, is refused by name" {
    try std.testing.expectError(error.ImageSizeUnsupported, bakePixels(std.testing.allocator, &.{}, .{ .w = 0, .h = 4 }, .distance, .full, .none));
    var long: [TextureImage.max_side + 1]u8 = undefined;
    try std.testing.expectError(error.ImageSizeUnsupported, bakePixels(std.testing.allocator, &long, .{ .w = TextureImage.max_side + 1, .h = 1 }, .distance, .none, .none));
}

test "a compressed texture is its levels made first, then each compressed: BC7 of the same gray" {
    // An 8×8 of gray 200 compressed, full chain: four levels of BC7, each a block or more, the level
    // count and the bytes the format's. That the gray survives each level is `bc7.zig`'s test.
    const gray: [8 * 8 * 4]u8 = @splat(200);
    const baked = try bakePixels(std.testing.allocator, &gray, .{ .w = 8, .h = 8 }, .{ .color = .srgb }, .full, .bc7);
    defer std.testing.allocator.free(baked.texels);
    try std.testing.expectEqual(TextureImage.Format.bc7_srgb, baked.format);
    try std.testing.expectEqual(@as(u32, 4), baked.levels);
    try std.testing.expectEqual(@as(usize, (4 + 1 + 1 + 1) * 16), baked.texels.len);
}

test {
    _ = @import("bc7.zig");
    _ = @import("image.zig");
    _ = @import("mipmaps.zig");
}
