const std = @import("std");
const math = @import("math");
const Graphics = @import("../graphics/Graphics.zig");
const Renderer = @import("../renderer/Renderer.zig");

const max_textures = 32;
const max_quads = 1024;

const BatchRenderer = @This();

allocator: std.mem.Allocator,
output_target: Renderer.RenderTarget,
graphics: Graphics.Context,
vertex_buffer: Graphics.Buffer.Handle,
index_buffer: Graphics.Buffer.Handle,
pipeline: Graphics.Pipeline.Handle,
textures: [max_textures]Graphics.Texture.Handle,
sampler: Graphics.Sampler.Handle,

shader_data_layout: Graphics.ShaderData.LayoutHandle,

quads: std.ArrayList(Quad),

pub const Quad = struct {};

const Vertex = packed struct {
    position: math.Vec3f,
    tex_coord: math.Vec2f,
    tex_index: f32,
};

pub fn init(allocator: std.mem.Allocator, graphics: Graphics.Context, output_target: Renderer.RenderTarget) !BatchRenderer {
    const vertex_buffer = try graphics.createDynamicBuffer(
        max_quads * 4 * @sizeOf(Vertex),
        .vertex,
    );
    errdefer graphics.destroyBuffer(vertex_buffer);

    const index_buffer = try graphics.createStaticBuffer(
        max_quads * 6 * @sizeOf(u16),
        .index,
    );
    errdefer graphics.destroyBuffer(index_buffer);

    const sampler = try graphics.createSampler(.{
        .min_filter = .linear,
        .mag_filter = .linear,
        .mipmap_mode = .linear,
        .address_mode_u = .repeat,
        .address_mode_v = .repeat,
        .address_mode_w = .repeat,
    });
    errdefer graphics.destroySampler(sampler);

    uplaodIndexData(graphics, index_buffer);

    // const shader_data_layout = try graphics.createShaderDataLayout(.{
    //     .bindings = &.{
    //         .{ .binding = 0, .type = .sampler2DArray, .count = max_textures },
    //     },
    // });

    return BatchRenderer{
        .allocator = allocator,
        .graphics = graphics,
        .output_target = output_target,
        .vertex_buffer = vertex_buffer,
        .index_buffer = index_buffer,
        .textures = [_]Graphics.Texture.Handle{0} ** max_textures,
        .sampler = sampler,
    };
}

pub fn deinit(self: *BatchRenderer) void {
    self.graphics.destroyBuffer(self.vertex_buffer);
    self.graphics.destroyBuffer(self.index_buffer);
    self.graphics.destroySampler(self.sampler);
}

fn uplaodIndexData(graphics: Graphics.Context, index_buffer: Graphics.Buffer.Handle) !void {
    var index_data = [max_quads * 6]u16{};

    for (0..max_quads) |i| {
        const base_index: usize = i * 6;
        const base_vertex: u16 = @intCast(i * 4);

        index_data[base_index + 0] = base_vertex + 0;
        index_data[base_index + 1] = base_vertex + 1;
        index_data[base_index + 2] = base_vertex + 2;
        index_data[base_index + 3] = base_vertex + 2;
        index_data[base_index + 4] = base_vertex + 3;
        index_data[base_index + 5] = base_vertex + 0;
    }

    graphics.uploadBufferSlice(u16, index_buffer, &index_data);
}

fn pipelineDesc(graphics: Graphics.Context, target: Renderer.RenderTarget, shader_data_layout: Graphics.ShaderData.LayoutHandle) Graphics.Pipeline.GraphicsDesc {
    const vertext_shader = Graphics.Pipeline.ShaderCode{
        .code = @embedFile("shaders/batch_renderer.vert.spv"),
        .entry_point = "main",
    };
    const fragment_shader = Graphics.Pipeline.ShaderCode{
        .code = @embedFile("shaders/batch_renderer.frag.spv"),
        .entry_point = "main",
    };

    return Graphics.Pipeline.GraphicsDesc{
        .color_formats = target.getFormat(graphics),
        .vertex_shader = vertext_shader,
        .fragment_shader = fragment_shader,
        .vertex_layout = .{
            .attributes = &.{
                .{ .format = .float3, .offset = 0 },
                .{ .format = .float2, .offset = @sizeOf(math.Vec3f) },
                .{ .format = .uint32, .offset = @sizeOf(math.Vec3f) + @sizeOf(math.Vec2f) },
            },
            .stride = @sizeOf(Vertex),
        },
        .shader_constants = &.{},
        .shader_data_layouts = &.{shader_data_layout},
    };
}
