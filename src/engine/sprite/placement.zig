//! Where a resolved sprite is drawn, and the quad that draws it — the pure half of resolving a
//! `SpriteRef`, which `AssetSet.resolveSprite` does with a loaded atlas.

const std = @import("std");
const math = @import("math");
const core = @import("core");

const Renderer2D = @import("../renderer2d/Renderer2D.zig");

/// Where and how large to draw a resolved sprite.
pub const Placement = struct {
    /// The centre of the sprite's *untrimmed* bounds. `z` is depth: farther is larger.
    position: math.Vec3f,
    /// Radians, counter-clockwise.
    rotation: f32 = 0,
    /// World units per atlas pixel, so sprites keep their relative sizes from the art. One factor
    /// for every sprite in a scene is what makes a 48px sprite twice the size of a 24px one.
    world_per_pixel: f32,
    /// The entity's own scale on top of the art's, per axis; negative flips — and flips the trim
    /// offset with it, which `Atlas.Sprite.transform` does because it scales the offset by this sign.
    scale: math.Vec2f = .{ .x = 1, .y = 1 },
    tint: math.Color = .white,
};

/// The quad that draws `sprite` from `page` at `placement`.
///
/// Sized from the sprite's **untrimmed** pixel size, then moved through `Atlas.Sprite.transform`,
/// which applies the trim offset and the flip between image y-down and world y-up. Sizing from the
/// trimmed rect instead would stretch trimmed content to fill bounds it no longer spans, and doing
/// the offset by hand is where the flip gets lost.
pub fn quadFor(page: core.Gpu.Texture.Handle, sprite: core.Atlas.Sprite, placement: Placement) Renderer2D.Quad {
    const bounds = math.Transform2D{
        .translation = placement.position,
        .rotation = placement.rotation,
        .scale = .{
            .x = @as(f32, @floatFromInt(sprite.size.width)) * placement.world_per_pixel * placement.scale.x,
            .y = @as(f32, @floatFromInt(sprite.size.height)) * placement.world_per_pixel * placement.scale.y,
        },
    };
    return .{
        .transform = sprite.transform(bounds),
        .texture = page,
        .source = sprite.uv,
        .source_rotated = sprite.rotated,
        .tint = placement.tint,
    };
}

test "a sprite is sized from its untrimmed pixels, with the trim offset applied" {
    // A 30x30 sprite whose content is the 20x14 rect starting 5px in and 4px down — the
    // `frame_shapes_test_atlas.json` "trimmed" frame, written out by hand.
    const sprite = core.Atlas.Sprite{
        .uv = .{ .origin = .{ .x = 0.5, .y = 0 }, .size = .{ .width = 20.0 / 64.0, .height = 14.0 / 64.0 } },
        .local = .{ .origin = .{ .x = 5.0 / 30.0, .y = 4.0 / 30.0 }, .size = .{ .width = 20.0 / 30.0, .height = 14.0 / 30.0 } },
        .size = .{ .width = 30, .height = 30 },
        .rotated = false,
    };
    const page: core.Gpu.Texture.Handle = .next();
    const quad = quadFor(page, sprite, .{ .position = .{ .x = 1, .y = 2, .z = 0.5 }, .world_per_pixel = 0.01 });

    // Bounds are 0.3 x 0.3; the content is 20/30 and 14/30 of that.
    try std.testing.expectApproxEqAbs(@as(f32, 0.2), quad.transform.scale.x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.14), quad.transform.scale.y, 1e-6);
    // 4px of margin above and 12px below puts the content 4px *above* centre in world space.
    try std.testing.expectApproxEqAbs(@as(f32, 1), quad.transform.translation.x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 2.04), quad.transform.translation.y, 1e-6);
    try std.testing.expectEqual(@as(f32, 0.5), quad.transform.translation.z);
    try std.testing.expectEqual(page, quad.texture);
    try std.testing.expectEqual(sprite.uv, quad.source.?);
}

test "a scaled placement scales the quad, and a flip mirrors the trim offset" {
    // The trimmed sprite above: its content sits 4px above centre in a 30px-tall sprite.
    const sprite = core.Atlas.Sprite{
        .uv = .{ .origin = .{ .x = 0.5, .y = 0 }, .size = .{ .width = 20.0 / 64.0, .height = 14.0 / 64.0 } },
        .local = .{ .origin = .{ .x = 5.0 / 30.0, .y = 4.0 / 30.0 }, .size = .{ .width = 20.0 / 30.0, .height = 14.0 / 30.0 } },
        .size = .{ .width = 30, .height = 30 },
        .rotated = false,
    };
    const quad = quadFor(.next(), sprite, .{ .position = .{ .x = 1, .y = 2, .z = 0.5 }, .world_per_pixel = 0.01, .scale = .{ .x = 2, .y = -1 } });

    try std.testing.expectApproxEqAbs(@as(f32, 0.4), quad.transform.scale.x, 1e-6);
    // Flipped vertically: drawn upside down, and its content now 4px *below* centre.
    try std.testing.expectApproxEqAbs(@as(f32, -0.14), quad.transform.scale.y, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 1.96), quad.transform.translation.y, 1e-6);
}

test "a rotated sprite passes its rotation flag and the placement's tint through" {
    const sprite = core.Atlas.Sprite{
        .uv = .{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 1, .height = 1 } },
        .local = .{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 1, .height = 1 } },
        .size = .{ .width = 10, .height = 20 },
        .rotated = true,
    };
    const tint = math.Color{ .r = 0.2, .g = 1, .b = 0.2, .a = 1 };
    const quad = quadFor(.next(), sprite, .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .world_per_pixel = 0.1, .tint = tint });
    try std.testing.expect(quad.source_rotated);
    try std.testing.expectEqual(tint, quad.tint);
    // Untrimmed size, unrotated: the *sprite* is 10 wide and 20 tall whatever the page stores.
    try std.testing.expectApproxEqAbs(@as(f32, 1), quad.transform.scale.x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 2), quad.transform.scale.y, 1e-6);
}
