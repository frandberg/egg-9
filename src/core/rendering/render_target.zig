const Gpu = @import("../gpu/gpu.zig");
const math = @import("math");

/// Where a render pass attachment points: a reference to a surface's image or an offscreen target, not
/// a resource of its own.
pub const RenderTarget = union(enum) {
    /// A swapchain image, acquired at pass begin and returned to `present` at frame end.
    surface: Gpu.Surface.Handle,
    /// An engine-owned image: a depth buffer, or color rendered for a later pass to sample.
    offscreen: Gpu.OffscreenTarget.Handle,

    pub fn findSize(self: RenderTarget, gpu: Gpu.Context) Gpu.Context.Error!math.Size2Du {
        return switch (self) {
            .surface => |surface| try gpu.surfaceSize(surface),
            .offscreen => |target| try gpu.offscreenTargetSize(target),
        };
    }

    pub fn findFormat(self: RenderTarget, gpu: Gpu.Context) Gpu.Context.Error!Gpu.Format {
        return switch (self) {
            .surface => |surface| Gpu.Format{ .color = try gpu.surfaceFormat(surface) },
            .offscreen => |target| try gpu.offscreenTargetFormat(target),
        };
    }
};
