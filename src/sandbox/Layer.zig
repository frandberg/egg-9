const std = @import("std");
const engine = @import("engine");
const math = @import("math");
const rt = @import("runtime");

const Event = engine.WindowSystem.Event;

const WindowHandle = engine.WindowSystem.WindowHandle;
const SurfaceHandle = engine.Graphics.SurfaceHandle;
const Renderer = engine.Renderer;
const BufferHandle = engine.Graphics.Buffer.Handle;
const PipelineHandle = engine.Graphics.Pipeline.Handle;
const TextureHandle = engine.Graphics.Texture.Handle;
const SamplerHandle = engine.Graphics.Sampler.Handle;
const ShaderDataLayoutHandle = engine.Graphics.ShaderData.LayoutHandle;
const ShaderDataSetHandle = engine.Graphics.ShaderData.SetHandle;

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

const Vertex = extern struct {
    position: [2]f32,
    color: [3]f32,
};

const Uniforms = extern struct {
    tint: [4]f32,
    intensity: f32,
    _padding: [3]f32,
};

const ShaderConstants = extern struct {
    multiplier: [4]f32,
};

const triangle_vertices = [_]Vertex{
    .{ .position = .{ 0.0, -0.5 }, .color = .{ 1.0, 0.0, 0.0 } },
    .{ .position = .{ 0.5, 0.5 }, .color = .{ 0.0, 1.0, 0.0 } },
    .{ .position = .{ -0.5, 0.5 }, .color = .{ 0.0, 0.0, 1.0 } },
};

const triangle_indices = [_]u32{ 0, 1, 2 };

allocator: std.mem.Allocator,
layer_id: LayerId,
platform_ctx: PlatformContext,
window_handle: WindowHandle,
surface_handle: SurfaceHandle,
vertex_buffer: BufferHandle,
index_buffer: BufferHandle,
uniform_buffer: BufferHandle,
storage_buffer: BufferHandle,
pipeline: PipelineHandle,
texture: TextureHandle,
sampler: SamplerHandle,
shader_data_layout: ShaderDataLayoutHandle,
shader_data_set: ShaderDataSetHandle,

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

    const vertex_attributes = [_]engine.Graphics.Pipeline.VertexAttribute{
        .{ .location = 0, .offset = @offsetOf(Vertex, "position"), .format = .f32x2 },
        .{ .location = 1, .offset = @offsetOf(Vertex, "color"), .format = .f32x3 },
    };
    const color_formats = [_]engine.Graphics.Format.Color{.b8g8r8a8_srgb};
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
    const shader_data_layouts = [_]engine.Graphics.ShaderData.LayoutHandle{shader_data_layout};
    const shader_constants = [_]engine.Graphics.ShaderConstants.Range{.{
        .offset = 0,
        .size = @sizeOf(ShaderConstants),
        .visibility = .{ .fragment = true },
    }};

    const pipeline = platform_ctx.graphics().createGraphicsPipeline(.{
        .vertex_shader = .{ .code = vertex_shader },
        .fragment_shader = .{ .code = fragment_shader },
        .vertex_layout = .{
            .stride = @sizeOf(Vertex),
            .attributes = &vertex_attributes,
        },
        .color_formats = &color_formats,
        .shader_data_layouts = &shader_data_layouts,
        .shader_constants = &shader_constants,
    }) catch unreachable;

    const texture = try platform_ctx.graphics().createTexture(.{
        .size = .{ .width = 1, .height = 1 },
        .format = .r8g8b8a8_srgb,
    });

    const white_texel = [_]u8{ 255, 255, 255, 255 };
    var texture_reader = std.Io.Reader.fixed(white_texel[0..]);
    try platform_ctx.graphics().uploadTexture(texture, .{
        .size = .{ .width = 1, .height = 1 },
    }, &texture_reader);

    const sampler = try platform_ctx.graphics().createSampler(.{});

    const uniforms = Uniforms{
        .tint = .{ 1.0, 1.0, 1.0, 1.0 },
        .intensity = 1.0,
        ._padding = .{ 0.0, 0.0, 0.0 },
    };
    const uniform_bytes = std.mem.asBytes(&uniforms);
    var uniform_reader = std.Io.Reader.fixed(uniform_bytes);
    const uniform_buffer = try platform_ctx.graphics().createDynamicBuffer(uniform_bytes.len, .uniform);
    try platform_ctx.graphics().uploadBuffer(uniform_buffer, 0, uniform_bytes.len, &uniform_reader);

    const palette_colors = [_][4]f32{
        .{ 1.0, 1.0, 1.0, 1.0 },
        .{ 1.0, 1.0, 1.0, 1.0 },
        .{ 1.0, 1.0, 1.0, 1.0 },
    };
    const palette_bytes = std.mem.sliceAsBytes(palette_colors[0..]);
    var palette_reader = std.Io.Reader.fixed(palette_bytes);
    const storage_buffer = try platform_ctx.graphics().createStaticBuffer(.storage, palette_bytes.len);
    try platform_ctx.graphics().uploadBuffer(storage_buffer, 0, palette_bytes.len, &palette_reader);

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

    const vertex_bytes = std.mem.sliceAsBytes(triangle_vertices[0..]);
    var vertex_reader = std.Io.Reader.fixed(vertex_bytes);
    const vertex_buffer = try platform_ctx.graphics().createStaticBuffer(
        .vertex,
        vertex_bytes.len,
    );
    try platform_ctx.graphics().uploadBuffer(vertex_buffer, 0, vertex_bytes.len, &vertex_reader);

    const index_bytes = std.mem.sliceAsBytes(triangle_indices[0..]);
    var index_reader = std.Io.Reader.fixed(index_bytes);
    const index_buffer = try platform_ctx.graphics().createStaticBuffer(
        .index,
        index_bytes.len,
    );
    try platform_ctx.graphics().uploadBuffer(index_buffer, 0, index_bytes.len, &index_reader);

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
        .pipeline = pipeline,
        .texture = texture,
        .sampler = sampler,
        .shader_data_layout = shader_data_layout,
        .shader_data_set = shader_data_set,
        .window_handle = window_handle,
    };
}

pub fn onDeinit(self: *Layer) void {
    var platform_ctx = self.platform_ctx;
    platform_ctx.graphics().destroyPipeline(self.pipeline);
    platform_ctx.graphics().destroyShaderDataSet(self.shader_data_set);
    platform_ctx.graphics().destroyShaderDataLayout(self.shader_data_layout);
    platform_ctx.graphics().destroySampler(self.sampler);
    platform_ctx.graphics().destroyTexture(self.texture);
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
    try renderer.setShaderConstants(0, std.mem.asBytes(&constants));
    try renderer.bindShaderData(0, self.shader_data_set);
    try renderer.bindVertexBuffer(self.vertex_buffer, 0);
    try renderer.bindIndexBuffer(self.index_buffer, 0, .u32);
    try renderer.drawIndexed(triangle_indices.len, 1, 0, 0, 0);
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
