//! A camera of any kind: what a world views itself through and a renderer is handed. A tagged union
//! of the kinds and nothing else — each kind holds all it needs, what every kind has included — so a
//! kind's own settings are reached through its field (`camera.orthographic.projection`), and what
//! any kind can answer through the methods here, which is all a consumer — a renderer, a controller —
//! asks. One kind so far; a perspective camera is the next.
//!
//! What a camera shows is described at its own depth, the z of its transform: where an orthographic
//! camera shows everything at one size, and where a kind with depth would still show its view's
//! rectangle. A target's pixels count from its top-left; world units have y up.

const math = @import("math");
const Orthographic = @import("Orthographic.zig");
const NdcToWorld = @import("NdcToWorld.zig");

pub const Camera = union(enum) {
    /// A 2D view: where it is, and how much of the world a target shows.
    orthographic: Orthographic,

    /// Where the camera is: its position, its turn, and its scale.
    pub fn transform(self: Camera) math.Transform2D {
        return switch (self) {
            inline else => |kind| kind.transform(),
        };
    }

    /// The camera moved, turned or scaled to `new_transform`.
    pub fn setTransform(self: *Camera, new_transform: math.Transform2D) void {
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

    /// How much of the world a target of `target_size` shows at the camera's depth, before the
    /// camera's own scale and turn.
    pub fn visibleExtent(self: Camera, target_size: math.Size2Du) math.Size2Df {
        return switch (self) {
            inline else => |kind| kind.visibleExtent(target_size),
        };
    }

    /// The world-space box around what a target of `target_size` shows at the camera's depth, its
    /// scale and turn included: larger than what is visible under a turn, never smaller.
    pub fn worldBounds(self: Camera, target_size: math.Size2Du) math.AABB2f {
        return switch (self) {
            inline else => |kind| kind.worldBounds(target_size),
        };
    }

    /// The map from a target's NDC to the world at the camera's depth (`NdcToWorld`).
    pub fn ndcToWorld(self: Camera, target_size: math.Size2Du) NdcToWorld {
        return switch (self) {
            inline else => |kind| kind.ndcToWorld(target_size),
        };
    }

    /// The world point under `pixel` at the camera's depth, on a target of `target_size`. A cursor
    /// in the window system's screen coordinates is scaled to pixels first.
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

    /// Zoom by `factor`: above 1 zooms in, so things get larger and less of the world is visible.
    /// What changes is the kind's — an orthographic camera's projection scalar.
    pub fn zoomBy(self: *Camera, factor: f32) void {
        switch (self.*) {
            inline else => |*kind| kind.zoomBy(factor),
        }
    }

    /// The scalar a zoom changes, in the kind's own units — an orthographic camera's
    /// `Orthographic.zoomScalar`. For bounds on a zoom, with `clampZoom`; zoom with `zoomBy`.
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
    camera.setTransform(.{ .position = .{ .x = 3, .y = 1, .z = 0 }, .rotation = 0.4, .scale = .{ .x = 1.5, .y = 1.5 } });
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
