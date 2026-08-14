const std = @import("std");
const math = @import("math");
const core = @import("core");

const Graphics = core.Graphics;
const Renderer = core.Renderer;
const camera = @import("../camera/camera.zig");
const OrthographicCamera = camera.Orthographic;

const max_batch_textures = 32;
const max_batch_size = 1024;

const BatchRenderer = @This();

allocator: std.mem.Allocator,
output_target: Renderer.RenderTarget,
graphics: Graphics.Context,

vertex_buffer: Graphics.Buffer.Handle,
index_buffer: Graphics.Buffer.Handle,

shader_data_layout: Graphics.ShaderData.LayoutHandle,
pipeline_layout: Graphics.PipelineLayout.Handle,
pipeline: Graphics.Pipeline.Handle,

quads: std.ArrayList(Quad) = .empty,

pub const Quad = struct {
    transform: math.Mat4f,
};

const Vertex = struct {
    position: math.Vec3f,
};

const Batch = struct {
    start_index: usize,
    length: usize,
    //texture indice come here later
};

pub fn init(allocator: std.mem.Allocator, graphics: Graphics.Context, output_target: Renderer.RenderTarget) !BatchRenderer {
    const vertex_buffer = try graphics.createDynamicBuffer(
        .vertex,
        max_batch_size * 4 * @sizeOf(Vertex),
    );
    errdefer graphics.destroyBuffer(vertex_buffer);

    const index_buffer = try graphics.createStaticBuffer(
        .index,
        max_batch_size * 6 * @sizeOf(u16),
    );
    errdefer graphics.destroyBuffer(index_buffer);

    try uplaodIndexData(graphics, index_buffer);

    const shader_data_layout = try graphics.createShaderDataLayout(.{
        .bindings = &.{},
    });
    errdefer graphics.destroyShaderDataLayout(shader_data_layout);

    const pipeline_layout = try graphics.createPipelineLayout(.{
        .shader_data_layouts = &.{shader_data_layout},
    });
    errdefer graphics.destroyPipelineLayout(pipeline_layout);

    var color_formats: [1]Graphics.Format.Color = undefined;
    const pipeline_desc = try pipelineDesc(graphics, output_target, pipeline_layout, &color_formats);
    const pipeline = try graphics.createGraphicsPipeline(pipeline_desc);
    errdefer graphics.destroyPipeline(pipeline);

    return BatchRenderer{
        .allocator = allocator,
        .graphics = graphics,
        .output_target = output_target,
        .vertex_buffer = vertex_buffer,
        .index_buffer = index_buffer,
        .shader_data_layout = shader_data_layout,
        .pipeline_layout = pipeline_layout,
        .pipeline = pipeline,
    };
}

pub fn deinit(self: *BatchRenderer) void {
    self.quads.deinit(self.allocator);
    self.graphics.destroyPipeline(self.pipeline);
    self.graphics.destroyPipelineLayout(self.pipeline_layout);
    self.graphics.destroyShaderDataLayout(self.shader_data_layout);
    self.graphics.destroyBuffer(self.index_buffer);
    self.graphics.destroyBuffer(self.vertex_buffer);
}

pub fn addQuad(self: *BatchRenderer, transform: math.Mat4f) !void {
    try self.quads.append(self.allocator, Quad{ .transform = transform });
}

pub fn onRender(self: *BatchRenderer, renderer: Renderer, ortho_camera: OrthographicCamera) !void {
    var color_attachments: [1]Renderer.RenderPass.ColorAttachment = undefined;
    const render_pass_desc = try self.renderPassDesc(&color_attachments);

    renderer.beginRenderPass(render_pass_desc) catch return;
    defer renderer.endRenderPass();

    try renderer.bindPipeline(self.pipeline);
    try renderer.bindVertexBuffer(self.vertex_buffer, 0);
    try renderer.bindIndexBuffer(self.index_buffer, 0, .u16);

    const render_target_size = try self.output_target.getSize(self.graphics);
    const view_projection = ortho_camera.viewProjectionMatrix(render_target_size);

    var batch_start_index: usize = 0;

    while (batch_start_index < self.quads.items.len) {
        const batch = try self.createBatch(batch_start_index, view_projection);

        try flushBatch(renderer, batch);
        batch_start_index += batch.length;
    }
}
fn createBatch(self: *BatchRenderer, start_index: usize, view_projection: math.Mat4f) !Batch {
    const end_index = @min(start_index + max_batch_size, self.quads.items.len);
    const length = end_index - start_index;

    const buffer_write = try self.graphics.beginBufferWrite(self.vertex_buffer, 0, length * 4 * @sizeOf(Vertex));
    errdefer self.graphics.cancelBufferWrite(buffer_write);

    for (self.quads.items, start_index..end_index) |quad, i| {
        const transform = math.Matrix.mulMat(quad.transform, view_projection);
        writeQuadVertices(buffer_write, start_index + i, transform);
    }

    try self.graphics.endBufferWrite(buffer_write);
    return .{
        .length = length,
        .start_index = start_index,
    };
}

fn flushBatch(renderer: Renderer, batch: Batch) !void {
    const index_count: u32 = @intCast(batch.length * 6);
    const index_offset: u32 = @intCast(batch.start_index * 6 * @sizeOf(u16));

    try renderer.drawIndexed(
        index_count,
        1,
        index_offset,
        0,
        0,
    );
}

fn writeQuadVertices(buffer_write: Graphics.Buffer.WriteDesc, start_index: usize, transform: math.Mat4f) void {
    const vertex_positions: [4]math.Vec3f = .{
        .{ .x = -0.5, .y = -0.5, .z = 0.0 },
        .{ .x = 0.5, .y = -0.5, .z = 0.0 },
        .{ .x = 0.5, .y = 0.5, .z = 0.0 },
        .{ .x = -0.5, .y = 0.5, .z = 0.0 },
    };

    inline for (0..4) |i| {
        const vertex_index = start_index + i;
        const offset = vertex_index * @sizeOf(Vertex);

        const vertex_position = math.Matrix.mulVecAffine(transform, vertex_positions[i]);
        const vertex = Vertex{ .position = vertex_position };

        @memcpy(buffer_write.bytes[offset .. offset + @sizeOf(Vertex)], std.mem.asBytes(&vertex));
    }
}

fn renderPassDesc(
    self: *BatchRenderer,
    color_attachments: *[1]Renderer.RenderPass.ColorAttachment,
) !Renderer.RenderPass.Desc {
    const size = try self.output_target.getSize(self.graphics);
    color_attachments[0] = Renderer.RenderPass.ColorAttachment{
        .target = self.output_target,
        .clear_value = .{ .float = .{ 0.0, 1.0, 0.0, 1.0 } },
    };

    return Renderer.RenderPass.Desc{
        .color_attachments = color_attachments,
        .depth_stencil_attachment = null,
        .size = size,
    };
}

fn uplaodIndexData(graphics: Graphics.Context, index_buffer: Graphics.Buffer.Handle) !void {
    var index_data: [max_batch_size * 6]u16 = undefined;

    for (0..max_batch_size) |i| {
        const base_index: usize = i * 6;
        const base_vertex: u16 = @intCast(i * 4);

        index_data[base_index + 0] = base_vertex + 0;
        index_data[base_index + 1] = base_vertex + 1;
        index_data[base_index + 2] = base_vertex + 2;
        index_data[base_index + 3] = base_vertex + 2;
        index_data[base_index + 4] = base_vertex + 3;
        index_data[base_index + 5] = base_vertex + 0;
    }

    try graphics.uploadBufferSlice(
        u16,
        index_buffer,
        0,
        &index_data,
    );
}

fn pipelineDesc(graphics: Graphics.Context, target: Renderer.RenderTarget, pipeline_layout: Graphics.PipelineLayout.Handle, color_formats: *[1]Graphics.Format.Color) !Graphics.Pipeline.GraphicsDesc {
    const vertex_shader_code: []const u32 = @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("batch_vert_shader")));
    const fragment_shader_code: []const u32 = @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("batch_frag_shader")));

    const vertext_shader = Graphics.Pipeline.ShaderCode{
        .code = vertex_shader_code,
        .entry_point = "main",
    };
    const fragment_shader = Graphics.Pipeline.ShaderCode{
        .code = fragment_shader_code,
        .entry_point = "main",
    };

    const format = try target.getFormat(graphics);
    color_formats[0] = switch (format) {
        .color => |color| color,
        else => return error.UnsupportedRenderTargetFormat,
    };

    return Graphics.Pipeline.GraphicsDesc{
        .layout = pipeline_layout,
        .color_formats = color_formats,
        .vertex_shader = vertext_shader,
        .fragment_shader = fragment_shader,
        .vertex_layout = .{
            .attributes = &.{
                .{ .location = 0, .data_type = .float2, .offset = 0 },
            },
            .stride = @sizeOf(Vertex),
        },
    };
}
