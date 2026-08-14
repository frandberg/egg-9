const std = @import("std");
const engine = @import("egg-9");
const math = @import("math");
const rt = @import("runtime");

const Event = engine.WindowSystem.Event;

const WindowHandle = engine.WindowSystem.WindowHandle;
const SurfaceHandle = engine.Graphics.SurfaceHandle;
const Renderer = engine.Renderer;
const BufferHandle = engine.Graphics.Buffer.Handle;
const PipelineLayoutHandle = engine.Graphics.PipelineLayout.Handle;
const PipelineHandle = engine.Graphics.Pipeline.Handle;
const SamplerHandle = engine.Graphics.Sampler.Handle;
const ShaderDataLayoutHandle = engine.Graphics.ShaderData.LayoutHandle;
const ShaderDataSetHandle = engine.Graphics.ShaderData.SetHandle;

const Application = @This();

const caps = engine.PlatformCapabilities{
    .graphics = true,
    .present = true,
    .window_system = true,
    .renderer = true,
};

const RuntimeContext = engine.RuntimeContext(caps);

allocator: std.mem.Allocator,
runtime_ctx: RuntimeContext,
window_handle: WindowHandle,
surface_handle: SurfaceHandle,

camera: engine.camera.Orthographic,
batch_renderer: engine.BatchRenderer,

const log = std.log.scoped(.sandbox);

const window_spec = engine.WindowSystem.WindowSpec{
    .size = .{
        .width = 600,
        .height = 600,
    },
    .title = "sandbox",
};

pub fn onInit(ctx: *RuntimeContext) !Application {
    var runtime_ctx = ctx.*;
    const window_handle = try runtime_ctx.windowSystem().createWindow(window_spec);
    errdefer runtime_ctx.windowSystem().destroyWindow(window_handle);

    const surface_handle = try runtime_ctx.present().createPresentSurfaceForWindow(window_handle);
    errdefer runtime_ctx.present().destroyPresentSurface(surface_handle);

    const camera = engine.camera.Orthographic.init(engine.camera.Orthographic.Desc{
        .height = 2.0,
        .near = 0.0,
        .far = 1.0,
        .transform = math.Transform.Transform2D{
            .translation = math.Vec3f{ .x = 0, .y = 0, .z = 0 },
            .rotation = 0,
            .scale = math.Vec2f{ .x = 1.0, .y = 1.0 },
        },
    });

    var batch_renderer = try engine.BatchRenderer.init(ctx.allocator, ctx.graphics(), .{ .surface = surface_handle });
    errdefer batch_renderer.deinit();

    const quad_transform = math.Transform.Transform2D{
        .translation = math.Vec3f{ .x = 0, .y = 0, .z = 0 },
        .rotation = 0,
        .scale = math.Vec2f{ .x = 1.0, .y = 1.0 },
    };
    try batch_renderer.addQuad(quad_transform.mat4());
    return Application{
        .allocator = ctx.allocator,
        .runtime_ctx = runtime_ctx,
        .surface_handle = surface_handle,
        .window_handle = window_handle,
        .camera = camera,
        .batch_renderer = batch_renderer,
    };
}

pub fn onDeinit(self: *Application) void {
    var runtime_ctx = self.runtime_ctx;
    self.batch_renderer.deinit();
    runtime_ctx.present().destroyPresentSurface(self.surface_handle);
    runtime_ctx.windowSystem().destroyWindow(self.window_handle);
}

pub fn onUpdate(_: *Application, _: std.Io.Duration) !void {}

pub fn onEvent(self: *Application, evt: Event) !bool {
    if (evt == .window_quit) {
        self.runtime_ctx.quit();
    }
    return true;
}

pub fn onRender(self: *Application, renderer: Renderer) !void {
    try self.batch_renderer.onRender(renderer, self.camera);
}
