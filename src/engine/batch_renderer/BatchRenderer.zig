const std = @import("std");
const math = @import("math");
const core = @import("core");

const Graphics = core.Graphics;
const rendering = core.rendering;
const Frame = rendering.Frame;
const CommandBuffer = rendering.CommandBuffer;
const camera = @import("../camera/camera.zig");
const OrthographicCamera = camera.Orthographic;
const SceneTarget = @import("../scene_target/SceneTarget.zig");

const max_batch_textures = 16;
const max_batch_size = 1024;

const BatchRenderer = @This();

allocator: std.mem.Allocator,
/// Where this renderer draws. Borrowed, never owned — several renderers share one scene and one
/// depth buffer, and a pass that reads the result samples the same colour image. Held by pointer so
/// a resize is invisible here: `SceneTarget` swaps its handles in place and keeps its formats, which
/// is what keeps `pipeline` valid across one.
target: *const SceneTarget,
graphics: Graphics.Context,

vertex_buffer: Graphics.Buffer.Handle,
index_buffer: Graphics.Buffer.Handle,

shader_data_layout: Graphics.ShaderData.LayoutHandle,
pipeline_layout: Graphics.PipelineLayout.Handle,
pipeline: Graphics.Pipeline.Handle,

shader_data_set_pool: Graphics.ShaderData.SetPoolHandle,
command_pool: Graphics.CommandPool.Handle,
sampler: Graphics.Sampler.Handle,

white_texture: Graphics.Texture.Handle,

quads: std.ArrayList(Quad) = .empty,

pub const Quad = struct {
    transform: math.Mat4f,
    /// A texture, or an offscreen target rendered by an earlier pass.
    texture: Graphics.ShaderData.TextureSource,
    /// Which part of the texture to draw, in 0..1 texture space with the origin at its top-left.
    /// `null` draws all of it.
    ///
    /// Normalised rather than pixels because `texture` may name an offscreen target, whose size this
    /// renderer would have to query per quad. Whatever knows the pixel dimensions — an atlas — can
    /// convert once.
    source: ?math.Rectf = null,
    /// The source rect holds this sprite turned 90° **clockwise**, as atlas packers do to fit
    /// sprites together more tightly. Set it and the texcoords are turned back; `source` must then
    /// be the rect the pixels actually occupy, which is the sprite's rect transposed.
    ///
    /// `core.Atlas.Sprite` reports both, so an atlas sprite passes them straight through.
    source_rotated: bool = false,
    /// Multiplied with the sampled texel. White leaves the texture as it is; alpha scales the whole
    /// sprite's opacity.
    tint: math.Vec4f = .{ .x = 1, .y = 1, .z = 1, .w = 1 },
};

const Vertex = struct {
    position: math.Vec3f,
    texcoord: math.Vec2f,
    texture_index: u32,
    color: math.Vec4f,
};

const Batch = struct {
    start_index: usize,
    length: usize,
    bound_textures: [max_batch_textures]Graphics.ShaderData.TextureSource,
    bound_texture_count: u32 = 0,

    fn addTexture(self: *Batch, texture: Graphics.ShaderData.TextureSource) void {
        self.bound_textures[self.bound_texture_count] = texture;
        self.bound_texture_count += 1;
    }
    fn getTextureIndex(self: Batch, texture: Graphics.ShaderData.TextureSource) ?u32 {
        for (0..self.bound_texture_count) |i| {
            if (texture.eql(self.bound_textures[i])) return @intCast(i);
        }
        return null;
    }
};

pub fn init(
    allocator: std.mem.Allocator,
    graphics: Graphics.Context,
    target: *const SceneTarget,
) !BatchRenderer {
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

    const pipeline = try createPipeline(graphics, target, pipeline_layout);
    errdefer graphics.destroyPipeline(pipeline);

    // `clamp_to_edge`, not the `.repeat` default: repeat is for tiling, and with linear filtering
    // it wraps each edge into the opposite one — a sprite's left edge blends with its right. On a
    // texture with an alpha ramp that shows up as the transparent edge never quite disappearing.
    const sampler = try graphics.createSampler(.{
        .address_u = .clamp_to_edge,
        .address_v = .clamp_to_edge,
    });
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

    const command_pool = try graphics.createCommandPool();
    errdefer graphics.destroyCommandPool(command_pool);

    return BatchRenderer{
        .allocator = allocator,
        .graphics = graphics,
        .target = target,
        .vertex_buffer = vertex_buffer,
        .index_buffer = index_buffer,
        .shader_data_layout = shader_data_layout,
        .pipeline_layout = pipeline_layout,
        .pipeline = pipeline,
        .sampler = sampler,
        .white_texture = white_texture,
        .shader_data_set_pool = shader_data_set_pool,
        .command_pool = command_pool,
        .quads = .empty,
    };
}

pub fn deinit(self: *BatchRenderer) void {
    self.quads.deinit(self.allocator);
    self.graphics.destroyCommandPool(self.command_pool);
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

pub fn onRender(self: *BatchRenderer, frame: Frame, ortho_camera: OrthographicCamera) !void {
    // Batches address one shared pair of buffers absolutely, so the total is capped by their
    // capacity, not by how the quads split into batches.
    if (self.quads.items.len > max_batch_size) return error.TooManyQuads;

    const cmd_buffer = try frame.commandBuffer(self.command_pool);

    self.beginRenderPass(cmd_buffer) catch return;
    defer cmd_buffer.endRenderPass();

    try cmd_buffer.bindPipeline(self.pipeline);
    try cmd_buffer.bindVertexBuffer(self.vertex_buffer, 0);
    try cmd_buffer.bindIndexBuffer(self.index_buffer, 0, .u16);

    const view_projection = ortho_camera.viewProjectionMatrix(self.target.size());
    try cmd_buffer.setShaderConstants(self.pipeline_layout, 0, std.mem.asBytes(&view_projection));

    var batch_start_index: usize = 0;

    while (batch_start_index < self.quads.items.len) {
        const batch = try self.createBatch(cmd_buffer, batch_start_index);
        // A batch that placed nothing cannot be followed by one that does, and advancing by zero
        // would spin forever.
        if (batch.length == 0) break;

        try self.flushBatch(cmd_buffer, batch);
        batch_start_index += batch.length;
    }
}
fn createBatch(self: *BatchRenderer, cmd_buffer: CommandBuffer, start_index: usize) !Batch {
    const end_index = @min(start_index + max_batch_size, self.quads.items.len);
    const max_length = end_index - start_index;

    var batch = Batch{
        .start_index = start_index,
        .length = 0,
        .bound_textures = undefined,
        .bound_texture_count = 0,
    };

    // Mapped at this batch's own offset rather than at 0: every batch draws out of the same buffer,
    // and the static index buffer addresses quad k's vertices at absolute slots k*4..k*4+3.
    const vertex_byte_offset = start_index * 4 * @sizeOf(Vertex);
    // Through the command buffer, not the context: the vertex buffer is dynamic, so it is one
    // allocation per frame slot and only the recorder knows which slot is recording. The context
    // path would write a slot an earlier frame may still be reading.
    const buffer_write = try cmd_buffer.beginBufferWrite(
        self.vertex_buffer,
        vertex_byte_offset,
        max_length * 4 * @sizeOf(Vertex),
    );
    errdefer cmd_buffer.cancelBufferWrite(buffer_write);

    for (self.quads.items[start_index..end_index]) |quad| {
        const texture_index: u32 = if (batch.getTextureIndex(quad.texture)) |index|
            index
        else if (batch.bound_texture_count < max_batch_textures) new_texture: {
            batch.addTexture(quad.texture);
            break :new_texture batch.bound_texture_count - 1;
        } else
            // Out of texture slots: close the batch here and leave the rest to the next one.
            break;

        // A slot within this batch's mapped range; `vertex_byte_offset` places it absolutely.
        writeQuadVertices(buffer_write, batch.length * 4, quad, texture_index);
        batch.length += 1;
    }

    try cmd_buffer.endBufferWrite(buffer_write);
    return batch;
}

fn flushBatch(self: *BatchRenderer, cmd_buffer: CommandBuffer, batch: Batch) !void {
    const index_count: u32 = @intCast(batch.length * 6);
    // An index *count*, not a byte offset: quad k's six indices start at k*6.
    const first_index: u32 = @intCast(batch.start_index * 6);

    const shader_data_set = self.uploadTextures(cmd_buffer, batch) catch return;
    try cmd_buffer.bindShaderData(self.pipeline_layout, 0, shader_data_set);

    try cmd_buffer.drawIndexed(
        index_count,
        1,
        first_index,
        0,
        0,
    );
}

fn uploadTextures(self: *BatchRenderer, cmd_buffer: CommandBuffer, batch: Batch) !Graphics.ShaderData.SetHandle {
    const shader_data_set = (try cmd_buffer.allocateTransientShaderDataSet(self.shader_data_set_pool, self.shader_data_layout)) orelse return error.ShaderDataSetPoolFull;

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
            .value = .{ .texture = .{ .texture = self.white_texture } },
            .array_element = @intCast(i),
        };
        writes.appendBounded(write) catch unreachable;
    }

    try cmd_buffer.writeShaderData(shader_data_set, writes.items);
    return shader_data_set;
}

fn writeQuadVertices(buffer_write: Graphics.Buffer.WriteDesc, vertex_slot: usize, quad: Quad, texture_index: u32) void {
    const transform = quad.transform;
    const vertex_positions: [4]math.Vec3f = .{
        .{ .x = -0.5, .y = -0.5, .z = 0.0 },
        .{ .x = 0.5, .y = -0.5, .z = 0.0 },
        .{ .x = 0.5, .y = 0.5, .z = 0.0 },
        .{ .x = -0.5, .y = 0.5, .z = 0.0 },
    };

    // The sub-rect, or the whole texture.
    const source = quad.source orelse math.Rectf{
        .origin = .{ .x = 0, .y = 0 },
        .size = .{ .width = 1, .height = 1 },
    };
    const u_left = source.origin.x;
    const u_right = source.origin.x + source.size.width;
    // V runs opposite to the vertex Y: texel (0,0) is the image's top-left, and with +y up on screen
    // the quad's top corners are the ones at +0.5. So the rect's *top* edge (smaller v) belongs to
    // those corners. Assign these the other way round and every sprite renders vertically mirrored —
    // which a symmetric texture would hide.
    const v_top = source.origin.y;
    const v_bottom = source.origin.y + source.size.height;

    // The source rect's corners, in the same order as `vertex_positions`.
    const corners: [4]math.Vec2f = .{
        .{ .x = u_left, .y = v_bottom },
        .{ .x = u_right, .y = v_bottom },
        .{ .x = u_right, .y = v_top },
        .{ .x = u_left, .y = v_top },
    };

    // Undoing a clockwise rotation is a shift of the corner assignment, not a change to the rect.
    //
    // A sprite turned 90° clockwise into the page puts its top-left corner at the page rect's
    // *top-right*, its top-right at the bottom-right, and so on — each sprite corner lands one
    // position clockwise from where it started. Sampling therefore reads the corner one position
    // anticlockwise, which is `corners[(i + 3) % 4]`.
    //
    // The direction is a convention this engine picks: the format records *that* a frame is rotated
    // but never which way. See `asset.atlas.Frame.rotated`.
    const texcoords: [4]math.Vec2f = if (quad.source_rotated) .{
        corners[3], corners[0], corners[1], corners[2],
    } else corners;

    inline for (0..4) |i| {
        const vertex_index = vertex_slot + i;
        const offset = vertex_index * @sizeOf(Vertex);

        const vertex_position = math.Matrix.mulVecAffine(transform, vertex_positions[i]);
        const vertex = Vertex{
            .position = vertex_position,
            .texcoord = texcoords[i],
            .texture_index = texture_index,
            .color = quad.tint,
        };

        @memcpy(buffer_write.bytes[offset .. offset + @sizeOf(Vertex)], std.mem.asBytes(&vertex));
    }
}

fn beginRenderPass(self: *BatchRenderer, cmd_buffer: CommandBuffer) !void {
    // Any offscreen target a quad samples has to be declared on the pass so the backend can move it
    // to `shader_read` before rendering opens — inside the pass it is too late.
    var sampled_buffer: [max_batch_textures]Graphics.OffscreenTarget.Handle = undefined;
    const sampled_targets = try self.collectSampledTargets(&sampled_buffer);

    const color_attachment = rendering.RenderPass.ColorAttachment{
        .target = self.target.colorTarget(),
        .clear_value = .{ .float = .{ 0.1, 0.1, 0.1, 1.0 } },
    };

    const desc = rendering.RenderPass.Desc{
        .color_attachments = &.{color_attachment},
        .depth_stencil_attachment = if (self.target.depth) |handle| .{
            .target = .{ .offscreen = handle },
        } else null,
        .sampled_targets = sampled_targets,
        .size = self.target.size(),
    };
    try cmd_buffer.beginRenderPass(desc);
}

/// The distinct offscreen targets this renderer's quads sample, written into `buffer`.
fn collectSampledTargets(
    self: *BatchRenderer,
    buffer: []Graphics.OffscreenTarget.Handle,
) ![]const Graphics.OffscreenTarget.Handle {
    var count: usize = 0;
    for (self.quads.items) |quad| {
        const target = switch (quad.texture) {
            .offscreen => |handle| handle,
            .texture => continue,
        };

        var already_listed = false;
        for (buffer[0..count]) |listed| {
            if (listed.eql(target)) {
                already_listed = true;
                break;
            }
        }
        if (already_listed) continue;

        if (count == buffer.len) return error.TooManySampledTargets;
        buffer[count] = target;
        count += 1;
    }
    return buffer[0..count];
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

fn createPipeline(
    graphics: Graphics.Context,
    target: *const SceneTarget,
    pipeline_layout: Graphics.PipelineLayout.Handle,
) !Graphics.Pipeline.Handle {
    const vertex_attributrs: [4]Graphics.Pipeline.VertexAttribute = .{
        .{ .location = 0, .data_type = .float3, .offset = 0 },
        .{ .location = 1, .data_type = .float2, .offset = @sizeOf(math.Vec3f) },
        .{ .location = 2, .data_type = .uint, .offset = @sizeOf(math.Vec3f) + @sizeOf(math.Vec2f) },
        .{ .location = 3, .data_type = .float4, .offset = @sizeOf(math.Vec3f) + @sizeOf(math.Vec2f) + @sizeOf(u32) },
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

    // Both formats come from the target rather than being assumed: the pipeline's colour and depth
    // formats have to match the pass's attachments, and `SceneTarget` is the one place they are
    // decided. `resize` preserves them, which is what keeps this pipeline valid across one.
    const color_format = target.desc.color_format;
    const depth_format = target.desc.depth_format;

    const desc = Graphics.Pipeline.GraphicsDesc{
        .layout = pipeline_layout,
        .color_formats = &.{color_format},
        .depth_format = depth_format,
        .depth_state = if (depth_format != null) .{} else null,
        // A sprite renderer: transparent texels have to composite against what is behind them.
        .blend = .alpha,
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
