//! The engine's standard sprite component: what an authored entity draws — a sprite of an atlas, or a
//! whole texture — and its tint. Where it is drawn, turned and scaled comes from the entity's world
//! placement (`math.Transform2D`); how large the art is, from its asset's `pixels_per_unit`.

const std = @import("std");
const math = @import("math");
const asset = @import("asset");
const SpriteRef = @import("SpriteRef.zig");
const Placement = @import("resolve.zig").Placement;

source: Source,
/// Multiplied with the sprite's texels, in linear colour; alpha fades the whole sprite.
tint: math.Color = .white,
/// Out of the light: drawn at its own colour in a lit scene, as a glow or a lamp is
/// (`Renderer2D.Quad.unlit`).
unlit: bool = false,

/// What a sprite draws. Saved in a scene as `{"atlas_sprite": {"atlas": …, "name": …}}` or
/// `{"texture": …}`.
pub const Source = union(enum) {
    /// A sprite of an atlas, by name: trimmed, packed and perhaps rotated in its page, lit by the
    /// atlas's normal page if it has one, and animated by an animator through the atlas's frame tags.
    atlas_sprite: SpriteRef,
    /// The whole of a texture: one frame, untrimmed, with no normal map. An animator plays an atlas's
    /// frames, so a texture sprite is not animated.
    texture: asset.TextureHandle,
};

/// What drawing this sprite loads, appended to `handles`: its atlas or its texture
/// (`scene2d.findAssets`).
pub fn listAssets(self: @This(), allocator: std.mem.Allocator, handles: *std.ArrayList(asset.Handle)) std.mem.Allocator.Error!void {
    try handles.append(allocator, switch (self.source) {
        .atlas_sprite => |ref| .{ .atlas = ref.atlas },
        .texture => |texture| .{ .texture = texture },
    });
}

/// Where `sprite.resolve` should draw this sprite for an entity placed at `world`.
pub fn placeAt(self: @This(), world: math.Transform2D) Placement {
    return .{
        .position = world.position,
        .rotation = world.rotation,
        .scale = world.scale,
        .tint = self.tint,
        .unlit = self.unlit,
    };
}
