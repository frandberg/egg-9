//! Background layers drawn from texture assets: `resolve` makes the `Renderer2D.BackgroundLayer` that
//! repeats a texture across the world where a `Placement` puts it, one tile the texture's own world
//! size and sampled by its own filter — as `sprite.resolve` sizes and samples a quad by its atlas.
//! `makeLayer` is the pure half of that.
//!
//! A typical start: `const layer = try background.resolve(&set, sky, .{ .parallax = .{ .x = 0.1,
//! .y = 0.1 } })`, kept, then `renderer.drawBackground(layer)` each frame.

const std = @import("std");
const math = @import("math");
const core = @import("core");
const asset = @import("asset");

const Renderer2D = @import("Renderer2D.zig");
const AssetSet = @import("../assets/AssetSet.zig");

/// Where a background layer lies and how it moves and looks: everything a
/// `Renderer2D.BackgroundLayer` holds but what its texture decides.
pub const Placement = struct {
    /// How far the layer moves per unit the camera moves, per axis. 1 is fixed in the world, like a
    /// sprite; 0 is fixed on screen; 0.2 is a far hill.
    parallax: math.Vec2f = .{ .x = 1, .y = 1 },
    /// Where a tile's bottom-left corner sits, in the layer's own space — the world, at parallax 1.
    offset: math.Vec2f = .{ .x = 0, .y = 0 },
    /// Repeat vertically too. A sky does; a row of hills does not — one band of tiles starting at
    /// `offset.y`, transparent above and below.
    repeat_y: bool = true,
    /// Multiplied in, as a quad's tint is.
    tint: math.Color = .white,
};

/// A background layer as a scene holds it (`scene2d.Settings.backdrops`): which texture, and where.
/// `resolve` makes the layer drawn.
pub const Backdrop = struct {
    texture: asset.TextureHandle,
    placement: Placement = .{},
};

/// The layer that repeats `texture` where `placement` puts it, the texture loaded into `set` if it
/// was not: one tile is the texture at its own `pixels_per_unit` (`Assets.Texture.worldSize`),
/// sampled by its own `filter`. Fails with the texture's load error.
///
/// The layer holds the texture's GPU handle, valid while `set` holds the texture.
pub fn resolve(set: *AssetSet, texture: asset.TextureHandle, placement: Placement) core.Assets.Error!Renderer2D.BackgroundLayer {
    return makeLayer(try set.loadTexture(texture), placement);
}

/// The layer that repeats the loaded `texture` where `placement` puts it. The pure half of `resolve`.
pub fn makeLayer(texture: core.Assets.Texture, placement: Placement) Renderer2D.BackgroundLayer {
    return .{
        .texture = texture.handle,
        .tile_size = texture.worldSize(),
        .filter = texture.filter,
        .parallax = placement.parallax,
        .offset = placement.offset,
        .repeat_y = placement.repeat_y,
        .tint = placement.tint,
    };
}

test "a layer's tile is its texture at the texture's own scale, sampled by its filter" {
    const handle: core.Gpu.Texture.Handle = .next();
    // 48 x 16 pixels at 16 to a unit: one tile is 3 x 1 units, not square and not the pixel size.
    const texture: core.Assets.Texture = .{ .handle = handle, .size = .{ .width = 48, .height = 16 }, .pixels_per_unit = 16, .filter = .nearest };
    const placement: Placement = .{
        .parallax = .{ .x = 0.25, .y = 0.5 },
        .offset = .{ .x = 2, .y = -3 },
        .repeat_y = false,
        .tint = .{ .r = 0.5, .g = 0.25, .b = 1, .a = 0.75 },
    };
    const layer = makeLayer(texture, placement);
    try std.testing.expectEqual(handle, layer.texture);
    // Catches a tile sized by pixels, by a scale other than the texture's, or with its axes swapped.
    try std.testing.expectEqual(math.Vec2f{ .x = 3, .y = 1 }, layer.tile_size);
    // Catches the layer's default, `.linear`, left in place of the texture's own.
    try std.testing.expectEqual(.nearest, layer.filter);
    // The placement passes through whole.
    try std.testing.expectEqual(placement.parallax, layer.parallax);
    try std.testing.expectEqual(placement.offset, layer.offset);
    try std.testing.expectEqual(false, layer.repeat_y);
    try std.testing.expectEqual(placement.tint, layer.tint);
}
