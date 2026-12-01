//! Transform gizmos — move, turn and scale handles drawn over a view — from ImGuizmo, through the C
//! shim beside this file (`shim.cpp`). Only what a 2D and a 3D view use is exposed.
//!
//! Call `beginFrame` once per ImGui frame, after `ig.newFrame`; then, per view, `setDrawList`,
//! `setRect` and `manipulate` with `matrices(camera, size)`. For an entity, hand `manipulate` the
//! matrix `compose2D` or `compose3D` makes and write its answer back with `apply2D` or `apply3D`.

const std = @import("std");
const math = @import("math");
const engine = @import("egg-9");
const ig = @import("dear_imgui");

/// Which handles to show, as ImGuizmo's own bit flags. A 2D view wants `translate2d`, `rotate2d` or
/// `scale2d`, a 3D one `translate3d`, `rotate3d` or `scale3d`; `apply2D` and `apply3D` write back
/// only what those change.
pub const Operation = packed struct(u32) {
    translate_x: bool = false,
    translate_y: bool = false,
    translate_z: bool = false,
    rotate_x: bool = false,
    rotate_y: bool = false,
    rotate_z: bool = false,
    rotate_screen: bool = false,
    scale_x: bool = false,
    scale_y: bool = false,
    scale_z: bool = false,
    bounds: bool = false,
    scale_xu: bool = false,
    scale_yu: bool = false,
    scale_zu: bool = false,
    _: u18 = 0,

    pub const translate2d: Operation = .{ .translate_x = true, .translate_y = true };
    pub const rotate2d: Operation = .{ .rotate_z = true };
    pub const scale2d: Operation = .{ .scale_x = true, .scale_y = true };
    pub const translate3d: Operation = .{ .translate_x = true, .translate_y = true, .translate_z = true };
    /// About each axis, and about the view's own forward with the outer ring.
    pub const rotate3d: Operation = .{ .rotate_x = true, .rotate_y = true, .rotate_z = true, .rotate_screen = true };
    pub const scale3d: Operation = .{ .scale_x = true, .scale_y = true, .scale_z = true };

    fn translates(self: Operation) bool {
        return self.translate_x or self.translate_y or self.translate_z;
    }

    fn rotates(self: Operation) bool {
        return self.rotate_x or self.rotate_y or self.rotate_z or self.rotate_screen;
    }

    fn scales(self: Operation) bool {
        return self.scale_x or self.scale_y or self.scale_z or self.scale_xu or self.scale_yu or self.scale_zu;
    }
};

/// Whether the handles follow the entity's rotation or the world's axes.
pub const Mode = enum(c_int) { local = 0, world = 1 };

extern fn egg9_gizmo_begin_frame() void;
extern fn egg9_gizmo_set_orthographic(orthographic: bool) void;
extern fn egg9_gizmo_set_drawlist(draw_list: ?*ig.DrawList) void;
extern fn egg9_gizmo_set_rect(x: f32, y: f32, width: f32, height: f32) void;
extern fn egg9_gizmo_set_id(id: c_int) void;
extern fn egg9_gizmo_is_using() bool;
extern fn egg9_gizmo_is_over() bool;
extern fn egg9_gizmo_manipulate(view: *const [16]f32, projection: *const [16]f32, operation: c_uint, mode: c_int, matrix: *[16]f32, delta: ?*[16]f32, snap: ?*const [3]f32) bool;

/// Start ImGuizmo's frame. After `ig.newFrame`, before any `manipulate`.
pub fn beginFrame() void {
    egg9_gizmo_begin_frame();
}

/// Draw into this list — the viewport window's, so the handles are clipped to it.
pub fn setDrawList(draw_list: *ig.DrawList) void {
    egg9_gizmo_set_drawlist(draw_list);
}

/// The view's rectangle in ImGui's coordinates: the image the scene is shown in.
pub fn setRect(min: ig.Vec2, size: ig.Vec2) void {
    egg9_gizmo_set_rect(min.x, min.y, size.x, size.y);
}

/// Tells several gizmos in one window apart.
pub fn setId(id: c_int) void {
    egg9_gizmo_set_id(id);
}

/// A handle is being dragged.
pub fn isUsing() bool {
    return egg9_gizmo_is_using();
}

/// The cursor is over a handle — so a click there is the gizmo's, not a pick.
pub fn isOver() bool {
    return egg9_gizmo_is_over();
}

/// Draw the handles for `matrix` and apply a drag to it. True while it changed this frame. `snap` is
/// per operation: units for a move, degrees for a turn, a factor for a scale.
pub fn manipulate(view: *const Matrices, operation: Operation, mode: Mode, matrix: *[16]f32, snap: ?*const [3]f32) bool {
    // ImGuizmo's own state, set from the view at each call rather than remembered.
    egg9_gizmo_set_orthographic(view.orthographic);
    return egg9_gizmo_manipulate(&view.view, &view.projection, @bitCast(operation), @backingInt(mode), matrix, null, snap);
}

/// An entity's matrix as ImGuizmo reads it: column-major.
pub const Matrix = [16]f32;

/// The matrix ImGuizmo is handed for `transform`, where something is in the world: its position, its
/// rotation about z, and the **magnitudes** of its scale. In the world because the handles are drawn
/// there; what a drag means for a child's own transform, relative to its parent, is the caller's.
///
/// **What ImGuizmo's answer writes back is only what the operation changes, and never z** (`apply2D`),
/// which keeps two things a matrix cannot hold:
/// - **a flip.** A negative scale is a 180° turn to ImGuizmo; it is handed the magnitudes and the sign
///   goes back on the way out, so a mirrored sprite stays mirrored when turned or stretched;
/// - **turns past a full circle.** The angle read back is in (−π, π], so 7 rad would come back as
///   0.72; the drag's *change* is added instead.
/// Depth is the entity's draw order, not something a 2D handle moves.
pub fn compose2D(transform: math.Transform2D) Matrix {
    // The entity's own matrix (`Transform2D.mat4`, column-major as ImGuizmo's is), with the scale's
    // magnitudes.
    var magnitudes = transform;
    magnitudes.scale = .{ .x = @abs(transform.scale.x), .y = @abs(transform.scale.y) };
    return flatten(magnitudes.mat4());
}

/// `before` with what `operation` changed between the matrix it was handed (`compose2D`) and the one
/// it returned: x and y for a move, the rotation by the turn, the scale's magnitudes with their signs.
pub fn apply2D(operation: Operation, before: math.Transform2D, handed: Matrix, returned: Matrix) math.Transform2D {
    var after = before;
    if (operation.translates()) {
        if (returned[12] != handed[12]) after.position.x = returned[12];
        if (returned[13] != handed[13]) after.position.y = returned[13];
    }
    if (operation.rotate_z) after.rotation = before.rotation + turn(handed, returned);
    if (operation.scales()) {
        if (!isColumnSame(handed, returned, 0)) after.scale.x = std.math.copysign(axisLength(returned, 0), before.scale.x);
        if (!isColumnSame(handed, returned, 1)) after.scale.y = std.math.copysign(axisLength(returned, 1), before.scale.y);
    }
    return after;
}

/// Whether the drag left `axis`'s column as it was handed, in x and y.
fn isColumnSame(handed: Matrix, returned: Matrix, axis: usize) bool {
    return returned[axis * 4] == handed[axis * 4] and returned[axis * 4 + 1] == handed[axis * 4 + 1];
}

/// The matrix ImGuizmo is handed for a 3D `transform`, where something is in the world: its position,
/// its rotation, and the **magnitudes** of its scale — a mirror is no turn, and handed one ImGuizmo
/// would find a turn in it. What a drag means for a child's own transform is the caller's.
///
/// **Its answer writes back only what the operation changes** (`apply3D`): a component a move left
/// alone keeps its exact value, a turn is the drag's change put before the rotation rather than one
/// read back through trigonometry, and a stretch keeps each axis's sign.
pub fn compose3D(transform: math.Transform3D) Matrix {
    var magnitudes = transform;
    magnitudes.scale = .{ .x = @abs(transform.scale.x), .y = @abs(transform.scale.y), .z = @abs(transform.scale.z) };
    return flatten(magnitudes.mat4());
}

/// `before` with what `operation` changed between the matrix it was handed (`compose3D`) and the one
/// it returned: each coordinate a move changed, the turn between the two matrices' rotations put before
/// `before`'s, each axis a stretch changed at its new length with its sign.
pub fn apply3D(operation: Operation, before: math.Transform3D, handed: Matrix, returned: Matrix) math.Transform3D {
    var after = before;
    if (operation.translates()) {
        inline for (.{ "x", "y", "z" }, 0..) |axis, at| {
            if (returned[12 + at] != handed[12 + at]) @field(after.position, axis) = returned[12 + at];
        }
    }
    if (operation.rotates() and !isTurnSame(handed, returned)) {
        // The world turn that carries the handed rotation to the returned one, put before the entity's,
        // so what the drag did not touch — a turn's own rounding included — is the entity's own.
        const turn_by = rotationOf(returned).mul(rotationOf(handed).conjugate());
        after.rotation = turn_by.mul(before.rotation).normalize();
    }
    if (operation.scales()) {
        inline for (.{ "x", "y", "z" }, 0..) |axis, at| {
            if (!isColumn3Same(handed, returned, at)) @field(after.scale, axis) = std.math.copysign(axisLength3(returned, at), @field(before.scale, axis));
        }
    }
    return after;
}

/// Whether the drag left `axis`'s column as it was handed, in all three components.
fn isColumn3Same(handed: Matrix, returned: Matrix, axis: usize) bool {
    return std.mem.eql(f32, returned[axis * 4 ..][0..3], handed[axis * 4 ..][0..3]);
}

/// Whether the drag left every axis's direction as it was handed: a stretch changes lengths alone.
fn isTurnSame(handed: Matrix, returned: Matrix) bool {
    for (0..3) |axis| {
        const a = handed[axis * 4 ..][0..3].*;
        const b = returned[axis * 4 ..][0..3].*;
        const ratio = axisLength3(returned, axis) / axisLength3(handed, axis);
        // The same direction, to within rounding of the stretch's ratio.
        for (a, b) |x, y| if (@abs(x * ratio - y) > 1e-6 * @max(@abs(y), 1)) return false;
    }
    return true;
}

fn axisLength3(matrix: Matrix, axis: usize) f32 {
    const c = matrix[axis * 4 ..][0..3];
    return @sqrt(c[0] * c[0] + c[1] * c[1] + c[2] * c[2]);
}

/// The rotation of a matrix with no skew: its first three columns scaled to length 1.
fn rotationOf(matrix: Matrix) math.Quat {
    var columns: [3]math.Vec3f = undefined;
    for (&columns, 0..) |*column, axis| {
        const length = axisLength3(matrix, axis);
        column.* = .{ .x = matrix[axis * 4] / length, .y = matrix[axis * 4 + 1] / length, .z = matrix[axis * 4 + 2] / length };
    }
    return math.Quat.fromBasis(columns[0], columns[1], columns[2]);
}

/// The angle the drag turned the matrix through, in (−π, π]: a frame's drag never turns half a circle.
fn turn(handed: Matrix, returned: Matrix) f32 {
    const delta = std.math.atan2(returned[1], returned[0]) - std.math.atan2(handed[1], handed[0]);
    return delta - std.math.tau * @round(delta / std.math.tau);
}

fn axisLength(matrix: Matrix, axis: usize) f32 {
    return @sqrt(matrix[axis * 4] * matrix[axis * 4] + matrix[axis * 4 + 1] * matrix[axis * 4 + 1]);
}

/// A camera's view and projection as ImGuizmo reads them: column-major, as `math.Mat4f` already is.
pub const Matrices = struct {
    view: [16]f32,
    projection: [16]f32,
    /// Whether the projection is orthographic, which ImGuizmo is told: it sizes and hides handles
    /// differently for one.
    orthographic: bool,
};

/// `camera`'s matrices for a target of `target_size`, in the conventions ImGuizmo assumes, and
/// whether its kind is orthographic. The differences from what the engine's shaders take:
///
/// - **The projection's Y flip is undone.** The engine's projection negates Y because Vulkan's NDC has
///   +y down; ImGuizmo maps NDC to the screen itself, flipping Y as OpenGL's convention needs, so it
///   wants +y up.
/// - **An orthographic camera's eye is one unit behind its plane.** The camera sits at its own z, level with
///   entities at that depth, and ImGuizmo divides by the vector from the eye to the entity: an entity
///   exactly under the camera's centre at its z made that vector zero and the handles NaN. The view
///   moves the eye back and the projection takes the unit away again, so the product — where
///   everything lands — is unchanged.
pub fn matrices(camera: engine.camera.Camera, target_size: math.Size2Du) Matrices {
    var view = camera.viewMatrix();
    var projection = camera.projectionMatrix(target_size);
    switch (camera) {
        .orthographic => {
            view[3][2] += 1;
            // Projection · translate(0, 0, -1): only the translation column changes, by minus the z
            // column.
            inline for (0..4) |row| projection[3][row] -= projection[2][row];
        },
        // The eye is already behind everything it draws: nothing it shows is level with it.
        .perspective => {},
    }
    // Negate the second row: diag(1, -1, 1, 1) · projection.
    inline for (0..4) |column| projection[column][1] = -projection[column][1];
    return .{ .view = flatten(view), .projection = flatten(projection), .orthographic = camera == .orthographic };
}

fn flatten(matrix: math.Mat4f) [16]f32 {
    var result: [16]f32 = undefined;
    inline for (0..4) |column| inline for (0..4) |row| {
        result[column * 4 + row] = matrix[column][row];
    };
    return result;
}

extern const egg9_gizmo_translate_x: c_uint;
extern const egg9_gizmo_translate_y: c_uint;
extern const egg9_gizmo_translate_z: c_uint;
extern const egg9_gizmo_rotate_x: c_uint;
extern const egg9_gizmo_rotate_y: c_uint;
extern const egg9_gizmo_rotate_z: c_uint;
extern const egg9_gizmo_rotate_screen: c_uint;
extern const egg9_gizmo_scale_x: c_uint;
extern const egg9_gizmo_scale_y: c_uint;
extern const egg9_gizmo_scale_z: c_uint;
extern const egg9_gizmo_mode_local: c_int;
extern const egg9_gizmo_mode_world: c_int;

test "the operation bits and modes are ImGuizmo's own" {
    // An upstream renumbering fails here, against the shim's constants, rather than turning a move
    // handle into a scale handle.
    try std.testing.expectEqual(egg9_gizmo_translate_x | egg9_gizmo_translate_y, @as(u32, @bitCast(Operation.translate2d)));
    try std.testing.expectEqual(egg9_gizmo_rotate_z, @as(u32, @bitCast(Operation.rotate2d)));
    try std.testing.expectEqual(egg9_gizmo_scale_x | egg9_gizmo_scale_y, @as(u32, @bitCast(Operation.scale2d)));
    try std.testing.expectEqual(egg9_gizmo_translate_x | egg9_gizmo_translate_y | egg9_gizmo_translate_z, @as(u32, @bitCast(Operation.translate3d)));
    try std.testing.expectEqual(egg9_gizmo_rotate_x | egg9_gizmo_rotate_y | egg9_gizmo_rotate_z | egg9_gizmo_rotate_screen, @as(u32, @bitCast(Operation.rotate3d)));
    try std.testing.expectEqual(egg9_gizmo_scale_x | egg9_gizmo_scale_y | egg9_gizmo_scale_z, @as(u32, @bitCast(Operation.scale3d)));
    try std.testing.expectEqual(egg9_gizmo_mode_local, @backingInt(Mode.local));
    try std.testing.expectEqual(egg9_gizmo_mode_world, @backingInt(Mode.world));
}

/// Where ImGuizmo puts a world point on screen, written out from its source (`worldToPos`): through
/// the product, the perspective divide, NDC to [0, 1] with Y flipped, then the rect.
fn imguizmoScreen(view: Matrices, world: math.Vec3f, rect_size: math.Vec2f) math.Vec2f {
    var clip: [4]f32 = .{ 0, 0, 0, 0 };
    const point = [4]f32{ world.x, world.y, world.z, 1 };
    var viewed: [4]f32 = .{ 0, 0, 0, 0 };
    for (0..4) |row| for (0..4) |k| {
        viewed[row] += view.view[k * 4 + row] * point[k];
    };
    for (0..4) |row| for (0..4) |k| {
        clip[row] += view.projection[k * 4 + row] * viewed[k];
    };
    const x = clip[0] / clip[3] * 0.5 + 0.5;
    const y = 1 - (clip[1] / clip[3] * 0.5 + 0.5);
    return .{ .x = x * rect_size.x, .y = y * rect_size.y };
}

test "ImGuizmo sees each world point where the engine draws it, under a turned and zoomed camera" {
    var camera: engine.camera.Camera = .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 40 } }) };
    camera.setTransform(.fromTransform2D(.{ .position = .{ .x = 3, .y = -1, .z = 0 }, .rotation = 0.4, .scale = .{ .x = 1.5, .y = 1.5 } }));
    const size = math.Size2Du{ .width = 800, .height = 600 };
    const view = matrices(camera, size);
    for ([_]math.Vec3f{ .{ .x = 3, .y = -1, .z = 0 }, .{ .x = 7, .y = 2, .z = 0.5 }, .{ .x = -2, .y = -4, .z = 1 } }) |point| {
        const expected = camera.worldToPixel(.{ .x = point.x, .y = point.y }, size);
        const got = imguizmoScreen(view, point, .{ .x = 800, .y = 600 });
        try std.testing.expectApproxEqAbs(expected.x, got.x, 1e-2);
        try std.testing.expectApproxEqAbs(expected.y, got.y, 1e-2);
    }
}

test "the eye sits behind every depth the camera shows" {
    const camera: engine.camera.Camera = .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 40 } }) };
    const view = matrices(camera, .{ .width = 100, .height = 100 });
    // The view's z translation is where the world's z = 0 plane sits in front of the eye.
    try std.testing.expect(view.view[14] >= 1);
}

/// `matrix` turned by `angle` about its own position — what a rotate handle hands back.
fn turnedBy(matrix: Matrix, angle: f32) Matrix {
    var result = matrix;
    for (0..2) |column| {
        const turned = math.rotate(.{ .x = matrix[column * 4], .y = matrix[column * 4 + 1] }, angle);
        result[column * 4] = turned.x;
        result[column * 4 + 1] = turned.y;
    }
    return result;
}

const tolerance = 1e-5;

test "ImGuizmo is handed a flip's magnitudes, so it sees the entity's own turn" {
    const flipped: math.Transform2D = .{ .position = .{ .x = 1, .y = 2, .z = 0.5 }, .rotation = 0.25, .scale = .{ .x = -1, .y = -2 } };
    var upright = flipped;
    upright.scale = .{ .x = 1, .y = 2 };
    // A negative scale in the matrix is a half turn to ImGuizmo, whose handles would then point away.
    try std.testing.expectEqual(compose2D(upright), compose2D(flipped));
    // And the matrix is the entity's own: its x axis turned by its rotation, its position in the last column.
    const matrix = compose2D(upright);
    try std.testing.expectApproxEqAbs(@cos(@as(f32, 0.25)), matrix[0], tolerance);
    try std.testing.expectApproxEqAbs(@sin(@as(f32, 0.25)), matrix[1], tolerance);
    try std.testing.expectEqual([4]f32{ 1, 2, 0.5, 1 }, matrix[12..16].*);
}

test "a flip survives a turn" {
    const before: math.Transform2D = .{ .position = .{ .x = 1, .y = 2, .z = 0.5 }, .rotation = 0.25, .scale = .{ .x = -1, .y = 2 } };
    const handed = compose2D(before);
    const after = apply2D(.rotate2d, before, handed, turnedBy(handed, 0.5));
    try std.testing.expectApproxEqAbs(@as(f32, 0.75), after.rotation, tolerance);
    try std.testing.expectEqual(before.scale, after.scale);
    try std.testing.expectEqual(before.position, after.position);
}

test "a stretch keeps the sign of a flip" {
    const before: math.Transform2D = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = 0.3, .scale = .{ .x = -2, .y = 1 } };
    const handed = compose2D(before);
    var returned = handed;
    // The x axis made half as long again.
    returned[0] *= 1.5;
    returned[1] *= 1.5;
    const after = apply2D(.scale2d, before, handed, returned);
    try std.testing.expectApproxEqAbs(@as(f32, -3), after.scale.x, tolerance);
    try std.testing.expectApproxEqAbs(@as(f32, 1), after.scale.y, tolerance);
    try std.testing.expectEqual(before.rotation, after.rotation);
}

test "a stretch along one axis leaves the other exactly as it was" {
    // A turned axis's length read back from the matrix is the scale give or take a rounding: an
    // untouched axis written back from it drifts a little with every drag.
    const before: math.Transform2D = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = 0.3, .scale = .{ .x = 1, .y = 3.7 } };
    const handed = compose2D(before);
    try std.testing.expect(axisLength(handed, 1) != before.scale.y);
    var returned = handed;
    returned[0] *= 2;
    returned[1] *= 2;
    const after = apply2D(.scale2d, before, handed, returned);
    try std.testing.expectEqual(before.scale.y, after.scale.y);
}

test "a turn continues past a full circle rather than wrapping" {
    const before: math.Transform2D = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = 7 };
    const handed = compose2D(before);
    const after = apply2D(.rotate2d, before, handed, turnedBy(handed, 0.1));
    try std.testing.expectApproxEqAbs(@as(f32, 7.1), after.rotation, tolerance);
}

test "a move writes x and y, never depth" {
    const before: math.Transform2D = .{ .position = .{ .x = 1, .y = 1, .z = 0.4 } };
    var returned = compose2D(before);
    returned[12] = 3;
    returned[13] = -2;
    returned[14] = 99;
    const after = apply2D(.translate2d, before, compose2D(before), returned);
    try std.testing.expectEqual(math.Vec3f{ .x = 3, .y = -2, .z = 0.4 }, after.position);
}

/// `matrix` turned by `turn` about its own position, in the world — what a 3D rotate handle hands back.
fn turned3D(matrix: Matrix, by: math.Quat) Matrix {
    var result = matrix;
    for (0..3) |column| {
        const axis = by.rotate(.{ .x = matrix[column * 4], .y = matrix[column * 4 + 1], .z = matrix[column * 4 + 2] });
        result[column * 4 ..][0..3].* = .{ axis.x, axis.y, axis.z };
    }
    return result;
}

const turned_3d: math.Transform3D = .{
    .position = .{ .x = 1.1, .y = -2.3, .z = 4.7 },
    .rotation = .{ .x = 0.18257418, .y = 0.36514837, .z = 0.5477226, .w = 0.73029673 },
    .scale = .{ .x = -1.3, .y = 2.9, .z = 0.7 },
};

test "a 3D move writes only the coordinates it changed, and nothing else" {
    const handed = compose3D(turned_3d);
    var returned = handed;
    returned[13] += 0.5;
    const after = apply3D(.translate3d, turned_3d, handed, returned);
    try std.testing.expectEqual(turned_3d.position.x, after.position.x);
    try std.testing.expectEqual(handed[13], returned[13] - 0.5);
    try std.testing.expectEqual(returned[13], after.position.y);
    try std.testing.expectEqual(turned_3d.position.z, after.position.z);
    try std.testing.expectEqual(turned_3d.rotation, after.rotation);
    try std.testing.expectEqual(turned_3d.scale, after.scale);
}

test "a 3D turn puts the drag's turn before the entity's, keeping its scale and its mirror" {
    const handed = compose3D(turned_3d);
    const by = math.Quat.fromAxisAngle(.{ .x = 0.3, .y = 1, .z = -0.2 }, 0.4);
    const after = apply3D(.rotate3d, turned_3d, handed, turned3D(handed, by));
    const expected = by.mul(turned_3d.rotation);
    inline for (.{ math.Vec3f{ .x = 1, .y = 0, .z = 0 }, math.Vec3f{ .x = 0, .y = 1, .z = 0 }, math.Vec3f{ .x = 0, .y = 0, .z = 1 } }) |axis| {
        const want = expected.rotate(axis);
        const got = after.rotation.rotate(axis);
        try std.testing.expectApproxEqAbs(want.x, got.x, 1e-4);
        try std.testing.expectApproxEqAbs(want.y, got.y, 1e-4);
        try std.testing.expectApproxEqAbs(want.z, got.z, 1e-4);
    }
    try std.testing.expect(after.rotation.isUnit());
    try std.testing.expectEqual(turned_3d.scale, after.scale);
    try std.testing.expectEqual(turned_3d.position, after.position);
}

test "a 3D stretch of one axis keeps the others exactly, and every sign" {
    const handed = compose3D(turned_3d);
    // ImGuizmo is handed magnitudes: the mirror in x is no turn to it.
    var unmirrored = turned_3d;
    unmirrored.scale.x = 1.3;
    try std.testing.expectEqual(compose3D(unmirrored), handed);
    // Not by a power of two, whose column normalizes back to the same bits: a turn read back from this
    // one differs in its last bits.
    var returned = handed;
    for (0..3) |row| returned[row] *= 1.37;
    const after = apply3D(.scale3d, turned_3d, handed, returned);
    try std.testing.expectApproxEqAbs(@as(f32, -1.3 * 1.37), after.scale.x, 1e-4);
    try std.testing.expectEqual(turned_3d.scale.y, after.scale.y);
    try std.testing.expectEqual(turned_3d.scale.z, after.scale.z);
    // A stretch is no turn: the rotation is the entity's own, exactly.
    try std.testing.expectEqual(turned_3d.rotation, apply3D(.rotate3d, turned_3d, handed, returned).rotation);
}
