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
    // Off the camera's centre, so a map that ignored the pixel would not come back.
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
