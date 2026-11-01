//! The images a 2D frame is drawn into before the post pass turns it into the output: linear colour,
//! depth, the unlit mask and the normal buffer, owned by `Renderer2D` and handed to each pass by value
//! for the frame it draws. The pipelines are built against the formats, which never change, so a
//! resize replaces the images and nothing else.

const math = @import("math");
const core = @import("core");

const Gpu = core.Gpu;
const rendering = core.rendering;

const SceneImages = @This();
const mask_format = @import("SpritePass.zig").mask_format;
const normals_format = @import("SpritePass.zig").normals_format;

color: Gpu.OffscreenTarget.Handle,
depth: ?Gpu.OffscreenTarget.Handle,
/// Where an unlit quad is on top (`SpritePass.mask_format`), which the post pass leaves out of the
/// light. One byte a pixel, made with the colour whether or not a frame is lit, so lighting can come
/// and go without remaking the scene.
mask: Gpu.OffscreenTarget.Handle,
/// Each pixel's surface normal and how much of it is a normal-mapped quad's
/// (`SpritePass.normals_format`, `SpritePass.Lit`), which the light pass shades by. Made with the colour
/// as the mask is.
normals: Gpu.OffscreenTarget.Handle,
size: math.Size2Du,

/// The scene's formats, fixed per renderer (`Renderer2D.Options.formats`): every pipeline drawing
/// into the scene is built against them, whatever the output's format.
pub const Formats = struct {
    /// Linear 16-bit float by default: the scene is scene-referred, so blending happens in linear
    /// space and values above 1 survive for exposure, bloom and the tonemap. An 8-bit format halves
    /// the memory and gives all three up.
    color: Gpu.Format.Color = .r16g16b16a16_sfloat,
    /// `null` for a scene with no depth buffer; quads are then ordered by the sort alone.
    depth: ?Gpu.Format.Depth = .d32_sfloat,
};

/// Colour, the mask and the normals are `sampled`: the passes after the sprites read them.
pub fn create(gpu: Gpu.Context, size: math.Size2Du, formats: Formats) Gpu.Context.Error!SceneImages {
    const color = try gpu.createOffscreenTarget(.{
        .size = size,
        .format = .{ .color = formats.color },
        .sampled = true,
    });
    errdefer gpu.destroyOffscreenTarget(color);

    const depth = if (formats.depth) |format| try gpu.createOffscreenTarget(.{
        .size = size,
        .format = .{ .depth = format },
    }) else null;
    errdefer if (depth) |made| gpu.destroyOffscreenTarget(made);

    const mask = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = mask_format }, .sampled = true });
    errdefer gpu.destroyOffscreenTarget(mask);

    const normals = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = normals_format }, .sampled = true });

    return .{ .color = color, .depth = depth, .mask = mask, .normals = normals, .size = size };
}

pub fn destroy(self: SceneImages, gpu: Gpu.Context) void {
    gpu.destroyOffscreenTarget(self.normals);
    gpu.destroyOffscreenTarget(self.mask);
    if (self.depth) |depth| gpu.destroyOffscreenTarget(depth);
    gpu.destroyOffscreenTarget(self.color);
}

/// The colour image as a render pass attachment.
pub fn colorTarget(self: SceneImages) rendering.RenderTarget {
    return .{ .offscreen = self.color };
}

/// The depth image as a render pass attachment, or `null` for a scene without depth.
pub fn depthTarget(self: SceneImages) ?rendering.RenderTarget {
    return .{ .offscreen = self.depth orelse return null };
}
