const std = @import("std");
const engine = @import("engine");
const math = @import("math");

const Event = engine.WindowSystem.Event;

const WindowHandle = engine.WindowSystem.WindowHandle;
const SurfaceHandle = engine.Graphics.SurfaceHandle;
const Renderer = engine.Renderer;
const BufferHandle = engine.Graphics.Buffer.Handle;
const PipelineHandle = engine.Graphics.Pipeline.Handle;

const Layer = @This();

pub const info = engine.LayerInfo{
    .size = @sizeOf(Layer),
    .alignment = .fromByteUnits(@alignOf(Layer)),
    .callbacks = .{
        .on_init = &onInitThunk,
        .on_deinit = &onDeinitThunk,
        .on_attach = &onAttachThunk,
        .on_detach = &onDetachThunk,
        .on_update = &onUpdateThunk,
        .on_render = &onRenderThunk,
        .on_event = &onEventThunk,
    },
};

const Vertex = extern struct {
    position: [2]f32,
    color: [3]f32,
};

const triangle_vertices = [_]Vertex{
    .{ .position = .{ 0.0, -0.5 }, .color = .{ 1.0, 0.0, 0.0 } },
    .{ .position = .{ 0.5, 0.5 }, .color = .{ 0.0, 1.0, 0.0 } },
    .{ .position = .{ -0.5, 0.5 }, .color = .{ 0.0, 0.0, 1.0 } },
};

const triangle_indices = [_]u32{ 0, 1, 2 };

allocator: std.mem.Allocator,
layer_id: engine.LayerId,
platform_ctx: engine.PlatformContext,
window_handle: WindowHandle,
surface_handle: SurfaceHandle,
vertex_buffer: BufferHandle,
index_buffer: BufferHandle,
pipeline: PipelineHandle,

surface_size: math.Size2Du,

const log = std.log.scoped(.sandbox);

const window_spec = engine.WindowSystem.WindowSpec{
    .size = .{
        .width = 600,
        .height = 600,
    },
    .title = "sandbox",
};

pub fn onInit(self: *Layer, layer_id: engine.LayerId, ctx: *engine.LayerInitContext) !void {
    const platform_ctx = ctx.platform;
    const window_handle = try platform_ctx.ws.createWindow(window_spec);
    const surface_handle = try platform_ctx.createWindowSurface(window_handle);

    const surface_size = try platform_ctx.gfx.surfaceSize(surface_handle);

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

    const pipeline = platform_ctx.gfx.createGraphicsPipeline(.{
        .vertex_shader = .{ .code = vertex_shader },
        .fragment_shader = .{ .code = fragment_shader },
        .vertex_layout = .{
            .stride = @sizeOf(Vertex),
            .attributes = &vertex_attributes,
        },
        .color_formats = &color_formats,
    }) catch unreachable;

    const vertex_bytes = std.mem.sliceAsBytes(triangle_vertices[0..]);
    var vertex_reader = std.Io.Reader.fixed(vertex_bytes);
    const vertex_buffer = try platform_ctx.gfx.createStaticBuffer(
        .vertex,
        vertex_bytes.len,
    );
    try platform_ctx.gfx.uploadBuffer(vertex_buffer, 0, vertex_bytes.len, &vertex_reader);

    const index_bytes = std.mem.sliceAsBytes(triangle_indices[0..]);
    var index_reader = std.Io.Reader.fixed(index_bytes);
    const index_buffer = try platform_ctx.gfx.createStaticBuffer(
        .index,
        index_bytes.len,
    );
    try platform_ctx.gfx.uploadBuffer(index_buffer, 0, index_bytes.len, &index_reader);

    self.* = Layer{
        .allocator = ctx.allocator,
        .layer_id = layer_id,
        .platform_ctx = platform_ctx,
        .surface_handle = surface_handle,
        .surface_size = surface_size,
        .index_buffer = index_buffer,
        .vertex_buffer = vertex_buffer,
        .pipeline = pipeline,
        .window_handle = window_handle,
    };

    ctx.cmd_buffer.attachLayer(layer_id);
}

pub fn onDeinit(self: *Layer, _: *engine.Application.CommandBuffer) void {
    self.platform_ctx.gfx.destroyPipeline(self.pipeline);
    self.platform_ctx.gfx.destroyBuffer(self.index_buffer);
    self.platform_ctx.gfx.destroyBuffer(self.vertex_buffer);
    self.platform_ctx.gfx.destroySurface(self.surface_handle);
    self.platform_ctx.ws.destroyWindow(self.window_handle);
}

pub fn onAttach(_: *Layer, _: *engine.Application.CommandBuffer) !void {}

pub fn onDetach(_: *Layer, _: *engine.Application.CommandBuffer) void {}

pub fn onUpdate(_: *Layer, _: *engine.Application.CommandBuffer, _: std.Io.Duration) !void {}

pub fn onEvent(_: *Layer, cmd_buffer: *engine.Application.CommandBuffer, event: Event) !bool {
    if (event == .window_quit) {
        cmd_buffer.quit();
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
    try renderer.bindVertexBuffer(self.vertex_buffer, 0);
    try renderer.bindIndexBuffer(self.index_buffer, 0, .u32);
    try renderer.drawIndexed(triangle_indices.len, 1, 0, 0, 0);
    renderer.endRenderPass();
}

fn onInitThunk(state: *anyopaque, id: engine.LayerId, ctx: *engine.LayerInitContext) !void {
    const self: *Layer = @ptrCast(@alignCast(state));
    try self.onInit(id, ctx);
}

fn onDeinitThunk(state: *anyopaque, cmd_buffer: *engine.Application.CommandBuffer) void {
    const self: *Layer = @ptrCast(@alignCast(state));
    self.onDeinit(cmd_buffer);
}

fn onAttachThunk(state: *anyopaque, cmd_buffer: *engine.Application.CommandBuffer) !void {
    const self: *Layer = @ptrCast(@alignCast(state));
    try self.onAttach(cmd_buffer);
}

fn onDetachThunk(state: *anyopaque, cmd_buffer: *engine.Application.CommandBuffer) void {
    const self: *Layer = @ptrCast(@alignCast(state));
    self.onDetach(cmd_buffer);
}

fn onUpdateThunk(state: *anyopaque, cmd_buffer: *engine.Application.CommandBuffer, time_step: std.Io.Duration) !void {
    const self: *Layer = @ptrCast(@alignCast(state));
    try self.onUpdate(cmd_buffer, time_step);
}

fn onRenderThunk(state: *anyopaque, renderer: Renderer) !void {
    const self: *Layer = @ptrCast(@alignCast(state));
    try self.onRender(renderer);
}

fn onEventThunk(state: *anyopaque, cmd_buffer: *engine.Application.CommandBuffer, event: Event) !bool {
    const self: *Layer = @ptrCast(@alignCast(state));
    return try self.onEvent(cmd_buffer, event);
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
