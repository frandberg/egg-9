//! Framing what is chosen in the 3D view: the camera backed off along its own forward until every
//! corner of the box round it is in view, so the view's direction is kept and only the distance changes.

const std = @import("std");
const engine = @import("egg-9");
const overlays = @import("overlays.zig");
const math = engine.math;

/// How far out from the view's centre the outermost corner lands, as a share of the way to the edge:
/// a little room round what is framed.
const fill = 0.85;

/// `camera` moved back along its forward, keeping its turn, until every corner of `bounds` is in view on
/// a target of `size` — the box's centre on the view's axis, its outermost corner `fill` of the way to
/// the view's edge — and the box's centre, which the view orbits about after. Not the sphere round the
/// box, which for a wide flat level reaches far past what the view shows.
pub fn frame(camera: *engine.camera.Perspective, size: math.Size2Du, bounds: math.AABB3f) math.Vec3f {
    const centre: math.Vec3f = .{
        .x = (bounds.min.x + bounds.max.x) / 2,
        .y = (bounds.min.y + bounds.max.y) / 2,
        .z = (bounds.min.z + bounds.max.z) / 2,
    };
    const aspect = @as(f32, @floatFromInt(@max(size.width, 1))) / @as(f32, @floatFromInt(@max(size.height, 1)));
    const reach_y = @tan(camera.projection.fov_y / 2) * fill;
    const reach_x = @tan(camera.projection.fov_y / 2) * aspect * fill;
    var placed = camera.transform();
    const right = placed.right();
    const up = placed.up();
    const forward = placed.forward();
    // Each corner, seen from an eye `distance` back from the centre, is `across` to the side at a depth
    // of `distance + ahead`: in view while `across / (distance + ahead)` is within the reach.
    var distance: f32 = camera.projection.near * 2;
    for (overlays.placeBox(bounds, math.Matrix.identity(4, f32))) |corner| {
        const offset = math.Vector.sub(corner, centre);
        const ahead = math.Vector.dot(offset, forward);
        const needed = @max(@abs(math.Vector.dot(offset, right)) / reach_x, @abs(math.Vector.dot(offset, up)) / reach_y) - ahead;
        // And in front of the near plane, whatever its size.
        distance = @max(distance, needed, camera.projection.near * 2 - ahead);
    }
    placed.position = math.Vector.sub(centre, math.Vector.mulScalar(forward, distance));
    camera.setTransform(placed);
    return centre;
}

test "a framed box is in view, its outermost corner as far out as framing leaves room for" {
    var prng: std.Random.DefaultPrng = .init(5);
    const random = prng.random();
    for ([_]math.Size2Du{ .{ .width = 400, .height = 300 }, .{ .width = 200, .height = 500 } }) |size| for (0..50) |_| {
        var camera: engine.camera.Perspective = .init(.{ .projection = .{ .fov_y = 1 }, .transform = .{
            .position = .{ .x = 0, .y = 0, .z = 0 },
            .rotation = math.Quat.fromEuler(.{ .x = random.float(f32) - 0.5, .y = random.float(f32) * 6, .z = 0 }),
        } });
        const low: math.Vec3f = .{ .x = random.float(f32) * 20 - 10, .y = random.float(f32) * 20 - 10, .z = random.float(f32) * 20 - 10 };
        // Thin boxes too: a plank along the view, a floor.
        const box: math.AABB3f = .{ .min = low, .max = .{ .x = low.x + random.float(f32) * 6 + 0.01, .y = low.y + random.float(f32) * 6 + 0.01, .z = low.z + random.float(f32) * 6 + 0.01 } };
        _ = frame(&camera, size, box);
        const view: engine.camera.Camera = .{ .perspective = camera };
        const width: f32 = @floatFromInt(size.width);
        const height: f32 = @floatFromInt(size.height);
        var widest: f32 = 0;
        for (overlays.placeBox(box, math.Matrix.identity(4, f32))) |corner| {
            const pixel = view.projectToPixel(corner, size).?;
            try std.testing.expect(pixel.x >= 0 and pixel.x <= width);
            try std.testing.expect(pixel.y >= 0 and pixel.y <= height);
            widest = @max(widest, @abs(pixel.x / width - 0.5), @abs(pixel.y / height - 0.5));
        }
        // Tight: the outermost corner is exactly where framing puts it, unless the near plane held the
        // view back further.
        try std.testing.expectApproxEqAbs(@as(f32, 0.5 * fill), widest, 1e-3);
    };
}
