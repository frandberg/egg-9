//! Draws a frame's lights into the light image: cleared to the ambient, each light a quad over its
//! radius added on top. The post pass (`BlitPass`) multiplies the scene by it.
//!
//! **A light image, not lights evaluated per sprite.** Each light touches only the pixels it reaches,
//! once, however many sprites are under it, and the sprite pass stays as it was — no light list per
//! quad, no second sprite shader. What it gives up is per-sprite shading by normal (a later round);
//! a 2D light that only brightens what is around it is exactly this.

const std = @import("std");
const math = @import("math");
const core = @import("core");

const Gpu = core.Gpu;
const rendering = core.rendering;
const Frame = rendering.Frame;
const CommandBuffer = rendering.CommandBuffer;
const Orthographic = @import("../../camera/Orthographic.zig");

const LightPass = @This();

/// The light image's format: linear and float, as the scene's colour is, since light adds up past 1.
pub const image_format: Gpu.Format.Color = .r16g16b16a16_sfloat;

/// One light for a frame: what `Renderer2D.drawLight` takes.
pub const PointLight = struct {
    position: math.Vec2f,
    color: math.Color = .white,
    intensity: f32 = 1,
    /// In world units.
    radius: f32,
    /// `(1 - d / radius) ^ falloff`.
    falloff: f32 = 2,

    /// The box it lights, for culling against the camera.
    fn measureBounds(self: PointLight) math.AABB2f {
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

    comptime {
        std.debug.assert(@sizeOf(GpuLight) == 32);
        std.debug.assert(@offsetOf(GpuLight, "radius") == 8);
        std.debug.assert(@offsetOf(GpuLight, "color") == 16);
        std.debug.assert(@offsetOf(GpuLight, "falloff") == 28);
    }
};

const PushConstants = extern struct {
    view_projection: [4][4]f32,
    lights: u64,
};

allocator: std.mem.Allocator,
gpu: Gpu.Context,
/// This frame's lights. Immediate, as the sprite pass's draws are: recorded, drawn, forgotten.
lights: std.ArrayList(PointLight) = .empty,
/// The ones the camera sees, packed for the shader.
visible: std.ArrayList(GpuLight) = .empty,
/// Dynamic, one allocation per frame slot, grown as a frame needs.
light_buffer: Gpu.Buffer.Handle,
capacity: u32,
pipeline_layout: Gpu.PipelineLayout.Handle,
pipeline: Gpu.Pipeline.Handle,

pub fn init(allocator: std.mem.Allocator, gpu: Gpu.Context) !LightPass {
    const capacity = 64;
    const light_buffer = try gpu.createDynamicBuffer(.storage, capacity * @sizeOf(GpuLight));
    errdefer gpu.destroyBuffer(light_buffer);
    const pipeline_layout = try gpu.createPipelineLayout(.{ .shader_constants = &.{.{
        .offset = 0,
        .size = @sizeOf(PushConstants),
        .visibility = .{ .vertex = true },
    }} });
    errdefer gpu.destroyPipelineLayout(pipeline_layout);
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
        .light_buffer = light_buffer,
        .capacity = capacity,
        .pipeline_layout = pipeline_layout,
        .pipeline = pipeline,
    };
}

pub fn deinit(self: *LightPass) void {
    self.lights.deinit(self.allocator);
    self.visible.deinit(self.allocator);
    self.gpu.destroyPipeline(self.pipeline);
    self.gpu.destroyPipelineLayout(self.pipeline_layout);
    self.gpu.destroyBuffer(self.light_buffer);
}

pub fn draw(self: *LightPass, light: PointLight) !void {
    try self.lights.append(self.allocator, light);
}

/// Drops this frame's lights unrendered — an unlit frame, or one with no area.
pub fn discard(self: *LightPass) void {
    self.lights.clearRetainingCapacity();
}

/// Clear `image` to `ambient` and add every light the camera sees, then forget them.
pub fn render(self: *LightPass, frame: Frame, camera: Orthographic, image: Gpu.OffscreenTarget.Handle, size: math.Size2Du, ambient: math.Color) !void {
    defer self.discard();
    self.visible.clearRetainingCapacity();
    const view = camera.worldBounds(size);
    for (self.lights.items) |light| {
        if (!view.overlaps(light.measureBounds())) continue;
        try self.visible.append(self.allocator, .{
            .center = .{ light.position.x, light.position.y },
            .radius = light.radius,
            .intensity = light.intensity,
            .color = .{ light.color.r, light.color.g, light.color.b },
            .falloff = light.falloff,
        });
    }
    if (self.visible.items.len > self.capacity) try self.grow(@intCast(self.visible.items.len));

    const cmd_buffer = try frame.commandBuffer();
    try cmd_buffer.beginRenderPass(.{
        .color_attachments = &.{.{
            .target = .{ .offscreen = image },
            .clear_value = .{ .float = .{ ambient.r, ambient.g, ambient.b, 1 } },
        }},
        .depth_stencil_attachment = null,
        .size = size,
    });
    defer cmd_buffer.endRenderPass();
    const count = self.visible.items.len;
    if (count == 0) return;

    try cmd_buffer.bindPipeline(self.pipeline);
    {
        const write = try cmd_buffer.beginBufferWrite(self.light_buffer, 0, count * @sizeOf(GpuLight));
        errdefer cmd_buffer.cancelBufferWrite(write);
        @memcpy(write.bytes[0 .. count * @sizeOf(GpuLight)], std.mem.sliceAsBytes(self.visible.items));
        try cmd_buffer.endBufferWrite(write);
    }
    const constants: PushConstants = .{
        .view_projection = @bitCast(camera.viewProjectionMatrix(size)),
        .lights = try cmd_buffer.gpuAddress(self.light_buffer),
    };
    try cmd_buffer.setShaderConstants(self.pipeline_layout, 0, std.mem.asBytes(&constants));
    try cmd_buffer.draw(@intCast(count * 6), 1, 0, 0);
}

/// As the sprite pass grows its buffer: doubling, the new before the old is destroyed.
fn grow(self: *LightPass, needed: u32) !void {
    var next = self.capacity;
    while (next < needed) next = std.math.mul(u32, next, 2) catch needed;
    const buffer = try self.gpu.createDynamicBuffer(.storage, @as(usize, next) * @sizeOf(GpuLight));
    self.gpu.destroyBuffer(self.light_buffer);
    self.light_buffer = buffer;
    self.capacity = next;
}
