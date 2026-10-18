const Gpu = @import("../gpu/gpu.zig");
const math = @import("math");

/// Where a render pass attachment points. A *reference*, not a resource — `OffscreenTarget` is the
/// resource, and a surface is just as much a target, which is why neither variant is named `target`.
pub const RenderTarget = union(enum) {
    /// A swapchain image, acquired at pass begin and returned to `present` at frame end.
    surface: Gpu.Surface.Handle,
    /// An engine-owned image: a depth buffer, or colour rendered for a later pass to sample.
    offscreen: Gpu.OffscreenTarget.Handle,

    pub fn getSize(self: RenderTarget, gpu: Gpu.Context) !math.Size2Du {
        return switch (self) {
            .surface => |surface| try gpu.surfaceSize(surface),
            .offscreen => |target| try gpu.offscreenTargetSize(target),
        };
    }

    pub fn getFormat(self: RenderTarget, gpu: Gpu.Context) !Gpu.Format {
        return switch (self) {
            .surface => |surface| Gpu.Format{ .color = try gpu.surfaceFormat(surface) },
            .offscreen => |target| try gpu.offscreenTargetFormat(target),
        };
    }
};
