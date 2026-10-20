const math = @import("math");
const core = @import("core");

const Gpu = core.Gpu;
const rendering = core.rendering;

const SceneImages = @This();
const mask_format = @import("SpritePass.zig").mask_format;
const normals_format = @import("SpritePass.zig").normals_format;

/// The images a 2D frame is drawn into before the post pass turns it into the output: linear colour,
/// depth and the unlit mask, owned by `Renderer2D` and handed to each pass by value for the frame it
/// draws.
///
/// **Handed per render, not held by pointer.** The passes used to keep a `*const SceneTarget` so a
/// resize would be invisible to them, which is what forced the renderer onto the heap. Taking the
/// images as an argument does the same job — the pass reads whatever the renderer has now — and the
/// pipelines, which are what must survive a resize, are built against the formats, which never
/// change.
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

/// What every pipeline drawing into the scene is built against. Fixed per renderer, so a resize
/// replaces the images and keeps every pipeline valid.
pub const Formats = struct {
    /// **Engine-chosen, not the output's.** Every pipeline that draws into a scene is built against
    /// this format, so inheriting the swapchain's would make each of them depend on whatever the
    /// driver happened to offer — `Swapchain.selectSurfaceFormat` even falls back to `formats[0]`.
    /// Pinning it here leaves only what draws onto the output coping with the output's format — the
    /// post pass and the screen layer — which is their job.
    ///
    /// **Linear 16-bit float**, not an 8-bit display format. A scene is *scene-referred*: blending
    /// belongs in linear space, values above 1.0 have to survive for exposure and bloom, and
    /// tonemapping needs something to tonemap *from*. An 8-bit surface format has already thrown all
    /// three away. The cost is 8 bytes per pixel instead of 4, which scales with resolution, not with
    /// scene complexity.
    color: Gpu.Format.Color = .r16g16b16a16_sfloat,
    /// `null` for a scene with no depth test. Depth by default, which the sprite pass's
    /// farthest-first sort with `.less_or_equal` is designed around.
    depth: ?Gpu.Format.Depth = .d32_sfloat,
};

/// Colour, the mask and the normals always `sampled`: a scene's images exist to be read by the passes
/// after it; without that they would just be the output.
pub fn create(gpu: Gpu.Context, size: math.Size2Du, formats: Formats) !SceneImages {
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
