const std = @import("std");
const engine = @import("engine");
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

const triangle_vertex_shader_asset_path = "sandbox/assets/shaders/triangle.vert";
const triangle_fragment_shader_asset_path = "sandbox/assets/shaders/triangle.frag";
const test_texture_asset_path = "sandbox/assets/textures/test_texture.png";

const Layer = @This();

const caps = engine.PlatformCapabilities{
    .graphics = true,
    .present = true,
    .window_system = true,
    .renderer = true,
};

const LayerId = engine.LayerId;
const PlatformContext = engine.PlatformContext(caps);
const CommandQueue = engine.CommandQueue(caps);
const AssetManager = engine.Asset.Manager(caps.assetConfig());

const Vertex = extern struct {
    position: [2]f32,
    color: [3]f32,
    uv: [2]f32,
};

const Uniforms = extern struct {
    tint: [4]f32,
    intensity: f32,
    _padding: [3]f32,
};

const ShaderConstants = extern struct {
    multiplier: [4]f32,
};

const quad_vertices = [_]Vertex{
    .{ .position = .{ -0.5, -0.5 }, .color = .{ 1.0, 0.0, 0.0 }, .uv = .{ 0.0, 1.0 } },
    .{ .position = .{ 0.5, -0.5 }, .color = .{ 0.0, 1.0, 0.0 }, .uv = .{ 1.0, 1.0 } },
    .{ .position = .{ 0.5, 0.5 }, .color = .{ 0.0, 0.0, 1.0 }, .uv = .{ 1.0, 0.0 } },
    .{ .position = .{ -0.5, 0.5 }, .color = .{ 1.0, 1.0, 1.0 }, .uv = .{ 0.0, 0.0 } },
};

const quad_indices = [_]u32{ 0, 1, 2, 2, 3, 0 };

allocator: std.mem.Allocator,
layer_id: LayerId,
platform_ctx: PlatformContext,
window_handle: WindowHandle,
surface_handle: SurfaceHandle,
vertex_buffer: BufferHandle,
index_buffer: BufferHandle,
uniform_buffer: BufferHandle,
storage_buffer: BufferHandle,
pipeline_layout: PipelineLayoutHandle,
pipeline: PipelineHandle,
sampler: SamplerHandle,
shader_data_layout: ShaderDataLayoutHandle,
shader_data_set: ShaderDataSetHandle,
asset_registry: engine.Asset.Registry,
asset_manager: AssetManager,

surface_size: math.Size2Du,

const log = std.log.scoped(.sandbox);

const window_spec = engine.WindowSystem.WindowSpec{
    .size = .{
        .width = 600,
        .height = 600,
    },
    .title = "sandbox",
};

pub fn onInit(self: *Layer, layer_id: LayerId, ctx: PlatformContext) !void {
    var platform_ctx = ctx;
    const window_handle = try platform_ctx.windowSystem().createWindow(window_spec);
    const surface_handle = try platform_ctx.present().createPresentSurfaceForWindow(window_handle);

    const surface_size = try platform_ctx.graphics().surfaceSize(surface_handle);

    const vertex_shader_bytes = try loadShaderBytes(ctx.io, ctx.allocator, "triangle.vert.spv");
    defer ctx.allocator.free(vertex_shader_bytes);

    const fragment_shader_bytes = try loadShaderBytes(ctx.io, ctx.allocator, "triangle.frag.spv");
    defer ctx.allocator.free(fragment_shader_bytes);

    const vertex_shader = std.mem.bytesAsSlice(u32, vertex_shader_bytes);
    const fragment_shader = std.mem.bytesAsSlice(u32, fragment_shader_bytes);

    const exe_dir = try std.process.executableDirPathAlloc(ctx.io, ctx.allocator);
    defer ctx.allocator.free(exe_dir);

    var asset_registry = engine.Asset.Registry.init(ctx.allocator);
    errdefer asset_registry.deinit();
    try loadAssetManifest(ctx.io, ctx.allocator, exe_dir, &asset_registry);

    var asset_manager = try AssetManager.initWithGraphics(ctx.allocator, ctx.io, asset_registry.view(), platform_ctx.graphics(), exe_dir);
    errdefer asset_manager.deinit();

    const triangle_vertex_shader_asset = try shaderAssetHandle(&asset_registry, triangle_vertex_shader_asset_path);
    const triangle_fragment_shader_asset = try shaderAssetHandle(&asset_registry, triangle_fragment_shader_asset_path);
    const test_texture_asset = try textureAssetHandle(&asset_registry, test_texture_asset_path);

    _ = try asset_manager.loadShader(triangle_vertex_shader_asset);
    _ = try asset_manager.loadShader(triangle_fragment_shader_asset);
    _ = asset_manager.loadTexture(test_texture_asset) catch |err| {
        log.err("failed to load texture asset: {}", .{err});
        return err;
    };
    const texture = try asset_manager.texture(test_texture_asset);
    log.info("loaded asset manifest and texture asset", .{});

    const vertex_attributes = [_]engine.Graphics.Pipeline.VertexAttribute{
        .{ .location = 0, .offset = @offsetOf(Vertex, "position"), .data_type = .float2 },
        .{ .location = 1, .offset = @offsetOf(Vertex, "color"), .data_type = .float3 },
        .{ .location = 2, .offset = @offsetOf(Vertex, "uv"), .data_type = .float2 },
    };
    const color_formats = [_]engine.Graphics.format.Color{.b8g8r8a8_srgb};
    const shader_data_bindings = [_]engine.Graphics.ShaderData.Binding{
        .{
            .index = 0,
            .kind = .texture_sampler,
            .visibility = .{ .fragment = true },
        },
        .{
            .index = 1,
            .kind = .uniform_buffer,
            .visibility = .{ .fragment = true },
        },
        .{
            .index = 2,
            .kind = .storage_buffer,
            .visibility = .{ .fragment = true },
        },
    };
    const shader_data_layout = try platform_ctx.graphics().createShaderDataLayout(.{
        .bindings = &shader_data_bindings,
    });
    const shader_constants = [_]engine.Graphics.ShaderConstants.Range{.{
        .offset = 0,
        .size = @sizeOf(ShaderConstants),
        .visibility = .{ .fragment = true },
    }};
    const pipeline_layout = try platform_ctx.graphics().createPipelineLayout(.{
        .shader_data_layouts = &.{shader_data_layout},
        .shader_constants = &shader_constants,
    });
    errdefer platform_ctx.graphics().destroyPipelineLayout(pipeline_layout);

    const pipeline = platform_ctx.graphics().createGraphicsPipeline(.{
        .layout = pipeline_layout,
        .vertex_shader = .{ .code = vertex_shader },
        .fragment_shader = .{ .code = fragment_shader },
        .vertex_layout = .{
            .stride = @sizeOf(Vertex),
            .attributes = &vertex_attributes,
        },
        .color_formats = &color_formats,
    }) catch unreachable;
    errdefer platform_ctx.graphics().destroyPipeline(pipeline);

    const sampler = try platform_ctx.graphics().createSampler(.{});

    const uniforms = Uniforms{
        .tint = .{ 1.0, 1.0, 1.0, 1.0 },
        .intensity = 1.0,
        ._padding = .{ 0.0, 0.0, 0.0 },
    };
    const uniform_bytes = std.mem.asBytes(&uniforms);
    const uniform_buffer = try platform_ctx.graphics().createDynamicBuffer(uniform_bytes.len, .uniform);
    const uniform_write = try platform_ctx.graphics().beginBufferWrite(uniform_buffer, 0, uniform_bytes.len);
    errdefer platform_ctx.graphics().cancelBufferWrite(uniform_write);
    @memcpy(uniform_write.bytes, uniform_bytes);
    try platform_ctx.graphics().endBufferWrite(uniform_write);

    const palette_colors = [_][4]f32{
        .{ 1.0, 1.0, 1.0, 1.0 },
        .{ 1.0, 1.0, 1.0, 1.0 },
        .{ 1.0, 1.0, 1.0, 1.0 },
    };
    const palette_bytes = std.mem.sliceAsBytes(palette_colors[0..]);
    const storage_buffer = try platform_ctx.graphics().createStaticBuffer(.storage, palette_bytes.len);
    const palette_write = try platform_ctx.graphics().beginBufferWrite(storage_buffer, 0, palette_bytes.len);
    errdefer platform_ctx.graphics().cancelBufferWrite(palette_write);
    @memcpy(palette_write.bytes, palette_bytes);
    try platform_ctx.graphics().endBufferWrite(palette_write);

    const shader_data_set = try platform_ctx.graphics().createShaderDataSet(shader_data_layout);
    const shader_data_writes = [_]engine.Graphics.ShaderData.Write{
        .{
            .binding = 0,
            .value = .{ .texture_sampler = .{ .texture = texture, .sampler = sampler } },
        },
        .{
            .binding = 1,
            .value = .{ .uniform_buffer = .{ .buffer = uniform_buffer, .size = uniform_bytes.len } },
        },
        .{
            .binding = 2,
            .value = .{ .storage_buffer = .{ .buffer = storage_buffer, .size = palette_bytes.len } },
        },
    };
    try platform_ctx.graphics().writeShaderData(shader_data_set, &shader_data_writes);

    const vertex_bytes = std.mem.sliceAsBytes(quad_vertices[0..]);
    const vertex_buffer = try platform_ctx.graphics().createStaticBuffer(
        .vertex,
        vertex_bytes.len,
    );
    const vertex_write = try platform_ctx.graphics().beginBufferWrite(vertex_buffer, 0, vertex_bytes.len);
    errdefer platform_ctx.graphics().cancelBufferWrite(vertex_write);
    @memcpy(vertex_write.bytes, vertex_bytes);
    try platform_ctx.graphics().endBufferWrite(vertex_write);

    const index_bytes = std.mem.sliceAsBytes(quad_indices[0..]);
    const index_buffer = try platform_ctx.graphics().createStaticBuffer(
        .index,
        index_bytes.len,
    );
    const index_write = try platform_ctx.graphics().beginBufferWrite(index_buffer, 0, index_bytes.len);
    errdefer platform_ctx.graphics().cancelBufferWrite(index_write);
    @memcpy(index_write.bytes, index_bytes);
    try platform_ctx.graphics().endBufferWrite(index_write);

    self.* = Layer{
        .allocator = ctx.allocator,
        .layer_id = layer_id,
        .platform_ctx = platform_ctx,
        .surface_handle = surface_handle,
        .surface_size = surface_size,
        .index_buffer = index_buffer,
        .vertex_buffer = vertex_buffer,
        .uniform_buffer = uniform_buffer,
        .storage_buffer = storage_buffer,
        .pipeline_layout = pipeline_layout,
        .pipeline = pipeline,
        .sampler = sampler,
        .shader_data_layout = shader_data_layout,
        .shader_data_set = shader_data_set,
        .asset_registry = asset_registry,
        .asset_manager = asset_manager,
        .window_handle = window_handle,
    };
}

pub fn onDeinit(self: *Layer) void {
    var platform_ctx = self.platform_ctx;
    platform_ctx.graphics().destroyPipeline(self.pipeline);
    platform_ctx.graphics().destroyPipelineLayout(self.pipeline_layout);
    platform_ctx.graphics().destroyShaderDataSet(self.shader_data_set);
    platform_ctx.graphics().destroyShaderDataLayout(self.shader_data_layout);
    platform_ctx.graphics().destroySampler(self.sampler);
    self.asset_manager.deinit();
    self.asset_registry.deinit();
    platform_ctx.graphics().destroyBuffer(self.storage_buffer);
    platform_ctx.graphics().destroyBuffer(self.uniform_buffer);
    platform_ctx.graphics().destroyBuffer(self.index_buffer);
    platform_ctx.graphics().destroyBuffer(self.vertex_buffer);
    platform_ctx.present().destroyPresentSurface(self.surface_handle);
    platform_ctx.windowSystem().destroyWindow(self.window_handle);
}

pub fn onAttach(_: *Layer) !void {}

pub fn onDetach(_: *Layer) void {}

pub fn onUpdate(_: *Layer, _: *CommandQueue, _: std.Io.Duration) !void {}

pub fn onEvent(_: *Layer, commands: *CommandQueue, event: Event) !bool {
    if (event == .window_quit) {
        commands.quit();
    }
    return true;
}

pub fn onRender(self: *Layer, renderer: Renderer) !void {
    const attachments = [_]Renderer.RenderPass.ColorAttachment{.{
        .target = .{ .surface = self.surface_handle },
        .clear_value = .{ .float = .{ 0.15, 0.25, 0.85, 1.0 } },
    }};

    renderer.beginRenderPass(.{
        .color_attachments = &attachments,
        .depth_stencil_attachment = null,
        .size = self.surface_size,
    }) catch unreachable;

    try renderer.bindPipeline(self.pipeline);
    const constants = ShaderConstants{ .multiplier = .{ 1.0, 1.0, 1.0, 1.0 } };
    try renderer.setShaderConstants(self.pipeline_layout, 0, std.mem.asBytes(&constants));
    try renderer.bindShaderData(self.pipeline_layout, 0, self.shader_data_set);
    try renderer.bindVertexBuffer(self.vertex_buffer, 0);
    try renderer.bindIndexBuffer(self.index_buffer, 0, .u32);
    try renderer.drawIndexed(quad_indices.len, 1, 0, 0, 0);
    renderer.endRenderPass();
}

fn loadShaderBytes(io: std.Io, allocator: std.mem.Allocator, file_name: []const u8) ![]align(@alignOf(u32)) u8 {
    const exe_dir = try std.process.executableDirPathAlloc(io, allocator);
    defer allocator.free(exe_dir);

    const shader_path = try std.fs.path.join(allocator, &.{ exe_dir, "shaders", file_name });
    defer allocator.free(shader_path);

    const bytes = try std.Io.Dir.cwd().readFileAllocOptions(
        io,
        shader_path,
        allocator,
        .limited(16 * 1024 * 1024),
        .of(u32),
        null,
    );
    errdefer allocator.free(bytes);

    if (bytes.len % @sizeOf(u32) != 0) return error.InvalidShaderCodeSize;
    return bytes;
}

fn loadAssetManifest(io: std.Io, allocator: std.mem.Allocator, exe_dir: []const u8, registry: *engine.Asset.Registry) !void {
    const manifest_path = try std.fs.path.join(allocator, &.{ exe_dir, "assets", "registry.txt" });
    defer allocator.free(manifest_path);

    try registry.loadManifest(io, manifest_path);
}

fn shaderAssetHandle(registry: *const engine.Asset.Registry, source_path: []const u8) !engine.Asset.ShaderHandle {
    const info = registry.getBySourcePath(source_path) orelse return error.AssetNotFound;
    return switch (info.handle) {
        .shader => |handle| handle,
        else => error.AssetKindMismatch,
    };
}

fn textureAssetHandle(registry: *const engine.Asset.Registry, source_path: []const u8) !engine.Asset.TextureHandle {
    const info = registry.getBySourcePath(source_path) orelse return error.AssetNotFound;
    return switch (info.handle) {
        .texture => |handle| handle,
        else => error.AssetKindMismatch,
    };
}
