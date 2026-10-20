//! What every packed page shares — an atlas's and a font's: rectangles in one image, the page named
//! beside the file that lays it out, and how deep it may be mipped before what is packed bleeds
//! together. One statement of each, which both formats call.

const std = @import("std");

/// A region of a page, in pixels from its top-left corner.
pub const Rect = struct { x: u32, y: u32, w: u32, h: u32 };
pub const Size = struct { w: u32, h: u32 };

/// Whether a page named relative to its layout stays beside it: not absolute and no `..` component.
/// The name is joined onto the layout's directory (`artifact_path.pagePath`) and used as a real path
/// by the build and the loader, so an escape would reach outside the artifact root.
pub fn staysBeside(page: []const u8) bool {
    if (std.fs.path.isAbsolute(page)) return false;
    var parts = std.mem.splitAny(u8, page, "/\\");
    while (parts.next()) |part| {
        if (std.mem.eql(u8, part, "..")) return false;
    }
    return true;
}

/// The gap between two regions: along whichever axis separates them, 0 when they touch or overlap.
pub fn separation(a: Rect, b: Rect) u32 {
    return @max(gapBetween(a.x, a.w, b.x, b.w), gapBetween(a.y, a.h, b.y, b.h));
}

fn gapBetween(a_start: u32, a_len: u32, b_start: u32, b_len: u32) u32 {
    if (b_start >= a_start + a_len) return b_start - (a_start + a_len);
    if (a_start >= b_start + b_len) return a_start - (b_start + b_len);
    return 0;
}

/// How many mip levels a page may have when its closest two regions are `smallest_gap` pixels apart:
/// the deepest level whose texel — 2^l pixels of the page — still fits in half the gap, each region's
/// half being its own. Sampling a region's edge at that level, with the filter's neighbour texel, then
/// reads only that region. Regions that touch get level 0 alone; `null` (one region, or none) a full
/// chain. Never more than `full`.
pub fn countMipLevels(smallest_gap: ?u32, full: u32) u32 {
    const gap = smallest_gap orelse return full;
    const half = gap / 2;
    if (half == 0) return 1;
    return @min(full, std.math.log2_int(u32, half) + 1);
}

test "regions are separated along the axis that parts them, and touching is no gap" {
    const a: Rect = .{ .x = 0, .y = 0, .w = 16, .h = 16 };
    try std.testing.expectEqual(@as(u32, 4), separation(a, .{ .x = 20, .y = 0, .w = 16, .h = 16 }));
    try std.testing.expectEqual(@as(u32, 4), separation(.{ .x = 20, .y = 0, .w = 16, .h = 16 }, a));
    try std.testing.expectEqual(@as(u32, 6), separation(a, .{ .x = 0, .y = 22, .w = 16, .h = 16 }));
    try std.testing.expectEqual(@as(u32, 0), separation(a, .{ .x = 16, .y = 0, .w = 16, .h = 16 }));
    try std.testing.expectEqual(@as(u32, 0), separation(a, .{ .x = 8, .y = 8, .w = 16, .h = 16 }));
}

test "a page is mipped as deep as half its smallest gap allows" {
    // Half of 4 is 2 pixels: level 1's texel (2 px) fits, level 2's (4 px) does not.
    try std.testing.expectEqual(@as(u32, 2), countMipLevels(4, 7));
    try std.testing.expectEqual(@as(u32, 1), countMipLevels(1, 7));
    try std.testing.expectEqual(@as(u32, 1), countMipLevels(0, 7));
    try std.testing.expectEqual(@as(u32, 4), countMipLevels(16, 7));
    try std.testing.expectEqual(@as(u32, 3), countMipLevels(16, 3));
    try std.testing.expectEqual(@as(u32, 7), countMipLevels(null, 7));
}

test "a page stays beside its layout unless absolute or climbing out" {
    try std.testing.expect(staysBeside("page.png"));
    try std.testing.expect(staysBeside("pages/page.png"));
    try std.testing.expect(!staysBeside("/abs/page.png"));
    try std.testing.expect(!staysBeside("../page.png"));
    try std.testing.expect(!staysBeside("pages\\..\\..\\page.png"));
}
