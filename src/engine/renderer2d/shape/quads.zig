//! Shapes drawn: a rectangle or an ellipse, filled or outlined, as solid quads through the sprite pass.
//! `draw` writes one straight to a renderer; `makeQuads` is its pure half, the quads to keep.

const std = @import("std");
const math = @import("math");
const Renderer2D = @import("../Renderer2D.zig");

/// Where and how a shape is drawn.
pub const Placement = struct {
    /// Places the unit square the shape fills, as a quad's transform does: its translation the
    /// centre and depth, its scale the width and height in world units, its rotation in radians
    /// anticlockwise. An ellipse is the one inscribed in it — a circle when it is square.
    transform: math.Transform2D = .identity,
    form: Form = .rectangle,
    color: math.Color = .white,
    /// Drawn as a stroke this wide inside its edge, in world units; `null` fills it. As wide as half
    /// its narrower side or wider, it fills it. An ellipse's stroke is this wide at the ends of its
    /// shorter axis and wider along the longer: exact for a circle.
    outline: ?f32 = null,
    /// As a sprite's: which of two things at one depth is on top.
    sort_order: i16 = 0,
    /// Out of the light, in a lit scene.
    unlit: bool = false,

    pub const Form = enum { rectangle, ellipse };
};

/// The most quads one shape makes: an outlined rectangle's four sides.
pub const max_quads = 4;

/// The quads that draw `placement`, written into `buffer`: one for a filled rectangle and for an
/// ellipse, cut to it by the quad's coverage (`Quad.Coverage.ellipse`); four for an outlined
/// rectangle, its sides, tiling the band inside its edge — top and bottom across its whole width, the
/// two sides between them — so no pixel of it is drawn twice.
pub fn makeQuads(placement: Placement, buffer: *[max_quads]Renderer2D.Quad) []const Renderer2D.Quad {
    const transform = placement.transform;
    const width = @abs(transform.scale.x);
    const height = @abs(transform.scale.y);
    const stroke = placement.outline orelse 0;
    const filled = placement.outline == null or 2 * stroke >= @min(width, height);
    const solid = Renderer2D.Quad{
        .transform = transform,
        .texture = null,
        .tint = placement.color,
        .sort_order = placement.sort_order,
        .unlit = placement.unlit,
    };
    switch (placement.form) {
        .ellipse => {
            buffer[0] = solid;
            buffer[0].coverage = .{ .ellipse = .{ .hole = if (filled) 0 else 1 - 2 * stroke / @min(width, height) } };
            return buffer[0..1];
        },
        .rectangle => {
            if (filled) {
                buffer[0] = solid;
                return buffer[0..1];
            }
            // Each side as a centre and a size in the rectangle's own frame, unscaled and unturned.
            const sides = [max_quads][2]math.Vec2f{
                .{ .{ .x = 0, .y = (height - stroke) / 2 }, .{ .x = width, .y = stroke } },
                .{ .{ .x = 0, .y = -(height - stroke) / 2 }, .{ .x = width, .y = stroke } },
                .{ .{ .x = -(width - stroke) / 2, .y = 0 }, .{ .x = stroke, .y = height - 2 * stroke } },
                .{ .{ .x = (width - stroke) / 2, .y = 0 }, .{ .x = stroke, .y = height - 2 * stroke } },
            };
            for (sides, buffer) |side, *quad| {
                const centre = math.rotate(side[0], transform.rotation);
                quad.* = solid;
                quad.transform = .{
                    .translation = .{ .x = transform.translation.x + centre.x, .y = transform.translation.y + centre.y, .z = transform.translation.z },
                    .rotation = transform.rotation,
                    .scale = side[1],
                };
            }
            return buffer;
        },
    }
}

/// Draws `placement` into `renderer`'s frame, immediately, as `Renderer2D.draw` does a quad.
pub fn draw(renderer: *Renderer2D, placement: Placement) !void {
    var buffer: [max_quads]Renderer2D.Quad = undefined;
    for (makeQuads(placement, &buffer)) |quad| try renderer.draw(quad);
}

test "a filled rectangle is one solid quad, the placement's own" {
    const placement = Placement{
        .transform = .{ .translation = .{ .x = 1, .y = 2, .z = 0.5 }, .rotation = 0.5, .scale = .{ .x = 3, .y = -2 } },
        .color = .{ .r = 0.5, .g = 0.25, .b = 1, .a = 1 },
        .sort_order = 2,
        .unlit = true,
    };
    var buffer: [max_quads]Renderer2D.Quad = undefined;
    const quads = makeQuads(placement, &buffer);
    try std.testing.expectEqual(1, quads.len);
    try std.testing.expectEqual(placement.transform, quads[0].transform);
    try std.testing.expectEqual(@as(?@import("core").Gpu.Texture.Handle, null), quads[0].texture);
    try std.testing.expectEqual(placement.color, quads[0].tint);
    try std.testing.expectEqual(@as(i16, 2), quads[0].sort_order);
    try std.testing.expect(quads[0].unlit);
    try std.testing.expectEqual(.texture, std.meta.activeTag(quads[0].coverage));
}

test "an outlined rectangle's sides cover the band inside its edge once, and nothing else" {
    // Turned, mirrored and stretched, so the sides must turn with it. Points on a fine grid over the
    // rectangle's own frame, off every edge, are sorted by where they are — in the band, in the hole,
    // outside — and each counted against the quads that contain it.
    const placement = Placement{
        .transform = .{ .translation = .{ .x = 2, .y = -1, .z = 0.25 }, .rotation = 0.7, .scale = .{ .x = -4, .y = 2.5 } },
        .outline = 0.5,
    };
    var buffer: [max_quads]Renderer2D.Quad = undefined;
    const quads = makeQuads(placement, &buffer);
    try std.testing.expectEqual(4, quads.len);
    for (quads) |quad| {
        try std.testing.expectEqual(@as(f32, 0.25), quad.transform.translation.z);
        try std.testing.expectEqual(@as(?@import("core").Gpu.Texture.Handle, null), quad.texture);
    }
    var in_band: usize = 0;
    var steps: [2]usize = .{ 0, 0 };
    while (steps[1] < 61) : (steps[1] += 1) {
        steps[0] = 0;
        while (steps[0] < 101) : (steps[0] += 1) {
            // -2.5..2.5 by 0.05 across, -1.5..1.5 by 0.05 up, shifted off the edges at ±2, ±1.5, ±1.25
            // and ±0.75.
            const local = math.Vec2f{ .x = -2.5 + 0.05 * @as(f32, @floatFromInt(steps[0])) + 0.013, .y = -1.5 + 0.05 * @as(f32, @floatFromInt(steps[1])) + 0.017 };
            const inside = @abs(local.x) < 2 and @abs(local.y) < 1.25;
            const in_hole = @abs(local.x) < 1.5 and @abs(local.y) < 0.75;
            const point = placement.transform.translation;
            const world = math.rotate(local, placement.transform.rotation);
            const at = math.Vec2f{ .x = point.x + world.x, .y = point.y + world.y };
            var covered: usize = 0;
            for (quads) |quad| {
                if (quad.transform.contains(at)) covered += 1;
            }
            const expected: usize = if (inside and !in_hole) 1 else 0;
            if (covered != expected) {
                std.debug.print("local ({d}, {d}): covered {} times, expected {}\n", .{ local.x, local.y, covered, expected });
                return error.TestUnexpectedResult;
            }
            if (expected == 1) in_band += 1;
        }
    }
    // The band is most of the rectangle: the walk found it.
    try std.testing.expect(in_band > 1000);
}

test "a stroke as wide as half the narrower side fills the shape" {
    var buffer: [max_quads]Renderer2D.Quad = undefined;
    const box = makeQuads(.{ .transform = .{ .translation = .{ .x = 0, .y = 0, .z = 0 }, .rotation = 0, .scale = .{ .x = 4, .y = 1 } }, .outline = 0.5 }, &buffer);
    try std.testing.expectEqual(1, box.len);
    try std.testing.expectEqual(math.Vec2f{ .x = 4, .y = 1 }, box[0].transform.scale);
    const disc = makeQuads(.{ .form = .ellipse, .outline = 0.75 }, &buffer);
    try std.testing.expectEqual(@as(f32, 0), disc[0].coverage.ellipse.hole);
    // Just narrower than half, a sliver of hole is left.
    const ring = makeQuads(.{ .form = .ellipse, .outline = 0.45 }, &buffer);
    try std.testing.expectApproxEqAbs(@as(f32, 0.1), ring[0].coverage.ellipse.hole, 1e-6);
}

test "an ellipse is one quad cut to it, its hole leaving a stroke as wide as asked at its narrow ends" {
    var buffer: [max_quads]Renderer2D.Quad = undefined;
    const transform = math.Transform2D{ .translation = .{ .x = 1, .y = 1, .z = 0.5 }, .rotation = 1, .scale = .{ .x = 2, .y = 2 } };
    const filled = makeQuads(.{ .transform = transform, .form = .ellipse }, &buffer);
    try std.testing.expectEqual(1, filled.len);
    try std.testing.expectEqual(transform, filled[0].transform);
    try std.testing.expectEqual(@as(f32, 0), filled[0].coverage.ellipse.hole);
    // A circle of radius 1 with a 0.25 stroke: its inner edge at radius 0.75.
    const ring = makeQuads(.{ .transform = transform, .form = .ellipse, .outline = 0.25 }, &buffer);
    try std.testing.expectApproxEqAbs(@as(f32, 0.75), ring[0].coverage.ellipse.hole, 1e-6);
    // An ellipse 4 by 2 (mirrored, which changes nothing): the hole leaves 0.25 at the ends of the
    // shorter axis, 1 · (1 − 0.75).
    const wide = makeQuads(.{ .transform = .{ .translation = .{ .x = 0, .y = 0, .z = 0 }, .rotation = 0, .scale = .{ .x = -4, .y = 2 } }, .form = .ellipse, .outline = 0.25 }, &buffer);
    try std.testing.expectApproxEqAbs(@as(f32, 0.75), wide[0].coverage.ellipse.hole, 1e-6);
}
