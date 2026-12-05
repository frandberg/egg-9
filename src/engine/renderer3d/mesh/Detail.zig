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
