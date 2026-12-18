//! A texture's mip levels, made on the CPU from its decoded pixels: each level the one above averaged
//! 2×2, in linear light. Made here, at load, beside the decode (`image_loader.zig`), and uploaded with
//! level 0 in one write (`Gpu.Texture.UploadDesc.chain`). On the CPU rather than by blits on the GPU:
//! `src/runtime/CLAUDE.md`.

const std = @import("std");
const math = @import("math");
const asset = @import("asset");
const core = @import("core");

const computeLevelSize = core.Gpu.Texture.computeLevelSize;
const quantizeChannel = @import("image_loader.zig").quantizeChannel;

/// What an image's texels are, which decides how four of them average into one.
pub const Texels = union(enum) {
    /// RGBA8 color: averaged as light in its color space, weighted by alpha.
    color: asset.texture.ColorSpace,
    /// One byte of distance a texel — a font's page: a plain average. Distances near an edge vary
    /// almost linearly, so their average is close to the distance at the parents' center, which is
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
/// Color is weighted by alpha, so a transparent texel's color — whatever an exporter left there —
/// does not darken an edge; and an `srgb` image is averaged as light (`math.srgbToLinear`), not as its
/// encoded bytes, which would come out too dark. A distance is averaged plainly.
pub fn buildLevels(allocator: std.mem.Allocator, pixels: []const u8, size: math.Size2Du, texels: Texels, levels: u32) std.mem.Allocator.Error![]Level {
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
            // Fully transparent: no color to keep, and none to divide by.
            channel.* = if (alpha == 0) 0 else encode(sum / alpha, color_space);
        }
        out[3] = quantizeChannel(alpha / 4);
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
        child[y * child_size.width + x] = quantizeChannel(sum / 4 / 255);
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
        try std.testing.expectEqual(math.srgbToLinear(@as(f32, @floatFromInt(byte)) / 255), light);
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
    // encoded bytes gives, which reads as a darker gray than the checker it stands for.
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

test "a transparent texel's color does not bleed into its opaque neighbor's" {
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
