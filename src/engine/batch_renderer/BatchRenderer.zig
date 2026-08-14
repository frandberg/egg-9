const std = @import("std");
const math = @import("math");
const core = @import("core");

const Graphics = core.Graphics;
const Renderer = core.Renderer;
const camera = @import("../camera/camera.zig");
const OrthographicCamera = camera.Orthographic;

const max_batch_textures = 16;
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

shader_data_set_pool: Graphics.ShaderData.SetPoolHandle,
sampler: Graphics.Sampler.Handle,

white_texture: Graphics.Texture.Handle,

quads: std.ArrayList(Quad) = .empty,

pub const Quad = struct {
    transform: math.Mat4f,
    texture: Graphics.Texture.Handle,
};

const Vertex = struct {
    position: math.Vec3f,
    texcoord: math.Vec2f,
    texture_index: u32,
};

const Batch = struct {
    start_index: usize,
    length: usize,
    bound_textures: [max_batch_textures]Graphics.Texture.Handle,
    bound_texture_count: u4 = 0,

    fn addTexture(self: *Batch, texture: Graphics.Texture.Handle) void {
        self.bound_textures[self.bound_texture_count] = texture;
        self.bound_texture_count += 1;
    }
    fn getTextureIndex(self: Batch, texture: Graphics.Texture.Handle) ?u32 {
        for (0..self.bound_texture_count) |i| {
            if (texture.eql(self.bound_textures[i])) return @intCast(i);
        }
        return null;
    }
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

    const shader_data_bindings = shaderDataBindings();
    const shader_data_layout = try graphics.createShaderDataLayout(.{
        .bindings = &shader_data_bindings,
    });
    errdefer graphics.destroyShaderDataLayout(shader_data_layout);

    const shader_constant_range = Graphics.ShaderConstants.Range{
        .offset = 0,
        .size = @sizeOf(math.Mat4f),
        .visibility = .{ .vertex = true },
    };
    const pipeline_layout = try graphics.createPipelineLayout(.{
        .shader_data_layouts = &.{shader_data_layout},
        .shader_constants = &.{shader_constant_range},
    });
    errdefer graphics.destroyPipelineLayout(pipeline_layout);

    const pipeline = try createPipeline(graphics, output_target, pipeline_layout);
    errdefer graphics.destroyPipeline(pipeline);

    const sampler = try graphics.createSampler(.{});
    errdefer graphics.destroySampler(sampler);

    const white_texture = try graphics.createTexture(.{
        .size = .{ .width = 1, .height = 1 },
        .format = .r8g8b8a8_unorm,
    });
    errdefer graphics.destroyTexture(white_texture);

    graphics.uploadTextureSlice(white_texture, .{
        .size = .{ .width = 1, .height = 1 },
        .bytes_per_row = 4,
    }, &.{ 1, 1, 1, 1 }) catch return error.TextureUploadFailed;

    const shader_data_set_pool = try graphics.createShaderDataSetPool(.{
        .capacity = .{
            .sets = 256,
            .samplers = 256,
            .textures = 256 * 16,
        },
        .usage = .transient,
    });
    errdefer graphics.destroyShaderDataSetPool(shader_data_set_pool);

    return BatchRenderer{
        .allocator = allocator,
        .graphics = graphics,
        .output_target = output_target,
        .vertex_buffer = vertex_buffer,
        .index_buffer = index_buffer,
        .shader_data_layout = shader_data_layout,
        .pipeline_layout = pipeline_layout,
        .pipeline = pipeline,
        .sampler = sampler,
        .white_texture = white_texture,
        .shader_data_set_pool = shader_data_set_pool,
        .quads = .empty,
    };
}

pub fn deinit(self: *BatchRenderer) void {
    self.quads.deinit(self.allocator);
    self.graphics.destroyShaderDataSetPool(self.shader_data_set_pool);
    self.graphics.destroySampler(self.sampler);
    self.graphics.destroyPipeline(self.pipeline);
    self.graphics.destroyPipelineLayout(self.pipeline_layout);
    self.graphics.destroyShaderDataLayout(self.shader_data_layout);
    self.graphics.destroyBuffer(self.index_buffer);
    self.graphics.destroyBuffer(self.vertex_buffer);
}

pub fn addQuad(self: *BatchRenderer, quad: Quad) !void {
    try self.quads.append(self.allocator, quad);
}

pub fn onRender(self: *BatchRenderer, renderer: Renderer, ortho_camera: OrthographicCamera) !void {
    self.beginRenderPass(renderer) catch return;
    defer renderer.endRenderPass();

    try renderer.bindPipeline(self.pipeline);
    try renderer.bindVertexBuffer(self.vertex_buffer, 0);
    try renderer.bindIndexBuffer(self.index_buffer, 0, .u16);

    const render_target_size = try self.output_target.getSize(self.graphics);
    const view_projection = ortho_camera.viewProjectionMatrix(render_target_size);
    try renderer.setShaderConstants(self.pipeline_layout, 0, std.mem.asBytes(&view_projection));

    var batch_start_index: usize = 0;

    while (batch_start_index < self.quads.items.len) {
        const batch = try self.createBatch(batch_start_index);

        try self.flushBatch(renderer, batch);
        batch_start_index += batch.length;
    }
}
fn createBatch(self: *BatchRenderer, start_index: usize) !Batch {
    const end_index = @min(start_index + max_batch_size, self.quads.items.len);
    const max_length = end_index - start_index;

    var batch = Batch{
        .start_index = start_index,
        .length = 0,
        .bound_textures = undefined,
        .bound_texture_count = 0,
    };

    const buffer_write = try self.graphics.beginBufferWrite(self.vertex_buffer, 0, max_length * 4 * @sizeOf(Vertex));
    errdefer self.graphics.cancelBufferWrite(buffer_write);

    for (self.quads.items, start_index..end_index) |quad, i| loop: {
        const texture_index: u32 = batch.getTextureIndex(quad.texture) orelse tex_index: {
            if (batch.bound_texture_count >= max_batch_textures) break :loop;
            batch.addTexture(quad.texture);
            break :tex_index batch.bound_texture_count - 1;
        };
        writeQuadVertices(buffer_write, start_index + i, quad.transform, texture_index);
        batch.length += 1;
    }

    try self.graphics.endBufferWrite(buffer_write);
    return batch;
}

fn flushBatch(self: *BatchRenderer, renderer: Renderer, batch: Batch) !void {
    const index_count: u32 = @intCast(batch.length * 6);
    const index_offset: u32 = @intCast(batch.start_index * 6 * @sizeOf(u16));

    const shader_data_set = self.uploadTextures(renderer, batch) catch return;
    try renderer.bindShaderData(self.pipeline_layout, 0, shader_data_set);

    try renderer.drawIndexed(
        index_count,
        1,
        index_offset,
        0,
        0,
    );
}

fn uploadTextures(self: *BatchRenderer, renderer: Renderer, batch: Batch) !Graphics.ShaderData.SetHandle {
    const shader_data_set = (try renderer.allocateTransientShaderDataSet(self.shader_data_set_pool, self.shader_data_layout)) orelse return error.ShaderDataSetPoolFull;

    var writes_buffer: [max_batch_textures + 1]Graphics.ShaderData.Write = undefined;
    var writes = std.ArrayList(Graphics.ShaderData.Write).initBuffer(&writes_buffer);

    writes.appendBounded(Graphics.ShaderData.Write{
        .binding = 0,
        .value = .{ .sampler = self.sampler },
        .array_element = 0,
    }) catch unreachable;

    for (0..batch.bound_texture_count) |i| {
        const texture = batch.bound_textures[i];
        const write = Graphics.ShaderData.Write{
            .binding = 1,
            .value = .{ .texture = texture },
            .array_element = @intCast(i),
        };
        writes.appendBounded(write) catch unreachable;
    }
    for (batch.bound_texture_count..max_batch_textures) |i| {
        const write = Graphics.ShaderData.Write{
            .binding = 1,
            .value = .{ .texture = self.white_texture },
            .array_element = @intCast(i),
        };
        writes.appendBounded(write) catch unreachable;
    }

    try self.graphics.writeShaderData(shader_data_set, writes.items);
    return shader_data_set;
}

fn writeQuadVertices(buffer_write: Graphics.Buffer.WriteDesc, start_index: usize, transform: math.Mat4f, texture_index: u32) void {
    const vertex_positions: [4]math.Vec3f = .{
        .{ .x = -0.5, .y = -0.5, .z = 0.0 },
        .{ .x = 0.5, .y = -0.5, .z = 0.0 },
        .{ .x = 0.5, .y = 0.5, .z = 0.0 },
        .{ .x = -0.5, .y = 0.5, .z = 0.0 },
    };

    const texcoords: [4]math.Vec2f = .{
        .{ .x = 0.0, .y = 0.0 },
        .{ .x = 1.0, .y = 0.0 },
        .{ .x = 1.0, .y = 1.0 },
        .{ .x = 0.0, .y = 1.0 },
    };

    inline for (0..4) |i| {
        const vertex_index = start_index + i;
        const offset = vertex_index * @sizeOf(Vertex);

        const vertex_position = math.Matrix.mulVecAffine(transform, vertex_positions[i]);
        const vertex = Vertex{ .position = vertex_position, .texcoord = texcoords[i], .texture_index = texture_index };

        @memcpy(buffer_write.bytes[offset .. offset + @sizeOf(Vertex)], std.mem.asBytes(&vertex));
    }
}

fn beginRenderPass(self: *BatchRenderer, renderer: Renderer) !void {
    const size = try self.output_target.getSize(self.graphics);
    const color_attachment = Renderer.RenderPass.ColorAttachment{
        .target = self.output_target,
        .clear_value = .{ .float = .{ 0.1, 0.1, 0.1, 1.0 } },
    };

    const desc = Renderer.RenderPass.Desc{
        .color_attachments = &.{color_attachment},
        .depth_stencil_attachment = null,
        .size = size,
    };
    try renderer.beginRenderPass(desc);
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

fn createPipeline(graphics: Graphics.Context, target: Renderer.RenderTarget, pipeline_layout: Graphics.PipelineLayout.Handle) !Graphics.Pipeline.Handle {
    const vertex_attributrs: [3]Graphics.Pipeline.VertexAttribute = .{
        .{ .location = 0, .data_type = .float3, .offset = 0 },
        .{ .location = 1, .data_type = .float2, .offset = @sizeOf(math.Vec3f) },
        .{ .location = 2, .data_type = .uint, .offset = @sizeOf(math.Vec3f) + @sizeOf(math.Vec2f) },
    };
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

    const format: Graphics.Format = try target.getFormat(graphics);

    const color_format = switch (format) {
        .color => |color| color,
        else => return error.UnsupportedRenderTargetFormat,
    };
    const desc = Graphics.Pipeline.GraphicsDesc{
        .layout = pipeline_layout,
        .color_formats = &.{color_format},
        .vertex_shader = vertext_shader,
        .fragment_shader = fragment_shader,
        .vertex_layout = .{
            .attributes = &vertex_attributrs,
            .stride = @sizeOf(Vertex),
        },
    };
    return graphics.createGraphicsPipeline(desc);
}

fn shaderDataBindings() [2]Graphics.ShaderData.Binding {
    var bindings: [2]Graphics.ShaderData.Binding = undefined;

    bindings[0] = Graphics.ShaderData.Binding{
        .index = 0,
        .kind = .sampler,
        .visibility = .{ .fragment = true },
        .count = 1,
    };

    bindings[1] = Graphics.ShaderData.Binding{
        .index = 1,
        .kind = .texture,
        .visibility = .{ .fragment = true },
        .count = max_batch_textures,
    };

    return bindings;
}
