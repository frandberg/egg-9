const math = @import("math");

const Orthographic = @This();

world_matrix: math.Mat4f,
view_matrix: math.Mat4f,
projection: Projection,
near: f32 = 0.0,
far: f32 = 1.0,

/// How the visible world extent follows the window.
///
/// The three differ only in which quantity stays fixed as the window resizes, but that choice is
/// visible to the player, so it belongs to the camera rather than being assumed.
pub const Projection = union(enum) {
    /// A world unit is always this many pixels. Resizing either axis reveals more or less world and
    /// never changes how large anything appears. What pixel art and tile maps want.
    fixed_scale: f32,
    /// This many world units always span the window height. Widening reveals more world; shortening
    /// scales everything down. Guarantees a fixed vertical field of view, so no one can see further
    /// by resizing.
    fit_height: f32,
    /// This many world units always span the window width; the mirror of `fit_height`.
    fit_width: f32,
};

pub const Desc = struct {
    projection: Projection,
    near: f32 = 0.0,
    far: f32 = 1.0,
    transform: math.Transform2D = .identity,
};

pub fn init(desc: Desc) Orthographic {
    var camera = Orthographic{
        .world_matrix = undefined,
        .view_matrix = undefined,
        .projection = desc.projection,
        .near = desc.near,
        .far = desc.far,
    };

    camera.setTransform(desc.transform);
    return camera;
}

pub fn setTransform(self: *Orthographic, transform: math.Transform2D) void {
    self.world_matrix = transform.mat4();
    self.view_matrix = transform.inverseMat4();
}

pub fn worldMatrix(self: Orthographic) math.Mat4f {
    return self.world_matrix;
}

pub fn viewMatrix(self: Orthographic) math.Mat4f {
    return self.view_matrix;
}

/// The visible world extent for a target of this size.
pub fn visibleExtent(self: Orthographic, target_size: math.Size2Du) math.Size2Df {
    const width: f32 = @floatFromInt(target_size.width);
    const height: f32 = @floatFromInt(target_size.height);
    const aspect = width / height;

    return switch (self.projection) {
        .fixed_scale => |pixels_per_unit| .{
            .width = width / pixels_per_unit,
            .height = height / pixels_per_unit,
        },
        .fit_height => |world_height| .{
            .width = world_height * aspect,
            .height = world_height,
        },
        .fit_width => |world_width| .{
            .width = world_width,
            .height = world_width / aspect,
        },
    };
}

/// Scale the view. A factor above 1 zooms *in* — things get larger and less world is visible.
///
/// Which way the underlying scalar moves depends on the projection: more pixels per unit zooms in,
/// but a smaller world extent also zooms in. Hiding that is the point of this being a method.
pub fn zoomBy(self: *Orthographic, factor: f32) void {
    self.projection = switch (self.projection) {
        .fixed_scale => |pixels_per_unit| .{ .fixed_scale = pixels_per_unit * factor },
        .fit_height => |world_height| .{ .fit_height = world_height / factor },
        .fit_width => |world_width| .{ .fit_width = world_width / factor },
    };
}

pub fn projectionMatrix(self: Orthographic, target_size: math.Size2Du) math.Mat4f {
    const extent = self.visibleExtent(target_size);
    const half_width = extent.width * 0.5;
    const half_height = extent.height * 0.5;

    return orthographic(
        -half_width,
        half_width,
        -half_height,
        half_height,
        self.near,
        self.far,
    );
}

pub fn viewProjectionMatrix(self: Orthographic, target_size: math.Size2Du) math.Mat4f {
    return math.Matrix.mulMat(self.projectionMatrix(target_size), self.view_matrix);
}

fn orthographic(left: f32, right: f32, bottom: f32, top: f32, near: f32, far: f32) math.Mat4f {
    const width = right - left;
    const height = top - bottom;
    const depth = far - near;

    // Y is negated so world +y is *up* on screen, which is what `bottom`/`top` imply. Vulkan's NDC
    // has +y pointing down, so passing y through unchanged would render the axis inverted.
    return .{
        .{ 2.0 / width, 0.0, 0.0, 0.0 },
        .{ 0.0, -2.0 / height, 0.0, 0.0 },
        .{ 0.0, 0.0, 1.0 / depth, 0.0 },
        .{ -(right + left) / width, (top + bottom) / height, -near / depth, 1.0 },
    };
}
