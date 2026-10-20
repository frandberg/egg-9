const std = @import("std");
const math = @import("math");
const asset = @import("asset");
const Gpu = @import("../gpu/gpu.zig");

const Font = @This();

/// A loaded font: its distance-field page, and the layout that places each glyph in it.
///
/// Where the format's page pixels become texture coordinates, as `Atlas` is for sprites:
/// `src/assets/format/FontLayout.zig` is pure `std` and cannot speak `math`.
page: Gpu.Texture.Handle,
layout: *const asset.FontLayout,

pub const Glyph = struct {
    /// How far the pen moves past it, in em.
    advance: f32,
    /// `null` for a glyph that draws nothing — a space.
    ink: ?Ink,

    pub const Ink = struct {
        /// The quad's box relative to the pen, in em, y up — the field's padding included.
        plane: math.AABB2f,
        /// Where to sample in the page, normalised, top-left origin.
        uv: math.Rectf,
    };
};

/// The glyph for `codepoint`, or `null` when the font has none.
pub fn findGlyph(self: Font, codepoint: u21) ?Glyph {
    const found = self.layout.find(codepoint) orelse return null;
    const ink = found.ink orelse return .{ .advance = found.advance, .ink = null };
    const page_width: f32 = @floatFromInt(self.layout.page_size.w);
    const page_height: f32 = @floatFromInt(self.layout.page_size.h);
    return .{
        .advance = found.advance,
        .ink = .{
            .plane = .{
                .min = .{ .x = ink.plane.left, .y = ink.plane.bottom },
                .max = .{ .x = ink.plane.right, .y = ink.plane.top },
            },
            .uv = .{
                .origin = .{
                    .x = @as(f32, @floatFromInt(ink.rect.x)) / page_width,
                    .y = @as(f32, @floatFromInt(ink.rect.y)) / page_height,
                },
                .size = .{
                    .width = @as(f32, @floatFromInt(ink.rect.w)) / page_width,
                    .height = @as(f32, @floatFromInt(ink.rect.h)) / page_height,
                },
            },
        },
    };
}

/// How much closer (negative) or further `right` sits after `left` than their advances say, in em.
pub fn findKerning(self: Font, left: u21, right: u21) f32 {
    return self.layout.findKerning(left, right);
}

test "a glyph's page rect becomes texture coordinates, and its plane a box" {
    const layout: asset.FontLayout = .{
        .page = "page.png",
        .page_size = .{ .w = 64, .h = 32 },
        .bake_size = 16,
        .distance_range = 4,
        .line_height = 1.2,
        .ascent = 0.9,
        .descent = -0.3,
        .glyphs = &.{
            .{ .codepoint = ' ', .advance = 0.25 },
            .{ .codepoint = 'A', .advance = 0.5, .ink = .{ .plane = .{ .left = -0.125, .bottom = -0.25, .right = 0.625, .top = 0.75 }, .rect = .{ .x = 16, .y = 8, .w = 12, .h = 16 } } },
        },
    };
    const font: Font = .{ .page = .next(), .layout = &layout };

    const a = font.findGlyph('A').?;
    try std.testing.expectEqual(@as(f32, 0.5), a.advance);
    try std.testing.expectEqual(math.Rectf{ .origin = .{ .x = 0.25, .y = 0.25 }, .size = .{ .width = 0.1875, .height = 0.5 } }, a.ink.?.uv);
    try std.testing.expectEqual(math.Vec2f{ .x = -0.125, .y = -0.25 }, a.ink.?.plane.min);
    try std.testing.expectEqual(math.Vec2f{ .x = 0.625, .y = 0.75 }, a.ink.?.plane.max);

    try std.testing.expectEqual(@as(?Glyph.Ink, null), font.findGlyph(' ').?.ink);
    try std.testing.expectEqual(@as(?Glyph, null), font.findGlyph('B'));
}
