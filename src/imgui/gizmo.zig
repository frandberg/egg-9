//! Transform gizmos — move, turn and scale handles drawn over a view — from ImGuizmo, through the C
//! shim in `gizmo/shim.cpp`.
//!
//! **Hand-written externs**, because ImGuizmo is C++ in a namespace and the bindings generator that
//! covers Dear ImGui does not reach it. Kept to what an orthographic 2D editor uses; `Operation`'s bits
//! are ImGuizmo's, checked against the shim's own constants by a test, so a renumbering upstream fails
//! the build's tests rather than turning a move handle into a scale handle.
//!
//! Call `beginFrame` once per ImGui frame, after `ig.newFrame`; then, per view, `setDrawList`,
//! `setRect` and `manipulate` with `matrices(camera, size)`.

const std = @import("std");
const math = @import("math");
const engine = @import("egg-9");
const ig = @import("dear_imgui");

/// Which handles to show, as ImGuizmo's bit flags. A 2D editor wants `translate_x | translate_y`,
/// `rotate_z`, and `scale_x | scale_y`.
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

    pub const translate: Operation = .{ .translate_x = true, .translate_y = true };
    pub const rotate: Operation = .{ .rotate_z = true };
    pub const scale: Operation = .{ .scale_x = true, .scale_y = true };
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
    // Every view this engine draws is orthographic; set once per frame rather than remembered.
    egg9_gizmo_set_orthographic(true);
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
    return egg9_gizmo_manipulate(&view.view, &view.projection, @bitCast(operation), @intFromEnum(mode), matrix, null, snap);
}

/// A camera's view and projection as ImGuizmo reads them: column-major, as `math.Mat4f` already is.
pub const Matrices = struct {
    view: [16]f32,
    projection: [16]f32,
};

/// `camera`'s matrices for a target of `target_size`, in the conventions ImGuizmo assumes. Two
/// differences from what the engine's shaders take:
///
/// - **The projection's Y flip is undone.** The engine's projection negates Y because Vulkan's NDC has
///   +y down; ImGuizmo maps NDC to the screen itself, flipping Y as OpenGL's convention needs, so it
///   wants +y up.
/// - **The eye is one unit behind the camera's plane.** The camera sits at its own z, level with
///   entities at that depth, and ImGuizmo divides by the vector from the eye to the entity: an entity
///   exactly under the camera's centre at its z made that vector zero and the handles NaN. The view
///   moves the eye back and the projection takes the unit away again, so the product — where
///   everything lands — is unchanged.
pub fn matrices(camera: engine.camera.Orthographic, target_size: math.Size2Du) Matrices {
    var view = camera.viewMatrix();
    view[3][2] += 1;
    var projection = camera.projectionMatrix(target_size);
    // Projection · translate(0, 0, -1): only the translation column changes, by minus the z column.
    inline for (0..4) |row| projection[3][row] -= projection[2][row];
    // Negate the second row: diag(1, -1, 1, 1) · projection.
    inline for (0..4) |column| projection[column][1] = -projection[column][1];
    return .{ .view = flatten(view), .projection = flatten(projection) };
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
extern const egg9_gizmo_rotate_z: c_uint;
extern const egg9_gizmo_scale_x: c_uint;
extern const egg9_gizmo_scale_y: c_uint;
extern const egg9_gizmo_mode_local: c_int;
extern const egg9_gizmo_mode_world: c_int;

test "the operation bits and modes are ImGuizmo's own" {
    try std.testing.expectEqual(egg9_gizmo_translate_x | egg9_gizmo_translate_y, @as(u32, @bitCast(Operation.translate)));
    try std.testing.expectEqual(egg9_gizmo_rotate_z, @as(u32, @bitCast(Operation.rotate)));
    try std.testing.expectEqual(egg9_gizmo_scale_x | egg9_gizmo_scale_y, @as(u32, @bitCast(Operation.scale)));
    try std.testing.expectEqual(egg9_gizmo_mode_local, @intFromEnum(Mode.local));
    try std.testing.expectEqual(egg9_gizmo_mode_world, @intFromEnum(Mode.world));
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
    var camera = engine.camera.Orthographic.init(.{ .projection = .{ .fixed_scale = 40 } });
    camera.setTransform(.{ .translation = .{ .x = 3, .y = -1, .z = 0 }, .rotation = 0.4, .scale = .{ .x = 1.5, .y = 1.5 } });
    const size = math.Size2Du{ .width = 800, .height = 600 };
    const view = matrices(camera, size);
    for ([_]math.Vec3f{ .{ .x = 3, .y = -1, .z = 0 }, .{ .x = 7, .y = 2, .z = 0.5 }, .{ .x = -2, .y = -4, .z = 1 } }) |point| {
        const expected = camera.worldToScreen(.{ .x = point.x, .y = point.y }, size);
        const got = imguizmoScreen(view, point, .{ .x = 800, .y = 600 });
        try std.testing.expectApproxEqAbs(expected.x, got.x, 1e-2);
        try std.testing.expectApproxEqAbs(expected.y, got.y, 1e-2);
    }
}

test "the eye sits behind every depth the camera shows" {
    const camera = engine.camera.Orthographic.init(.{ .projection = .{ .fixed_scale = 40 } });
    const view = matrices(camera, .{ .width = 100, .height = 100 });
    // The view's z translation is where the world's z = 0 plane sits in front of the eye.
    try std.testing.expect(view.view[14] >= 1);
}
