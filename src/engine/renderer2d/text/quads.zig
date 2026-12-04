//! Text drawn: each glyph of a laid-out string as a distance-field quad (`Quad.Coverage`), placed in
//! the world. `draw` writes a string straight to a renderer; `buildQuads` makes a `Text` component's
//! quads to keep, as a tilemap's are kept.

const std = @import("std");
const math = @import("math");
const core = @import("core");

const Renderer2D = @import("../Renderer2D.zig");
const AssetSet = @import("../../assets/AssetSet.zig");
const Text = @import("Text.zig");
const layout = @import("layout.zig");

const log = std.log.scoped(.engine);

/// Where and how a string is written.
pub const Placement = struct {
    /// The text's origin — the first line's baseline at the alignment's anchor — and its turn and
    /// scale; `translation.z` is its depth. A negative scale mirrors it, as it does a sprite.
    transform: math.Transform2D = .identity,
    /// The em's height in world units, before `transform`'s scale.
    size: f32 = 1,
    color: math.Color = .white,
    alignment: layout.Alignment = .left,
    /// As a sprite's: which of two things at one depth is on top.
    sort_order: i16 = 0,
    /// Written in the world, through the camera, or on the screen layer in the output's pixels
    /// (`Renderer2D.drawScreen`), where `size` is pixels to the em.
    layer: Layer = .world,
    /// Out of the light, in a lit scene. The screen layer is never lit, so it means nothing there.
    unlit: bool = false,
    /// A copy written first, behind it.
    shadow: ?Shadow = null,

    pub const Layer = enum { world, screen };

    /// Where and in what color the shadow is written: the text's own placement, moved by `offset`.
    fn shadowed(self: Placement, shadow: Shadow) Placement {
        const at = self.transform.apply(.{ .x = shadow.offset.x * self.size, .y = shadow.offset.y * self.size });
        var moved = self;
        moved.transform.position.x = at.x;
        moved.transform.position.y = at.y;
        moved.color = shadow.color;
        moved.shadow = null;
        return moved;
    }
};

/// A copy of a text written behind it.
pub const Shadow = struct {
    /// How far the copy is moved, in ems in the text's own frame — turned and scaled with it, so a
    /// shadow keeps its look at any size. Down and right by default.
    offset: math.Vec2f = .{ .x = 0.06, .y = -0.06 },
    color: math.Color = .{ .r = 0, .g = 0, .b = 0, .a = 0.6 },
};

/// The quad that draws `glyph` from `font`'s page at `placement`. The pure half of `draw`.
pub fn makeQuad(font: core.Assets.Font, glyph: layout.Glyph, placement: Placement) Renderer2D.Quad {
    const center: math.Vec2f = .{
        .x = (glyph.plane.min.x + glyph.plane.max.x) / 2 * placement.size,
        .y = (glyph.plane.min.y + glyph.plane.max.y) / 2 * placement.size,
    };
    const world = placement.transform.apply(center);
    return .{
        .transform = .{
            .position = .{ .x = world.x, .y = world.y, .z = placement.transform.position.z },
            .rotation = placement.transform.rotation,
            .scale = .{
                .x = (glyph.plane.max.x - glyph.plane.min.x) * placement.size * placement.transform.scale.x,
                .y = (glyph.plane.max.y - glyph.plane.min.y) * placement.size * placement.transform.scale.y,
            },
        },
        .texture = font.page,
        .source = glyph.uv,
        .tint = placement.color,
        // The edge is found between texels, so a distance field is always sampled linearly.
        .filter = .linear,
        .sort_order = placement.sort_order,
        .coverage = .{ .distance_field = .{ .range = @floatFromInt(font.layout.distance_range) } },
        .unlit = placement.unlit,
    };
}

/// Writes `string` in `font` at `placement` for the next `Renderer2D.render` — immediate, as
/// `Renderer2D.draw` is, with nothing allocated by the layout. Returns how many codepoints the font
/// had no glyph for, drawn as `?`. `error.InvalidUtf8` for bytes that are not text.
pub fn draw(renderer: *Renderer2D, font: core.Assets.Font, string: []const u8, placement: Placement) (std.mem.Allocator.Error || layout.Layout.Error)!usize {
    // The shadow's whole run first, so no glyph of it lands over a glyph of the text: at one depth the
    // renderer keeps the order quads were handed over.
    if (placement.shadow) |shadow| _ = try draw(renderer, font, string, placement.shadowed(shadow));
    var laid = try layout.Layout.init(font, string, placement.alignment);
    while (laid.next()) |glyph| switch (placement.layer) {
        .world => try renderer.draw(makeQuad(font, glyph, placement)),
        .screen => try renderer.drawScreen(makeQuad(font, glyph, placement)),
    };
    return laid.missing;
}

/// The quads that draw `text` for an entity placed at `world`, its font loaded into `set` if it was
/// not — live data, owned by the caller in `allocator`, kept and drawn each frame as a tilemap's are.
/// Codepoints the font lacks are logged once here, rather than every frame they are drawn.
pub fn buildQuads(allocator: std.mem.Allocator, set: *AssetSet, text: Text, world: math.Transform2D) (core.Assets.Error || layout.Layout.Error)![]Renderer2D.Quad {
    return writeQuads(allocator, try set.loadFont(text.font), text, text.placeAt(world));
}

/// `buildQuads` once the font is loaded: the shadow's quads, then the text's. Codepoints the font lacks
/// are logged.
pub fn writeQuads(allocator: std.mem.Allocator, font: core.Assets.Font, text: Text, placement: Placement) (std.mem.Allocator.Error || layout.Layout.Error)![]Renderer2D.Quad {
    var quads: std.ArrayList(Renderer2D.Quad) = .empty;
    errdefer quads.deinit(allocator);
    if (placement.shadow) |shadow| _ = try appendQuads(allocator, &quads, font, text.string.text(), placement.shadowed(shadow));
    const laid = try appendQuads(allocator, &quads, font, text.string.text(), placement);
    if (laid.missing > 0) log.warn("font {f} has no glyph for {d} of the codepoints in \"{s}\"; drawn as '?'", .{ text.font, laid.missing, text.string.text() });
    return quads.toOwnedSlice(allocator);
}

/// `string`'s glyph quads at `placement`, appended to `quads`; the layout, for its missing count.
fn appendQuads(allocator: std.mem.Allocator, quads: *std.ArrayList(Renderer2D.Quad), font: core.Assets.Font, string: []const u8, placement: Placement) !layout.Layout {
    var laid = try layout.Layout.init(font, string, placement.alignment);
    while (laid.next()) |glyph| try quads.append(allocator, makeQuad(font, glyph, placement));
    return laid;
}

test "a shadow is the text's quads again, first, moved by its offset in ems and in its color" {
    const font = layout.testing.font();
    const shadow: Shadow = .{ .offset = .{ .x = 0.5, .y = -0.25 }, .color = .{ .r = 0, .g = 0, .b = 0, .a = 0.5 } };
    const text: Text = .{ .font = .fromInt(0x00000000_0000_4000_8000_000000000001), .string = try .fromText("AV"), .size = 2, .shadow = shadow };
    // Turned a quarter counterclockwise: the offset, (1, -0.5) at size 2 in the text's frame, is (0.5, 1).
    const world: math.Transform2D = .{ .position = .{ .x = 10, .y = 20, .z = 0.3 }, .rotation = std.math.pi / 2.0, .scale = .{ .x = 1, .y = 1 } };
    const quads = try writeQuads(std.testing.allocator, font, text, text.placeAt(world));
    defer std.testing.allocator.free(quads);
    try std.testing.expectEqual(@as(usize, 4), quads.len);
    for (quads[0..2], quads[2..4]) |behind, glyph| {
        try std.testing.expectApproxEqAbs(glyph.transform.position.x + 0.5, behind.transform.position.x, 1e-5);
        try std.testing.expectApproxEqAbs(glyph.transform.position.y + 1, behind.transform.position.y, 1e-5);
        try std.testing.expectEqual(glyph.transform.position.z, behind.transform.position.z);
        try std.testing.expectEqual(shadow.color, behind.tint);
        try std.testing.expectEqual(math.Color.white, glyph.tint);
    }
}

/// The rectangle `string` covers at `placement`, every glyph's quad inside it, as the transform of a
/// unit quad — turned and scaled with the text, as a tilemap's grid `bounds` is; `.bounds()` is the box
/// around it in the world. `null` when it draws nothing.
pub fn measureBounds(font: core.Assets.Font, string: []const u8, placement: Placement) layout.Layout.Error!?math.Transform2D {
    const em = try layout.measureBounds(font, string, placement.alignment);
    if (em.isEmpty()) return null;
    // The em box placed as a glyph's plane is: it is one, for the whole string.
    return makeQuad(font, .{ .plane = em, .uv = undefined }, placement).transform;
}

test "a glyph's quad is its plane, sized by the em and placed, turned and scaled by the transform" {
    const font = layout.testing.font();
    var laid = try layout.Layout.init(font, "AA", .left);
    _ = laid.next().?;
    // The second A: plane (0.5, 0)..(1.0, 0.7) em.
    const glyph = laid.next().?;
    const quad = makeQuad(font, glyph, .{
        .transform = .{ .position = .{ .x = 10, .y = 20, .z = 0.3 }, .rotation = std.math.pi / 2.0, .scale = .{ .x = 1, .y = 2 } },
        .size = 2,
    });
    // Center (0.75, 0.35) em is (1.5, 0.7) at size 2; scaled (1.5, 1.4), turned a quarter
    // counterclockwise (-1.4, 1.5), moved to (8.6, 21.5).
    try std.testing.expectApproxEqAbs(@as(f32, 8.6), quad.transform.position.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 21.5), quad.transform.position.y, 1e-5);
    try std.testing.expectEqual(@as(f32, 0.3), quad.transform.position.z);
    // 0.5 x 0.7 em, at size 2, scaled 1 x 2.
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), quad.transform.scale.x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 2.8), quad.transform.scale.y, 1e-6);
    // A distance, over the font's range: what a pixel is in distance, drawn smaller than baked.
    try std.testing.expectEqual(@as(f32, 4), quad.coverage.distance_field.range);
    try std.testing.expectEqual(font.page, quad.texture.?);
}

test "a mirrored transform mirrors where each glyph goes, not only how it is drawn" {
    const font = layout.testing.font();
    var laid = try layout.Layout.init(font, "AA", .left);
    _ = laid.next().?;
    const quad = makeQuad(font, laid.next().?, .{ .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = 0, .scale = .{ .x = -1, .y = 1 } } });
    try std.testing.expectApproxEqAbs(@as(f32, -0.75), quad.transform.position.x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, -0.5), quad.transform.scale.x, 1e-6);
}

test "the rectangle a text covers is its glyphs', placed, and nothing for nothing drawn" {
    const covered = (try measureBounds(layout.testing.font(), "AV", .{ .transform = .{ .position = .{ .x = 1, .y = 1, .z = 0 }, .rotation = 0, .scale = .{ .x = 1, .y = 1 } }, .size = 2 })).?;
    const bounds = covered.bounds();
    // "AV" covers (0, 0)..(0.9, 0.7) em: at size 2 from (1, 1), (1, 1)..(2.8, 2.4).
    try std.testing.expectApproxEqAbs(@as(f32, 1), bounds.min.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 1), bounds.min.y, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 2.8), bounds.max.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 2.4), bounds.max.y, 1e-5);
    try std.testing.expectEqual(@as(?math.Transform2D, null), try measureBounds(layout.testing.font(), " ", .{}));
}
