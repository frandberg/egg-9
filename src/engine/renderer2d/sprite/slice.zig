//! A sprite drawn sliced: its border kept at a fixed size and its middle stretched, so one piece of
//! art frames a panel, a button or a sign of any size — the nine-slice of UI toolkits, and of sprite
//! renderers' "sliced" draw mode.
//!
//! The sprite is cut by four lines, `Slice`'s insets in from its edges: the corners are drawn at the
//! size the border is, the edges stretched along their length, the middle both ways.

const std = @import("std");
const math = @import("math");
const core = @import("core");
const utils = @import("utils");

const Renderer2D = @import("../Renderer2D.zig");

/// Where a sprite is cut: how far in from each edge its border reaches, in the sprite's own pixels
/// (its untrimmed size, `Atlas.Sprite.size`).
pub const Slice = struct {
    left: u32,
    right: u32,
    top: u32,
    bottom: u32,

    /// The same inset from every edge.
    pub fn uniform(inset: u32) Slice {
        return .{ .left = inset, .right = inset, .top = inset, .bottom = inset };
    }
};

/// The quads a sliced sprite is drawn with: nine, fewer where a part is empty — an inset of zero, or a
/// part the atlas trimmed away.
pub const SlicedQuads = utils.BoundedArray(Renderer2D.Quad, 9);

/// The quads that draw `sprite` of `atlas` cut at `slice` over the rectangle `placement` places — the
/// unit square, as a quad's transform does, its scale the size drawn. The border is drawn
/// `border_scale` units to each of the sprite's pixels, so the corners keep their look however large
/// the rectangle; one too small for its border shrinks the border on that axis to fit. Turned and
/// mirrored with the placement; sampled by the atlas's filter and lit by its normal page, as
/// `resolve`'s sprites are.
///
/// A trimmed sprite is drawn as its untrimmed art would be: the transparent margin the atlas cut away
/// counts toward the border it is in, and draws nothing.
pub fn makeSlicedQuads(atlas: core.Assets.Atlas, sprite: core.Assets.Atlas.Sprite, slice: Slice, border_scale: f32, placement: math.Transform2D, tint: math.Color) SlicedQuads {
    const width: f32 = @floatFromInt(sprite.size.width);
    const height: f32 = @floatFromInt(sprite.size.height);
    // The cuts, in the untrimmed sprite's normalized space — image convention, y down from its top.
    const cuts_x = [4]f32{ 0, cutAt(slice.left, width), 1 - cutAt(slice.right, width), 1 };
    const cuts_y = [4]f32{ 0, cutAt(slice.top, height), 1 - cutAt(slice.bottom, height), 1 };
    // Where each cut lands in the unit square, y up: the border's size in units over the rectangle's.
    const fit_x = fitBorder(@as(f32, @floatFromInt(slice.left)) * border_scale, @as(f32, @floatFromInt(slice.right)) * border_scale, @abs(placement.scale.x));
    const fit_y = fitBorder(@as(f32, @floatFromInt(slice.top)) * border_scale, @as(f32, @floatFromInt(slice.bottom)) * border_scale, @abs(placement.scale.y));
    const lands_x = [4]f32{ -0.5, -0.5 + fit_x[0], 0.5 - fit_x[1], 0.5 };
    const lands_y = [4]f32{ 0.5, 0.5 - fit_y[0], -0.5 + fit_y[1], -0.5 };

    const content = sprite.local;
    var quads: SlicedQuads = .{};
    for (0..3) |row| for (0..3) |column| {
        // The part, cut down to what the atlas kept of it.
        const x0 = @max(cuts_x[column], content.origin.x);
        const x1 = @min(cuts_x[column + 1], content.origin.x + content.size.width);
        const y0 = @max(cuts_y[row], content.origin.y);
        const y1 = @min(cuts_y[row + 1], content.origin.y + content.size.height);
        if (x1 <= x0 or y1 <= y0) continue;
        const left = lerpBetween(cuts_x[column], cuts_x[column + 1], lands_x[column], lands_x[column + 1], x0);
        const right = lerpBetween(cuts_x[column], cuts_x[column + 1], lands_x[column], lands_x[column + 1], x1);
        const top = lerpBetween(cuts_y[row], cuts_y[row + 1], lands_y[row], lands_y[row + 1], y0);
        const bottom = lerpBetween(cuts_y[row], cuts_y[row + 1], lands_y[row], lands_y[row + 1], y1);
        if (right - left == 0 or top - bottom == 0) continue;
        const center = placement.apply(.{ .x = (left + right) / 2, .y = (top + bottom) / 2 });
        quads.append(.{
            .transform = .{
                .position = .{ .x = center.x, .y = center.y, .z = placement.position.z },
                .rotation = placement.rotation,
                .scale = .{ .x = placement.scale.x * (right - left), .y = placement.scale.y * (top - bottom) },
            },
            .texture = atlas.page,
            .source = pageRect(sprite, .{
                .origin = .{ .x = (x0 - content.origin.x) / content.size.width, .y = (y0 - content.origin.y) / content.size.height },
                .size = .{ .width = (x1 - x0) / content.size.width, .height = (y1 - y0) / content.size.height },
            }),
            .source_rotated = sprite.rotated,
            .tint = tint,
            .filter = atlas.filter,
            .normal_map = atlas.normal_page,
        }) catch unreachable; // Three rows of three parts at most.
    };
    return quads;
}

/// An inset as a fraction of the sprite's side, never past it.
fn cutAt(inset: u32, side: f32) f32 {
    if (side == 0) return 0;
    return @min(@as(f32, @floatFromInt(inset)) / side, 1);
}

/// Two borders' sizes as fractions of `size`, shrunk together to fit when they would overlap.
fn fitBorder(first: f32, second: f32, size: f32) [2]f32 {
    if (size == 0) return .{ 0.5, 0.5 };
    const total = first + second;
    const shrink = if (total > size) size / total else 1;
    return .{ first * shrink / size, second * shrink / size };
}

/// `at`, between `from_start` and `from_end`, taken to the same place between `to_start` and `to_end`.
fn lerpBetween(from_start: f32, from_end: f32, to_start: f32, to_end: f32, at: f32) f32 {
    if (from_end == from_start) return to_start;
    return to_start + (at - from_start) / (from_end - from_start) * (to_end - to_start);
}

/// The page's rect for `part`, a rect of the sprite's kept content normalized to it, upright and y down.
/// A rotated sprite is held in the page turned 90° clockwise, so the content's point `(x, y)` is at
/// `(1 - y, x)` of its page rect (`Atlas.Sprite.pageCorners`): the part's rect is transposed and
/// flipped there, and the quad turns it back (`Quad.source_rotated`).
fn pageRect(sprite: core.Assets.Atlas.Sprite, part: math.Rectf) math.Rectf {
    const uv = sprite.uv;
    const within: math.Rectf = if (!sprite.rotated) part else .{
        .origin = .{ .x = 1 - (part.origin.y + part.size.height), .y = part.origin.x },
        .size = .{ .width = part.size.height, .height = part.size.width },
    };
    return .{
        .origin = .{ .x = uv.origin.x + within.origin.x * uv.size.width, .y = uv.origin.y + within.origin.y * uv.size.height },
        .size = .{ .width = within.size.width * uv.size.width, .height = within.size.height * uv.size.height },
    };
}

fn testAtlas() core.Assets.Atlas {
    // Only the page, the filter and the normal page are read; the layout is the sprite's caller's.
    return .{ .page = .next(), .layout = undefined, .pixels_per_unit = 1, .filter = .nearest };
}

/// A 30 by 30 sprite filling the page's rect from (0.5, 0) to (0.75, 0.25), untrimmed.
const square: core.Assets.Atlas.Sprite = .{
    .uv = .{ .origin = .{ .x = 0.5, .y = 0 }, .size = .{ .width = 0.25, .height = 0.25 } },
    .local = .{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 1, .height = 1 } },
    .size = .{ .width = 30, .height = 30 },
    .rotated = false,
};

fn expectRect(expected: math.Rectf, actual: math.Rectf) !void {
    try std.testing.expectApproxEqAbs(expected.origin.x, actual.origin.x, 1e-6);
    try std.testing.expectApproxEqAbs(expected.origin.y, actual.origin.y, 1e-6);
    try std.testing.expectApproxEqAbs(expected.size.width, actual.size.width, 1e-6);
    try std.testing.expectApproxEqAbs(expected.size.height, actual.size.height, 1e-6);
}

fn expectPlaced(quad: Renderer2D.Quad, x: f32, y: f32, width: f32, height: f32) !void {
    try std.testing.expectApproxEqAbs(x, quad.transform.position.x, 1e-5);
    try std.testing.expectApproxEqAbs(y, quad.transform.position.y, 1e-5);
    try std.testing.expectApproxEqAbs(width, quad.transform.scale.x, 1e-5);
    try std.testing.expectApproxEqAbs(height, quad.transform.scale.y, 1e-5);
}

test "the corners keep the border's size and the middle stretches over the rest" {
    // A 200 by 100 rectangle centered on (100, 50), its border 10 sprite pixels at 2 units each: corners
    // 20 by 20, the middle 160 by 60.
    const placement: math.Transform2D = .{ .position = .{ .x = 100, .y = 50, .z = 0.25 }, .scale = .{ .x = 200, .y = 100 } };
    const atlas = testAtlas();
    var quads = makeSlicedQuads(atlas, square, .uniform(10), 2, placement, .white);
    const parts = quads.constSlice();
    try std.testing.expectEqual(@as(usize, 9), parts.len);
    // Row by row from the top, each left to right.
    try expectPlaced(parts[0], 10, 90, 20, 20); // top-left corner
    try expectPlaced(parts[1], 100, 90, 160, 20); // top edge
    try expectPlaced(parts[2], 190, 90, 20, 20); // top-right corner
    try expectPlaced(parts[4], 100, 50, 160, 60); // middle
    try expectPlaced(parts[8], 190, 10, 20, 20); // bottom-right corner
    try std.testing.expectEqual(@as(f32, 0.25), parts[4].transform.position.z);
    // The top-left corner samples the sprite's top-left third: a third of its 0.25 page rect.
    try expectRect(.{ .origin = .{ .x = 0.5, .y = 0 }, .size = .{ .width = 0.25 / 3.0, .height = 0.25 / 3.0 } }, parts[0].source.?);
    // The bottom-right corner its last third, ending where the sprite's rect does.
    try expectRect(.{ .origin = .{ .x = 0.5 + 0.25 * 2.0 / 3.0, .y = 0.25 * 2.0 / 3.0 }, .size = .{ .width = 0.25 / 3.0, .height = 0.25 / 3.0 } }, parts[8].source.?);
    try std.testing.expectEqual(atlas.page, parts[4].texture.?);
    try std.testing.expectEqual(core.Gpu.Sampler.Filter.nearest, parts[4].filter);
}

test "a rectangle smaller than its border shrinks the border to fit, and drops the middle" {
    // 30 units wide for two borders of 20: each is 15, and nothing is left between them.
    const placement: math.Transform2D = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .scale = .{ .x = 30, .y = 100 } };
    var quads = makeSlicedQuads(testAtlas(), square, .uniform(10), 2, placement, .white);
    const parts = quads.constSlice();
    // Three rows of a left and a right part: the middle column has no width.
    try std.testing.expectEqual(@as(usize, 6), parts.len);
    try expectPlaced(parts[0], -7.5, 40, 15, 20);
    try expectPlaced(parts[1], 7.5, 40, 15, 20);
}

test "an inset of zero leaves its edge's parts out" {
    const placement: math.Transform2D = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .scale = .{ .x = 100, .y = 100 } };
    var quads = makeSlicedQuads(testAtlas(), square, .{ .left = 0, .right = 0, .top = 10, .bottom = 10 }, 1, placement, .white);
    // A top, a middle and a bottom, each the whole width.
    const parts = quads.constSlice();
    try std.testing.expectEqual(@as(usize, 3), parts.len);
    try expectPlaced(parts[0], 0, 45, 100, 10);
    try expectPlaced(parts[1], 0, 0, 100, 80);
}

test "a trimmed sprite's cut margin draws nothing and its art stays where the untrimmed art was" {
    // The atlas kept the sprite's right two thirds (x from 10 to 30 of 30 pixels): the left border
    // column was all margin, and the middle column starts inside the content.
    var trimmed = square;
    trimmed.local = .{ .origin = .{ .x = 1.0 / 3.0, .y = 0 }, .size = .{ .width = 2.0 / 3.0, .height = 1 } };
    const placement: math.Transform2D = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .scale = .{ .x = 100, .y = 30 } };
    var quads = makeSlicedQuads(testAtlas(), trimmed, .uniform(10), 1, placement, .white);
    const parts = quads.constSlice();
    try std.testing.expectEqual(@as(usize, 6), parts.len);
    // The top row's middle part: from x = -40 to 40, the content's left half of the page rect.
    try expectPlaced(parts[0], 0, 10, 80, 10);
    try expectRect(.{ .origin = .{ .x = 0.5, .y = 0 }, .size = .{ .width = 0.125, .height = 0.25 / 3.0 } }, parts[0].source.?);
}

test "a rotated sprite's part is found transposed in the page, turned 90 degrees clockwise" {
    // The page holds the sprite turned clockwise, so its upright top-left corner is at the page rect's
    // top-right: x from 2/3 to 1 of the rect, y from 0 to 1/3.
    var rotated = square;
    rotated.rotated = true;
    const placement: math.Transform2D = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .scale = .{ .x = 100, .y = 100 } };
    var quads = makeSlicedQuads(testAtlas(), rotated, .uniform(10), 1, placement, .white);
    const parts = quads.constSlice();
    try expectRect(.{ .origin = .{ .x = 0.5 + 0.25 * 2.0 / 3.0, .y = 0 }, .size = .{ .width = 0.25 / 3.0, .height = 0.25 / 3.0 } }, parts[0].source.?);
    try std.testing.expect(parts[0].source_rotated);
    // The top edge, a third tall and a third wide upright, is the right column's middle in the page.
    try expectRect(.{ .origin = .{ .x = 0.5 + 0.25 * 2.0 / 3.0, .y = 0.25 / 3.0 }, .size = .{ .width = 0.25 / 3.0, .height = 0.25 / 3.0 } }, parts[1].source.?);
    // The left edge (upright x 0..1/3, y 1/3..2/3) is the page's top row, middle column.
    try expectRect(.{ .origin = .{ .x = 0.5 + 0.25 / 3.0, .y = 0 }, .size = .{ .width = 0.25 / 3.0, .height = 0.25 / 3.0 } }, parts[3].source.?);
}

test "the parts turn and mirror with the placement, around its center" {
    // A quarter turn counterclockwise: the top-left corner, at (-40, 40) unturned, lands at (-40, -40).
    const placement: math.Transform2D = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = std.math.pi / 2.0, .scale = .{ .x = 100, .y = 100 } };
    var quads = makeSlicedQuads(testAtlas(), square, .uniform(10), 2, placement, .white);
    const corner = quads.constSlice()[0];
    try std.testing.expectApproxEqAbs(@as(f32, -40), corner.transform.position.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, -40), corner.transform.position.y, 1e-4);
    try std.testing.expectEqual(placement.rotation, corner.transform.rotation);
    // Mirrored on x: the top-left corner is drawn at the right, mirrored, still the border's size.
    const mirrored: math.Transform2D = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .scale = .{ .x = -100, .y = 100 } };
    var flipped = makeSlicedQuads(testAtlas(), square, .uniform(10), 2, mirrored, .white);
    try expectPlaced(flipped.constSlice()[0], 40, 40, -20, 20);
}
