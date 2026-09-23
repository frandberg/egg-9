const math = @import("math");

const Orthographic = @This();

world_matrix: math.Mat4f,
view_matrix: math.Mat4f,
height: f32,
near: f32 = 0.0,
far: f32 = 1.0,

pub const Desc = struct {
    height: f32,
    near: f32 = 0.0,
    far: f32 = 1.0,
    transform: math.Transform2D = .identity,
};

pub fn init(desc: Desc) Orthographic {
    var camera = Orthographic{
        .world_matrix = undefined,
        .view_matrix = undefined,
        .height = desc.height,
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

pub fn projectionMatrix(self: Orthographic, target_size: math.Size2Du) math.Mat4f {
    const width: f32 = @floatFromInt(target_size.width);
    const height: f32 = @floatFromInt(target_size.height);
    const aspect = width / height;
    const half_height = self.height * 0.5;
    const half_width = half_height * aspect;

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
