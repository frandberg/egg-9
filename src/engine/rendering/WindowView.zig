const std = @import("std");
const math = @import("math");
const core = @import("core");

const Gpu = core.Gpu;
const WindowSystem = core.WindowSystem;
const Renderer2D = @import("Renderer2D.zig");

const WindowView = @This();

/// A window, its surface, and a `Renderer2D` presenting into it, created, resized and torn down
/// together.
///
/// **What is left once the renderer owns its own chain.** This used to hold the scene target and the
/// three passes too; `Renderer2D` took those, so a renderer can draw to an offscreen target with no
/// window at all (the golden test does). What stays here is what only a *window* has: the surface,
/// and a resize that must reach both the surface (`resizeSurface`, which only Wayland strictly needs
/// — see `src/core/CLAUDE.md`) and the scene. Getting either half wrong fails silently, which is the
/// rule that admits a helper.
///
/// **The owner calls `handleEvent`.** Forwarding events is the one thing this cannot do for itself,
/// since only the app sees them.
///
/// Draw through `renderer`: `view.renderer.draw(quad)`, `view.renderer.render(frame, camera)`. There
/// are no forwarding methods here, so each operation has one spelling.
allocator: std.mem.Allocator,
window_system: WindowSystem.Context,
presentation: core.Presentation,
gpu: Gpu.Context,

window: WindowSystem.WindowHandle,
surface: Gpu.SurfaceHandle,
renderer: *Renderer2D,

pub const Desc = struct {
    window: WindowSystem.WindowSpec,
    renderer: Renderer2D.Options = .{},
};

/// Create the window and the renderer that presents into it.
///
/// Takes the app's `Config` and context rather than the services separately, which is what lets an
/// app write one line; the config is needed only because `RuntimeContext` is generic over it.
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

    // From the framebuffer, not the spec: the spec is in screen coordinates, and on a high-DPI
    // display that is a fraction of the pixels the surface has — a half-resolution scene until the
    // first resize, which on macOS is never, since nothing reports a size that has not changed.
    const renderer = try Renderer2D.create(
        allocator,
        gpu,
        .{ .surface = surface },
        try window_system.framebufferSize(window),
        desc.renderer,
    );

    self.* = .{
        .allocator = allocator,
        .window_system = window_system,
        .presentation = presentation,
        .gpu = gpu,
        .window = window,
        .surface = surface,
        .renderer = renderer,
    };
    return self;
}

/// Tear down in reverse: the renderer before the surface it presents to, the surface before its
/// window.
pub fn destroy(self: *WindowView) void {
    self.renderer.destroy();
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
/// the size for itself; the renderer recreates its scene images and keeps their formats.
pub fn resize(self: *WindowView, size: math.Size2Du) !void {
    try self.gpu.resizeSurface(self.surface, size);
    try self.renderer.resize(size);
}

/// The window's surface as a render target, for passes that draw over the presented scene.
pub fn surfaceTarget(self: *const WindowView) core.rendering.RenderTarget {
    return .{ .surface = self.surface };
}
