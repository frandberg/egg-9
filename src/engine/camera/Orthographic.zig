const math = @import("math");

const Orthographic = @This();

/// What `world_matrix`/`view_matrix` were derived from. Kept so a caller can read back and amend
/// what it set — a pan is a change *to* the current transform — rather than shadowing its own copy.
transform_value: math.Transform2D,
world_matrix: math.Mat4f,
view_matrix: math.Mat4f,
projection: Projection,
near: f32 = 0.0,
far: f32 = 1.0,

/// How the visible world extent follows the window.
///
/// The three differ only in which quantity stays fixed as the window resizes, but that choice is
/// visible to the player, so it belongs to the camera rather than being assumed.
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
    near: f32 = 0.0,
    far: f32 = 1.0,
    transform: math.Transform2D = .identity,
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

pub fn setTransform(self: *Orthographic, new_transform: math.Transform2D) void {
    self.transform_value = new_transform;
    self.world_matrix = new_transform.mat4();
    self.view_matrix = new_transform.inverseMat4();
}

/// The transform this camera was last given.
pub fn transform(self: Orthographic) math.Transform2D {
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
/// Which way the underlying scalar moves depends on the projection: more pixels per unit zooms in,
/// but a smaller world extent also zooms in. Hiding that is the point of this being a method.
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
/// extent for the fitted pair — and so does which direction zooms in, which is why `zoomBy` exists
/// rather than callers doing arithmetic on this. It is here for bounds, paired with `clampZoom`.
pub fn zoomScalar(self: Orthographic) f32 {
    return switch (self.projection) {
        inline else => |value| value,
    };
}

/// Hold the projection's scalar within `[min, max]`, keeping the variant.
///
/// The bounds are in the active variant's own units, for the reason above. Without this a caller
/// clamping a zoom has to write `projection` directly and read the payload without checking the tag,
/// which panics on any variant but the one it assumed.
pub fn clampZoom(self: *Orthographic, min: f32, max: f32) void {
    const clamped = @min(@max(self.zoomScalar(), min), max);
    self.projection = switch (self.projection) {
        .fixed_scale => .{ .fixed_scale = clamped },
        .fit_height => .{ .fit_height = clamped },
        .fit_width => .{ .fit_width = clamped },
    };
}

pub fn projectionMatrix(self: Orthographic, target_size: math.Size2Du) math.Mat4f {
    const extent = self.visibleExtent(target_size);
    const half_width = extent.width * 0.5;
    const half_height = extent.height * 0.5;

    return orthographic(
        -half_width,
        half_width,
        -half_height,
        half_height,
        self.near,
        self.far,
    );
}

/// The world-space bounds of everything this camera can see on a target of this size.
///
/// Derived from `world_matrix` rather than from `visibleExtent` alone, because the camera's own
/// scale lives in the transform and `visibleExtent` knows nothing about it. The linear part maps the
/// view-space box to world, so taking its absolute value gives the world half-extents.
///
/// **Conservative under rotation**: a rotated camera sees a rotated rectangle and this is its
/// axis-aligned bound, so it reports more than is visible. That is the only safe direction for the
/// caller this exists for — culling may never drop something visible, while keeping something
/// invisible costs one quad's write.
pub fn worldBounds(self: Orthographic, target_size: math.Size2Du) math.AABB2f {
    const extent = self.visibleExtent(target_size);
    const half_width = extent.width * 0.5;
    const half_height = extent.height * 0.5;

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
/// The inverse of `viewProjectionMatrix` for points on the camera's plane, written out rather than
/// by inverting the matrix: NDC → view space (undoing the projection's Y negation, so world +y stays
/// up) → world through `world_matrix`, which carries the camera's own rotation and scale. An affine
/// so it can be taken once and applied many times — a background shader does two multiply-adds a
/// pixel with it. `origin` is the camera's position.
///
/// **The camera's, not a pass's — a move.** It was `BackgroundPass.ndcToWorld`, whose comment called
/// it "the same steps as `screenToWorld`": the camera's inverse written a second time where it was
/// first needed. `screenToWorld` is built on it now (root `CLAUDE.md`, Structure).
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

pub const NdcToWorld = struct {
    x: math.Vec2f,
    y: math.Vec2f,
    origin: math.Vec2f,

    pub fn apply(self: NdcToWorld, ndc: math.Vec2f) math.Vec2f {
        return .{
            .x = self.origin.x + ndc.x * self.x.x + ndc.y * self.y.x,
            .y = self.origin.y + ndc.x * self.x.y + ndc.y * self.y.y,
        };
    }
};

/// The world point under `pixel`, on a target of `target_size` — pixels from the target's top-left,
/// as a render target is addressed. What picking with the mouse needs.
///
/// A cursor position from the window system is in **screen coordinates**, not pixels; scale it by
/// `framebufferSize / windowSize` first, or on a high-DPI display every pick lands at half the
/// distance from the corner.
pub fn screenToWorld(self: Orthographic, pixel: math.Vec2f, target_size: math.Size2Du) math.Vec2f {
    const width: f32 = @floatFromInt(target_size.width);
    const height: f32 = @floatFromInt(target_size.height);
    return self.ndcToWorld(target_size).apply(.{ .x = pixel.x / width * 2.0 - 1.0, .y = pixel.y / height * 2.0 - 1.0 });
}

/// The pixel `world` lands on, on a target of `target_size` — the inverse of `screenToWorld`, kept as
/// a pair so neither caller re-derives the other's half. Through `viewProjectionMatrix` itself, so it
/// agrees with where the shader actually draws. For overlays drawn in pixels over the scene: an
/// editor's selection outline, a debug label.
pub fn worldToScreen(self: Orthographic, world: math.Vec2f, target_size: math.Size2Du) math.Vec2f {
    const clip = math.Matrix.mulVecAffine(self.viewProjectionMatrix(target_size), math.Vec3f{ .x = world.x, .y = world.y, .z = 0 });
    return .{
        .x = (clip.x + 1.0) * 0.5 * @as(f32, @floatFromInt(target_size.width)),
        .y = (clip.y + 1.0) * 0.5 * @as(f32, @floatFromInt(target_size.height)),
    };
}

pub fn viewProjectionMatrix(self: Orthographic, target_size: math.Size2Du) math.Mat4f {
    return math.Matrix.mulMat(self.projectionMatrix(target_size), self.view_matrix);
}

fn orthographic(left: f32, right: f32, bottom: f32, top: f32, near: f32, far: f32) math.Mat4f {
    const width = right - left;
    const height = top - bottom;
    const depth = far - near;

    // Y is negated so world +y is *up* on screen, which is what `bottom`/`top` imply. Vulkan's NDC
    // has +y pointing down, so passing y through unchanged would render the axis inverted.
    return .{
        .{ 2.0 / width, 0.0, 0.0, 0.0 },
        .{ 0.0, -2.0 / height, 0.0, 0.0 },
        .{ 0.0, 0.0, 1.0 / depth, 0.0 },
        .{ -(right + left) / width, (top + bottom) / height, -near / depth, 1.0 },
    };
}

const std = @import("std");

test "world bounds follow the camera's position" {
    const camera = Orthographic.init(.{
        .projection = .{ .fit_height = 2.0 },
        .transform = .{
            .translation = .{ .x = 10.0, .y = -4.0, .z = 0.0 },
            .scale = .{ .x = 1.0, .y = 1.0 },
            .rotation = 0.0,
        },
    });

    // A square target, so `fit_height = 2` gives a 2x2 world extent centred on the camera.
    const bounds = camera.worldBounds(.{ .width = 100, .height = 100 });

    try std.testing.expectApproxEqAbs(@as(f32, 9.0), bounds.min.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 11.0), bounds.max.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, -5.0), bounds.min.y, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, -3.0), bounds.max.y, 1e-5);
}

test "world bounds grow to contain a rotated view" {
    const camera = Orthographic.init(.{
        .projection = .{ .fit_height = 2.0 },
        .transform = .{
            .translation = .{ .x = 0.0, .y = 0.0, .z = 0.0 },
            .scale = .{ .x = 1.0, .y = 1.0 },
            // 45 degrees, where a 2x2 square's axis-aligned bound is widest.
            .rotation = std.math.pi / 4.0,
        },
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
        .transform = .{
            .translation = .{ .x = 0.0, .y = 0.0, .z = 0.0 },
            .scale = .{ .x = 2.0, .y = 2.0 },
            .rotation = 0.0,
        },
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
        .transform = .{
            .translation = .{ .x = 1.5, .y = -0.25, .z = 0.0 },
            .scale = .{ .x = 1.0, .y = 1.0 },
            .rotation = 0.0,
        },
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
        .transform = .{
            .translation = .{ .x = -2.0, .y = 1.0, .z = 0.0 },
            .scale = .{ .x = 1.0, .y = 1.0 },
            .rotation = 0.9,
        },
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
    try std.testing.expectEqual(@as(f32, 0.0), camera.transform().translation.x);

    // A pan is a change *to* the current transform, which is the whole reason this is readable: a
    // caller panning used to keep its own shadow copy and push the entire thing back in.
    var panned = camera.transform();
    panned.translation.x += 3.0;
    panned.translation.y -= 1.5;
    camera.setTransform(panned);

    try std.testing.expectEqual(@as(f32, 3.0), camera.transform().translation.x);
    try std.testing.expectEqual(@as(f32, -1.5), camera.transform().translation.y);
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

    // The variant survives, and a fitted projection clamps through the same call — the case that
    // used to panic, because clamping meant reading `.fixed_scale` off the union unchecked.
    var fitted = Orthographic.init(.{ .projection = .{ .fit_height = 2.0 } });
    fitted.clampZoom(4.0, 16.0);
    try std.testing.expectEqual(@as(f32, 4.0), fitted.zoomScalar());
    try std.testing.expect(fitted.projection == .fit_height);
}

test "screenToWorld inverts the matrix the shader projects with" {
    // Rotated, scaled and offset, so every term of the inverse is exercised; checked against the real
    // `viewProjectionMatrix` rather than against a re-derivation of the same arithmetic.
    const camera = Orthographic.init(.{
        .projection = .{ .fixed_scale = 120 },
        .transform = .{ .translation = .{ .x = 3, .y = -2, .z = 0 }, .rotation = 0.7, .scale = .{ .x = 1.5, .y = 1.5 } },
    });
    const size = math.Size2Du{ .width = 640, .height = 360 };
    const view_projection = camera.viewProjectionMatrix(size);

    const world = math.Vec3f{ .x = 3.4, .y = -1.1, .z = 0 };
    const clip = math.Matrix.mulVecAffine(view_projection, world);
    const pixel = math.Vec2f{ .x = (clip.x + 1) * 0.5 * 640, .y = (clip.y + 1) * 0.5 * 360 };

    const back = camera.screenToWorld(pixel, size);
    try std.testing.expectApproxEqAbs(world.x, back.x, 1e-4);
    try std.testing.expectApproxEqAbs(world.y, back.y, 1e-4);
}

test "the top-left pixel is up and to the left of the camera" {
    const camera = Orthographic.init(.{ .projection = .{ .fit_height = 2 } });
    const corner = camera.screenToWorld(.{ .x = 0, .y = 0 }, .{ .width = 200, .height = 100 });
    // fit_height 2 on a 2:1 target: four units wide, two tall, centred on the origin.
    try std.testing.expectApproxEqAbs(@as(f32, -2), corner.x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 1), corner.y, 1e-6);
}

test "worldToScreen and screenToWorld are inverses" {
    const camera = Orthographic.init(.{
        .projection = .{ .fit_width = 5 },
        .transform = .{ .translation = .{ .x = -1, .y = 4, .z = 0 }, .rotation = -1.2, .scale = .{ .x = 0.5, .y = 0.5 } },
    });
    const size = math.Size2Du{ .width = 300, .height = 500 };
    const pixel = math.Vec2f{ .x = 37, .y = 410 };
    const there_and_back = camera.worldToScreen(camera.screenToWorld(pixel, size), size);
    try std.testing.expectApproxEqAbs(pixel.x, there_and_back.x, 1e-3);
    try std.testing.expectApproxEqAbs(pixel.y, there_and_back.y, 1e-3);
}

test "the NDC map sends the corners to the camera's visible rectangle" {
    // An unrotated camera at (3, -2), 10 px per unit on a 200 x 100 target: 20 x 10 units visible.
    var camera = Orthographic.init(.{ .projection = .{ .fixed_scale = 10 } });
    camera.setTransform(.{ .translation = .{ .x = 3, .y = -2, .z = 0 }, .scale = .{ .x = 1, .y = 1 }, .rotation = 0 });
    const size = math.Size2Du{ .width = 200, .height = 100 };
    const map = camera.ndcToWorld(size);

    // NDC (-1, -1) is the top-left pixel; it must agree with `screenToWorld` of pixel (0, 0).
    const top_left = camera.screenToWorld(.{ .x = 0, .y = 0 }, size);
    try std.testing.expectApproxEqAbs(top_left.x, map.origin.x - map.x.x - map.y.x, 1e-5);
    try std.testing.expectApproxEqAbs(top_left.y, map.origin.y - map.x.y - map.y.y, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, -7), top_left.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 3), top_left.y, 1e-5);

    const bottom_right = camera.screenToWorld(.{ .x = 200, .y = 100 }, size);
    try std.testing.expectApproxEqAbs(bottom_right.x, map.origin.x + map.x.x + map.y.x, 1e-5);
    try std.testing.expectApproxEqAbs(bottom_right.y, map.origin.y + map.x.y + map.y.y, 1e-5);
}

test "the NDC map inverts the projection the shader draws with, turned and stretched" {
    var camera = Orthographic.init(.{ .projection = .{ .fixed_scale = 40 } });
    camera.setTransform(.{ .translation = .{ .x = 3, .y = -2, .z = 0 }, .scale = .{ .x = 1.5, .y = 0.5 }, .rotation = 0.6 });
    const size = math.Size2Du{ .width = 320, .height = 180 };
    const map = camera.ndcToWorld(size);
    // Each NDC point mapped to the world and back through `viewProjectionMatrix` — the shader's own
    // path — lands on the pixel that NDC point names: the corners, the centre, a point off-axis.
    for ([_]math.Vec2f{ .{ .x = -1, .y = -1 }, .{ .x = 1, .y = -1 }, .{ .x = 1, .y = 1 }, .{ .x = -1, .y = 1 }, .{ .x = 0, .y = 0 }, .{ .x = 0.25, .y = -0.75 } }) |ndc| {
        const pixel = camera.worldToScreen(map.apply(ndc), size);
        try std.testing.expectApproxEqAbs((ndc.x + 1) * 0.5 * 320, pixel.x, 1e-3);
        try std.testing.expectApproxEqAbs((ndc.y + 1) * 0.5 * 180, pixel.y, 1e-3);
    }
}
