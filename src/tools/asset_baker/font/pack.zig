//! Packing glyph fields into one page: shelves, tallest first, as wide as the smallest square
//! power-of-two page that holds them and only as tall, to the next power of two, as the shelves are.
//! Simple and deterministic — the same input packs the same way every build — and a font's glyphs are
//! near enough one height that shelves waste little.

const std = @import("std");
const asset = @import("asset");

const Rect = asset.FontLayout.Rect;
const Size = asset.FontLayout.Size;

/// The smallest page tried, and the largest: 4096 is a texture every device takes.
const min_side = 64;
const max_side = 4096;

pub const Packing = struct {
    page: Size,
    /// One per size packed, in the order given.
    rects: []Rect,
};

/// Places each of `sizes` on one page, `spacing` pixels from every other, top-left first. The rects
/// are in `allocator`; `error.PageTooSmall` when even the largest page cannot hold them.
pub fn packShelves(allocator: std.mem.Allocator, sizes: []const Size, spacing: u32) (std.mem.Allocator.Error || error{PageTooSmall})!Packing {
    const order = try allocator.alloc(usize, sizes.len);
    defer allocator.free(order);
    for (order, 0..) |*slot, index| slot.* = index;
    // Tallest first, then widest, then as given: a stable order, so a build packs as the last one did.
    std.mem.sort(usize, order, sizes, struct {
        fn before(all: []const Size, a: usize, b: usize) bool {
            if (all[a].h != all[b].h) return all[a].h > all[b].h;
            if (all[a].w != all[b].w) return all[a].w > all[b].w;
            return a < b;
        }
    }.before);

    const rects = try allocator.alloc(Rect, sizes.len);
    errdefer allocator.free(rects);
    var side: u32 = min_side;
    while (side <= max_side) : (side *= 2) {
        if (!placeOnShelves(sizes, order, spacing, side, rects)) continue;
        // A square holds them; the rows they did not reach are dropped, keeping a power of two.
        var used: u32 = 1;
        for (rects) |rect| used = @max(used, rect.y + rect.h);
        return .{ .page = .{ .w = side, .h = std.math.ceilPowerOfTwoAssert(u32, used) }, .rects = rects };
    }
    return error.PageTooSmall;
}

/// Fills `rects` for a `side`-square page, or `false` when they do not fit.
fn placeOnShelves(sizes: []const Size, order: []const usize, spacing: u32, side: u32, rects: []Rect) bool {
    var x: u32 = 0;
    var y: u32 = 0;
    var shelf_height: u32 = 0;
    for (order) |index| {
        const size = sizes[index];
        if (size.w > side) return false;
        if (x + size.w > side) {
            y += shelf_height + spacing;
            x = 0;
            shelf_height = 0;
        }
        if (y + size.h > side) return false;
        rects[index] = .{ .x = x, .y = y, .w = size.w, .h = size.h };
        x += size.w + spacing;
        shelf_height = @max(shelf_height, size.h);
    }
    return true;
}

fn expectApart(packing: Packing, spacing: u32) !void {
    for (packing.rects, 0..) |a, i| {
        try std.testing.expect(a.x + a.w <= packing.page.w and a.y + a.h <= packing.page.h);
        for (packing.rects[i + 1 ..]) |b| {
            try std.testing.expect(asset.pages.measureGap(a, b) >= spacing);
        }
    }
}

test "every rect lands inside the page, the spacing apart from every other, in the order given" {
    const sizes = [_]Size{ .{ .w = 10, .h = 20 }, .{ .w = 30, .h = 12 }, .{ .w = 18, .h = 20 }, .{ .w = 7, .h = 5 }, .{ .w = 40, .h = 33 } };
    const packing = try packShelves(std.testing.allocator, &sizes, 2);
    defer std.testing.allocator.free(packing.rects);
    try expectApart(packing, 2);
    for (sizes, packing.rects) |size, rect| {
        try std.testing.expectEqual(size.w, rect.w);
        try std.testing.expectEqual(size.h, rect.h);
    }
    // The tallest goes first, at the corner.
    try std.testing.expectEqual(Rect{ .x = 0, .y = 0, .w = 40, .h = 33 }, packing.rects[4]);
}

test "the page is the smallest square that holds them, spacing included" {
    // Four 32-pixel squares fill a 64 page edge to edge, but one pixel apart they need the next size.
    const square: Size = .{ .w = 32, .h = 32 };
    const sizes = [_]Size{ square, square, square, square };
    const tight = try packShelves(std.testing.allocator, &sizes, 0);
    defer std.testing.allocator.free(tight.rects);
    try std.testing.expectEqual(Size{ .w = 64, .h = 64 }, tight.page);
    const spaced = try packShelves(std.testing.allocator, &sizes, 1);
    defer std.testing.allocator.free(spaced.rects);
    try std.testing.expectEqual(Size{ .w = 128, .h = 128 }, spaced.page);
    try expectApart(spaced, 1);
}

test "a page is only as tall as its shelves, to the next power of two" {
    // Eight 30-pixel squares overflow a 64 page, and fill two shelves of four on a 128 one, 61 pixels
    // down: a page 128 wide and 64 tall rather than square.
    const square: Size = .{ .w = 30, .h = 30 };
    const sizes = [_]Size{ square, square, square, square, square, square, square, square };
    const packing = try packShelves(std.testing.allocator, &sizes, 1);
    defer std.testing.allocator.free(packing.rects);
    try std.testing.expectEqual(Size{ .w = 128, .h = 64 }, packing.page);
    try expectApart(packing, 1);
}

test "packing is the same every time" {
    const sizes = [_]Size{ .{ .w = 9, .h = 14 }, .{ .w = 9, .h = 14 }, .{ .w = 3, .h = 14 }, .{ .w = 12, .h = 6 } };
    const first = try packShelves(std.testing.allocator, &sizes, 1);
    defer std.testing.allocator.free(first.rects);
    const second = try packShelves(std.testing.allocator, &sizes, 1);
    defer std.testing.allocator.free(second.rects);
    try std.testing.expectEqualSlices(Rect, first.rects, second.rects);
    // Equal sizes keep the order given.
    try std.testing.expect(first.rects[0].x < first.rects[1].x);
}

test "a rect wider than the largest page is refused" {
    const sizes = [_]Size{.{ .w = max_side + 1, .h = 1 }};
    try std.testing.expectError(error.PageTooSmall, packShelves(std.testing.allocator, &sizes, 0));
}
