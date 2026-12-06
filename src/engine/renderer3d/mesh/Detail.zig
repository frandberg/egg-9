//! Which level of detail a submesh is drawn at: the coarsest whose deviation from its full surface
//! (`asset.MeshLayout.Level`), carried by the submesh's placement, spans no more than `max_pixels` on the
//! target where the submesh is nearest the eye. One a frame, from the camera, whatever its kind: what a
//! unit spans on a target follows from its projection alone.

const std = @import("std");
const math = @import("math");
const asset = @import("asset");

const Camera = @import("../../camera/Camera.zig").Camera;

const Detail = @This();

/// A point's depth ahead of the eye, along the view: `dot(xyz, point) + w`.
depth_axis: [4]f32,
eye: math.Vec3f,
/// What a unit at depth `d` spans on the target, in pixels: `pixels_per_unit / (w_per_depth · d +
/// w_constant)` — clip space's `w` at that depth, 1 at every depth for an orthographic view.
pixels_per_unit: f32,
w_per_depth: f32,
w_constant: f32,
/// The most a level may stray on the target, in pixels.
max_pixels: f32,

/// Levels chosen through `camera` onto a target of `target_size`, straying no more than `max_pixels`.
pub fn init(camera: Camera, target_size: math.Size2Du, max_pixels: f32) Detail {
    const view = camera.viewMatrix();
    const projection = camera.projectionMatrix(target_size);
    return .{
        .depth_axis = .{ view[0][2], view[1][2], view[2][2], view[3][2] },
        .eye = camera.transform().position,
        .pixels_per_unit = @abs(projection[1][1]) * @as(f32, @floatFromInt(target_size.height)) / 2,
        .w_per_depth = projection[2][3],
        .w_constant = projection[3][3],
        .max_pixels = max_pixels,
    };
}

/// The index of the coarsest of `levels` whose deviation, stretched by `model`'s largest scale, spans no
/// more than `max_pixels` at the depth where `bounds`, placed by `model`, is nearest the eye. A submesh
/// behind the eye — what only a shadow sees — is measured at its distance from the eye instead; one the
/// eye is inside, at the full surface.
pub fn chooseLevel(self: Detail, levels: []const asset.MeshLayout.Level, model: math.Mat4f, bounds: asset.MeshLayout.Bounds) usize {
    if (levels.len == 1) return 0;
    const min: @Vector(3, f32) = bounds.min;
    const max: @Vector(3, f32) = bounds.max;
    const center_local = (min + max) * @as(@Vector(3, f32), @splat(0.5));
    const half_local = (max - min) * @as(@Vector(3, f32), @splat(0.5));
    const center4 = model[0] * @as(@Vector(4, f32), @splat(center_local[0])) + model[1] * @as(@Vector(4, f32), @splat(center_local[1])) + model[2] * @as(@Vector(4, f32), @splat(center_local[2])) + model[3];
    const center: @Vector(3, f32) = .{ center4[0], center4[1], center4[2] };
    const axis: @Vector(3, f32) = .{ self.depth_axis[0], self.depth_axis[1], self.depth_axis[2] };

    // The box's nearest depth: its center's, less how far its half edges reach along the view.
    var reach: f32 = 0;
    var scale: f32 = 0;
    inline for (0..3) |index| {
        const edge4 = model[index] * @as(@Vector(4, f32), @splat(half_local[index]));
        const edge: @Vector(3, f32) = .{ edge4[0], edge4[1], edge4[2] };
        reach += @abs(@reduce(.Add, edge * axis));
        const column: @Vector(3, f32) = .{ model[index][0], model[index][1], model[index][2] };
        scale = @max(scale, @sqrt(@reduce(.Add, column * column)));
    }
    const nearest_depth = @reduce(.Add, center * axis) + self.depth_axis[3] - reach;
    const depth = if (nearest_depth > 0) nearest_depth else self.measureDistance(center, model, half_local);
    if (depth <= 0) return 0;

    const pixels_per_deviation = scale * self.pixels_per_unit / (self.w_per_depth * depth + self.w_constant);
    var chosen = levels.len - 1;
    while (chosen > 0) : (chosen -= 1) {
        if (levels[chosen].deviation * pixels_per_deviation <= self.max_pixels) break;
    }
    return chosen;
}

/// How many pixels `deviation`, in world units, spans on the target where a sphere of `radius` around
/// `center`, in the world, is nearest the eye — measured at its distance from the eye, whichever way it
/// lies, so a sphere inside another never spans less than it does for the same deviation; at a view's
/// edge that is up to 1/cos of its angle off the view less than at its depth. The eye inside the sphere
/// spans every deviation but 0 past any bound. What a cluster of a mesh is chosen by, its own deviation
/// and its parent's each on its own sphere, which holds its children's.
pub fn measureSpherePixels(self: Detail, deviation: f32, center: math.Vec3f, radius: f32) f32 {
    const offset: @Vector(3, f32) = .{ center.x - self.eye.x, center.y - self.eye.y, center.z - self.eye.z };
    const distance = @sqrt(@reduce(.Add, offset * offset)) - radius;
    const w = self.w_per_depth * distance + self.w_constant;
    if (w <= 0) return if (deviation > 0) std.math.floatMax(f32) else 0;
    return deviation * self.pixels_per_unit / w;
}

/// How far the eye is from the box `model` places around `center`, half edges `half_local` in its own
/// frame: 0 inside it.
fn measureDistance(self: Detail, center: @Vector(3, f32), model: math.Mat4f, half_local: @Vector(3, f32)) f32 {
    const eye: @Vector(3, f32) = .{ self.eye.x, self.eye.y, self.eye.z };
    const offset = eye - center;
    var outside: f32 = 0;
    inline for (0..3) |index| {
        const column: @Vector(3, f32) = .{ model[index][0], model[index][1], model[index][2] };
        const length = @sqrt(@reduce(.Add, column * column));
        if (length > 0) {
            const along = @abs(@reduce(.Add, offset * column)) / length;
            const past = along - half_local[index] * length;
            if (past > 0) outside += past * past;
        }
    }
    return @sqrt(outside);
}

const testing_levels = [_]asset.MeshLayout.Level{
    .{ .first_index = 0, .index_count = 96 },
    .{ .first_index = 96, .index_count = 48, .deviation = 0.01 },
    .{ .first_index = 144, .index_count = 24, .deviation = 0.04 },
    .{ .first_index = 168, .index_count = 12, .deviation = 0.2 },
};
const unit_box: asset.MeshLayout.Bounds = .{ .min = .{ -0.5, -0.5, -0.5 }, .max = .{ 0.5, 0.5, 0.5 } };
const target = math.Size2Du{ .width = 128, .height = 128 };

fn placeAt(z: f32, scale: f32) math.Mat4f {
    return (math.Transform3D{ .position = .{ .x = 0, .y = 0, .z = z }, .scale = .{ .x = scale, .y = scale, .z = scale } }).mat4();
}

/// A camera at the origin looking along +z, seeing 90° from the bottom of the view to its top: at depth
/// `d` a unit spans 64 / d pixels of a target 128 high.
fn wideCamera() Camera {
    return .{ .perspective = .init(.{ .projection = .{ .fov_y = std.math.pi / 2.0, .near = 0.1, .far = 1000 }, .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } } }) };
}

/// What `level` of `testing_levels` spans at `depth`, through `wideCamera`, `scale` times stretched.
fn pixelsAt(level: usize, depth: f32, scale: f32) f32 {
    return testing_levels[level].deviation * scale * 64 / depth;
}

// A level chosen too coarse shows its deviation; too fine, it draws what no one sees. So the chosen level
// strays within the bound and the next coarser one past it, at every depth tried.
test "a submesh is drawn at the coarsest level within the bound, the next coarser past it, at any depth and stretch" {
    const detail: Detail = .init(wideCamera(), target, 1);
    for ([_]f32{ 1, 3 }) |scale| {
        var z: f32 = 1.5;
        while (z < 200) : (z *= 1.3) {
            const level = detail.chooseLevel(&testing_levels, placeAt(z, scale), unit_box);
            // The box's nearest face is half its stretched side nearer.
            const depth = z - 0.5 * scale;
            if (depth <= 0) continue;
            try std.testing.expect(pixelsAt(level, depth, scale) <= 1 + 1e-4);
            if (level + 1 < testing_levels.len) try std.testing.expect(pixelsAt(level + 1, depth, scale) > 1 - 1e-4);
        }
    }
}

test "through an orthographic camera a level spans the same at every depth" {
    // 32 pixels to the unit: level 2's 0.04 spans 1.28, past one pixel; level 1's 0.32, within.
    const camera: Camera = .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 32 }, .near = 0, .far = 1000, .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } } }) };
    const detail: Detail = .init(camera, target, 1);
    for ([_]f32{ 2, 50, 500 }) |z| try std.testing.expectEqual(1, detail.chooseLevel(&testing_levels, placeAt(z, 1), unit_box));
}

test "the eye inside a submesh's box draws its full surface, and behind the eye its distance chooses" {
    const detail: Detail = .init(wideCamera(), target, 1);
    try std.testing.expectEqual(0, detail.chooseLevel(&testing_levels, placeAt(0.2, 1), unit_box));
    // 100 behind: 99.5 away, where the coarsest level's 0.2 spans 0.13 pixels.
    try std.testing.expectEqual(3, detail.chooseLevel(&testing_levels, placeAt(-100, 1), unit_box));
    // A mesh of its full surface alone is drawn so at any distance.
    try std.testing.expectEqual(0, detail.chooseLevel(testing_levels[0..1], placeAt(500, 1), unit_box));
}

// The clusters drawn are those whose own deviation is within the bound and their parent's past it; a
// parent spanning less than its child would leave both undrawn or both drawn, a hole or an overlap. So
// a sphere inside another spans no more, through a perspective camera and an orthographic one, wherever
// the two lie — behind the eye too.
test "a sphere inside another never spans more for a deviation, whichever way they lie" {
    var prng: std.Random.DefaultPrng = .init(0x5eed);
    const random = prng.random();
    const orthographic: Camera = .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 32 }, .near = 0, .far = 1000, .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } } }) };
    for ([_]Camera{ wideCamera(), orthographic }) |camera| {
        const detail: Detail = .init(camera, target, 1);
        for (0..2000) |_| {
            const outer: math.Vec3f = .{ .x = random.float(f32) * 40 - 20, .y = random.float(f32) * 40 - 20, .z = random.float(f32) * 40 - 20 };
            const outer_radius = random.float(f32) * 5;
            // Anywhere inside the outer sphere.
            const inner_radius = random.float(f32) * outer_radius;
            const room = outer_radius - inner_radius;
            const inner: math.Vec3f = .{ .x = outer.x + (random.float(f32) * 2 - 1) * room * 0.57, .y = outer.y + (random.float(f32) * 2 - 1) * room * 0.57, .z = outer.z + (random.float(f32) * 2 - 1) * room * 0.57 };
            const deviation = random.float(f32);
            try std.testing.expect(detail.measureSpherePixels(deviation, inner, inner_radius) <= detail.measureSpherePixels(deviation, outer, outer_radius));
        }
    }
}

test "a sphere's deviation spans what a unit spans at its nearest distance from the eye" {
    const detail: Detail = .init(wideCamera(), target, 1);
    // 10 ahead, radius 2: 8 away, where a unit spans 64 / 8 pixels.
    try std.testing.expectApproxEqAbs(@as(f32, 0.5 * 8), detail.measureSpherePixels(0.5, .{ .x = 0, .y = 0, .z = 10 }, 2), 1e-4);
    // As far to the side, the same: a cluster at the view's edge is measured as one ahead.
    try std.testing.expectApproxEqAbs(@as(f32, 0.5 * 8), detail.measureSpherePixels(0.5, .{ .x = 10, .y = 0, .z = 0 }, 2), 1e-4);
    // The eye inside: past any bound, but a deviation of 0 spans nothing.
    try std.testing.expect(detail.measureSpherePixels(0.01, .{ .x = 0, .y = 0, .z = 1 }, 2) > 1e30);
    try std.testing.expectEqual(@as(f32, 0), detail.measureSpherePixels(0, .{ .x = 0, .y = 0, .z = 1 }, 2));
}
