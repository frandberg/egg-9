const std = @import("std");
const engine = @import("egg-9");
const math = engine.math;
const asset_names = @import("asset_names");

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

pub const config = engine.Application.Config{
    .window_system = .{ .glfw = .{} },
    .graphics = .{ .vulkan = .{ .enable_rendering = true, .enable_presentation = true } },
};

const RuntimeContext = engine.Application.RuntimeContext(config);

allocator: std.mem.Allocator,
runtime_ctx: RuntimeContext,
window_handle: WindowHandle,
surface_handle: SurfaceHandle,

camera: engine.camera.Orthographic,
batch_renderer: engine.BatchRenderer,
texture_handle: engine.Asset.TextureHandle,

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

    const surface_handle = try runtime_ctx.present().createSurfaceForWindow(window_handle);
    errdefer runtime_ctx.present().destroySurface(surface_handle);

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

    // The asset manager belongs to the runtime; the app only names what it wants. The name comes
    // from `asset_names`, generated from registry.json, so renaming or removing the asset breaks
    // the build instead of failing at run time. Loading happens on first use, so this one call
    // reads the manifest entry, decodes the PNG and uploads it.
    const texture_handle = asset_names.test_texture;
    try runtime_ctx.assets().loadTexture(texture_handle);
    errdefer runtime_ctx.assets().unload(.{ .texture = texture_handle });
    // Resolved once here because `BatchRenderer.Quad` holds a *resource* handle and quads are added
    // up front. Systems that want to stay unloadable hold the asset handle and resolve per use.
    const texture = runtime_ctx.assets().texture(texture_handle) orelse return error.AssetNotLoaded;

    var batch_renderer = try engine.BatchRenderer.init(ctx.allocator, ctx.graphics(), .{ .surface = surface_handle });
    errdefer batch_renderer.deinit();

    const quad_transform = math.Transform2D{
        .translation = math.Vec3f{ .x = 0, .y = 0, .z = 0 },
        .rotation = 0,
        .scale = math.Vec2f{ .x = 1.0, .y = 1.0 },
    };
    const quad = engine.BatchRenderer.Quad{
        .transform = quad_transform.mat4(),
        .texture = texture,
    };
    try batch_renderer.addQuad(quad);

    return Application{
        .allocator = ctx.allocator,
        .runtime_ctx = runtime_ctx,
        .surface_handle = surface_handle,
        .window_handle = window_handle,
        .camera = camera,
        .batch_renderer = batch_renderer,
        .texture_handle = texture_handle,
    };
}

pub fn onDeinit(self: *Application) void {
    var runtime_ctx = self.runtime_ctx;
    self.batch_renderer.deinit();
    runtime_ctx.assets().unload(.{ .texture = self.texture_handle });
    runtime_ctx.present().destroySurface(self.surface_handle);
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
