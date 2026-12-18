//! A texture baked for the GPU: its texels and every mip level, laid out as an upload takes them. What
//! `asset_baker` makes of every image the runtime loads — a texture, an atlas's page and normal map, a
//! font's page, a mesh's pages — and the loader reads with nothing to decode: the one definition both go
//! through, as `MeshLayout.zig` is for meshes.
//!
//! **The file** (`egg9.texture`): a header of `header_size` bytes — `magic`, then six little-endian
//! `u32`s: the version, the `Format`, the width and height of level 0 in texels, the number of levels,
//! and a zero — then each level's texels, level 0 first, each level's rows top first with nothing
//! between them. A row is a row of the format's blocks (`Format.block`): a row of texels uncompressed,
//! four rows of texels in a BC format, whose level's edges are rounded up to whole blocks. Each level is
//! the one above it halved (`computeLevelSize`), and the file ends where the last level does.

const std = @import("std");

const texture = @import("texture.zig");

pub const format_name = "egg9.texture";
pub const format_version = 2;

/// The file's first bytes, which say it is one.
pub const magic = "egg9tex\n".*;
pub const header_size = magic.len + 6 * @sizeOf(u32);
/// What a baked texture's file name ends in, after the name of the image it was baked from.
pub const file_extension = ".texture";
/// The longest side a texture may have, in texels: what every GPU egg-9 runs on can sample.
pub const max_side = 16384;
/// The most bytes a file can hold — a full chain of four-byte texels at `max_side` square: a bound on
/// reading one.
pub const max_bytes = countBytes(.rgba8_srgb, .{ .w = max_side, .h = max_side }, countLevels(.{ .w = max_side, .h = max_side }));

const TextureImage = @This();

/// What each texel is, and how it is sampled.
pub const Format = enum(u32) {
    /// Red, green, blue and alpha, a byte each; the color encoded as sRGB, decoded to linear light when
    /// sampled. Color an artist painted.
    rgba8_srgb = 1,
    /// Red, green, blue and alpha, a byte each, sampled as they are. Data — a normal map, a mask — and
    /// color already linear.
    rgba8_unorm = 2,
    /// One byte, sampled as it is: a font's distances.
    r8_unorm = 3,
    /// BC7: each 4×4 block of `rgba8_srgb` texels compressed into 16 bytes, decoded by the GPU as it
    /// samples. A quarter of the bytes, close to the original but not exactly it.
    bc7_srgb = 4,
    /// BC7 of `rgba8_unorm` texels.
    bc7_unorm = 5,

    /// The smallest piece of the format with a whole number of bytes: a texel uncompressed, a 4×4
    /// block in BC7. What each level's rows are made of.
    pub fn block(self: Format) Block {
        return switch (self) {
            .rgba8_srgb, .rgba8_unorm => .{ .width = 1, .height = 1, .bytes = 4 },
            .r8_unorm => .{ .width = 1, .height = 1, .bytes = 1 },
            .bc7_srgb, .bc7_unorm => .{ .width = 4, .height = 4, .bytes = 16 },
        };
    }
};

/// A format's smallest whole piece: `width` × `height` texels in `bytes`.
pub const Block = struct { width: u32, height: u32, bytes: u32 };

/// The format a color image of `color_space` is baked in, stored as `compression` says: what a texture's
/// or an atlas's metadata says its artifact is.
pub fn chooseColorFormat(color_space: texture.ColorSpace, compression: texture.Compression) Format {
    return switch (compression) {
        .none => switch (color_space) {
            .srgb => .rgba8_srgb,
            .linear => .rgba8_unorm,
        },
        .bc7 => switch (color_space) {
            .srgb => .bc7_srgb,
            .linear => .bc7_unorm,
        },
    };
}

/// A level's extent, in texels.
pub const Size = struct { w: u32, h: u32 };

format: Format,
/// Level 0's.
size: Size,
/// How many levels the file holds, level 0 among them: at least one, at most `countLevels(size)`.
levels: u32,
/// Every level's texels, in order, as the file holds them.
texels: []const u8,

/// What `parse` refuses.
pub const ParseError = error{
    /// The file does not start with `magic`, or is shorter than a header.
    TextureImageUnrecognized,
    TextureImageVersionUnsupported,
    TextureImageFormatUnknown,
    /// A side of 0, or longer than `max_side`.
    TextureImageSizeInvalid,
    /// No level, or more than the chain halving its size down to one texel has.
    TextureImageLevelsInvalid,
    /// The texels are not exactly as many bytes as the levels make.
    TextureImageLengthMismatch,
};

/// The texture `bytes` holds, its texels a slice of them: nothing is copied or allocated, so `bytes`
/// must outlive it. Every field is checked, and the length against them, so each level's slice is
/// inside `bytes`.
pub fn parse(bytes: []const u8) ParseError!TextureImage {
    if (bytes.len < header_size or !std.mem.eql(u8, bytes[0..magic.len], &magic)) return error.TextureImageUnrecognized;
    var fields: [6]u32 = undefined;
    for (&fields, 0..) |*field, index| field.* = std.mem.readInt(u32, bytes[magic.len + index * 4 ..][0..4], .little);
    if (fields[0] != format_version) return error.TextureImageVersionUnsupported;
    const format = std.enums.fromInt(Format, fields[1]) orelse return error.TextureImageFormatUnknown;
    const size: Size = .{ .w = fields[2], .h = fields[3] };
    if (size.w == 0 or size.h == 0 or size.w > max_side or size.h > max_side) return error.TextureImageSizeInvalid;
    if (fields[4] == 0 or fields[4] > countLevels(size)) return error.TextureImageLevelsInvalid;
    const texels = bytes[header_size..];
    if (texels.len != countBytes(format, size, fields[4])) return error.TextureImageLengthMismatch;
    return .{ .format = format, .size = size, .levels = fields[4], .texels = texels };
}

/// The file: the header, then `texels`, which must be as many bytes as the levels make. Any texture
/// `parse` would accept is written as one it reads back the same.
pub fn write(self: TextureImage, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    std.debug.assert(self.texels.len == countBytes(self.format, self.size, self.levels));
    try writer.writeAll(&magic);
    for ([_]u32{ format_version, @backingInt(self.format), self.size.w, self.size.h, self.levels, 0 }) |field| {
        try writer.writeInt(u32, field, .little);
    }
    try writer.writeAll(self.texels);
}

/// Level `index`'s texels, rows of blocks top first.
pub fn level(self: TextureImage, index: u32) []const u8 {
    std.debug.assert(index < self.levels);
    const offset = countBytes(self.format, self.size, index);
    return self.texels[offset..][0..countLevelBytes(self.format, computeLevelSize(self.size, index))];
}

/// The bytes a level `size` takes in `format`: its blocks across times its blocks down, each side
/// rounded up to a whole block.
pub fn countLevelBytes(format: Format, size: Size) usize {
    const block = format.block();
    const across = std.math.divCeil(u32, size.w, block.width) catch unreachable;
    const down = std.math.divCeil(u32, size.h, block.height) catch unreachable;
    return @as(usize, across) * down * block.bytes;
}

/// Level `index` of a texture `size` at level 0: each side halved per level, rounded down, and never
/// below 1 — a GPU's mip chain.
pub fn computeLevelSize(size: Size, index: u32) Size {
    return .{
        .w = @max(1, std.math.shr(u32, size.w, index)),
        .h = @max(1, std.math.shr(u32, size.h, index)),
    };
}

/// The levels of a full chain for `size`, down to 1×1: `floor(log2(max(w, h))) + 1`, and 0 for no
/// texels.
pub fn countLevels(size: Size) u32 {
    const largest = @max(size.w, size.h);
    if (largest == 0) return 0;
    return std.math.log2_int(u32, largest) + 1;
}

/// The bytes the first `levels` levels of a texture `size` at level 0 take.
pub fn countBytes(format: Format, size: Size, levels: u32) usize {
    var total: usize = 0;
    for (0..levels) |index| {
        total += countLevelBytes(format, computeLevelSize(size, @intCast(index)));
    }
    return total;
}

/// A 3×2 texture of two levels: level 0's six texels numbered 1 to 24 by byte, level 1's one texel 101 to 104.
fn testTexels() [28]u8 {
    var texels: [28]u8 = undefined;
    for (texels[0..24], 1..) |*byte, value| byte.* = @intCast(value);
    texels[24..28].* = .{ 101, 102, 103, 104 };
    return texels;
}

fn writeTest(allocator: std.mem.Allocator, image: TextureImage) ![]u8 {
    var written: std.Io.Writer.Allocating = .init(allocator);
    try image.write(&written.writer);
    return written.toOwnedSlice();
}

test "a texture is written and read back the same, each level where its size puts it" {
    const texels = testTexels();
    const image: TextureImage = .{ .format = .rgba8_srgb, .size = .{ .w = 3, .h = 2 }, .levels = 2, .texels = &texels };
    const bytes = try writeTest(std.testing.allocator, image);
    defer std.testing.allocator.free(bytes);
    try std.testing.expectEqual(header_size + texels.len, bytes.len);
    // The header, field by field: a field written out of order or big-endian moves one of these.
    try std.testing.expectEqualSlices(u8, "egg9tex\n" ++ "\x02\x00\x00\x00" ++ "\x01\x00\x00\x00" ++ "\x03\x00\x00\x00" ++ "\x02\x00\x00\x00" ++ "\x02\x00\x00\x00" ++ "\x00\x00\x00\x00", bytes[0..header_size]);

    const read = try parse(bytes);
    try std.testing.expectEqual(Format.rgba8_srgb, read.format);
    try std.testing.expectEqual(Size{ .w = 3, .h = 2 }, read.size);
    try std.testing.expectEqual(@as(u32, 2), read.levels);
    try std.testing.expectEqualSlices(u8, &texels, read.texels);
    // Level 1 is 1×1: 3 halved is 1, 2 halved is 1. Its texel follows level 0's 24 bytes.
    try std.testing.expectEqualSlices(u8, texels[0..24], read.level(0));
    try std.testing.expectEqualSlices(u8, &.{ 101, 102, 103, 104 }, read.level(1));
}

test "a one-byte texture's levels are a byte a texel" {
    // 4×2 then 2×1: eight bytes and two. Counted at four bytes a texel, ten would be refused.
    const texels = [_]u8{ 10, 20, 30, 40, 50, 60, 70, 80, 90, 100 };
    var buffer: [header_size + 64]u8 = undefined;
    const fields = [6]u32{ format_version, @backingInt(Format.r8_unorm), 4, 2, 2, 0 };
    const read = try parse(try writeFields(&buffer, fields, &texels));
    try std.testing.expectEqualSlices(u8, texels[0..8], read.level(0));
    try std.testing.expectEqualSlices(u8, &.{ 90, 100 }, read.level(1));
}

test "a BC7 texture's levels are whole blocks, a level's edge rounded up to one" {
    // 6×5, three levels: 2×2 blocks (64 bytes), then 3×2 and 1×1 a block each (16 and 16), 96 in all.
    // Counted by texels, 6×5×4 = 120 bytes for level 0 alone, the file would be refused.
    var texels: [96]u8 = undefined;
    for (&texels, 0..) |*byte, at| byte.* = @intCast(at);
    var buffer: [header_size + 96]u8 = undefined;
    const fields = [6]u32{ format_version, @backingInt(Format.bc7_srgb), 6, 5, 3, 0 };
    const read = try parse(try writeFields(&buffer, fields, &texels));
    try std.testing.expectEqualSlices(u8, texels[0..64], read.level(0));
    try std.testing.expectEqualSlices(u8, texels[64..80], read.level(1));
    try std.testing.expectEqualSlices(u8, texels[80..96], read.level(2));
    try std.testing.expectEqual(@as(usize, 96), countBytes(.bc7_unorm, .{ .w = 6, .h = 5 }, 3));
    // One byte short of the last block.
    try std.testing.expectError(error.TextureImageLengthMismatch, parse(try writeFields(&buffer, fields, texels[0..95])));
}

/// A header with any fields, then `texels`, in `buffer`: a file `write` would refuse to make.
fn writeFields(buffer: []u8, fields: [6]u32, texels: []const u8) ![]const u8 {
    var writer: std.Io.Writer = .fixed(buffer);
    try writer.writeAll(&magic);
    for (fields) |field| try writer.writeInt(u32, field, .little);
    try writer.writeAll(texels);
    return writer.buffered();
}

test "each field a file can get wrong is refused by name" {
    const texels = testTexels();
    var buffer: [header_size + 64]u8 = undefined;
    const good = [6]u32{ format_version, @backingInt(Format.rgba8_unorm), 3, 2, 2, 0 };
    _ = try parse(try writeFields(&buffer, good, &texels));

    try std.testing.expectError(error.TextureImageUnrecognized, parse(""));
    try std.testing.expectError(error.TextureImageUnrecognized, parse("\x89PNG\r\n\x1a\n" ++ @as([24]u8, @splat(0))));
    // A header cut short is no texture either, whatever its first bytes say.
    try std.testing.expectError(error.TextureImageUnrecognized, parse((try writeFields(&buffer, good, &.{}))[0 .. header_size - 1]));

    var version = good;
    version[0] = format_version + 1;
    try std.testing.expectError(error.TextureImageVersionUnsupported, parse(try writeFields(&buffer, version, &texels)));
    for ([_]u32{ 0, 6 }) |unknown| {
        var format = good;
        format[1] = unknown;
        try std.testing.expectError(error.TextureImageFormatUnknown, parse(try writeFields(&buffer, format, &texels)));
    }
    for ([_][2]u32{ .{ 0, 2 }, .{ 3, 0 }, .{ max_side + 1, 1 } }) |size| {
        var sized = good;
        sized[2] = size[0];
        sized[3] = size[1];
        try std.testing.expectError(error.TextureImageSizeInvalid, parse(try writeFields(&buffer, sized, &texels)));
    }
    // 3×2 halves to 1×1 in one step: two levels is the whole chain, three one too many.
    for ([_]u32{ 0, 3 }) |levels| {
        var counted = good;
        counted[4] = levels;
        try std.testing.expectError(error.TextureImageLevelsInvalid, parse(try writeFields(&buffer, counted, &texels)));
    }
    // A byte short, a byte over: the levels' bytes exactly, never "at least".
    try std.testing.expectError(error.TextureImageLengthMismatch, parse(try writeFields(&buffer, good, texels[0 .. texels.len - 1])));
    try std.testing.expectError(error.TextureImageLengthMismatch, parse(try writeFields(&buffer, good, &(texels ++ [_]u8{0}))));
}

test "levels halve each side to 1, the longer side setting how many there are" {
    try std.testing.expectEqual(@as(u32, 13), countLevels(.{ .w = 4096, .h = 3140 }));
    try std.testing.expectEqual(Size{ .w = 2048, .h = 1570 }, computeLevelSize(.{ .w = 4096, .h = 3140 }, 1));
    try std.testing.expectEqual(Size{ .w = 1, .h = 1 }, computeLevelSize(.{ .w = 4096, .h = 3140 }, 12));
    try std.testing.expectEqual(Size{ .w = 5, .h = 1 }, computeLevelSize(.{ .w = 160, .h = 40 }, 5));
    try std.testing.expectEqual(@as(u32, 1), countLevels(.{ .w = 1, .h = 1 }));
    try std.testing.expectEqual(@as(u32, 0), countLevels(.{ .w = 0, .h = 0 }));
    // Past every bit of a side, still 1: a shift of 32 or more is no shift of the hardware's.
    try std.testing.expectEqual(Size{ .w = 1, .h = 1 }, computeLevelSize(.{ .w = 3, .h = 3 }, 40));
    // A full chain is four thirds of level 0, give or take the 1-texel tails.
    try std.testing.expectEqual(@as(usize, 4 * (16 + 4 + 1)), countBytes(.rgba8_srgb, .{ .w = 4, .h = 4 }, 3));
}
