//! The images a 3D frame is drawn into before the post pass turns it into the output: linear color and
//! depth, owned by `Renderer3D`, sized to its output and handed to each pass for the frame it draws.
//! At four samples the forward pass draws into a multisampled pair and resolves it into these.

const math = @import("math");
const core = @import("core");

const Gpu = core.Gpu;

const SceneImages = @This();

/// Linear 16-bit float: the scene is scene-referred, so values above 1 survive for exposure and the
/// tonemap. Every pipeline drawing into the scene is built against it.
pub const color_format: Gpu.Format.Color = .r16g16b16a16_sfloat;
pub const depth_format: Gpu.Format.Depth = .d32_sfloat;

/// Sampled, by bloom and the post pass: at four samples, their average.
color: Gpu.OffscreenTarget.Handle,
/// What the lines pass tests against: at four samples, each pixel's first sample.
depth: Gpu.OffscreenTarget.Handle,
/// What the forward pass draws into at four samples, `null` at one.
multisampled: ?Multisampled,
size: math.Size2Du,

pub const Multisampled = struct {
    color: Gpu.OffscreenTarget.Handle,
    depth: Gpu.OffscreenTarget.Handle,
};

pub fn create(gpu: Gpu.Context, size: math.Size2Du, samples: Gpu.Samples) Gpu.Context.Error!SceneImages {
    const color = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = color_format }, .sampled = true });
    errdefer gpu.destroyOffscreenTarget(color);
    const depth = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .depth = depth_format } });
    errdefer gpu.destroyOffscreenTarget(depth);
    const multisampled: ?Multisampled = switch (samples) {
        .one => null,
        .four => multisampled: {
            const samples_color = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = color_format }, .samples = samples });
            errdefer gpu.destroyOffscreenTarget(samples_color);
            break :multisampled .{
                .color = samples_color,
                .depth = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .depth = depth_format }, .samples = samples }),
            };
        },
    };
    return .{ .color = color, .depth = depth, .multisampled = multisampled, .size = size };
}

pub fn destroy(self: SceneImages, gpu: Gpu.Context) void {
    if (self.multisampled) |images| {
        gpu.destroyOffscreenTarget(images.depth);
        gpu.destroyOffscreenTarget(images.color);
    }
    gpu.destroyOffscreenTarget(self.depth);
    gpu.destroyOffscreenTarget(self.color);
}
