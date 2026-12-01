//! The images a 3D frame is drawn into before the post pass turns it into the output: linear colour and
//! depth, owned by `Renderer3D`, sized to its output and handed to each pass for the frame it draws.

const math = @import("math");
const core = @import("core");

const Gpu = core.Gpu;

const SceneImages = @This();

/// Linear 16-bit float: the scene is scene-referred, so values above 1 survive for exposure and the
/// tonemap. Every pipeline drawing into the scene is built against it.
pub const color_format: Gpu.Format.Color = .r16g16b16a16_sfloat;
pub const depth_format: Gpu.Format.Depth = .d32_sfloat;

/// Sampled, by the post pass.
color: Gpu.OffscreenTarget.Handle,
depth: Gpu.OffscreenTarget.Handle,
size: math.Size2Du,

pub fn create(gpu: Gpu.Context, size: math.Size2Du) Gpu.Context.Error!SceneImages {
    const color = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = color_format }, .sampled = true });
    errdefer gpu.destroyOffscreenTarget(color);
    const depth = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .depth = depth_format } });
    return .{ .color = color, .depth = depth, .size = size };
}

pub fn destroy(self: SceneImages, gpu: Gpu.Context) void {
    gpu.destroyOffscreenTarget(self.depth);
    gpu.destroyOffscreenTarget(self.color);
}
