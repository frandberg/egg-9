//! Turning a sprite into something drawable: `lookup` finds an atlas sprite in its atlas, `resolve`
//! builds the quad that draws a sprite's source, and `makeQuad` and `makeTextureQuad` are the pure
//! halves of that.

const std = @import("std");
const math = @import("math");
const core = @import("core");

const Renderer2D = @import("../Renderer2D.zig");
const AssetSet = @import("../../assets/AssetSet.zig");
const SpriteRef = @import("SpriteRef.zig");
const Sprite = @import("Sprite.zig");

const log = std.log.scoped(.engine);

/// A sprite found in its atlas: the loaded atlas, the sprite's frame index in it, and its rects.
pub const LoadedSprite = struct {
    atlas: core.Assets.Atlas,
    index: u32,
    sprite: core.Assets.Atlas.Sprite,
};

/// `ref`'s sprite, its atlas loaded into `set` if it was not — for what needs the sprite's rects
/// without a quad: an animation swapping the source rect of a quad it already has, a UI thumbnail.
/// `error.UnknownAtlasSprite` for a name the atlas lacks, logged with the name, since the error alone
/// cannot say which; the atlas's load errors otherwise.
/// What finding a sprite fails with: loading its atlas or texture, and a name its atlas lacks.
pub const LookupError = core.Assets.Error || error{UnknownAtlasSprite};

pub fn lookup(set: *AssetSet, ref: SpriteRef) LookupError!LoadedSprite {
    const atlas = try set.loadAtlas(ref.atlas);
    const index = atlas.find(ref.name.text()) orelse {
        log.warn("atlas {f} has no sprite named '{s}'", .{ ref.atlas, ref.name.text() });
        return error.UnknownAtlasSprite;
    };
    // `find` answers only with an index the atlas has.
    return .{ .atlas = atlas, .index = index, .sprite = atlas.sprite(index) orelse unreachable };
}

/// The quad that draws `source` at `placement`, its asset loaded into `set` if it was not. An atlas
/// sprite is sized by the atlas's `pixels_per_unit`, sampled by its `filter` and lit by its normal page
/// if it has one, its errors `lookup`'s; a texture is the whole image, sized by its own
/// `pixels_per_unit` and sampled by its own `filter` (`makeTextureQuad`), its errors the texture's load.
///
/// The quad holds the page's or the texture's handle, valid while the asset stays loaded; a sprite
/// that must survive an unload keeps its `Sprite.Source` and resolves again.
pub fn resolve(set: *AssetSet, source: Sprite.Source, placement: Placement) LookupError!Renderer2D.Quad {
    switch (source) {
        .atlas_sprite => |ref| {
            const found = try lookup(set, ref);
            return resolveSprite(found.atlas, found.sprite, placement);
        },
        .texture => |handle| return makeTextureQuad(try set.loadTexture(handle), placement),
    }
}

/// The quad that draws frame `index` of `atlas` at `placement` — what an animation shows, each frame its
/// own size and trim. `null` for an index the atlas lacks.
pub fn resolveFrame(atlas: core.Assets.Atlas, index: u32, placement: Placement) ?Renderer2D.Quad {
    return resolveSprite(atlas, atlas.sprite(index) orelse return null, placement);
}

fn resolveSprite(atlas: core.Assets.Atlas, sprite: core.Assets.Atlas.Sprite, placement: Placement) Renderer2D.Quad {
    var quad = makeQuad(atlas.page, atlas.pixels_per_unit, sprite, placement);
    // The atlas's own filter (`asset.AtlasLayout.MetaData.filter`), and its normal page, laid out as
    // the page is, so the sprite is lit by it where its color is.
    quad.filter = atlas.filter;
    quad.normal_map = atlas.normal_page;
    return quad;
}

/// Where and how large to draw a resolved sprite — `Sprite.placeAt` makes one from an entity.
pub const Placement = struct {
    /// The center of the sprite's *untrimmed* bounds, in world units. `z` is depth: farther is larger.
    position: math.Vec3f,
    /// Radians, counterclockwise.
    rotation: f32 = 0,
    /// The entity's own scale on top of the art's, per axis; negative flips, the trim offset mirrored
    /// with it.
    scale: math.Vec2f = .{ .x = 1, .y = 1 },
    tint: math.Color = .white,
    unlit: bool = false,
};

/// The quad that draws `sprite` from `page` at `placement`, at `pixels_per_unit` — its atlas's
/// `asset.AtlasLayout.MetaData.pixels_per_unit`. The pure half of `resolve`, which also sets the
/// atlas's filter and normal map.
///
/// Sized from the sprite's **untrimmed** pixel size, then moved through `Atlas.Sprite.transform`,
/// which applies the trim offset and the flip between image y-down and world y-up.
// Sizing from the trimmed rect would stretch trimmed content over bounds it no longer spans.
pub fn makeQuad(page: core.Gpu.Texture.Handle, pixels_per_unit: f32, sprite: core.Assets.Atlas.Sprite, placement: Placement) Renderer2D.Quad {
    const bounds = math.Transform2D{
        .position = placement.position,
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
        .unlit = placement.unlit,
    };
}

/// The quad that draws the whole of `texture` at `placement`: its size the texture's in world units
/// (`Assets.Texture.worldSize`, by its `pixels_per_unit`) times the placement's scale, which flips it
/// where negative; sampled by the texture's `filter`; no source rect and no normal map. The pure half of
/// `resolve` for a texture sprite.
pub fn makeTextureQuad(texture: core.Assets.Texture, placement: Placement) Renderer2D.Quad {
    const size = texture.worldSize();
    return .{
        .transform = .{
            .position = placement.position,
            .rotation = placement.rotation,
            .scale = .{ .x = size.x * placement.scale.x, .y = size.y * placement.scale.y },
        },
        .texture = texture.handle,
        .filter = texture.filter,
        .tint = placement.tint,
        .unlit = placement.unlit,
    };
}

test "a texture sprite is the whole texture at its own size and filter, scaled and flipped by its placement" {
    // 64 by 32 pixels at 16 to a unit: four units by two, drawn nearest as the texture asks.
    const texture: core.Assets.Texture = .{ .handle = .next(), .size = .{ .width = 64, .height = 32 }, .pixels_per_unit = 16, .filter = .nearest };
    const tint = math.Color{ .r = 1, .g = 0.5, .b = 0.25, .a = 1 };
    const quad = makeTextureQuad(texture, .{ .position = .{ .x = 1, .y = 2, .z = 0.5 }, .rotation = 0.25, .scale = .{ .x = -2, .y = 1 }, .tint = tint, .unlit = true });

    try std.testing.expectEqual(@as(f32, -8), quad.transform.scale.x);
    try std.testing.expectEqual(@as(f32, 2), quad.transform.scale.y);
    try std.testing.expectEqual(math.Vec3f{ .x = 1, .y = 2, .z = 0.5 }, quad.transform.position);
    try std.testing.expectEqual(@as(f32, 0.25), quad.transform.rotation);
    try std.testing.expectEqual(texture.handle, quad.texture.?);
    try std.testing.expectEqual(core.Gpu.Sampler.Filter.nearest, quad.filter);
    // The whole texture, upright, with nothing of an atlas's.
    try std.testing.expectEqual(@as(?math.Rectf, null), quad.source);
    try std.testing.expect(!quad.source_rotated);
    try std.testing.expectEqual(@as(?core.Gpu.Texture.Handle, null), quad.normal_map);
    try std.testing.expectEqual(tint, quad.tint);
    try std.testing.expect(quad.unlit);
}

test "a sprite is sized from its untrimmed pixels, with the trim offset applied" {
    // A 30x30 sprite whose content is the 20x14 rect starting 5px in and 4px down — the
    // `frame_shapes_test_atlas.json` "trimmed" frame, written out by hand.
    const sprite = core.Assets.Atlas.Sprite{
        .uv = .{ .origin = .{ .x = 0.5, .y = 0 }, .size = .{ .width = 20.0 / 64.0, .height = 14.0 / 64.0 } },
        .local = .{ .origin = .{ .x = 5.0 / 30.0, .y = 4.0 / 30.0 }, .size = .{ .width = 20.0 / 30.0, .height = 14.0 / 30.0 } },
        .size = .{ .width = 30, .height = 30 },
        .rotated = false,
    };
    const page: core.Gpu.Texture.Handle = .next();
    const quad = makeQuad(page, 100, sprite, .{ .position = .{ .x = 1, .y = 2, .z = 0.5 } });

    // Bounds are 0.3 x 0.3; the content is 20/30 and 14/30 of that.
    try std.testing.expectApproxEqAbs(@as(f32, 0.2), quad.transform.scale.x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.14), quad.transform.scale.y, 1e-6);
    // 4px of margin above and 12px below puts the content 4px *above* center in world space.
    try std.testing.expectApproxEqAbs(@as(f32, 1), quad.transform.position.x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 2.04), quad.transform.position.y, 1e-6);
    try std.testing.expectEqual(@as(f32, 0.5), quad.transform.position.z);
    try std.testing.expectEqual(page, quad.texture);
    try std.testing.expectEqual(sprite.uv, quad.source.?);
}

test "a scaled placement scales the quad, and a flip mirrors the trim offset" {
    // The trimmed sprite above: its content sits 4px above center in a 30px-tall sprite.
    const sprite = core.Assets.Atlas.Sprite{
        .uv = .{ .origin = .{ .x = 0.5, .y = 0 }, .size = .{ .width = 20.0 / 64.0, .height = 14.0 / 64.0 } },
        .local = .{ .origin = .{ .x = 5.0 / 30.0, .y = 4.0 / 30.0 }, .size = .{ .width = 20.0 / 30.0, .height = 14.0 / 30.0 } },
        .size = .{ .width = 30, .height = 30 },
        .rotated = false,
    };
    const quad = makeQuad(.next(), 100, sprite, .{ .position = .{ .x = 1, .y = 2, .z = 0.5 }, .scale = .{ .x = 2, .y = -1 } });

    try std.testing.expectApproxEqAbs(@as(f32, 0.4), quad.transform.scale.x, 1e-6);
    // Flipped vertically: drawn upside down, and its content now 4px *below* center.
    try std.testing.expectApproxEqAbs(@as(f32, -0.14), quad.transform.scale.y, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 1.96), quad.transform.position.y, 1e-6);
}

test "a rotated sprite passes its rotation flag and the placement's tint through" {
    const sprite = core.Assets.Atlas.Sprite{
        .uv = .{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 1, .height = 1 } },
        .local = .{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 1, .height = 1 } },
        .size = .{ .width = 10, .height = 20 },
        .rotated = true,
    };
    const tint = math.Color{ .r = 0.2, .g = 1, .b = 0.2, .a = 1 };
    const quad = makeQuad(.next(), 10, sprite, .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .tint = tint });
    try std.testing.expect(quad.source_rotated);
    try std.testing.expectEqual(tint, quad.tint);
    // Untrimmed size, unrotated: the *sprite* is 10 wide and 20 tall whatever the page stores.
    try std.testing.expectApproxEqAbs(@as(f32, 1), quad.transform.scale.x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 2), quad.transform.scale.y, 1e-6);
}

test "a frame resolves from its own rect and size, with the atlas's filter, and an index past the frames is none" {
    // Two frames of different sizes, as an animation's frames may be: the second 8x4 at (16, 0).
    const layout: @import("asset").AtlasLayout = .{
        .frames = &.{
            .{ .filename = "a", .frame = .{ .x = 0, .y = 0, .w = 16, .h = 16 } },
            .{ .filename = "b", .frame = .{ .x = 16, .y = 0, .w = 8, .h = 4 } },
        },
        .meta = .{ .image = "p.png", .size = .{ .w = 32, .h = 16 } },
    };
    const atlas: core.Assets.Atlas = .{ .page = .next(), .layout = &layout, .pixels_per_unit = 16, .filter = .nearest };
    const quad = resolveFrame(atlas, 1, .{ .position = .{ .x = 0, .y = 0, .z = 0 } }).?;
    try std.testing.expectEqual(math.Rectf{ .origin = .{ .x = 0.5, .y = 0 }, .size = .{ .width = 0.25, .height = 0.25 } }, quad.source.?);
    // 8x4 pixels at 16 to a unit.
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), quad.transform.scale.x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.25), quad.transform.scale.y, 1e-6);
    try std.testing.expectEqual(core.Gpu.Sampler.Filter.nearest, quad.filter);
    try std.testing.expectEqual(@as(?Renderer2D.Quad, null), resolveFrame(atlas, 2, .{ .position = .{ .x = 0, .y = 0, .z = 0 } }));
}
