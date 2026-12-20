//! A color texture's levels compressed into BC7 blocks: each 4×4 texels into 16 bytes, by bc7enc
//! through `bc7_shim.cpp`. A level whose side is not a multiple of four is padded to whole blocks by
//! repeating its last row and column, which no sample inside the level reads.

const std = @import("std");
const asset = @import("asset");

const TextureImage = asset.TextureImage;

extern fn egg9_bc7_init() void;
extern fn egg9_bc7_compress(block: *[16]u8, texels: *const [64]u8, uber_level: u32, perceptual: bool) void;
extern fn egg9_bc7_decode(block: *const [16]u8, texels: *[64]u8) bool;

/// The encoder's effort, from 0 to 4: each level searches more of BC7's modes and endpoints, closer to
/// the art and slower to bake. 1: on a large atlas within a tenth of a decibel of 4, in half the time.
const uber_level = 1;

/// `image`, `rgba8_srgb` or `rgba8_unorm`, as `bc7_srgb` or `bc7_unorm`, its levels in `allocator`.
/// sRGB color is weighed as people see it, luma over chroma; linear texels — a normal map, data — each
/// channel alike. The blocks are compressed on every core the machine has, each a function of its
/// texels alone, so the bytes are the same however many there are.
pub fn compress(allocator: std.mem.Allocator, image: TextureImage) std.mem.Allocator.Error!TextureImage {
    const format: TextureImage.Format, const perceptual = switch (image.format) {
        .rgba8_srgb => .{ .bc7_srgb, true },
        .rgba8_unorm => .{ .bc7_unorm, false },
        .r8_unorm, .bc7_srgb, .bc7_unorm => unreachable,
    };
    const blocks = try allocator.alloc(u8, TextureImage.countBytes(format, image.size, image.levels));
    errdefer allocator.free(blocks);
    egg9_bc7_init();

    var work: Work = .{ .image = image, .format = format, .perceptual = perceptual, .blocks = blocks, .rows = 0 };
    for (0..image.levels) |level| {
        work.rows += std.math.divCeil(u32, TextureImage.computeLevelSize(image.size, @intCast(level)).h, 4) catch unreachable;
    }
    var threads: [64]std.Thread = undefined;
    const wanted = @min(threads.len, std.Thread.getCpuCount() catch 1, work.rows) -| 1;
    var spawned: usize = 0;
    // A thread the system will not give is work this one does.
    while (spawned < wanted) : (spawned += 1) {
        threads[spawned] = std.Thread.spawn(.{}, Work.run, .{&work}) catch break;
    }
    work.run();
    for (threads[0..spawned]) |thread| thread.join();
    return .{ .format = format, .size = image.size, .levels = image.levels, .texels = blocks };
}

/// The rows of blocks a compression has to make, every level's, taken one at a time by each thread.
const Work = struct {
    image: TextureImage,
    format: TextureImage.Format,
    perceptual: bool,
    blocks: []u8,
    /// Every level's rows of blocks.
    rows: u32,
    next: std.atomic.Value(u32) = .init(0),

    fn run(self: *Work) void {
        while (true) {
            const row = self.next.fetchAdd(1, .monotonic);
            if (row >= self.rows) return;
            self.compressRow(row);
        }
    }

    /// Row `row`, counted across the levels, from the first level's top.
    fn compressRow(self: *Work, row: u32) void {
        var level: u32 = 0;
        var level_row = row;
        while (true) : (level += 1) {
            const rows = std.math.divCeil(u32, TextureImage.computeLevelSize(self.image.size, level).h, 4) catch unreachable;
            if (level_row < rows) break;
            level_row -= rows;
        }
        const size = TextureImage.computeLevelSize(self.image.size, level);
        const texels = self.image.level(level);
        const across = std.math.divCeil(u32, size.w, 4) catch unreachable;
        const out = self.blocks[TextureImage.countBytes(self.format, self.image.size, level)..][@as(usize, level_row) * across * 16 ..][0 .. @as(usize, across) * 16];
        for (0..across) |block_x| {
            var block: [64]u8 = undefined;
            for (0..4) |y| for (0..4) |x| {
                const source_x = @min(block_x * 4 + x, size.w - 1);
                const source_y = @min(@as(usize, level_row) * 4 + y, size.h - 1);
                block[(y * 4 + x) * 4 ..][0..4].* = texels[(source_y * size.w + source_x) * 4 ..][0..4].*;
            };
            egg9_bc7_compress(out[block_x * 16 ..][0..16], &block, uber_level, self.perceptual);
        }
    }
};

/// A block's sixteen texels, RGBA8 in rows, or `null` for bytes no BC7 mode describes.
fn decode(block: *const [16]u8) ?[64]u8 {
    var texels: [64]u8 = undefined;
    return if (egg9_bc7_decode(block, &texels)) texels else null;
}

/// The texel at `x`, `y` of level `level` of a BC7 `image`, decoded.
fn decodeTexel(image: TextureImage, level: u32, x: u32, y: u32) [4]u8 {
    const size = TextureImage.computeLevelSize(image.size, level);
    const across = std.math.divCeil(u32, size.w, 4) catch unreachable;
    const block = image.level(level)[(@as(usize, y / 4) * across + x / 4) * 16 ..][0..16];
    const texels = decode(block).?;
    return texels[((y % 4) * 4 + x % 4) * 4 ..][0..4].*;
}

test "each level is its own texels, its partial blocks included, where the format puts it" {
    // 6×5 then 3×2, each level of one color and the two different: 2×2 blocks, the right column and
    // bottom row of them mostly padding, then one block. A level written at another's offset, or its
    // blocks cut short, decodes to the other color or none.
    const colors = [2][4]u8{ .{ 201, 57, 13, 255 }, .{ 11, 99, 231, 255 } };
    var texels: [6 * 5 * 4 + 3 * 2 * 4]u8 = undefined;
    for (0..texels.len / 4) |at| texels[at * 4 ..][0..4].* = colors[@intFromBool(at >= 30)];
    const image: TextureImage = .{ .format = .rgba8_srgb, .size = .{ .w = 6, .h = 5 }, .levels = 2, .texels = &texels };
    const compressed = try compress(std.testing.allocator, image);
    defer std.testing.allocator.free(compressed.texels);
    try std.testing.expectEqual(TextureImage.Format.bc7_srgb, compressed.format);
    try std.testing.expectEqual(@as(usize, 4 * 16 + 16), compressed.texels.len);
    for (colors, 0..) |color, level| {
        const size = TextureImage.computeLevelSize(image.size, @intCast(level));
        for (0..size.h) |y| for (0..size.w) |x| {
            const got = decodeTexel(compressed, @intCast(level), @intCast(x), @intCast(y));
            for (got, color) |a, b| try std.testing.expect(@abs(@as(i16, a) - b) <= 1);
        };
    }
}

test "a gradient decodes close to its texels, each where it was, the same bytes every time" {
    // 40×24 of a steep diagonal ramp with a varying alpha, linear: every texel decoded within a dozen
    // steps of its own (9 at the encoder's level) — a block compressed from another block's texels, or
    // a row placed at another row, is tens of steps off. Compressed twice, the same bytes: the threads change who compresses a block,
    // never what it becomes.
    const size: TextureImage.Size = .{ .w = 40, .h = 24 };
    var texels: [40 * 24 * 4]u8 = undefined;
    for (0..size.h) |y| for (0..size.w) |x| {
        texels[(y * size.w + x) * 4 ..][0..4].* = .{ @intCast(x * 6), @intCast(y * 10), @intCast((x + y) * 4), @intCast(255 - y * 4) };
    };
    const image: TextureImage = .{ .format = .rgba8_unorm, .size = size, .levels = 1, .texels = &texels };
    const compressed = try compress(std.testing.allocator, image);
    defer std.testing.allocator.free(compressed.texels);
    try std.testing.expectEqual(TextureImage.Format.bc7_unorm, compressed.format);
    var worst: u16 = 0;
    for (0..size.h) |y| for (0..size.w) |x| {
        const got = decodeTexel(compressed, 0, @intCast(x), @intCast(y));
        for (got, texels[(y * size.w + x) * 4 ..][0..4]) |a, b| worst = @max(worst, @abs(@as(i16, a) - b));
    };
    try std.testing.expect(worst <= 12);

    const again = try compress(std.testing.allocator, image);
    defer std.testing.allocator.free(again.texels);
    try std.testing.expectEqualSlices(u8, compressed.texels, again.texels);
}
