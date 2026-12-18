//! A texture's mip levels, made from its level 0: each level the one above averaged 2×2, in linear
//! light. Made at bake time, into the chain the baked file holds (`texture.zig`), so a load uploads
//! every level as it reads them. On the CPU rather than by blits on the GPU:
//! `src/tools/asset_baker/CLAUDE.md`.

const std = @import("std");
const math = @import("math");
const asset = @import("asset");

const TextureImage = asset.TextureImage;
const quantizeChannel = @import("image.zig").quantizeChannel;

/// What an image's texels are, which decides how four of them average into one.
pub const Texels = union(enum) {
    /// RGBA8 color: averaged as light in its color space, weighted by alpha.
    color: asset.texture.ColorSpace,
    /// One byte of distance a texel — a font's page: a plain average. Distances near an edge vary
    /// almost linearly, so their average is close to the distance at the parents' center, which is
    /// what a coarser field should hold.
    distance,

    /// The texel format a texture of these is baked as.
    pub fn format(self: Texels) TextureImage.Format {
        return switch (self) {
            .color => |color_space| switch (color_space) {
                .srgb => .rgba8_srgb,
                .linear => .rgba8_unorm,
            },
            .distance => .r8_unorm,
        };
    }
};

/// Levels `1..levels` of a texture `size` at level 0, written into `chain` after level 0, which the
/// caller has written at its start: `chain` holds every level, as `TextureImage.countBytes` counts
/// them.
///
/// Each texel is its four parents averaged. A side that halves from an odd length drops its last row
/// or column, and one already 1 keeps it — the usual box filter, whose levels are
/// `TextureImage.computeLevelSize`'s. Color is weighted by alpha, so a transparent texel's color —
/// whatever an exporter left there — does not darken an edge; and an `srgb` image is averaged as light
/// (`math.srgbToLinear`), not as its encoded bytes, which would come out too dark. A distance is
/// averaged plainly.
pub fn makeLevels(chain: []u8, size: TextureImage.Size, texels: Texels, levels: u32) void {
    const format = texels.format();
    std.debug.assert(chain.len == TextureImage.countBytes(format, size, levels));
    var parent_at: usize = 0;
    var parent_size = size;
    for (1..levels) |index| {
        const parent_len = @as(usize, parent_size.w) * parent_size.h * format.bytesPerTexel();
        const child_size = TextureImage.computeLevelSize(size, @intCast(index));
        const child_len = @as(usize, child_size.w) * child_size.h * format.bytesPerTexel();
        const parent = chain[parent_at..][0..parent_len];
        const child = chain[parent_at + parent_len ..][0..child_len];
        switch (texels) {
            .color => |color_space| downsample(parent, parent_size, child, child_size, color_space),
            .distance => downsampleDistance(parent, parent_size, child, child_size),
        }
        parent_at += parent_len;
        parent_size = child_size;
    }
}

fn downsample(parent: []const u8, parent_size: TextureImage.Size, child: []u8, child_size: TextureImage.Size, color_space: asset.texture.ColorSpace) void {
    for (0..child_size.h) |y| for (0..child_size.w) |x| {
        var light: [3]f32 = .{ 0, 0, 0 };
        var alpha: f32 = 0;
        for ([_]usize{ 0, 1 }) |dy| for ([_]usize{ 0, 1 }) |dx| {
            const px = @min(x * 2 + dx, parent_size.w - 1);
            const py = @min(y * 2 + dy, parent_size.h - 1);
            const texel = parent[(py * parent_size.w + px) * 4 ..][0..4];
            const a = @as(f32, @floatFromInt(texel[3])) / 255;
            for (&light, texel[0..3]) |*sum, channel| sum.* += decode(channel, color_space) * a;
            alpha += a;
        };
        const out = child[(y * child_size.w + x) * 4 ..][0..4];
        for (out[0..3], light) |*channel, sum| {
            // Fully transparent: no color to keep, and none to divide by.
            channel.* = if (alpha == 0) 0 else encode(sum / alpha, color_space);
        }
        out[3] = quantizeChannel(alpha / 4);
    };
}

fn downsampleDistance(parent: []const u8, parent_size: TextureImage.Size, child: []u8, child_size: TextureImage.Size) void {
    for (0..child_size.h) |y| for (0..child_size.w) |x| {
        var sum: f32 = 0;
        for ([_]usize{ 0, 1 }) |dy| for ([_]usize{ 0, 1 }) |dx| {
            const px = @min(x * 2 + dx, parent_size.w - 1);
            const py = @min(y * 2 + dy, parent_size.h - 1);
            sum += @floatFromInt(parent[py * parent_size.w + px]);
        };
        child[y * child_size.w + x] = quantizeChannel(sum / 4 / 255);
    };
}

fn decode(channel: u8, color_space: asset.texture.ColorSpace) f32 {
    return switch (color_space) {
        .srgb => srgb_light[channel],
        .linear => @as(f32, @floatFromInt(channel)) / 255,
    };
}

fn encode(value: f32, color_space: asset.texture.ColorSpace) u8 {
    return switch (color_space) {
        .srgb => encodeSrgb(value),
        .linear => quantizeChannel(value),
    };
}

/// Each sRGB byte's light (`math.srgbToLinear`), by table: a `pow` per channel is most of what mipping
/// a page costs.
const srgb_light: [256]f32 = table: {
    @setEvalBranchQuota(100_000);
    var light: [256]f32 = undefined;
    for (&light, 0..) |*value, byte| value.* = math.srgbToLinear(@as(f32, @floatFromInt(byte)) / 255);
    break :table light;
};

/// The light at which each sRGB byte after the first begins: `k + 1` is the nearest byte from
/// `srgb_steps[k]` up, where `math.linearToSrgb` reaches `k + 0.5` of 255.
const srgb_steps: [255]f32 = table: {
    @setEvalBranchQuota(100_000);
    var steps: [255]f32 = undefined;
    for (&steps, 0..) |*step, byte| step.* = math.srgbToLinear((@as(f32, @floatFromInt(byte)) + 0.5) / 255);
    break :table steps;
};

/// The sRGB byte nearest a light in `[0, 1]`, clamped — `quantizeChannel(math.linearToSrgb(value))` —
/// as the number of bytes' steps at or below it, searched in eight comparisons rather than a `pow`.
fn encodeSrgb(value: f32) u8 {
    var low: usize = 0;
    var high: usize = srgb_steps.len;
    while (low < high) {
        const middle = (low + high) / 2;
        if (srgb_steps[middle] <= value) low = middle + 1 else high = middle;
    }
    return @intCast(low);
}

test "sRGB by table is the curve: each byte's light, and the byte nearest any light" {
    for (srgb_light, 0..) |light, byte| {
        // Made at compile time, whose `pow` may differ from the target's in the last bit.
        try std.testing.expectApproxEqRel(math.srgbToLinear(@as(f32, @floatFromInt(byte)) / 255), light, 1e-6);
        try std.testing.expectEqual(@as(u8, @intCast(byte)), encodeSrgb(light));
    }
    // Every light a step of 2^-20 apart, and past either end: the search lands where rounding the
    // curve does — off by one, every mip level drifts a shade — except a light the curve puts within
    // its own float error of halfway between two bytes, where either is as near.
    var index: u32 = 0;
    while (index <= 1 << 20) : (index += 1) {
        const light = @as(f32, @floatFromInt(index)) / (1 << 20);
        const encoded = math.linearToSrgb(light) * 255;
        const curve = quantizeChannel(encoded / 255);
        const searched = encodeSrgb(light);
        if (searched == curve) continue;
        try std.testing.expect(@abs(encoded - @round(encoded - 0.5) - 0.5) < 1e-4);
        try std.testing.expect(@max(searched, curve) - @min(searched, curve) == 1);
    }
    try std.testing.expectEqual(@as(u8, 0), encodeSrgb(-0.5));
    try std.testing.expectEqual(@as(u8, 255), encodeSrgb(1.5));
}

/// The texture `makeLevels` makes of `level0`, its texels in `std.testing.allocator`.
fn makeTestChain(level0: []const u8, size: TextureImage.Size, texels: Texels, levels: u32) !TextureImage {
    const chain = try std.testing.allocator.alloc(u8, TextureImage.countBytes(texels.format(), size, levels));
    @memcpy(chain[0..level0.len], level0);
    makeLevels(chain, size, texels, levels);
    return .{ .format = texels.format(), .size = size, .levels = levels, .texels = chain };
}

test "a sRGB checker averages to half its light, encoded 188; the same bytes as linear average to 128" {
    const checker = [_]u8{
        0,   0,   0,   255, 255, 255, 255, 255,
        255, 255, 255, 255, 0,   0,   0,   255,
    };
    const size: TextureImage.Size = .{ .w = 2, .h = 2 };
    const srgb = try makeTestChain(&checker, size, .{ .color = .srgb }, 2);
    defer std.testing.allocator.free(srgb.texels);
    // Half the light, 0.5 linear, is sRGB 0.735: 188 of 255 — not the 128 that averaging the
    // encoded bytes gives, which reads as a darker gray than the checker it stands for.
    try std.testing.expectEqualSlices(u8, &.{ 188, 188, 188, 255 }, srgb.level(1));
    // Level 0 is left as it was written.
    try std.testing.expectEqualSlices(u8, &checker, srgb.level(0));

    const linear = try makeTestChain(&checker, size, .{ .color = .linear }, 2);
    defer std.testing.allocator.free(linear.texels);
    try std.testing.expectEqualSlices(u8, &.{ 128, 128, 128, 255 }, linear.level(1));
}

test "sRGB is averaged as light, not as its bytes: black and sRGB 188 average to 137" {
    // sRGB 188 is 0.503 of the light; with black, 0.2515, which encodes as 137. Averaging the bytes
    // gives 94, and decoding without re-encoding 163 — so each half of the round trip shows. Black and
    // white could not: both curves leave 0 and 1 where they are.
    const pair = [_]u8{
        0,   0,   0,   255, 188, 188, 188, 255,
        188, 188, 188, 255, 0,   0,   0,   255,
    };
    const image = try makeTestChain(&pair, .{ .w = 2, .h = 2 }, .{ .color = .srgb }, 2);
    defer std.testing.allocator.free(image.texels);
    try std.testing.expectEqualSlices(u8, &.{ 137, 137, 137, 255 }, image.level(1));
}

test "a transparent texel's color does not bleed into its opaque neighbor's" {
    // One opaque red texel among three transparent black ones: red at a quarter of the coverage, not a
    // quarter-bright red.
    const sprite = [_]u8{
        255, 0, 0, 255, 0, 0, 0, 0,
        0,   0, 0, 0,   0, 0, 0, 0,
    };
    const image = try makeTestChain(&sprite, .{ .w = 2, .h = 2 }, .{ .color = .srgb }, 2);
    defer std.testing.allocator.free(image.texels);
    try std.testing.expectEqualSlices(u8, &.{ 255, 0, 0, 64 }, image.level(1));
}

test "levels follow computeLevelSize down to 1×1, an odd side dropping its last column" {
    // 3×1: level 1 is 1×1, the average of the first two texels; the third is dropped.
    const row = [_]u8{ 0, 0, 0, 255, 0, 0, 0, 255, 255, 255, 255, 255 };
    const image = try makeTestChain(&row, .{ .w = 3, .h = 1 }, .{ .color = .linear }, 2);
    defer std.testing.allocator.free(image.texels);
    try std.testing.expectEqualSlices(u8, &.{ 0, 0, 0, 255 }, image.level(1));

    // 8×2 to 1×1 in four levels, each made from the one above: a level read from level 0 rather than
    // its parent sees the wrong texels in a gradient.
    var page: [8 * 2 * 4]u8 = undefined;
    for (0..16) |at| page[at * 4 ..][0..4].* = .{ @intCast(at * 16), 0, 0, 255 };
    const size: TextureImage.Size = .{ .w = 8, .h = 2 };
    const chain = try makeTestChain(&page, size, .{ .color = .linear }, TextureImage.countLevels(size));
    defer std.testing.allocator.free(chain.texels);
    try std.testing.expectEqual(@as(u32, 4), chain.levels);
    // Level 1, 4×1: each the average of a 2×2 block, its two rows 128 apart: (0 + 16 + 128 + 144) / 4 = 72.
    try std.testing.expectEqualSlices(u8, &.{ 72, 0, 0, 255 }, chain.level(1)[0..4]);
    // Level 2, 2×1: 72 and 104 average to 88. Level 3, 1×1: 88 and 152 to 120.
    try std.testing.expectEqualSlices(u8, &.{ 88, 0, 0, 255 }, chain.level(2)[0..4]);
    try std.testing.expectEqualSlices(u8, &.{ 120, 0, 0, 255 }, chain.level(3));
}

test "a distance is averaged plainly, neither weighted nor decoded" {
    // An edge between two columns, 64 outside and 192 inside: the coarser texel straddling it reads 128,
    // the edge.
    const field = [_]u8{ 64, 192, 64, 192 };
    const image = try makeTestChain(&field, .{ .w = 2, .h = 2 }, .distance, 2);
    defer std.testing.allocator.free(image.texels);
    try std.testing.expectEqualSlices(u8, &.{128}, image.level(1));

    const uneven = [_]u8{ 0, 255, 255, 255 };
    const more = try makeTestChain(&uneven, .{ .w = 2, .h = 2 }, .distance, 2);
    defer std.testing.allocator.free(more.texels);
    try std.testing.expectEqualSlices(u8, &.{191}, more.level(1));
}
