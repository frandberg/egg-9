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

const asset_cfg = engine.Asset.Config{
    .graphics = true,
};
const AssetManager = engine.Asset.Manager(asset_cfg);
const AssetRegistry = engine.Asset.Registry;

const RuntimeContext = engine.RuntimeContext(caps);

allocator: std.mem.Allocator,
runtime_ctx: RuntimeContext,
window_handle: WindowHandle,
surface_handle: SurfaceHandle,

camera: engine.camera.Orthographic,
batch_renderer: engine.BatchRenderer,
asset_registry: AssetRegistry,
asset_manager: AssetManager,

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

    const exe_dir = try std.process.executableDirPathAlloc(ctx.io, ctx.allocator);
    defer ctx.allocator.free(exe_dir);

    const manifest_path = try std.fs.path.join(ctx.allocator, &.{ exe_dir, "assets", "registry.txt" });
    defer ctx.allocator.free(manifest_path);

    var asset_registry = AssetRegistry.init(ctx.allocator);
    errdefer asset_registry.deinit();
    try asset_registry.loadManifest(ctx.io, manifest_path);

    var asset_manager = try AssetManager.initWithGraphics(ctx.allocator, ctx.io, &asset_registry, ctx.graphics(), exe_dir);
    errdefer asset_manager.deinit();

    const texture_asset_handle = try engine.Asset.TextureHandle.parse("29fd801b-f977-42b0-b58c-f0e0aa311dc7");
    try asset_manager.loadTexture(texture_asset_handle);
    errdefer asset_manager.unloadTexture(texture_asset_handle);
    const texture = try asset_manager.texture(texture_asset_handle);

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
        .asset_registry = asset_registry,
        .asset_manager = asset_manager,
    };
}

pub fn onDeinit(self: *Application) void {
    var runtime_ctx = self.runtime_ctx;
    self.batch_renderer.deinit();
    self.asset_manager.deinit();
    self.asset_registry.deinit();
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
