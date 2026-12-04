//! A perspective camera: a `Transform3D` placing the eye in the world, looking along its forward, and a
//! `Projection` saying how wide it sees. What it shows widens with distance. World units with y up; a
//! target's pixels count from its top-left. A plain value, handed to whatever draws as a `Camera`
//! (`.{ .perspective = camera }`).
//!
//! Its scale is no part of its view: the eye's position and turn are. What the camera answers about a
//! plane — how much a target shows, the pixel under a point — is about its focus plane, facing it
//! `focus_distance` ahead.

const std = @import("std");
const math = @import("math");

const NdcToWorld = @import("NdcToWorld.zig");
const frustum = @import("frustum.zig");

const Perspective = @This();

/// What `world_matrix` and `view_matrix` are derived from. Read it with `transform()`; set it with
/// `setTransform`.
transform_value: math.Transform3D,
/// The eye's position and turn as a matrix: view space to world.
world_matrix: math.Mat4f,
/// The inverse of `world_matrix`: world to view space.
view_matrix: math.Mat4f,
projection: Projection,
/// How far ahead, in world units, the plane is that the camera's questions about a plane describe.
focus_distance: f32,

/// How wide the camera sees, and the distances it draws between.
pub const Projection = struct {
    /// Radians from the bottom of the view to its top; the width follows the target's aspect.
    fov_y: f32,
    /// The nearest distance drawn ahead of the eye, at depth 0.
    near: f32 = 0.1,
    /// The farthest, at depth 1.
    far: f32 = 1000,
};

pub const Desc = struct {
    projection: Projection,
    focus_distance: f32 = 10,
    transform: math.Transform3D = .identity,
};

pub fn init(desc: Desc) Perspective {
    var camera: Perspective = .{
        .transform_value = undefined,
        .world_matrix = undefined,
        .view_matrix = undefined,
        .projection = desc.projection,
        .focus_distance = desc.focus_distance,
    };
    camera.setTransform(desc.transform);
    return camera;
}

/// Place the eye: at `position`, looking along the turned +z, the turned +y up. Its scale is kept, and
/// ignored by the view.
pub fn setTransform(self: *Perspective, new_transform: math.Transform3D) void {
    self.transform_value = new_transform;
    const eye: math.Transform3D = .{ .position = new_transform.position, .rotation = new_transform.rotation };
    self.world_matrix = eye.mat4();
    self.view_matrix = eye.inverseMat4();
}

/// The transform this camera was last given.
pub fn transform(self: Perspective) math.Transform3D {
    return self.transform_value;
}

pub fn worldMatrix(self: Perspective) math.Mat4f {
    return self.world_matrix;
}

pub fn viewMatrix(self: Perspective) math.Mat4f {
    return self.view_matrix;
}

/// View space to clip space on a target of this size, y negated so world +y is up on screen.
pub fn projectionMatrix(self: Perspective, target_size: math.Size2Du) math.Mat4f {
    return math.makePerspective(self.projection.fov_y, aspectOf(target_size), self.projection.near, self.projection.far);
}

/// World to clip space on a target of this size — what a renderer's shaders project with.
pub fn viewProjectionMatrix(self: Perspective, target_size: math.Size2Du) math.Mat4f {
    return math.Matrix.mulMat(self.projectionMatrix(target_size), self.view_matrix);
}

/// How much of the focus plane a target of this size shows.
pub fn visibleExtent(self: Perspective, target_size: math.Size2Du) math.Size2Df {
    return self.extentAt(self.focus_distance, target_size);
}

/// The box around what a target of this size shows of the focus plane, in world x and y: larger than
/// what is visible under a turn about the view's axis, never smaller.
pub fn worldBounds(self: Perspective, target_size: math.Size2Du) math.AABB2f {
    const extent = self.visibleExtent(target_size);
    const m = self.world_matrix;
    const half_x = @abs(m[0][0]) * extent.width * 0.5 + @abs(m[1][0]) * extent.height * 0.5;
    const half_y = @abs(m[0][1]) * extent.width * 0.5 + @abs(m[1][1]) * extent.height * 0.5;
    const center = self.focusCenter();
    return .{
        .min = .{ .x = center.x - half_x, .y = center.y - half_y },
        .max = .{ .x = center.x + half_x, .y = center.y + half_y },
    };
}

/// The map from a target's NDC onto the focus plane, in world x and y (`NdcToWorld`).
pub fn ndcToWorld(self: Perspective, target_size: math.Size2Du) NdcToWorld {
    const extent = self.visibleExtent(target_size);
    const half_width = extent.width * 0.5;
    const half_height = extent.height * 0.5;
    const m = self.world_matrix;
    const center = self.focusCenter();
    return .{
        .x = .{ .x = m[0][0] * half_width, .y = m[0][1] * half_width },
        // NDC y = -1 is the top of the target, and world +y is up.
        .y = .{ .x = -m[1][0] * half_height, .y = -m[1][1] * half_height },
        .origin = .{ .x = center.x, .y = center.y },
    };
}

/// The point of the focus plane under `pixel`, in world x and y, on a target of `target_size`. A
/// cursor in the window system's screen coordinates is scaled to pixels first.
pub fn pixelToWorld(self: Perspective, pixel: math.Vec2f, target_size: math.Size2Du) math.Vec2f {
    const width: f32 = @floatFromInt(target_size.width);
    const height: f32 = @floatFromInt(target_size.height);
    return self.ndcToWorld(target_size).apply(.{ .x = pixel.x / width * 2.0 - 1.0, .y = pixel.y / height * 2.0 - 1.0 });
}

/// The pixel the point of the focus plane at world `world` lands on, on a target of `target_size` —
/// the inverse of `pixelToWorld`, through `viewProjectionMatrix` itself.
pub fn worldToPixel(self: Perspective, world: math.Vec2f, target_size: math.Size2Du) math.Vec2f {
    // The plane's z under `world`: the plane through its center square to the view's forward.
    const center = self.focusCenter();
    const ahead: math.Vec3f = .{ .x = self.world_matrix[2][0], .y = self.world_matrix[2][1], .z = self.world_matrix[2][2] };
    const z = center.z - ((world.x - center.x) * ahead.x + (world.y - center.y) * ahead.y) / ahead.z;
    const clip = math.Matrix.mulVec(self.viewProjectionMatrix(target_size), math.Vec4f{ .x = world.x, .y = world.y, .z = z, .w = 1 });
    return .{
        .x = (clip.x / clip.w + 1.0) * 0.5 * @as(f32, @floatFromInt(target_size.width)),
        .y = (clip.y / clip.w + 1.0) * 0.5 * @as(f32, @floatFromInt(target_size.height)),
    };
}

/// The corners of what a target of this size shows between `near` and `far` ahead, in the world: the
/// near rectangle's bottom-left, bottom-right, top-right and top-left, then the far one's.
pub fn frustumCorners(self: Perspective, target_size: math.Size2Du, near: f32, far: f32) [8]math.Vec3f {
    var corners: [8]math.Vec3f = undefined;
    for ([2]f32{ near, far }, 0..) |distance, at| {
        const extent = self.extentAt(distance, target_size);
        frustum.placeRectangle(self.world_matrix, distance, extent.width * 0.5, extent.height * 0.5, corners[at * 4 ..][0..4]);
    }
    return corners;
}

/// Narrow the view by `factor`: above 1 zooms in, so things get larger and less is visible.
pub fn zoomBy(self: *Perspective, factor: f32) void {
    self.projection.fov_y = 2 * std.math.atan(@tan(self.projection.fov_y / 2) / factor);
}

/// The field of view, in radians: what a zoom changes. For bounds, with `clampZoom`.
pub fn zoomScalar(self: Perspective) f32 {
    return self.projection.fov_y;
}

/// Hold the field of view within `[min, max]` radians.
pub fn clampZoom(self: *Perspective, min: f32, max: f32) void {
    self.projection.fov_y = @min(@max(self.projection.fov_y, min), max);
}

/// The world point at the focus plane's center: `focus_distance` along the view's forward.
fn focusCenter(self: Perspective) math.Vec3f {
    const m = self.world_matrix;
    return .{
        .x = m[3][0] + m[2][0] * self.focus_distance,
        .y = m[3][1] + m[2][1] * self.focus_distance,
        .z = m[3][2] + m[2][2] * self.focus_distance,
    };
}

fn extentAt(self: Perspective, distance: f32, target_size: math.Size2Du) math.Size2Df {
    const height = 2 * distance * @tan(self.projection.fov_y / 2);
    return .{ .width = height * aspectOf(target_size), .height = height };
}

fn aspectOf(target_size: math.Size2Du) f32 {
    return @as(f32, @floatFromInt(target_size.width)) / @as(f32, @floatFromInt(target_size.height));
}

const tolerance = 1e-4;
const size: math.Size2Du = .{ .width = 320, .height = 200 };

fn project(m: math.Mat4f, p: math.Vec3f) math.Vec3f {
    const clip = math.Matrix.mulVec(m, math.Vec4f{ .x = p.x, .y = p.y, .z = p.z, .w = 1 });
    return .{ .x = clip.x / clip.w, .y = clip.y / clip.w, .z = clip.z / clip.w };
}

fn turnedCamera() Perspective {
    return .init(.{
        .projection = .{ .fov_y = 1.1, .near = 0.5, .far = 50 },
        .focus_distance = 6,
        .transform = .{
            .position = .{ .x = 2, .y = 3, .z = -4 },
            .rotation = math.Quat.fromAxisAngle(.{ .x = 0.2, .y = 1, .z = 0.1 }, 0.7),
            .scale = .{ .x = 3, .y = 3, .z = 3 },
        },
    });
}

test "the corners of what it shows land on the corners of clip space, at the depths of their distances" {
    const camera = turnedCamera();
    const corners = camera.frustumCorners(size, camera.projection.near, camera.projection.far);
    const vp = camera.viewProjectionMatrix(size);
    // Bottom-left first: NDC x -1, and y +1, since NDC's y runs down.
    const expected = [4][2]f32{ .{ -1, 1 }, .{ 1, 1 }, .{ 1, -1 }, .{ -1, -1 } };
    for (corners, 0..) |corner, index| {
        const ndc = project(vp, corner);
        try std.testing.expectApproxEqAbs(expected[index % 4][0], ndc.x, tolerance);
        try std.testing.expectApproxEqAbs(expected[index % 4][1], ndc.y, tolerance);
        try std.testing.expectApproxEqAbs(@as(f32, if (index < 4) 0 else 1), ndc.z, tolerance);
    }
}

test "straight ahead lands at the center at any distance, and the view widens with it" {
    const camera = turnedCamera();
    const vp = camera.viewProjectionMatrix(size);
    const eye = camera.transform();
    for ([_]f32{ 1, 9, 40 }) |distance| {
        const ndc = project(vp, math.Vector.add(eye.position, math.Vector.mulScalar(eye.forward(), distance)));
        try std.testing.expectApproxEqAbs(@as(f32, 0), ndc.x, tolerance);
        try std.testing.expectApproxEqAbs(@as(f32, 0), ndc.y, tolerance);
    }
    // The scale is no part of the view: the same eye unscaled sees the same.
    var unscaled = camera;
    unscaled.setTransform(.{ .position = eye.position, .rotation = eye.rotation });
    const corner = camera.frustumCorners(size, 2, 3)[0];
    try std.testing.expectApproxEqAbs(project(vp, corner).x, project(unscaled.viewProjectionMatrix(size), corner).x, tolerance);
}

test "a pixel goes to the focus plane and back, for a camera facing +z and turned about it" {
    var camera: Perspective = .init(.{
        .projection = .{ .fov_y = 0.9 },
        .focus_distance = 8,
        .transform = .{ .position = .{ .x = 1, .y = -2, .z = -8 }, .rotation = math.Quat.fromAxisAngle(.{ .x = 0, .y = 0, .z = 1 }, 0.5) },
    });
    const pixel: math.Vec2f = .{ .x = 40, .y = 150 };
    const world = camera.pixelToWorld(pixel, size);
    try std.testing.expect(@abs(world.x - 1) > 0.5);
    const back = camera.worldToPixel(world, size);
    try std.testing.expectApproxEqAbs(pixel.x, back.x, 1e-2);
    try std.testing.expectApproxEqAbs(pixel.y, back.y, 1e-2);
    // The focus plane is z = 0 here, and what it shows is the frustum's rectangle at that distance.
    const extent = camera.visibleExtent(size);
    try std.testing.expectApproxEqAbs(2 * 8 * @tan(@as(f32, 0.45)), extent.height, tolerance);
    camera.zoomBy(2);
    try std.testing.expectApproxEqAbs(extent.height / 2, camera.visibleExtent(size).height, tolerance);
    camera.clampZoom(0.1, 0.3);
    try std.testing.expectEqual(@as(f32, 0.3), camera.zoomScalar());
}
