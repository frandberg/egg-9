//! A camera of any kind: what a world views itself through and a renderer is handed, a 2D world's or
//! a 3D one's. Its kinds are its projections — orthographic and perspective — not the kind of world it
//! views: each is placed by a `math.Transform3D`, looking along its forward, and a 2D view is one
//! turned only about +z (`math.Transform3D.fromTransform2D`). A tagged union of the kinds and nothing
//! else — each kind holds all it needs, what every kind has included — so a kind's own settings are
//! reached through its field (`camera.orthographic.projection`), and what any kind can answer through
//! the methods here, which is all a consumer — a renderer, a controller — asks.
//!
//! **What a camera answers about a plane** — `visibleExtent`, `worldBounds`, `ndcToWorld`,
//! `pixelToWorld`, `worldToPixel` — **is about its focus plane**, facing it: any plane ahead for an
//! orthographic camera, which shows everything at one size, and the one `focus_distance` ahead for a
//! perspective one. Given in world x and y, those answers place a 2D world, viewed by a camera facing
//! +z; of a camera turned off +z they say only where its focus plane's points are across x and y. A
//! target's pixels count from its top-left; world units have y up.

const math = @import("math");
const core = @import("core");
const Orthographic = @import("Orthographic.zig");
const Perspective = @import("Perspective.zig");
const NdcToWorld = @import("NdcToWorld.zig");

pub const Camera = union(enum) {
    /// Everything at one size, however far: a 2D view, or a 3D one without depth's foreshortening.
    orthographic: Orthographic,
    /// What it shows widens with distance: a 3D view.
    perspective: Perspective,

    /// Where the camera is: its position, its turn, and its scale.
    pub fn transform(self: Camera) math.Transform3D {
        return switch (self) {
            inline else => |kind| kind.transform(),
        };
    }

    /// The camera moved, turned or scaled to `new_transform`.
    pub fn setTransform(self: *Camera, new_transform: math.Transform3D) void {
        switch (self.*) {
            inline else => |*kind| kind.setTransform(new_transform),
        }
    }

    /// The view `t` of the way from `from` to `to`: `from` at 0, `to` at 1 — placed between them
    /// (`math.Transform3D.lerp`), its zoom between theirs — what a frame drawn between two steps sees
    /// through. Two cameras of different kinds, or of different orthographic projections, have nothing
    /// between them: `to`, as it is.
    pub fn lerp(from: Camera, to: Camera, t: f32) Camera {
        if (std.meta.activeTag(from) != std.meta.activeTag(to)) return to;
        if (from == .orthographic and std.meta.activeTag(from.orthographic.projection) != std.meta.activeTag(to.orthographic.projection)) return to;
        var blended = to;
        blended.setTransform(math.Transform3D.lerp(from.transform(), to.transform(), t));
        const zoom = from.zoomScalar() + (to.zoomScalar() - from.zoomScalar()) * t;
        blended.clampZoom(zoom, zoom);
        return blended;
    }

    /// World to view space: the inverse of the camera's transform.
    pub fn viewMatrix(self: Camera) math.Mat4f {
        return switch (self) {
            inline else => |kind| kind.viewMatrix(),
        };
    }

    /// View space to clip space on a target of `target_size`, y negated so world +y is up on screen.
    pub fn projectionMatrix(self: Camera, target_size: math.Size2Du) math.Mat4f {
        return switch (self) {
            inline else => |kind| kind.projectionMatrix(target_size),
        };
    }

    /// World to clip space on a target of `target_size` — what a renderer draws with.
    pub fn viewProjectionMatrix(self: Camera, target_size: math.Size2Du) math.Mat4f {
        return switch (self) {
            inline else => |kind| kind.viewProjectionMatrix(target_size),
        };
    }

    /// How much of its focus plane a target of `target_size` shows, before the camera's own scale and
    /// turn.
    pub fn visibleExtent(self: Camera, target_size: math.Size2Du) math.Size2Df {
        return switch (self) {
            inline else => |kind| kind.visibleExtent(target_size),
        };
    }

    /// The box, in world x and y, around what a target of `target_size` shows of its focus plane, its
    /// scale and turn included: larger than what is visible under a turn, never smaller.
    pub fn worldBounds(self: Camera, target_size: math.Size2Du) math.AABB2f {
        return switch (self) {
            inline else => |kind| kind.worldBounds(target_size),
        };
    }

    /// The map from a target's NDC onto its focus plane, in world x and y (`NdcToWorld`).
    pub fn ndcToWorld(self: Camera, target_size: math.Size2Du) NdcToWorld {
        return switch (self) {
            inline else => |kind| kind.ndcToWorld(target_size),
        };
    }

    /// The point of its focus plane under `pixel`, in world x and y, on a target of `target_size`. A
    /// cursor in the window system's screen coordinates is scaled to pixels first.
    pub fn pixelToWorld(self: Camera, pixel: math.Vec2f, target_size: math.Size2Du) math.Vec2f {
        return switch (self) {
            inline else => |kind| kind.pixelToWorld(pixel, target_size),
        };
    }

    /// The point of its focus plane under the pointer, in world x and y: `input`'s cursor, on the
    /// canvas it is over — the one this camera is drawn to — scaled to that canvas's pixels. What
    /// clicking on the world needs: placing, selecting, aiming at the mouse.
    pub fn cursorToWorld(self: Camera, input: core.Input, canvas: core.WindowSystem.Canvas) core.WindowSystem.Canvas.Error!math.Vec2f {
        return self.pixelToWorld(try canvas.pixelAt(input.cursorPosition()), try canvas.framebufferSize());
    }

    /// The pixel `world` lands on, on a target of `target_size` — the inverse of `pixelToWorld`.
    pub fn worldToPixel(self: Camera, world: math.Vec2f, target_size: math.Size2Du) math.Vec2f {
        return switch (self) {
            inline else => |kind| kind.worldToPixel(world, target_size),
        };
    }

    /// The corners of what a target of `target_size` shows between `near` and `far` ahead, in the
    /// world: the near rectangle's bottom-left, bottom-right, top-right and top-left, then the far
    /// one's. What a shadow is fitted to.
    pub fn frustumCorners(self: Camera, target_size: math.Size2Du, near: f32, far: f32) [8]math.Vec3f {
        return switch (self) {
            inline else => |kind| kind.frustumCorners(target_size, near, far),
        };
    }

    /// The ray under `pixel` on a target of `target_size`, in the world: from the eye for a perspective
    /// camera, from the pixel's point on the camera's own plane for an orthographic one, its direction
    /// reaching the view's plane one unit ahead — so a `t` along it is a depth along the view. What
    /// picks the thing under a cursor. Pixels count from the target's top-left.
    pub fn pixelToRay(self: Camera, pixel: math.Vec2f, target_size: math.Size2Du) math.Ray3f {
        const corners = self.frustumCorners(target_size, 0, 1);
        const u = pixel.x / @as(f32, @floatFromInt(target_size.width));
        const v = pixel.y / @as(f32, @floatFromInt(target_size.height));
        // Each rectangle is bottom-left, bottom-right, top-right, top-left; v counts down from the top.
        const near = blendRectangle(corners[0..4], u, v);
        const far = blendRectangle(corners[4..8], u, v);
        return .{ .origin = near, .direction = math.Vector.sub(far, near) };
    }

    /// The pixel a world point lands on, on a target of `target_size`, through `viewProjectionMatrix`;
    /// `null` for a point nearer than what the camera draws, or behind it. Pixels count from the
    /// target's top-left, and fall outside it for a point outside the view.
    pub fn projectToPixel(self: Camera, world: math.Vec3f, target_size: math.Size2Du) ?math.Vec2f {
        const clip = math.Matrix.mulVec(self.viewProjectionMatrix(target_size), math.Vec4f{ .x = world.x, .y = world.y, .z = world.z, .w = 1 });
        if (clip.w <= 0 or clip.z < 0) return null;
        return .{
            .x = (clip.x / clip.w + 1.0) * 0.5 * @as(f32, @floatFromInt(target_size.width)),
            .y = (clip.y / clip.w + 1.0) * 0.5 * @as(f32, @floatFromInt(target_size.height)),
        };
    }

    /// Zoom by `factor`: above 1 zooms in, so things get larger and less of the world is visible.
    /// What changes is the kind's — an orthographic camera's projection scalar, a perspective one's
    /// field of view.
    pub fn zoomBy(self: *Camera, factor: f32) void {
        switch (self.*) {
            inline else => |*kind| kind.zoomBy(factor),
        }
    }

    /// The scalar a zoom changes, in the kind's own units — an orthographic camera's
    /// `Orthographic.zoomScalar`, a perspective one's field of view in radians. For bounds on a zoom,
    /// with `clampZoom`; zoom with `zoomBy`.
    pub fn zoomScalar(self: Camera) f32 {
        return switch (self) {
            inline else => |kind| kind.zoomScalar(),
        };
    }

    /// The zoom held within `[min, max]`, in the units `zoomScalar` reads.
    pub fn clampZoom(self: *Camera, min: f32, max: f32) void {
        switch (self.*) {
            inline else => |*kind| kind.clampZoom(min, max),
        }
    }
};

/// The point at `u` across and `v` down a rectangle given bottom-left, bottom-right, top-right,
/// top-left.
fn blendRectangle(corners: *const [4]math.Vec3f, u: f32, v: f32) math.Vec3f {
    const top = math.Vector.add(corners[3], math.Vector.mulScalar(math.Vector.sub(corners[2], corners[3]), u));
    const bottom = math.Vector.add(corners[0], math.Vector.mulScalar(math.Vector.sub(corners[1], corners[0]), u));
    return math.Vector.add(top, math.Vector.mulScalar(math.Vector.sub(bottom, top), v));
}

const std = @import("std");

test "a camera's transform is its kind's, read and written" {
    var camera: Camera = .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 10 } }) };
    camera.setTransform(.{ .position = .{ .x = 2, .y = -1, .z = 0 } });
    try std.testing.expectEqual(@as(f32, 2), camera.transform().position.x);
    try std.testing.expectEqual(@as(f32, 2), camera.orthographic.transform().position.x);
}

test "a pixel taken into the world through a camera comes back to itself" {
    var camera: Camera = .{ .orthographic = .init(.{ .projection = .{ .fit_height = 4 } }) };
    camera.setTransform(.fromTransform2D(.{ .position = .{ .x = 3, .y = 1, .z = 0 }, .rotation = 0.4, .scale = .{ .x = 1.5, .y = 1.5 } }));
    const size: math.Size2Du = .{ .width = 300, .height = 200 };
    const pixel: math.Vec2f = .{ .x = 70, .y = 160 };
    const world = camera.pixelToWorld(pixel, size);
    // Off the camera's center, so a map that ignored the pixel would not come back.
    try std.testing.expect(@abs(world.x - 3) > 0.5);
    const back = camera.worldToPixel(world, size);
    try std.testing.expectApproxEqAbs(pixel.x, back.x, 1e-3);
    try std.testing.expectApproxEqAbs(pixel.y, back.y, 1e-3);
}

test "zooming a camera moves its kind's projection, and clamping holds it" {
    var camera: Camera = .{ .orthographic = .init(.{ .projection = .{ .fit_height = 10 } }) };
    camera.zoomBy(2);
    // Zooming in on a fitted height shows less of it.
    try std.testing.expectEqual(@as(f32, 5), camera.orthographic.projection.fit_height);
    camera.clampZoom(6, 20);
    try std.testing.expectEqual(@as(f32, 6), camera.zoomScalar());
}

fn expectNear(expected: math.Vec3f, actual: math.Vec3f, within: f32) !void {
    try std.testing.expectApproxEqAbs(expected.x, actual.x, within);
    try std.testing.expectApproxEqAbs(expected.y, actual.y, within);
    try std.testing.expectApproxEqAbs(expected.z, actual.z, within);
}

test "the ray under the center pixel is the view's forward, from the eye" {
    const turn = math.Quat.fromEuler(.{ .x = 0.3, .y = -1.1, .z = 0.2 });
    const eye: math.Vec3f = .{ .x = 4, .y = 2, .z = -3 };
    const camera: Camera = .{ .perspective = .init(.{ .projection = .{ .fov_y = 1 }, .transform = .{ .position = eye, .rotation = turn } }) };
    const size: math.Size2Du = .{ .width = 320, .height = 200 };
    const ray = camera.pixelToRay(.{ .x = 160, .y = 100 }, size);
    try expectNear(eye, ray.origin, 1e-5);
    // One unit ahead along the forward, exactly: the direction reaches the plane one unit ahead.
    try expectNear(turn.rotate(.{ .x = 0, .y = 0, .z = 1 }), ray.direction, 1e-5);
    // The top-left pixel's ray leans up and to the left of the forward.
    const corner = camera.pixelToRay(.{ .x = 0, .y = 0 }, size).direction;
    try std.testing.expect(math.Vector.dot(corner, turn.rotate(.{ .x = 0, .y = 1, .z = 0 })) > 0.4);
    try std.testing.expect(math.Vector.dot(corner, turn.rotate(.{ .x = 1, .y = 0, .z = 0 })) < -0.6);
}

test "every point of a pixel's ray projects back onto that pixel, for either kind of camera" {
    const transform: math.Transform3D = .{ .position = .{ .x = -1, .y = 3, .z = 2 }, .rotation = math.Quat.fromEuler(.{ .x = 0.5, .y = 2.4, .z = -0.3 }) };
    const cameras = [_]Camera{
        .{ .perspective = .init(.{ .projection = .{ .fov_y = 0.9 }, .transform = transform }) },
        .{ .orthographic = .init(.{ .projection = .{ .fit_height = 6 }, .transform = transform, .near = -50, .far = 50 }) },
    };
    const size: math.Size2Du = .{ .width = 300, .height = 170 };
    for (cameras) |camera| {
        for ([_]math.Vec2f{ .{ .x = 10, .y = 15 }, .{ .x = 280, .y = 40 }, .{ .x = 150, .y = 160 } }) |pixel| {
            const ray = camera.pixelToRay(pixel, size);
            for ([_]f32{ 0.5, 3.7, 20 }) |t| {
                const back = camera.projectToPixel(ray.pointAt(t), size).?;
                try std.testing.expectApproxEqAbs(pixel.x, back.x, 1e-2);
                try std.testing.expectApproxEqAbs(pixel.y, back.y, 1e-2);
            }
        }
    }
    // An orthographic camera's rays all run along its forward.
    const ortho = cameras[1];
    try expectNear(ortho.pixelToRay(.{ .x = 0, .y = 0 }, size).direction, ortho.pixelToRay(.{ .x = 299, .y = 169 }, size).direction, 1e-5);
}

test "a point behind the camera, or nearer than it draws, lands on no pixel" {
    const camera: Camera = .{ .perspective = .init(.{ .projection = .{ .fov_y = 1, .near = 0.5 } }) };
    const size: math.Size2Du = .{ .width = 100, .height = 100 };
    try std.testing.expectEqual(@as(?math.Vec2f, null), camera.projectToPixel(.{ .x = 0, .y = 0, .z = -2 }, size));
    try std.testing.expectEqual(@as(?math.Vec2f, null), camera.projectToPixel(.{ .x = 0, .y = 0, .z = 0.25 }, size));
    try std.testing.expect(camera.projectToPixel(.{ .x = 0, .y = 0, .z = 0.75 }, size) != null);
}

test "a camera blended is between the two, placed and zoomed, and of two kinds is the second" {
    var from: Camera = .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 10 } }) };
    from.setTransform(.{ .position = .{ .x = 2, .y = 0, .z = 0 } });
    var to = from;
    to.setTransform(.{ .position = .{ .x = 4, .y = 2, .z = 0 } });
    to.zoomBy(2);
    const half = Camera.lerp(from, to, 0.5);
    try std.testing.expectEqual(@as(f32, 3), half.transform().position.x);
    try std.testing.expectEqual(@as(f32, 1), half.transform().position.y);
    try std.testing.expectEqual(@as(f32, 15), half.zoomScalar());
    // The matrices follow the placement: the view's origin is where the camera is.
    try std.testing.expectEqual(@as(f32, -3), half.viewMatrix()[3][0]);
    try std.testing.expectEqual(@as(f32, 10), Camera.lerp(from, to, 0).zoomScalar());

    const fitted: Camera = .{ .orthographic = .init(.{ .projection = .{ .fit_height = 5 } }) };
    try std.testing.expectEqual(@as(f32, 5), Camera.lerp(from, fitted, 0.5).zoomScalar());
    const perspective: Camera = .{ .perspective = .init(.{ .projection = .{ .fov_y = 1 } }) };
    try std.testing.expect(Camera.lerp(from, perspective, 0.5) == .perspective);
}
