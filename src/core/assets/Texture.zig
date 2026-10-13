//! A loaded texture asset: the GPU texture, its size, and the scale and filter its art is drawn with — what
//! `Assets.texture` hands back, as `Atlas` is what `Assets.atlas` does.
//!
//! **The scale is the asset's** (`texture.MetaData.pixels_per_unit`), so whatever draws the texture
//! in the world sizes it the same way, and no program restates it.

const math = @import("math");
const Gpu = @import("../gpu/gpu.zig");

const Texture = @This();

handle: Gpu.Texture.Handle,
/// In pixels.
size: math.Size2Du,
/// Image pixels per world unit.
pixels_per_unit: f32,
/// How it is sampled (`texture.MetaData.filter`).
filter: Gpu.Sampler.Filter,

/// The texture's size in world units, at its own scale — one tile of a background layer drawn at the
/// art's density.
pub fn worldSize(self: Texture) math.Vec2f {
    return .{
        .x = @as(f32, @floatFromInt(self.size.width)) / self.pixels_per_unit,
        .y = @as(f32, @floatFromInt(self.size.height)) / self.pixels_per_unit,
    };
}
