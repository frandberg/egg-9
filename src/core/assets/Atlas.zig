const std = @import("std");
const math = @import("math");
const asset = @import("asset");
const Gpu = @import("../gpu/gpu.zig");

const Atlas = @This();

/// A loaded sprite atlas: the page texture, plus its layout resolved into normalised rects.
///
/// This is where the format's pixels become texture coordinates. `src/assets/format/atlas.zig` holds the
/// file format and is pure `std`, so it cannot speak `math`; the conversion has to happen at this
/// boundary rather than there.
page: Gpu.Texture.Handle,
layout: *const asset.atlas,
/// Atlas pixels per world unit: the scale every sprite of it is drawn at (`atlas.MetaData`).
pixels_per_unit: f32,
/// How its sprites are sampled (`atlas.MetaData.filter`).
filter: Gpu.Sampler.Filter,

/// One sprite, ready to draw.
pub const Sprite = struct {
    /// Where to sample in the page, normalised. Already transposed when `rotated`, so this is the
    /// rect the pixels actually occupy.
    uv: math.Rectf,
    /// Where the surviving content sits inside the untrimmed sprite, normalised, in **image
    /// convention** — origin top-left, y increasing downward, matching `uv`. Use `transform` rather
    /// than applying this by hand; world +y is up, so it needs a flip.
    local: math.Rectf,
    /// The sprite's untrimmed pixel size — the bounds it should occupy regardless of what trimming
    /// removed.
    size: math.Size2Du,
    /// The page stores this sprite turned 90° clockwise. Pass to `Renderer2D.Quad.source_rotated`.
    rotated: bool,

    /// The transform to draw this sprite with, given the transform its *untrimmed* bounds would use.
    ///
    /// Trimming strips transparent border, so drawing the content at the untrimmed transform would
    /// stretch it to fill bounds it no longer spans. The content is instead shrunk and offset to sit
    /// exactly where it did before the border was removed — which is what makes a trimmed and an
    /// untrimmed export of the same art render identically.
    ///
    /// The unit quad spans [-0.5, 0.5] with +y up, while `local` counts y downward from the top, so
    /// the vertical centre is `0.5 - (y + h/2)` where the horizontal one is `(x + w/2) - 0.5`. That
    /// asymmetry is the flip, and it lives here so no caller has to rediscover it.
    pub fn transform(self: Sprite, base: math.Transform2D) math.Transform2D {
        const centre_x = (self.local.origin.x + self.local.size.width * 0.5) - 0.5;
        const centre_y = 0.5 - (self.local.origin.y + self.local.size.height * 0.5);

        // Scaled into the base's units, then turned by its rotation — otherwise a rotated sprite's
        // trimmed content drifts off its own centre.
        const scaled_x = centre_x * base.scale.x;
        const scaled_y = centre_y * base.scale.y;
        const cos = @cos(base.rotation);
        const sin = @sin(base.rotation);

        var result = base;
        result.scale.x = base.scale.x * self.local.size.width;
        result.scale.y = base.scale.y * self.local.size.height;
        result.translation.x = base.translation.x + scaled_x * cos - scaled_y * sin;
        result.translation.y = base.translation.y + scaled_x * sin + scaled_y * cos;
        return result;
    }

    /// Where the page's pixels go at the sprite's top-left, top-right, bottom-right and bottom-left
    /// corners when it is drawn upright — what an image drawn by a UI needs, since an image's two
    /// corners cannot say a rotation.
    ///
    /// The page holds a rotated sprite turned 90° clockwise (`asset.atlas.Frame.rotated`), so its
    /// upright top-left is the page rect's top-right, and each corner after it one step on: the CPU
    /// copy of the shift the sprite pass makes per vertex (`batch.vert`'s `(corner + 3) % 4`, whose
    /// corners go the other way round). It was written in the editor first.
    pub fn pageCorners(self: Sprite) [4]math.Vec2f {
        const left = self.uv.origin.x;
        const top = self.uv.origin.y;
        const right = left + self.uv.size.width;
        const bottom = top + self.uv.size.height;
        const page = [4]math.Vec2f{
            .{ .x = left, .y = top },
            .{ .x = right, .y = top },
            .{ .x = right, .y = bottom },
            .{ .x = left, .y = bottom },
        };
        if (!self.rotated) return page;
        return .{ page[1], page[2], page[3], page[0] };
    }
};

pub fn spriteCount(self: Atlas) u32 {
    return @intCast(self.layout.frames.len);
}

/// The sprite at `index`, or `null` if the atlas has no such sprite.
///
/// Indices come from the generated `<atlas>_sprites` namespace, so an out-of-range one normally
/// means the layout changed without the build being re-run.
pub fn sprite(self: Atlas, index: u32) ?Sprite {
    if (index >= self.layout.frames.len) return null;
    const frame = self.layout.frames[index];

    const page_width: f32 = @floatFromInt(self.layout.meta.size.w);
    const page_height: f32 = @floatFromInt(self.layout.meta.size.h);
    const footprint = frame.pageFootprint();

    const content = frame.contentRect();
    const untrimmed = frame.untrimmedSize();
    const untrimmed_width: f32 = @floatFromInt(untrimmed.w);
    const untrimmed_height: f32 = @floatFromInt(untrimmed.h);

    return .{
        .uv = .{
            .origin = .{
                .x = @as(f32, @floatFromInt(frame.frame.x)) / page_width,
                .y = @as(f32, @floatFromInt(frame.frame.y)) / page_height,
            },
            .size = .{
                .width = @as(f32, @floatFromInt(footprint.w)) / page_width,
                .height = @as(f32, @floatFromInt(footprint.h)) / page_height,
            },
        },
        .local = .{
            .origin = .{
                .x = @as(f32, @floatFromInt(content.x)) / untrimmed_width,
                .y = @as(f32, @floatFromInt(content.y)) / untrimmed_height,
            },
            .size = .{
                .width = @as(f32, @floatFromInt(content.w)) / untrimmed_width,
                .height = @as(f32, @floatFromInt(content.h)) / untrimmed_height,
            },
        },
        .size = .{ .width = untrimmed.w, .height = untrimmed.h },
        .rotated = frame.rotated,
    };
}

/// The index of the sprite with this name, for callers choosing from data rather than by a
/// generated constant. A linear scan — see `asset.atlas.find`.
pub fn find(self: Atlas, name: []const u8) ?u32 {
    return self.layout.find(name);
}

/// The frame-shapes fixture (`frame_shapes_test_atlas.json`): plain, trimmed, rotated, and rotated-and-
/// trimmed frames, the conventions this engine picks rather than reads from the format.
const test_layout_json = @embedFile("atlas_test_layout");

fn testAtlas(allocator: std.mem.Allocator) !Atlas {
    const layout = try allocator.create(asset.atlas);
    layout.* = try asset.atlas.parse(allocator, test_layout_json);
    return .{ .page = .next(), .layout = layout, .pixels_per_unit = 100, .filter = .linear };
}

fn expectApprox(expected: f32, actual: f32) !void {
    try std.testing.expectApproxEqAbs(expected, actual, 1e-5);
}

test "an untrimmed, unrotated sprite maps straight onto its page rect" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const atlas = try testAtlas(arena.allocator());

    const plain = atlas.sprite(atlas.find("plain").?).?;
    try expectApprox(0.0, plain.uv.origin.x);
    try expectApprox(0.0, plain.uv.origin.y);
    try expectApprox(30.0 / 64.0, plain.uv.size.width);
    try expectApprox(30.0 / 64.0, plain.uv.size.height);
    try std.testing.expect(!plain.rotated);

    // Nothing was trimmed, so the content fills its bounds and the transform is the one it was given.
    const base: math.Transform2D = .{
        .translation = .{ .x = 0.25, .y = -0.5, .z = 0.1 },
        .rotation = 0,
        .scale = .{ .x = 0.3, .y = 0.3 },
    };
    const placed = plain.transform(base);
    try expectApprox(base.translation.x, placed.translation.x);
    try expectApprox(base.translation.y, placed.translation.y);
    try expectApprox(base.scale.x, placed.scale.x);
    try expectApprox(base.scale.y, placed.scale.y);
}

test "a rotated sprite's uv is its page footprint, not its frame" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const atlas = try testAtlas(arena.allocator());

    const turned = atlas.sprite(atlas.find("rotated").?).?;
    try std.testing.expect(turned.rotated);

    // The frame declares 12x26 — the *unrotated* sprite — while the pixels occupy 26x12 in the
    // page. Reading `frame` literally here is the mistake this pins down.
    try expectApprox(26.0 / 64.0, turned.uv.size.width);
    try expectApprox(12.0 / 64.0, turned.uv.size.height);
    try expectApprox(0.0, turned.uv.origin.x);
    try expectApprox(32.0 / 64.0, turned.uv.origin.y);

    // The sprite is still 12 wide and 26 tall to everyone above this layer.
    try std.testing.expectEqual(@as(u32, 12), turned.size.width);
    try std.testing.expectEqual(@as(u32, 26), turned.size.height);
}

test "a trimmed sprite keeps its untrimmed bounds and offsets its content upward" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const atlas = try testAtlas(arena.allocator());

    const plain = atlas.sprite(atlas.find("plain").?).?;
    const trimmed = atlas.sprite(atlas.find("trimmed").?).?;

    // Both came from a 30x30 sprite, so a caller sizing by `size` gives them identical bounds even
    // though the trimmed one stores 20x14 of pixels.
    try std.testing.expectEqual(plain.size, trimmed.size);

    const base: math.Transform2D = .{
        .translation = .{ .x = 0, .y = 0, .z = 0 },
        .rotation = 0,
        .scale = .{ .x = 0.3, .y = 0.3 },
    };
    const placed = trimmed.transform(base);

    // Content is 20 wide with 5px margins either side, so it stays horizontally centred.
    try expectApprox(0.0, placed.translation.x);
    // Vertically it has 4px above and 12px below, so it sits *above* centre. `spriteSourceSize.y`
    // counts downward from the sprite's top while world +y is up — get that flip backwards and this
    // is -0.04 instead, which is the whole reason this expectation is signed.
    try expectApprox(0.04, placed.translation.y);

    try expectApprox(0.3 * 20.0 / 30.0, placed.scale.x);
    try expectApprox(0.3 * 14.0 / 30.0, placed.scale.y);
}

test "an out of range sprite index misses rather than reading past the layout" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const atlas = try testAtlas(arena.allocator());

    try std.testing.expectEqual(@as(u32, 4), atlas.spriteCount());
    try std.testing.expectEqual(@as(?Sprite, null), atlas.sprite(4));
    try std.testing.expectEqual(@as(?u32, null), atlas.find("absent"));
}

fn cornerTestSprite(rotated: bool) Sprite {
    return .{
        .uv = .{ .origin = .{ .x = 0.25, .y = 0.5 }, .size = .{ .width = 0.25, .height = 0.125 } },
        .local = .{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 1, .height = 1 } },
        .size = .{ .width = 16, .height = 32 },
        .rotated = rotated,
    };
}

test "an upright sprite's page corners are its page rect's" {
    const corners = cornerTestSprite(false).pageCorners();
    try std.testing.expectEqual(math.Vec2f{ .x = 0.25, .y = 0.5 }, corners[0]);
    try std.testing.expectEqual(math.Vec2f{ .x = 0.5, .y = 0.625 }, corners[2]);
}

test "a sprite stored turned clockwise has its top-left at the page rect's top-right" {
    const corners = cornerTestSprite(true).pageCorners();
    // Turning the stored pixels back anticlockwise: what is now at the page's top-right was the
    // sprite's top-left, its bottom-right the sprite's top-right, and so on round.
    try std.testing.expectEqual(math.Vec2f{ .x = 0.5, .y = 0.5 }, corners[0]);
    try std.testing.expectEqual(math.Vec2f{ .x = 0.5, .y = 0.625 }, corners[1]);
    try std.testing.expectEqual(math.Vec2f{ .x = 0.25, .y = 0.625 }, corners[2]);
    try std.testing.expectEqual(math.Vec2f{ .x = 0.25, .y = 0.5 }, corners[3]);
}
