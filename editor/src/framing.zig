//! Fitting the view to what is in it: how the editor opens (the whole scene) and what F does (the
//! selection). The camera maths alone, apart from `SceneView`, so it is tested without a device.

const std = @import("std");
const engine = @import("egg-9");

const math = engine.math;
const Orthographic = engine.camera.Orthographic;

/// How far a frame may zoom: only out, so a small selection keeps the context around it, or either way,
/// so a scene opens filling the view.
pub const Zoom = enum { out_only, fit };

/// What `bounds` fill of the view along their tighter axis once framed: a margin of a quarter.
const margin: f32 = 1.25;

/// Centre `camera` on `bounds` and zoom until they fit a view of `size` with a margin, within `range`.
/// Empty bounds — nothing drawn — leave the camera as it is.
pub fn frame(camera: *Orthographic, size: math.Size2Du, bounds: math.AABB2f, zoom: Zoom, range: ?[2]f32) void {
    if (bounds.isEmpty() or size.width == 0 or size.height == 0) return;
    var transform = camera.transform();
    transform.translation.x = (bounds.min.x + bounds.max.x) / 2;
    transform.translation.y = (bounds.min.y + bounds.max.y) / 2;
    camera.setTransform(transform);
    const extent = camera.visibleExtent(size);
    const needed = @max((bounds.max.x - bounds.min.x) / extent.width, (bounds.max.y - bounds.min.y) / extent.height) * margin;
    // A single point has no size to fit, whichever way.
    if (needed > 0 and (needed > 1 or zoom == .fit)) camera.zoomBy(1 / needed);
    if (range) |limits| camera.clampZoom(limits[0], limits[1]);
}

const test_size = math.Size2Du{ .width = 800, .height = 400 };

fn testCamera() Orthographic {
    return .init(.{ .projection = .{ .fixed_scale = 64 } });
}

fn box(min_x: f32, min_y: f32, max_x: f32, max_y: f32) math.AABB2f {
    return .{ .min = .{ .x = min_x, .y = min_y }, .max = .{ .x = max_x, .y = max_y } };
}

fn expectContains(view: math.AABB2f, inner: math.AABB2f) !void {
    try std.testing.expect(view.min.x <= inner.min.x and view.min.y <= inner.min.y);
    try std.testing.expect(view.max.x >= inner.max.x and view.max.y >= inner.max.y);
}

test "fitting fills the view with the bounds, zooming in or out" {
    // Small bounds zoom in, large ones out; either way the view holds them, and along the tighter axis
    // they fill all of it but the margin — which a frame that only zoomed out would not, for the first.
    for ([_]math.AABB2f{ box(2, 1, 4, 2), box(-40, -3, 60, 9) }) |bounds| {
        var camera = testCamera();
        frame(&camera, test_size, bounds, .fit, null);
        const view = camera.worldBounds(test_size);
        try expectContains(view, bounds);
        const filled = @max((bounds.max.x - bounds.min.x) / (view.max.x - view.min.x), (bounds.max.y - bounds.min.y) / (view.max.y - view.min.y));
        try std.testing.expectApproxEqAbs(@as(f32, 1 / margin), filled, 1e-4);
    }
}

test "framing a selection only ever zooms out" {
    var camera = testCamera();
    frame(&camera, test_size, box(2, 1, 2.5, 1.5), .out_only, null);
    try std.testing.expectEqual(@as(f32, 64), camera.zoomScalar());
    try std.testing.expectEqual(@as(f32, 2.25), camera.transform().translation.x);

    frame(&camera, test_size, box(-40, -3, 60, 9), .out_only, null);
    try expectContains(camera.worldBounds(test_size), box(-40, -3, 60, 9));
}

test "nothing to frame leaves the view alone, and the range holds" {
    var camera = testCamera();
    frame(&camera, test_size, math.AABB2f.empty, .fit, null);
    try std.testing.expectEqual(@as(f32, 64), camera.zoomScalar());
    try std.testing.expectEqual(@as(f32, 0), camera.transform().translation.x);

    frame(&camera, test_size, box(0, 0, 0.01, 0.01), .fit, .{ 2, 512 });
    try std.testing.expectEqual(@as(f32, 512), camera.zoomScalar());
}
