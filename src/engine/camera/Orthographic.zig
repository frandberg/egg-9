//! An orthographic camera: a `Transform3D` placing the view in the world, looking along its forward,
//! and a `Projection` saying how much of the world a target of a given size shows, the same at every
//! distance. World units with y up; a target's pixels count from its top-left. A plain value, handed to
//! whatever draws as a `Camera` (`.{ .orthographic = camera }`). A 2D view is one turned only about +z
//! (`math.Transform3D.fromTransform2D`).
//!
//! Set the placement with `setTransform`, which keeps the matrices in step; to pan, read
//! `transform()`, amend it and set it back.

const math = @import("math");

const NdcToWorld = @import("NdcToWorld.zig");
const frustum = @import("frustum.zig");

const Orthographic = @This();

/// What `world_matrix` and `view_matrix` are derived from. Read it with `transform()`; set it with
/// `setTransform`.
transform_value: math.Transform3D,
/// The camera's transform as a matrix: view space to world.
world_matrix: math.Mat4f,
/// The inverse of `world_matrix`: world to view space.
view_matrix: math.Mat4f,
projection: Projection,
near: f32 = 0.0,
far: f32 = 1.0,

/// How the visible world extent follows the target's size.
///
/// The three differ only in which quantity stays fixed as the target resizes. A player sees the
/// difference — under a fitted axis, a wider window shows no more of the world — so `Desc.projection`
/// has no default.
pub const Projection = union(enum) {
    /// A world unit is always this many pixels. Resizing either axis reveals more or less world and
    /// never changes how large anything appears. What pixel art and tile maps want.
    fixed_scale: f32,
    /// This many world units always span the window height. Widening reveals more world; shortening
    /// scales everything down. Guarantees a fixed vertical field of view, so no one can see further
    /// by resizing.
    fit_height: f32,
    /// This many world units always span the window width; the mirror of `fit_height`.
    fit_width: f32,
};

pub const Desc = struct {
    projection: Projection,
    /// The z range drawn, relative to the camera's own z: `near` maps to depth 0 and `far` to 1.
    near: f32 = 0.0,
    far: f32 = 1.0,
    transform: math.Transform3D = .identity,
};

pub fn init(desc: Desc) Orthographic {
    var camera = Orthographic{
        .transform_value = undefined,
        .world_matrix = undefined,
        .view_matrix = undefined,
        .projection = desc.projection,
        .near = desc.near,
        .far = desc.far,
    };

    camera.setTransform(desc.transform);
    return camera;
}

/// Place the camera: `position` is the world point at the view's center, `rotation` turns the
/// view, and a `scale` above 1 shows more of the world (zooms out).
pub fn setTransform(self: *Orthographic, new_transform: math.Transform3D) void {
    self.transform_value = new_transform;
    self.world_matrix = new_transform.mat4();
    self.view_matrix = new_transform.inverseMat4();
}

/// The transform this camera was last given.
pub fn transform(self: Orthographic) math.Transform3D {
    return self.transform_value;
}

pub fn worldMatrix(self: Orthographic) math.Mat4f {
    return self.world_matrix;
}

pub fn viewMatrix(self: Orthographic) math.Mat4f {
    return self.view_matrix;
}

/// The visible world extent for a target of this size.
pub fn visibleExtent(self: Orthographic, target_size: math.Size2Du) math.Size2Df {
    const width: f32 = @floatFromInt(target_size.width);
    const height: f32 = @floatFromInt(target_size.height);
    const aspect = width / height;

    return switch (self.projection) {
        .fixed_scale => |pixels_per_unit| .{
            .width = width / pixels_per_unit,
            .height = height / pixels_per_unit,
        },
        .fit_height => |world_height| .{
            .width = world_height * aspect,
            .height = world_height,
        },
        .fit_width => |world_width| .{
            .width = world_width,
            .height = world_width / aspect,
        },
    };
}

/// Scale the view. A factor above 1 zooms *in* — things get larger and less world is visible.
///
/// Which way the projection's scalar moves depends on the variant: more pixels per unit zooms in,
/// and so does a smaller fitted extent. This keeps the variant and moves the scalar the right way.
pub fn zoomBy(self: *Orthographic, factor: f32) void {
    self.projection = switch (self.projection) {
        .fixed_scale => |pixels_per_unit| .{ .fixed_scale = pixels_per_unit * factor },
        .fit_height => |world_height| .{ .fit_height = world_height / factor },
        .fit_width => |world_width| .{ .fit_width = world_width / factor },
    };
}

/// The active projection's scalar, whichever variant it is.
///
/// What it *means* depends on the variant — pixels per world unit for `fixed_scale`, world units of
/// extent for the fitted pair — and so does which direction zooms in, so zoom with `zoomBy` rather
/// than arithmetic on this. It is for bounds, paired with `clampZoom`.
pub fn zoomScalar(self: Orthographic) f32 {
    return switch (self.projection) {
        inline else => |value| value,
    };
}

/// Hold the projection's scalar within `[min, max]`, keeping the variant.
///
/// The bounds are in the active variant's own units, as `zoomScalar` reads them.
pub fn clampZoom(self: *Orthographic, min: f32, max: f32) void {
    const clamped = @min(@max(self.zoomScalar(), min), max);
    self.projection = switch (self.projection) {
        .fixed_scale => .{ .fixed_scale = clamped },
        .fit_height => .{ .fit_height = clamped },
        .fit_width => .{ .fit_width = clamped },
    };
}

/// View space to clip space on a target of this size, y negated so world +y is up on screen.
pub fn projectionMatrix(self: Orthographic, target_size: math.Size2Du) math.Mat4f {
    const extent = self.visibleExtent(target_size);
    const half_width = extent.width * 0.5;
    const half_height = extent.height * 0.5;

    return math.makeOrthographic(
        -half_width,
        half_width,
        -half_height,
        half_height,
        self.near,
        self.far,
    );
}

/// The world-space box around everything this camera shows on a target of this size, the camera's
/// own scale and rotation included.
///
/// **Conservative under rotation**: a rotated camera sees a rotated rectangle and this is its
/// axis-aligned bound, so it reports more than is visible, never less — culling by it never drops
/// something on screen.
pub fn worldBounds(self: Orthographic, target_size: math.Size2Du) math.AABB2f {
    const extent = self.visibleExtent(target_size);
    const half_width = extent.width * 0.5;
    const half_height = extent.height * 0.5;

    // The linear part maps the view-space box to world; its absolute value gives the half-extents.
    const half_x = @abs(self.world_matrix[0][0]) * half_width + @abs(self.world_matrix[1][0]) * half_height;
    const half_y = @abs(self.world_matrix[0][1]) * half_width + @abs(self.world_matrix[1][1]) * half_height;

    const center_x = self.world_matrix[3][0];
    const center_y = self.world_matrix[3][1];

    return .{
        .min = .{ .x = center_x - half_x, .y = center_y - half_y },
        .max = .{ .x = center_x + half_x, .y = center_y + half_y },
    };
}

/// The camera's NDC → world map on a target of `target_size`, as an affine:
/// `world = origin + ndc.x · x + ndc.y · y`, NDC `(-1, -1)` the target's top-left.
///
/// The inverse of `viewProjectionMatrix` for points on the camera's plane: NDC → view space
/// (undoing the projection's Y negation) → world through `world_matrix`, with the camera's own
/// rotation and scale. Taken once and applied per point — a shader can apply it per pixel with two
/// multiply-adds. `origin` is the camera's position. `pixelToWorld` is built on it.
pub fn ndcToWorld(self: Orthographic, target_size: math.Size2Du) NdcToWorld {
    const extent = self.visibleExtent(target_size);
    const half_width = extent.width * 0.5;
    const half_height = extent.height * 0.5;
    const m = self.world_matrix;
    return .{
        .x = .{ .x = m[0][0] * half_width, .y = m[0][1] * half_width },
        // NDC y = -1 is the top of the target, and world +y is up.
        .y = .{ .x = -m[1][0] * half_height, .y = -m[1][1] * half_height },
        .origin = .{ .x = m[3][0], .y = m[3][1] },
    };
}

/// The world point under `pixel`, on a target of `target_size` — pixels from the target's top-left,
/// as a render target is addressed. What picking with the mouse needs.
///
/// A cursor position from the window system is in **screen coordinates**, not pixels; scale it by
/// `framebufferSize / windowSize` first, or on a high-DPI display every pick lands at half the
/// distance from the corner.
pub fn pixelToWorld(self: Orthographic, pixel: math.Vec2f, target_size: math.Size2Du) math.Vec2f {
    const width: f32 = @floatFromInt(target_size.width);
    const height: f32 = @floatFromInt(target_size.height);
    return self.ndcToWorld(target_size).apply(.{ .x = pixel.x / width * 2.0 - 1.0, .y = pixel.y / height * 2.0 - 1.0 });
}

/// The pixel `world` lands on, on a target of `target_size` — the inverse of `pixelToWorld`. Through
/// `viewProjectionMatrix` itself, so it agrees with where the shader draws. For overlays drawn in
/// pixels over the scene: a selection outline, a debug label.
pub fn worldToPixel(self: Orthographic, world: math.Vec2f, target_size: math.Size2Du) math.Vec2f {
    const clip = math.Matrix.mulVecAffine(self.viewProjectionMatrix(target_size), math.Vec3f{ .x = world.x, .y = world.y, .z = 0 });
    return .{
        .x = (clip.x + 1.0) * 0.5 * @as(f32, @floatFromInt(target_size.width)),
        .y = (clip.y + 1.0) * 0.5 * @as(f32, @floatFromInt(target_size.height)),
    };
}

/// World to clip space on a target of this size — what the renderer's shaders project with.
pub fn viewProjectionMatrix(self: Orthographic, target_size: math.Size2Du) math.Mat4f {
    return math.Matrix.mulMat(self.projectionMatrix(target_size), self.view_matrix);
}

/// The corners of what a target of this size shows between `near` and `far` ahead of the camera's
/// plane, in the world: the near rectangle's bottom-left, bottom-right, top-right and top-left, then
/// the far one's — the same rectangle twice, the camera's scale and turn included.
pub fn frustumCorners(self: Orthographic, target_size: math.Size2Du, near: f32, far: f32) [8]math.Vec3f {
    const extent = self.visibleExtent(target_size);
    var corners: [8]math.Vec3f = undefined;
    frustum.placeRectangle(self.world_matrix, near, extent.width * 0.5, extent.height * 0.5, corners[0..4]);
    frustum.placeRectangle(self.world_matrix, far, extent.width * 0.5, extent.height * 0.5, corners[4..8]);
    return corners;
}

const std = @import("std");

test "world bounds follow the camera's position" {
    const camera = Orthographic.init(.{
        .projection = .{ .fit_height = 2.0 },
        .transform = .fromTransform2D(.{
            .position = .{ .x = 10.0, .y = -4.0, .z = 0.0 },
            .scale = .{ .x = 1.0, .y = 1.0 },
            .rotation = 0.0,
        }),
    });

    // A square target, so `fit_height = 2` gives a 2x2 world extent centered on the camera.
    const bounds = camera.worldBounds(.{ .width = 100, .height = 100 });

    try std.testing.expectApproxEqAbs(@as(f32, 9.0), bounds.min.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 11.0), bounds.max.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, -5.0), bounds.min.y, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, -3.0), bounds.max.y, 1e-5);
}

test "world bounds grow to contain a rotated view" {
    const camera = Orthographic.init(.{
        .projection = .{ .fit_height = 2.0 },
        .transform = .fromTransform2D(.{
            .position = .{ .x = 0.0, .y = 0.0, .z = 0.0 },
            .scale = .{ .x = 1.0, .y = 1.0 },
            // 45 degrees, where a 2x2 square's axis-aligned bound is widest.
            .rotation = std.math.pi / 4.0,
        }),
    });

    const bounds = camera.worldBounds(.{ .width = 100, .height = 100 });

    // The rotated square's diagonal is 2*sqrt(2), so each half-extent is sqrt(2). Conservative by
    // construction: the corners of this box are outside what the camera actually shows.
    try std.testing.expectApproxEqAbs(@as(f32, std.math.sqrt2), bounds.max.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, std.math.sqrt2), bounds.max.y, 1e-5);
}

test "world bounds include the camera's own scale" {
    // Scaling the camera up is zooming out: the same view box covers twice the world.
    const camera = Orthographic.init(.{
        .projection = .{ .fit_height = 2.0 },
        .transform = .fromTransform2D(.{
            .position = .{ .x = 0.0, .y = 0.0, .z = 0.0 },
            .scale = .{ .x = 2.0, .y = 2.0 },
            .rotation = 0.0,
        }),
    });

    const bounds = camera.worldBounds(.{ .width = 100, .height = 100 });

    try std.testing.expectApproxEqAbs(@as(f32, 2.0), bounds.max.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 2.0), bounds.max.y, 1e-5);
}

/// The NDC position of a world point under this camera — what the vertex shader computes.
fn testProject(camera: Orthographic, target_size: math.Size2Du, x: f32, y: f32) math.Vec3f {
    const view_projection = camera.viewProjectionMatrix(target_size);
    return math.Matrix.mulVecAffine(view_projection, math.Vec3f{ .x = x, .y = y, .z = 0.0 });
}

test "world bounds reach exactly the view edges when unrotated" {
    const camera = Orthographic.init(.{
        .projection = .{ .fixed_scale = 300.0 },
        .transform = .fromTransform2D(.{
            .position = .{ .x = 1.5, .y = -0.25, .z = 0.0 },
            .scale = .{ .x = 1.0, .y = 1.0 },
            .rotation = 0.0,
        }),
    });
    const size = math.Size2Du{ .width = 600, .height = 400 };
    const bounds = camera.worldBounds(size);

    // The bound is only useful if it agrees with the matrix the shader actually uses. With no
    // rotation the two must agree exactly: each corner of the bound lands on an NDC corner. A
    // `worldBounds` that disagreed here would cull quads that are on screen.
    const min_corner = testProject(camera, size, bounds.min.x, bounds.min.y);
    const max_corner = testProject(camera, size, bounds.max.x, bounds.max.y);

    try std.testing.expectApproxEqAbs(@as(f32, -1.0), min_corner.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), max_corner.x, 1e-4);
    // Y is negated by the projection so world +y is up, which puts max.y at NDC -1.
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), min_corner.y, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, -1.0), max_corner.y, 1e-4);
}

test "world bounds contain the whole view when rotated" {
    const camera = Orthographic.init(.{
        .projection = .{ .fit_width = 3.0 },
        .transform = .fromTransform2D(.{
            .position = .{ .x = -2.0, .y = 1.0, .z = 0.0 },
            .scale = .{ .x = 1.0, .y = 1.0 },
            .rotation = 0.9,
        }),
    });
    const size = math.Size2Du{ .width = 800, .height = 600 };
    const bounds = camera.worldBounds(size);

    // Rotated, the bound is larger than the view, so its corners project *outside* NDC. What must
    // never happen is the reverse — a corner landing inside would mean part of the view is outside
    // the bound, and whatever sits there would be culled while visible.
    for ([_][2]f32{
        .{ bounds.min.x, bounds.min.y },
        .{ bounds.max.x, bounds.min.y },
        .{ bounds.max.x, bounds.max.y },
        .{ bounds.min.x, bounds.max.y },
    }) |corner| {
        const ndc = testProject(camera, size, corner[0], corner[1]);
        try std.testing.expect(@abs(ndc.x) >= 1.0 - 1e-4 or @abs(ndc.y) >= 1.0 - 1e-4);
    }

    // And the bound really does contain the view: every NDC corner, mapped back to world, is inside.
    const inverse_view = camera.worldMatrix();
    const extent = camera.visibleExtent(size);
    for ([_][2]f32{
        .{ -extent.width * 0.5, -extent.height * 0.5 },
        .{ extent.width * 0.5, -extent.height * 0.5 },
        .{ extent.width * 0.5, extent.height * 0.5 },
        .{ -extent.width * 0.5, extent.height * 0.5 },
    }) |view_corner| {
        const world = math.Matrix.mulVecAffine(inverse_view, math.Vec3f{ .x = view_corner[0], .y = view_corner[1], .z = 0.0 });
        try std.testing.expect(world.x >= bounds.min.x - 1e-4);
        try std.testing.expect(world.x <= bounds.max.x + 1e-4);
        try std.testing.expect(world.y >= bounds.min.y - 1e-4);
        try std.testing.expect(world.y <= bounds.max.y + 1e-4);
    }
}

test "the camera reports back the transform it was given" {
    var camera = Orthographic.init(.{ .projection = .{ .fixed_scale = 100.0 } });
    try std.testing.expectEqual(@as(f32, 0.0), camera.transform().position.x);

    // A pan amends the current transform, so it must read back exactly what was set.
    var panned = camera.transform();
    panned.position.x += 3.0;
    panned.position.y -= 1.5;
    camera.setTransform(panned);

    try std.testing.expectEqual(@as(f32, 3.0), camera.transform().position.x);
    try std.testing.expectEqual(@as(f32, -1.5), camera.transform().position.y);
    // And the derived matrices followed it.
    try std.testing.expectEqual(@as(f32, 3.0), camera.worldMatrix()[3][0]);
}

test "clampZoom holds the scalar in range without naming the variant" {
    var camera = Orthographic.init(.{ .projection = .{ .fixed_scale = 100.0 } });

    camera.zoomBy(100.0);
    camera.clampZoom(10.0, 400.0);
    try std.testing.expectEqual(@as(f32, 400.0), camera.zoomScalar());

    camera.zoomBy(0.0001);
    camera.clampZoom(10.0, 400.0);
    try std.testing.expectEqual(@as(f32, 10.0), camera.zoomScalar());

    // In range, so untouched.
    camera.projection = .{ .fixed_scale = 250.0 };
    camera.clampZoom(10.0, 400.0);
    try std.testing.expectEqual(@as(f32, 250.0), camera.zoomScalar());

    // The variant survives, and a fitted projection clamps through the same call, with no
    // `.fixed_scale` read off the union.
    var fitted = Orthographic.init(.{ .projection = .{ .fit_height = 2.0 } });
    fitted.clampZoom(4.0, 16.0);
    try std.testing.expectEqual(@as(f32, 4.0), fitted.zoomScalar());
    try std.testing.expect(fitted.projection == .fit_height);
}

test "pixelToWorld inverts the matrix the shader projects with" {
    // Rotated, scaled and offset, so every term of the inverse is exercised; checked against the real
    // `viewProjectionMatrix` rather than against a re-derivation of the same arithmetic.
    const camera = Orthographic.init(.{
        .projection = .{ .fixed_scale = 120 },
        .transform = .fromTransform2D(.{ .position = .{ .x = 3, .y = -2, .z = 0 }, .rotation = 0.7, .scale = .{ .x = 1.5, .y = 1.5 } }),
    });
    const size = math.Size2Du{ .width = 640, .height = 360 };
    const view_projection = camera.viewProjectionMatrix(size);

    const world = math.Vec3f{ .x = 3.4, .y = -1.1, .z = 0 };
    const clip = math.Matrix.mulVecAffine(view_projection, world);
    const pixel = math.Vec2f{ .x = (clip.x + 1) * 0.5 * 640, .y = (clip.y + 1) * 0.5 * 360 };

    const back = camera.pixelToWorld(pixel, size);
    try std.testing.expectApproxEqAbs(world.x, back.x, 1e-4);
    try std.testing.expectApproxEqAbs(world.y, back.y, 1e-4);
}

test "the top-left pixel is up and to the left of the camera" {
    const camera = Orthographic.init(.{ .projection = .{ .fit_height = 2 } });
    const corner = camera.pixelToWorld(.{ .x = 0, .y = 0 }, .{ .width = 200, .height = 100 });
    // fit_height 2 on a 2:1 target: four units wide, two tall, centered on the origin.
    try std.testing.expectApproxEqAbs(@as(f32, -2), corner.x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 1), corner.y, 1e-6);
}

test "worldToPixel and pixelToWorld are inverses" {
    const camera = Orthographic.init(.{
        .projection = .{ .fit_width = 5 },
        .transform = .fromTransform2D(.{ .position = .{ .x = -1, .y = 4, .z = 0 }, .rotation = -1.2, .scale = .{ .x = 0.5, .y = 0.5 } }),
    });
    const size = math.Size2Du{ .width = 300, .height = 500 };
    const pixel = math.Vec2f{ .x = 37, .y = 410 };
    const there_and_back = camera.worldToPixel(camera.pixelToWorld(pixel, size), size);
    try std.testing.expectApproxEqAbs(pixel.x, there_and_back.x, 1e-3);
    try std.testing.expectApproxEqAbs(pixel.y, there_and_back.y, 1e-3);
}

test "the NDC map sends the corners to the camera's visible rectangle" {
    // An unrotated camera at (3, -2), 10 px per unit on a 200 x 100 target: 20 x 10 units visible.
    var camera = Orthographic.init(.{ .projection = .{ .fixed_scale = 10 } });
    camera.setTransform(.fromTransform2D(.{ .position = .{ .x = 3, .y = -2, .z = 0 }, .scale = .{ .x = 1, .y = 1 }, .rotation = 0 }));
    const size = math.Size2Du{ .width = 200, .height = 100 };
    const map = camera.ndcToWorld(size);

    // NDC (-1, -1) is the top-left pixel; it must agree with `pixelToWorld` of pixel (0, 0).
    const top_left = camera.pixelToWorld(.{ .x = 0, .y = 0 }, size);
    try std.testing.expectApproxEqAbs(top_left.x, map.origin.x - map.x.x - map.y.x, 1e-5);
    try std.testing.expectApproxEqAbs(top_left.y, map.origin.y - map.x.y - map.y.y, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, -7), top_left.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 3), top_left.y, 1e-5);

    const bottom_right = camera.pixelToWorld(.{ .x = 200, .y = 100 }, size);
    try std.testing.expectApproxEqAbs(bottom_right.x, map.origin.x + map.x.x + map.y.x, 1e-5);
    try std.testing.expectApproxEqAbs(bottom_right.y, map.origin.y + map.x.y + map.y.y, 1e-5);
}

test "the NDC map inverts the projection the shader draws with, turned and stretched" {
    var camera = Orthographic.init(.{ .projection = .{ .fixed_scale = 40 } });
    camera.setTransform(.fromTransform2D(.{ .position = .{ .x = 3, .y = -2, .z = 0 }, .scale = .{ .x = 1.5, .y = 0.5 }, .rotation = 0.6 }));
    const size = math.Size2Du{ .width = 320, .height = 180 };
    const map = camera.ndcToWorld(size);
    // Each NDC point mapped to the world and back through `viewProjectionMatrix` — the shader's own
    // path — lands on the pixel that NDC point names: the corners, the center, a point off-axis.
    for ([_]math.Vec2f{ .{ .x = -1, .y = -1 }, .{ .x = 1, .y = -1 }, .{ .x = 1, .y = 1 }, .{ .x = -1, .y = 1 }, .{ .x = 0, .y = 0 }, .{ .x = 0.25, .y = -0.75 } }) |ndc| {
        const pixel = camera.worldToPixel(map.apply(ndc), size);
        try std.testing.expectApproxEqAbs((ndc.x + 1) * 0.5 * 320, pixel.x, 1e-3);
        try std.testing.expectApproxEqAbs((ndc.y + 1) * 0.5 * 180, pixel.y, 1e-3);
    }
}
