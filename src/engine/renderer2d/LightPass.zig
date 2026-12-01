//! Draws a frame's lights into the light image: cleared to the ambient, each light a quad over its
//! radius added on top, shaded by the scene's normal buffer where a normal-mapped quad is. The post
//! pass (`PostPass`) multiplies the scene by it (`src/engine/CLAUDE.md`, light).

const std = @import("std");
const math = @import("math");
const core = @import("core");

const Gpu = core.Gpu;
const rendering = core.rendering;
const Frame = rendering.Frame;
const culling = @import("../render_parts/culling.zig");
const RecordBuffer = @import("../render_parts/record_buffer.zig").RecordBuffer;

const LightPass = @This();

/// The light image's format: linear and float, as the scene's colour is, since light adds up past 1.
pub const image_format: Gpu.Format.Color = .r16g16b16a16_sfloat;

/// One point light for a frame: what `Renderer2D.drawLight` takes. It adds
/// `color × intensity × (1 - d / radius) ^ falloff` to the light at distance `d` from `position`,
/// nothing past `radius`.
pub const PointLight = struct {
    /// Its centre in the world, in world units.
    position: math.Vec2f,
    /// Linear colour; with `intensity`, may take the light past 1, which exposure and the tonemap
    /// bring back.
    color: math.Color = .white,
    intensity: f32 = 1,
    /// How far it reaches, in world units.
    radius: f32,
    /// The curve from full at the centre to nothing at `radius`: 1 is linear, higher falls off faster.
    falloff: f32 = 2,
    /// How far above the scene's plane it is, in world units: the direction it reaches a
    /// normal-mapped surface from — low, it grazes and every bump casts its side dark; high, it shines
    /// down and the bumps flatten out. A flat surface is lit the same at any height.
    height: f32 = 1,

    /// The box it lights: what it is culled by against the camera, and what a view of it frames.
    pub fn measureBounds(self: PointLight) math.AABB2f {
        return .{
            .min = .{ .x = self.position.x - self.radius, .y = self.position.y - self.radius },
            .max = .{ .x = self.position.x + self.radius, .y = self.position.y + self.radius },
        };
    }
};

/// One light as `light.vert` reads it, std430.
const GpuLight = extern struct {
    center: [2]f32,
    radius: f32,
    intensity: f32,
    color: [3]f32,
    falloff: f32,
    height: f32,
    _padding: [3]f32 = .{ 0, 0, 0 },

    comptime {
        std.debug.assert(@sizeOf(GpuLight) == 48);
        std.debug.assert(@offsetOf(GpuLight, "height") == 32);
        std.debug.assert(@offsetOf(GpuLight, "radius") == 8);
        std.debug.assert(@offsetOf(GpuLight, "color") == 16);
        std.debug.assert(@offsetOf(GpuLight, "falloff") == 28);
    }
};

const PushConstants = extern struct {
    view_projection: [4][4]f32,
    lights: u64,
    /// The scene's normal buffer this frame, and a sampler to fetch it through, for `light.frag`.
    normals_index: u32,
    sampler_index: u32,

    comptime {
        // `light.frag` reads from here on.
        std.debug.assert(@offsetOf(PushConstants, "normals_index") == 72);
    }
};

allocator: std.mem.Allocator,
gpu: Gpu.Context,
/// This frame's lights. Immediate, as the sprite pass's draws are: recorded, drawn, forgotten.
lights: std.ArrayList(PointLight) = .empty,
/// The ones the camera sees, packed for the shader.
visible: std.ArrayList(GpuLight) = .empty,
/// The visible lights, rewritten each frame and read by `light.vert` through its address.
records: RecordBuffer(GpuLight),
pipeline_layout: Gpu.PipelineLayout.Handle,
pipeline: Gpu.Pipeline.Handle,
/// What the normal buffer is fetched through: a fetch reads one texel by its coordinates, so the
/// filter never applies, but a texture is only read through a sampler.
sampler: Gpu.Sampler.Handle,

pub fn init(allocator: std.mem.Allocator, gpu: Gpu.Context) Gpu.Context.Error!LightPass {
    const records = try RecordBuffer(GpuLight).init(gpu, 64);
    errdefer records.deinit(gpu);
    const pipeline_layout = try gpu.createPipelineLayout(.{ .shader_constants = &.{.{
        .offset = 0,
        .size = @sizeOf(PushConstants),
        .visibility = .{ .vertex = true, .fragment = true },
    }} });
    errdefer gpu.destroyPipelineLayout(pipeline_layout);
    const sampler = try gpu.createSampler(.{ .min_filter = .nearest, .mag_filter = .nearest, .address_u = .clamp_to_edge, .address_v = .clamp_to_edge });
    errdefer gpu.destroySampler(sampler);
    const vertex_code: []const u32 = @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("light_vert_shader")));
    const fragment_code: []const u32 = @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("light_frag_shader")));
    const pipeline = try gpu.createGraphicsPipeline(.{
        .layout = pipeline_layout,
        .color_formats = &.{image_format},
        .depth_format = null,
        .depth_state = null,
        // Lights add: two overlapping are brighter than either.
        .blend = .additive,
        .vertex_shader = .{ .code = vertex_code },
        .fragment_shader = .{ .code = fragment_code },
        .vertex_layout = .{ .stride = 0, .attributes = &.{} },
    });
    return .{
        .allocator = allocator,
        .gpu = gpu,
        .records = records,
        .sampler = sampler,
        .pipeline_layout = pipeline_layout,
        .pipeline = pipeline,
    };
}

pub fn deinit(self: *LightPass) void {
    self.lights.deinit(self.allocator);
    self.visible.deinit(self.allocator);
    self.gpu.destroySampler(self.sampler);
    self.gpu.destroyPipeline(self.pipeline);
    self.gpu.destroyPipelineLayout(self.pipeline_layout);
    self.records.deinit(self.gpu);
}

pub fn draw(self: *LightPass, light: PointLight) std.mem.Allocator.Error!void {
    try self.lights.append(self.allocator, light);
}

/// Drops this frame's lights without rendering them, as `render` does after drawing them.
pub fn discard(self: *LightPass) void {
    self.lights.clearRetainingCapacity();
}

/// Clear `image` to `ambient` and add every light seen through `view_projection` — a camera's, world
/// to clip space on the image — shaded by `normals` — the scene's normal buffer
/// (`SpritePass.Lit.normals`) — then forget them.
pub fn render(self: *LightPass, frame: Frame, view_projection: math.Mat4f, image: Gpu.OffscreenTarget.Handle, normals: Gpu.OffscreenTarget.Handle, size: math.Size2Du, ambient: math.Color) rendering.CommandBuffer.Error!void {
    defer self.discard();
    self.visible.clearRetainingCapacity();
    for (self.lights.items) |light| {
        // The square `light.vert` draws the light on, on the plane z = 0.
        const centre: math.Vec3f = .{ .x = light.position.x, .y = light.position.y, .z = 0 };
        const side = 2 * light.radius;
        if (!culling.isVisible(view_projection, centre, .{ .x = side, .y = 0 }, .{ .x = 0, .y = side })) continue;
        try self.visible.append(self.allocator, .{
            .center = .{ light.position.x, light.position.y },
            .radius = light.radius,
            .intensity = light.intensity,
            .color = .{ light.color.r, light.color.g, light.color.b },
            .falloff = light.falloff,
            .height = light.height,
        });
    }
    try self.records.reserve(self.gpu, @intCast(self.visible.items.len));

    const cmd_buffer = try frame.commandBuffer();
    try cmd_buffer.beginRenderPass(.{
        .color_attachments = &.{.{
            .target = .{ .offscreen = image },
            .clear_value = .{ .float = .{ ambient.r, ambient.g, ambient.b, 1 } },
        }},
        .depth_stencil_attachment = null,
        // Read per light fragment, so moved to `shader_read` before the pass opens.
        .sampled_targets = &.{normals},
        .size = size,
    });
    defer cmd_buffer.endRenderPass();
    const count = self.visible.items.len;
    if (count == 0) return;

    try cmd_buffer.bindPipeline(self.pipeline);
    {
        const write = try cmd_buffer.beginBufferWrite(self.records.handle, 0, count * @sizeOf(GpuLight));
        errdefer cmd_buffer.cancelBufferWrite(write);
        @memcpy(write.bytes[0 .. count * @sizeOf(GpuLight)], std.mem.sliceAsBytes(self.visible.items));
        try cmd_buffer.endBufferWrite(write);
    }
    const constants: PushConstants = .{
        .view_projection = @bitCast(view_projection),
        .lights = try cmd_buffer.gpuAddress(self.records.handle),
        .normals_index = try cmd_buffer.offscreenTextureIndex(normals),
        .sampler_index = try self.gpu.samplerIndex(self.sampler),
    };
    try cmd_buffer.setShaderConstants(self.pipeline_layout, 0, std.mem.asBytes(&constants));
    try cmd_buffer.draw(@intCast(count * 6), 1, 0, 0);
}
