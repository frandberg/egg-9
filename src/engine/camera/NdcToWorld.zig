//! A camera's map from a target's normalized device coordinates to the world, as an affine:
//! `world = origin + ndc.x · x + ndc.y · y`, NDC `(-1, -1)` the target's top-left. What a camera's
//! `ndcToWorld` returns, taken once and applied per point — a shader applies it per pixel with two
//! multiply-adds.

const math = @import("math");

const NdcToWorld = @This();

/// The world step for NDC x going from 0 to 1.
x: math.Vec2f,
/// The world step for NDC y going from 0 to 1 — down the target.
y: math.Vec2f,
/// The world point at the target's centre.
origin: math.Vec2f,

/// The world point at `ndc`.
pub fn apply(self: NdcToWorld, ndc: math.Vec2f) math.Vec2f {
    return .{
        .x = self.origin.x + ndc.x * self.x.x + ndc.y * self.y.x,
        .y = self.origin.y + ndc.x * self.x.y + ndc.y * self.y.y,
    };
}
