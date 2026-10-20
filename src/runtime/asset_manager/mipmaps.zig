//! A texture's mip levels, made on the CPU from its decoded pixels: each level the one above averaged
//! 2×2, in linear light. Made here, at load, beside the decode (`image_loader.zig`), and uploaded with
//! level 0 in one write (`Gpu.Texture.UploadDesc.chain`).
//!
//! **Not a blit chain on the GPU, which was the plan once.** `vkCmdBlitImage` needs a graphics-capable
//! queue, and uploads run on a transfer-only family where a device has one; blitting on the graphics
//! queue would tie uploads back to frames. The CPU already holds the pixels — a box filter is a few
//! milliseconds for a page — and a copy per level works on any queue. Build time is the home for it
//! once textures are compressed, since a compressed format cannot be filtered at load.

const std = @import("std");
const math = @import("math");
const asset = @import("asset");
const core = @import("core");

const computeLevelSize = core.Gpu.Texture.computeLevelSize;

/// What an image's texels are, which decides how four of them average into one.
pub const Texels = union(enum) {
    /// RGBA8 colour: averaged as light in its colour space, weighted by alpha.
    color: asset.texture.ColorSpace,
    /// One byte of distance a texel — a font's page: a plain average. Distances near an edge vary
    /// almost linearly, so their average is close to the distance at the parents' centre, which is
    /// what a coarser field should hold.
    distance,

    pub fn bytesPerTexel(self: Texels) usize {
        return switch (self) {
            .color => 4,
            .distance => 1,
        };
    }
};

/// One level below the first: its pixels, tight rows.
pub const Level = struct {
    pixels: []u8,
    size: math.Size2Du,
};

/// Levels `1..levels` of an image whose level 0 is `pixels`, each in `allocator`; level 0 is the
/// caller's own. Free with `freeLevels`.
///
/// Each texel is its four parents averaged. A side that halves from an odd length drops its last row
/// or column, and one already 1 keeps it — the usual box filter, whose levels are `computeLevelSize`'s.
/// Colour is weighted by alpha, so a transparent texel's colour — whatever an exporter left there —
/// does not darken an edge; and an `srgb` image is averaged as light (`math.srgbToLinear`), not as its
/// encoded bytes, which would come out too dark. A distance is averaged plainly.
pub fn buildLevels(allocator: std.mem.Allocator, pixels: []const u8, size: math.Size2Du, texels: Texels, levels: u32) ![]Level {
    const texel_bytes = texels.bytesPerTexel();
    std.debug.assert(pixels.len == @as(usize, size.width) * size.height * texel_bytes);
    if (levels <= 1) return &.{};
    const built = try allocator.alloc(Level, levels - 1);
    var made: usize = 0;
    errdefer {
        for (built[0..made]) |level| allocator.free(level.pixels);
        allocator.free(built);
    }

    var parent = pixels;
    var parent_size = size;
    for (built, 1..) |*level, index| {
        const child_size = computeLevelSize(size, @intCast(index));
        const child = try allocator.alloc(u8, @as(usize, child_size.width) * child_size.height * texel_bytes);
        switch (texels) {
            .color => |color_space| downsample(parent, parent_size, child, child_size, color_space),
            .distance => downsampleDistance(parent, parent_size, child, child_size),
        }
        level.* = .{ .pixels = child, .size = child_size };
        made += 1;
        parent = child;
        parent_size = child_size;
    }
    return built;
}

pub fn freeLevels(allocator: std.mem.Allocator, levels: []Level) void {
    for (levels) |level| allocator.free(level.pixels);
    allocator.free(levels);
}

fn downsample(parent: []const u8, parent_size: math.Size2Du, child: []u8, child_size: math.Size2Du, color_space: asset.texture.ColorSpace) void {
    for (0..child_size.height) |y| for (0..child_size.width) |x| {
        var light: [3]f32 = .{ 0, 0, 0 };
        var alpha: f32 = 0;
        for ([_]usize{ 0, 1 }) |dy| for ([_]usize{ 0, 1 }) |dx| {
            const px = @min(x * 2 + dx, parent_size.width - 1);
            const py = @min(y * 2 + dy, parent_size.height - 1);
            const texel = parent[(py * parent_size.width + px) * 4 ..][0..4];
            const a = @as(f32, @floatFromInt(texel[3])) / 255;
            for (&light, texel[0..3]) |*sum, channel| sum.* += decode(channel, color_space) * a;
            alpha += a;
        };
        const out = child[(y * child_size.width + x) * 4 ..][0..4];
        for (out[0..3], light) |*channel, sum| {
            // Fully transparent: no colour to keep, and none to divide by.
            channel.* = if (alpha == 0) 0 else encode(sum / alpha, color_space);
        }
        out[3] = toByte(alpha / 4);
    };
}

fn downsampleDistance(parent: []const u8, parent_size: math.Size2Du, child: []u8, child_size: math.Size2Du) void {
    for (0..child_size.height) |y| for (0..child_size.width) |x| {
        var sum: f32 = 0;
        for ([_]usize{ 0, 1 }) |dy| for ([_]usize{ 0, 1 }) |dx| {
            const px = @min(x * 2 + dx, parent_size.width - 1);
            const py = @min(y * 2 + dy, parent_size.height - 1);
            sum += @floatFromInt(parent[py * parent_size.width + px]);
        };
        child[y * child_size.width + x] = toByte(sum / 4 / 255);
    };
}

fn decode(channel: u8, color_space: asset.texture.ColorSpace) f32 {
    const value = @as(f32, @floatFromInt(channel)) / 255;
    return switch (color_space) {
        .srgb => math.srgbToLinear(value),
        .linear => value,
    };
}

fn encode(value: f32, color_space: asset.texture.ColorSpace) u8 {
    return toByte(switch (color_space) {
        .srgb => math.linearToSrgb(value),
        .linear => value,
    });
}

fn toByte(value: f32) u8 {
    return @intFromFloat(@round(@min(@max(value, 0), 1) * 255));
}

test "a sRGB checker averages to half its light, encoded 188; the same bytes as linear average to 128" {
    const checker = [_]u8{
        0,   0,   0,   255, 255, 255, 255, 255,
        255, 255, 255, 255, 0,   0,   0,   255,
    };
    const size: math.Size2Du = .{ .width = 2, .height = 2 };
    const srgb = try buildLevels(std.testing.allocator, &checker, size, .{ .color = .srgb }, 2);
    defer freeLevels(std.testing.allocator, srgb);
    try std.testing.expectEqual(math.Size2Du{ .width = 1, .height = 1 }, srgb[0].size);
    // Half the light, 0.5 linear, is sRGB 0.735: 188 of 255 — not the 128 that averaging the
    // encoded bytes gives, which reads as a darker grey than the checker it stands for.
    try std.testing.expectEqualSlices(u8, &.{ 188, 188, 188, 255 }, srgb[0].pixels);

    const linear = try buildLevels(std.testing.allocator, &checker, size, .{ .color = .linear }, 2);
    defer freeLevels(std.testing.allocator, linear);
    try std.testing.expectEqualSlices(u8, &.{ 128, 128, 128, 255 }, linear[0].pixels);
}

test "sRGB is averaged as light, not as its bytes: black and sRGB 188 average to 137" {
    // sRGB 188 is 0.503 of the light; with black, 0.2515, which encodes as 137. Averaging the bytes
    // gives 94, and decoding without re-encoding 163 — so each half of the round trip shows. Black and
    // white could not: both curves leave 0 and 1 where they are.
    const pair = [_]u8{
        0,   0,   0,   255, 188, 188, 188, 255,
        188, 188, 188, 255, 0,   0,   0,   255,
    };
    const levels = try buildLevels(std.testing.allocator, &pair, .{ .width = 2, .height = 2 }, .{ .color = .srgb }, 2);
    defer freeLevels(std.testing.allocator, levels);
    try std.testing.expectEqualSlices(u8, &.{ 137, 137, 137, 255 }, levels[0].pixels);
}

test "a transparent texel's colour does not bleed into its opaque neighbour's" {
    // One opaque red texel among three transparent black ones: red at a quarter of the coverage, not a
    // quarter-bright red.
    const sprite = [_]u8{
        255, 0, 0, 255, 0, 0, 0, 0,
        0,   0, 0, 0,   0, 0, 0, 0,
    };
    const levels = try buildLevels(std.testing.allocator, &sprite, .{ .width = 2, .height = 2 }, .{ .color = .srgb }, 2);
    defer freeLevels(std.testing.allocator, levels);
    try std.testing.expectEqualSlices(u8, &.{ 255, 0, 0, 64 }, levels[0].pixels);
}

test "levels follow computeLevelSize down to 1×1, an odd side dropping its last column" {
    // 3×1: level 1 is 1×1, the average of the first two texels; the third is dropped.
    const row = [_]u8{ 0, 0, 0, 255, 0, 0, 0, 255, 255, 255, 255, 255 };
    const levels = try buildLevels(std.testing.allocator, &row, .{ .width = 3, .height = 1 }, .{ .color = .linear }, 2);
    defer freeLevels(std.testing.allocator, levels);
    try std.testing.expectEqualSlices(u8, &.{ 0, 0, 0, 255 }, levels[0].pixels);

    const page: math.Size2Du = .{ .width = 8, .height = 2 };
    const blank: [8 * 2 * 4]u8 = @splat(0);
    const chain = try buildLevels(std.testing.allocator, &blank, page, .{ .color = .srgb }, core.Gpu.Texture.countLevels(page));
    defer freeLevels(std.testing.allocator, chain);
    try std.testing.expectEqual(@as(usize, 3), chain.len);
    try std.testing.expectEqual(math.Size2Du{ .width = 1, .height = 1 }, chain[2].size);
}

test "a distance is averaged plainly, neither weighted nor decoded" {
    // An edge between two columns, 64 outside and 192 inside: the coarser texel straddling it reads 128,
    // the edge.
    const field = [_]u8{ 64, 192, 64, 192 };
    const levels = try buildLevels(std.testing.allocator, &field, .{ .width = 2, .height = 2 }, .distance, 2);
    defer freeLevels(std.testing.allocator, levels);
    try std.testing.expectEqualSlices(u8, &.{128}, levels[0].pixels);

    const uneven = [_]u8{ 0, 255, 255, 255 };
    const more = try buildLevels(std.testing.allocator, &uneven, .{ .width = 2, .height = 2 }, .distance, 2);
    defer freeLevels(std.testing.allocator, more);
    try std.testing.expectEqualSlices(u8, &.{191}, more[0].pixels);
}
