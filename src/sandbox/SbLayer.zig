const std = @import("std");
const engine = @import("engine");
const shutdown = @import("shutdown.zig");

const Layer = engine.Layer;
const Event = engine.WindowSystem.Event;

const WindowHandle = engine.WindowSystem.WindowHandle;
const SurfaceHandle = engine.Graphics.SurfaceHandle;
const Renderer = engine.Renderer;
const AppContext = engine.Application.Context;
const BufferHandle = engine.Graphics.Buffer.Handle;
const PipelineHandle = engine.Graphics.Pipeline.Handle;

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
io: std.Io,
window_handle: WindowHandle,
surface_handle: SurfaceHandle,
vertex_buffer: BufferHandle,
index_buffer: BufferHandle,
pipeline: PipelineHandle,

const SbLayer = @This();

const log = std.log.scoped(.sandbox);

const window_spec = engine.WindowSystem.WindowSpec{
    .size = .{
        .width = 600,
        .height = 600,
    },
    .title = "sandbox",
};

pub fn onAttach(self: *SbLayer, app_ctx: *AppContext) void {
    self.window_handle = app_ctx.ws.createWindow(window_spec) catch unreachable;
    self.surface_handle = app_ctx.ws.windowSurface(self.window_handle).?;

    const vertex_shader_bytes = self.loadShaderBytes("triangle.vert.spv") catch unreachable;
    defer self.allocator.free(vertex_shader_bytes);

    const fragment_shader_bytes = self.loadShaderBytes("triangle.frag.spv") catch unreachable;
    defer self.allocator.free(fragment_shader_bytes);

    const vertex_shader = std.mem.bytesAsSlice(u32, vertex_shader_bytes);
    const fragment_shader = std.mem.bytesAsSlice(u32, fragment_shader_bytes);

    const vertex_attributes = [_]engine.Graphics.Pipeline.VertexAttribute{
        .{ .location = 0, .offset = @offsetOf(Vertex, "position"), .format = .f32x2 },
        .{ .location = 1, .offset = @offsetOf(Vertex, "color"), .format = .f32x3 },
    };
    const color_formats = [_]engine.Graphics.Format.Color{.b8g8r8a8_srgb};

    self.pipeline = app_ctx.gfx.createGraphicsPipeline(.{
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
    self.vertex_buffer = app_ctx.gfx.createStaticBuffer(.vertex, vertex_bytes.len, &vertex_reader) catch unreachable;

    const index_bytes = std.mem.sliceAsBytes(triangle_indices[0..]);
    var index_reader = std.Io.Reader.fixed(index_bytes);
    self.index_buffer = app_ctx.gfx.createStaticBuffer(.index, index_bytes.len, &index_reader) catch unreachable;
}

pub fn onDetach(self: *SbLayer, app_ctx: *AppContext) void {
    app_ctx.gfx.destroyPipeline(self.pipeline);
    app_ctx.gfx.destroyBuffer(self.index_buffer);
    app_ctx.gfx.destroyBuffer(self.vertex_buffer);
    app_ctx.ws.destroyWindow(self.window_handle);
}

pub fn onEvent(_: *SbLayer, app_ctx: *AppContext, event: Event) bool {
    if (event == .window_quit) {
        app_ctx.quit();
    }
    return true;
}

pub fn onUpdate(_: *SbLayer, app_ctx: *AppContext, _: f32) void {
    if (shutdown.consumeShutdownRequest()) {
        app_ctx.quit();
    }
}

pub fn onRender(self: *SbLayer, renderer: *Renderer) void {
    const size = renderer.graphics().surfaceSize(self.surface_handle) catch unreachable;

    const attachments = [_]Renderer.RenderPassAttachment{.{
        .target = .{ .surface = self.surface_handle },
        .usage = .color,
        .clear_value = .{ .color = .{ 0.15, 0.25, 0.85, 1.0 } },
    }};

    const maybe_pass = renderer.beginRenderPass(.{
        .attachments = &attachments,
        .size = size,
    }) catch unreachable;

    if (maybe_pass) |pass| {
        pass.bindPipeline(self.pipeline);
        pass.bindVertexBuffer(self.vertex_buffer, 0);
        pass.bindIndexBuffer(self.index_buffer, 0, .u32);
        pass.drawIndexed(triangle_indices.len, 1, 0, 0, 0);
        pass.end();
    }
}

fn loadShaderBytes(self: *SbLayer, file_name: []const u8) ![]align(@alignOf(u32)) u8 {
    const exe_dir = try std.process.executableDirPathAlloc(self.io, self.allocator);
    defer self.allocator.free(exe_dir);

    const shader_path = try std.fs.path.join(self.allocator, &.{ exe_dir, "shaders", file_name });
    defer self.allocator.free(shader_path);

    const bytes = try std.Io.Dir.cwd().readFileAllocOptions(
        self.io,
        shader_path,
        self.allocator,
        .limited(16 * 1024 * 1024),
        .of(u32),
        null,
    );
    errdefer self.allocator.free(bytes);

    if (bytes.len % @sizeOf(u32) != 0) return error.InvalidShaderCodeSize;
    return bytes;
}
