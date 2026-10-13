//! Sprites: the component an authored entity draws one with (`Sprite`, naming it by `SpriteRef`), and
//! what makes it drawable — `lookup` finds one in its atlas, `resolve` builds the quad that draws it,
//! `quadFor` is the pure half of that.
//!
//! **The renderer's, under it** (root `CLAUDE.md`, Structure): a sprite is a component the renderer
//! consumes, so it lives with the system that draws it, not at the systems' level beside it.
//!
//! **Its own namespace, apart from the asset set** whose `resolveSprite` this was: owning loaded assets
//! and turning a sprite name into a quad are two jobs, and the second needs the renderer.
//!
//! `sprites.zig`, not `sprite.zig`, beside `Sprite.zig`, because the disk this was written on does not
//! tell the two apart — as `renderer2d/tilemap/tilemaps.zig` beside `Tilemap.zig`.

const std = @import("std");
const math = @import("math");
const core = @import("core");

const Renderer2D = @import("../Renderer2D.zig");
const AssetSet = @import("../../assets/AssetSet.zig");
/// The standard sprite component: which sprite an entity draws, and its tint.
pub const Sprite = @import("Sprite.zig");
/// A sprite named in authored data: atlas plus sprite *name*.
pub const SpriteRef = @import("SpriteRef.zig");

const log = std.log.scoped(.sprite);

/// A sprite found in its atlas: the loaded atlas, and the sprite's rects in it.
pub const Found = struct {
    atlas: core.Atlas,
    sprite: core.Atlas.Sprite,
};

/// `ref`'s sprite, its atlas loaded into `set` if it was not — for what needs the sprite's rects
/// without a quad: an animation swapping the source rect of a quad it already has, a UI thumbnail.
/// An unknown name is logged, since the error alone cannot say *which* name, and a typo in a scene
/// file is the usual cause.
pub fn lookup(set: *AssetSet, ref: SpriteRef) !Found {
    const atlas = try set.loadAtlas(ref.atlas);
    const index = atlas.find(ref.name.text()) orelse {
        log.err("atlas {f} has no sprite named '{s}'", .{ ref.atlas, ref.name.text() });
        return error.UnknownAtlasSprite;
    };
    return .{ .atlas = atlas, .sprite = atlas.sprite(index) orelse return error.UnknownAtlasSprite };
}

/// The quad that draws `ref`'s sprite at `placement`, its atlas loaded into `set` if it was not.
///
/// The quad holds the page's *resource* handle, resolved here once. That is the right trade for a
/// sprite that lives as long as its atlas does; one that must survive an unload should keep the
/// `SpriteRef` and resolve per frame instead.
pub fn resolve(set: *AssetSet, ref: SpriteRef, placement: Placement) !Renderer2D.Quad {
    const found = try lookup(set, ref);
    var quad = quadFor(found.atlas.page, found.atlas.pixels_per_unit, found.sprite, placement);
    // The atlas's own filter (`atlas.MetaData.filter`): every program samples its art alike.
    quad.filter = found.atlas.filter;
    return quad;
}

/// Where and how large to draw a resolved sprite.
pub const Placement = struct {
    /// The centre of the sprite's *untrimmed* bounds. `z` is depth: farther is larger.
    position: math.Vec3f,
    /// Radians, counter-clockwise.
    rotation: f32 = 0,
    /// The entity's own scale on top of the art's, per axis; negative flips — and flips the trim
    /// offset with it, which `Atlas.Sprite.transform` does because it scales the offset by this sign.
    scale: math.Vec2f = .{ .x = 1, .y = 1 },
    tint: math.Color = .white,
};

/// The quad that draws `sprite` from `page` at `placement`, at `pixels_per_unit` — its atlas's scale.
///
/// **The scale is the atlas's** (`atlas.MetaData.pixels_per_unit`), so every program draws a sprite
/// at one size with nothing to restate. It was a `world_per_pixel` every caller passed, declared by the
/// game (`game.Art`, since removed) and copied by the editor to draw the scene as the game did.
///
/// Sized from the sprite's **untrimmed** pixel size, then moved through `Atlas.Sprite.transform`,
/// which applies the trim offset and the flip between image y-down and world y-up. Sizing from the
/// trimmed rect instead would stretch trimmed content to fill bounds it no longer spans, and doing
/// the offset by hand is where the flip gets lost.
pub fn quadFor(page: core.Gpu.Texture.Handle, pixels_per_unit: f32, sprite: core.Atlas.Sprite, placement: Placement) Renderer2D.Quad {
    const bounds = math.Transform2D{
        .translation = placement.position,
        .rotation = placement.rotation,
        .scale = .{
            .x = @as(f32, @floatFromInt(sprite.size.width)) / pixels_per_unit * placement.scale.x,
            .y = @as(f32, @floatFromInt(sprite.size.height)) / pixels_per_unit * placement.scale.y,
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
    const quad = quadFor(page, 100, sprite, .{ .position = .{ .x = 1, .y = 2, .z = 0.5 } });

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
    const quad = quadFor(.next(), 100, sprite, .{ .position = .{ .x = 1, .y = 2, .z = 0.5 }, .scale = .{ .x = 2, .y = -1 } });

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
    const quad = quadFor(.next(), 10, sprite, .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .tint = tint });
    try std.testing.expect(quad.source_rotated);
    try std.testing.expectEqual(tint, quad.tint);
    // Untrimmed size, unrotated: the *sprite* is 10 wide and 20 tall whatever the page stores.
    try std.testing.expectApproxEqAbs(@as(f32, 1), quad.transform.scale.x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 2), quad.transform.scale.y, 1e-6);
}
