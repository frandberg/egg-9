const Gfx = @import("../graphics/Graphics.zig");
const math = @import("math");

/// Where a render pass attachment points. A *reference*, not a resource — `OffscreenTarget` is the
/// resource, and a surface is just as much a target, which is why neither variant is named `target`.
pub const RenderTarget = union(enum) {
    /// A swapchain image, acquired at pass begin and returned to `present` at frame end.
    surface: Gfx.SurfaceHandle,
    /// An engine-owned image: a depth buffer, or colour rendered for a later pass to sample.
    offscreen: Gfx.OffscreenTarget.Handle,

    pub fn getSize(self: RenderTarget, graphics: Gfx.Context) !math.Size2Du {
        return switch (self) {
            .surface => |surface| try graphics.surfaceSize(surface),
            .offscreen => |target| try graphics.offscreenTargetSize(target),
        };
    }

    pub fn getFormat(self: RenderTarget, graphics: Gfx.Context) !Gfx.Format {
        return switch (self) {
            .surface => |surface| Gfx.Format{ .color = try graphics.surfaceFormat(surface) },
            .offscreen => |target| try graphics.offscreenTargetFormat(target),
        };
    }
};
