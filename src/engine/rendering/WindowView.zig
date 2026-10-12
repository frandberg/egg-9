const std = @import("std");
const math = @import("math");
const core = @import("core");

const Gpu = core.Gpu;
const WindowSystem = core.WindowSystem;
const Frame = core.rendering.Frame;
const BatchRenderer = @import("BatchRenderer.zig");
const FullscreenPass = @import("FullscreenPass.zig");
const SceneTarget = @import("SceneTarget.zig");
const Orthographic = @import("../camera/Orthographic.zig");

const WindowView = @This();

/// A window and the standard way of drawing a 2D scene into it: a surface, a `SceneTarget` with
/// depth, a `BatchRenderer` drawing into that, and a `FullscreenPass` copying it to the surface.
///
/// **A bundle of the existing pieces, not a replacement for them.** Every app that drew sprites to a
/// window built exactly this chain, in this order, with an errdefer per link, a reverse-order
/// teardown, and two calls on every resize — and had to box the `SceneTarget` because the renderer
/// holds a pointer to it. That is plumbing, and getting any link wrong (the order, a missed resize
/// call, the surface resize that only Wayland needs) fails silently. The pieces stay public and
/// usable alone: the golden test drives them headless with no window, and a game with a second
/// render pass, a post-process, or two renderers sharing one depth buffer builds its own chain.
///
/// **Heap-allocated, by `create`,** because `renderer` holds a `*const SceneTarget` into this struct
/// — returned by value it would dangle the moment it was copied into place, which is the trap the
/// sandbox documented by hand.
///
/// **The owner calls `handleEvent`.** A resize has to reach both the surface (`resizeSurface`, which
/// only Wayland strictly needs — see `src/core/CLAUDE.md`) and the scene target; forwarding events is
/// the one thing this cannot do for itself, since only the app sees them.
allocator: std.mem.Allocator,
window_system: WindowSystem.Context,
presentation: core.Presentation,
gpu: Gpu.Context,

window: WindowSystem.WindowHandle,
surface: Gpu.SurfaceHandle,
scene: SceneTarget,
renderer: BatchRenderer,
blit: FullscreenPass,

pub const Desc = struct {
    window: WindowSystem.WindowSpec,
    /// `null` for a scene with no depth test. The default is what the batch renderer's farthest-first
    /// sort with `.less_or_equal` is designed around.
    depth_format: ?Gpu.Format.Depth = .d32_sfloat,
    /// Linear fp16 by default, deliberately independent of the surface — see `SceneTarget.Desc`.
    color_format: Gpu.Format.Color = .r16g16b16a16_sfloat,
    renderer: BatchRenderer.Desc = .{},
};

/// Create the window and everything that draws into it.
///
/// Takes the app's `Config` and context rather than the four services separately, which is what
/// lets an app write one line; the config is needed only because `RuntimeContext` is generic over it.
pub fn create(comptime config: core.Config, ctx: *core.RuntimeContext(config), desc: Desc) !*WindowView {
    const allocator = ctx.allocator;
    const window_system = ctx.windowSystem();
    const presentation = ctx.present();
    const gpu = ctx.gpu();

    const self = try allocator.create(WindowView);
    errdefer allocator.destroy(self);

    const window = try window_system.createWindow(desc.window);
    errdefer window_system.destroyWindow(window);

    const surface = try presentation.createSurfaceForWindow(window);
    errdefer presentation.destroySurface(surface);

    self.* = .{
        .allocator = allocator,
        .window_system = window_system,
        .presentation = presentation,
        .gpu = gpu,
        .window = window,
        .surface = surface,
        .scene = undefined,
        .renderer = undefined,
        .blit = undefined,
    };

    // From the framebuffer, not the spec: the spec is in screen coordinates, and on a high-DPI
    // display that is a fraction of the pixels the surface has — a half-resolution scene until the
    // first resize, which on macOS is never, since nothing reports a size that has not changed.
    self.scene = try SceneTarget.init(gpu, .{
        .size = try window_system.framebufferSize(window),
        .color_format = desc.color_format,
        .depth_format = desc.depth_format,
    });
    errdefer self.scene.deinit();

    // Points into `self`, which is why `self` is on the heap.
    self.renderer = try BatchRenderer.init(allocator, gpu, &self.scene, desc.renderer);
    errdefer self.renderer.deinit();

    self.blit = try FullscreenPass.init(gpu, .{ .surface = surface });
    return self;
}

/// Tear down in reverse: the passes before the images they use, the surface before its window.
pub fn destroy(self: *WindowView) void {
    self.blit.deinit();
    self.renderer.deinit();
    self.scene.deinit();
    self.presentation.destroySurface(self.surface);
    self.window_system.destroyWindow(self.window);
    self.allocator.destroy(self);
}

/// Forward every window event here. Acts on this window's resizes and ignores everything else, so an
/// app with several views can hand each one every event.
pub fn handleEvent(self: *WindowView, event: WindowSystem.Event) !void {
    switch (event) {
        .window_resized => |resized| {
            if (!resized.window.eql(self.window)) return;
            try self.resize(resized.size);
        },
        else => {},
    }
}

/// Both halves of a resize. The surface needs telling because only Wayland's swapchain cannot learn
/// the size for itself; the scene target recreates its images and keeps its formats, so neither the
/// renderer drawing into it nor the pass sampling it needs re-pointing.
pub fn resize(self: *WindowView, size: math.Size2Du) !void {
    try self.gpu.resizeSurface(self.surface, size);
    try self.scene.resize(size);
}

/// Record a quad for this frame. See `BatchRenderer.draw`.
pub fn draw(self: *WindowView, quad: BatchRenderer.Quad) !void {
    try self.renderer.draw(quad);
}

/// Render this frame's quads through `camera` and copy the result to the window.
///
/// Anything an app records into `frame` *after* this lands on top of the scene — the runtime submits
/// command buffers in the order they were vended — which is where an overlay (a debug UI, an editor)
/// draws to `surfaceTarget()`.
pub fn present(self: *WindowView, frame: Frame, camera: Orthographic) !void {
    // Order matters: the blit samples what the scene pass just wrote.
    try self.renderer.render(frame, camera);
    try self.blit.render(frame, &self.scene);
}

/// The window's surface as a render target, for passes that draw over the presented scene.
pub fn surfaceTarget(self: *const WindowView) core.rendering.RenderTarget {
    return .{ .surface = self.surface };
}
