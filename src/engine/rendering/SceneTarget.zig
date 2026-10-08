const math = @import("math");
const core = @import("core");

const Graphics = core.Graphics;
const rendering = core.rendering;

const SceneTarget = @This();

/// The colour and depth images a scene is rendered into, owned together.
///
/// Format, size and recreation always travel together — a target cannot be resized without knowing
/// its format, and a pipeline built against it stays valid only while that format holds. Splitting
/// them across the app and a renderer is what forced the caller to re-point a renderer's handles by
/// hand after every resize.
///
/// This owns the images; it does **not** own the renderers that draw into them. That split is the
/// point: several renderers (sprites, text, debug lines) share one scene and one depth buffer, and a
/// pass that reads the result — see `FullscreenPass` — samples the same colour image. A renderer
/// that owned its own intermediate could do none of that, and there would be nowhere to put a
/// post-processing pass between the scene and the screen.
///
/// The surface is deliberately not a variant here. A swapchain image resizes itself and is owned by
/// the presentation path, so it has nothing for this type to manage.
graphics: Graphics.Context,
desc: Desc,
color: Graphics.OffscreenTarget.Handle,
depth: ?Graphics.OffscreenTarget.Handle,

pub const Desc = struct {
    size: math.Size2Du,
    /// **Engine-chosen, not the surface's.** Every pipeline that draws into a scene is built against
    /// this format, so inheriting the swapchain's would make each of them depend on whatever the
    /// driver happened to offer — `Swapchain.selectSurfaceFormat` even falls back to `formats[0]`
    /// when neither preferred format exists. Pinning it here leaves exactly one pipeline,
    /// `FullscreenPass`, having to cope with the device's choice, which is that pass's job.
    ///
    /// The default is **linear 16-bit float**, not an 8-bit display format. A scene is
    /// *scene-referred*: blending belongs in linear space, values above 1.0 have to survive for
    /// exposure and bloom to be possible later, and tonemapping needs somewhere to tonemap *from*.
    /// An 8-bit surface format has already thrown all three away. The cost is 8 bytes per pixel
    /// instead of 4, which scales with resolution rather than with scene complexity.
    color_format: Graphics.Format.Color = .r16g16b16a16_sfloat,
    /// `null` for a scene that does not depth test.
    depth_format: ?Graphics.Format.Depth = null,
};

pub fn init(graphics: Graphics.Context, desc: Desc) !SceneTarget {
    // Always `sampled`: a scene target exists to be read by a later pass. A target nothing samples
    // would just be the surface.
    const color = try graphics.createOffscreenTarget(.{
        .size = desc.size,
        .format = .{ .color = desc.color_format },
        .sampled = true,
    });
    errdefer graphics.destroyOffscreenTarget(color);

    const depth = if (desc.depth_format) |format| try graphics.createOffscreenTarget(.{
        .size = desc.size,
        .format = .{ .depth = format },
    }) else null;

    return .{
        .graphics = graphics,
        .desc = desc,
        .color = color,
        .depth = depth,
    };
}

pub fn deinit(self: *SceneTarget) void {
    if (self.depth) |depth| self.graphics.destroyOffscreenTarget(depth);
    self.graphics.destroyOffscreenTarget(self.color);
}

/// Recreate both images at a new size, keeping their formats.
///
/// An offscreen target is fixed-size by design, so this destroys and recreates rather than growing.
/// Formats come from the stored `Desc` rather than being passed in, which is what lets a renderer
/// hold a `*const SceneTarget` across a resize: the handles change, but a pipeline built against
/// these formats stays valid.
///
/// A zero extent is ignored — minimising a window reports one, and an image cannot have it.
pub fn resize(self: *SceneTarget, new_size: math.Size2Du) !void {
    if (new_size.width == 0 or new_size.height == 0) return;
    if (new_size.width == self.desc.size.width and new_size.height == self.desc.size.height) return;

    var next = self.desc;
    next.size = new_size;

    // Build the replacements before destroying anything, so a failure leaves the old pair intact
    // and the frame can still render.
    // No `errdefer` for this: the two statements below cannot fail, so there is no path on which
    // the replacement would need unwinding.
    const replacement = try SceneTarget.init(self.graphics, next);

    self.deinit();
    self.* = replacement;
}

/// This target's colour image as a render pass attachment reference.
pub fn colorTarget(self: SceneTarget) rendering.RenderTarget {
    return .{ .offscreen = self.color };
}

/// This target's depth image as a render pass attachment, or `null` for a scene without depth.
pub fn depthTarget(self: SceneTarget) ?rendering.RenderTarget {
    return .{ .offscreen = self.depth orelse return null };
}

pub fn size(self: SceneTarget) math.Size2Du {
    return self.desc.size;
}
