//! Lines drawn for one frame over the finished 3D frame — a debug view, a path, a gizmo of a game's own —
//! a constant number of pixels wide, hidden behind what the scene drew in front of them. After the post
//! pass, onto the output, tested against the scene's depth: so a line keeps its colour whatever the
//! scene's exposure and tonemap, and a line half behind the eye is cut where it passes the near plane.
//! One pipeline per output format, made the first time the format is seen.

const std = @import("std");
const math = @import("math");
const core = @import("core");

const Gpu = core.Gpu;
const rendering = core.rendering;
const SceneImages = @import("SceneImages.zig");
const PipelineCache = @import("../render_parts/pipeline_cache.zig").PipelineCache;
const RecordBuffer = @import("../render_parts/record_buffer.zig").RecordBuffer;

const LinesPass = @This();

/// A line from `from` to `to`, in the world, linear `color` with alpha.
pub const Line = struct {
    from: math.Vec3f,
    to: math.Vec3f,
    color: math.Color,
};

/// One line as `lines.glsl` reads it: std430, three rows of four floats.
const Record = extern struct {
    from_width: [4]f32,
    to: [4]f32,
    color: [4]f32,

    comptime {
        std.debug.assert(@sizeOf(Record) == 48);
    }
};

/// `lines.glsl`'s push constants.
const PushConstants = extern struct {
    view_projection: [16]f32,
    lines: u64,
    size: [2]f32,
    encode_srgb: u32,
    _: u32 = 0,
};

allocator: std.mem.Allocator,
gpu: Gpu.Context,
pipeline_layout: Gpu.PipelineLayout.Handle,
pipelines: PipelineCache(Gpu.Format.Color) = .{},
records: RecordBuffer(Record),
/// What this frame draws, until `render` or `discard`.
lines: std.ArrayList(Record) = .empty,

pub fn init(allocator: std.mem.Allocator, gpu: Gpu.Context) Gpu.Context.Error!LinesPass {
    const pipeline_layout = try gpu.createPipelineLayout(.{
        .shader_constants = &.{.{ .offset = 0, .size = @sizeOf(PushConstants), .visibility = .{ .vertex = true, .fragment = true } }},
    });
    errdefer gpu.destroyPipelineLayout(pipeline_layout);
    return .{ .allocator = allocator, .gpu = gpu, .pipeline_layout = pipeline_layout, .records = try .init(gpu, 256) };
}

pub fn deinit(self: *LinesPass) void {
    self.lines.deinit(self.allocator);
    self.records.deinit(self.gpu);
    self.pipelines.deinit(self.allocator, self.gpu);
    self.gpu.destroyPipelineLayout(self.pipeline_layout);
}

/// `lines` drawn by the next `render`, each `width` pixels wide.
pub fn add(self: *LinesPass, lines: []const Line, width: f32) std.mem.Allocator.Error!void {
    try self.lines.ensureUnusedCapacity(self.allocator, lines.len);
    for (lines) |line| self.lines.appendAssumeCapacity(.{
        .from_width = .{ line.from.x, line.from.y, line.from.z, width },
        .to = .{ line.to.x, line.to.y, line.to.z, 0 },
        .color = line.color.toArray(),
    });
}

/// What `add` recorded, forgotten.
pub fn discard(self: *LinesPass) void {
    self.lines.clearRetainingCapacity();
}

/// The frame's lines drawn onto `output`, whose colour format is `output_format`, against `scene`'s
/// depth, through `view_projection`. Nothing when there are none.
pub fn render(self: *LinesPass, frame: rendering.Frame, scene: SceneImages, output: rendering.RenderTarget, output_format: Gpu.Format.Color, view_projection: math.Mat4f) rendering.CommandBuffer.Error!void {
    const count = self.lines.items.len;
    if (count == 0) return;
    try self.records.reserve(self.gpu, @intCast(count));
    const pipeline = try self.pipelines.findOrCreate(self.allocator, self.gpu, output_format, self.pipeline_layout, createPipeline);
    const cmd_buffer = try frame.commandBuffer();
    cmd_buffer.beginRenderPass(.{
        // What the post pass drew, and the scene's depth, both kept.
        .color_attachments = &.{.{ .target = output, .clear_value = null }},
        .depth_stencil_attachment = .{ .target = .{ .offscreen = scene.depth }, .clear_value = null },
        .sampled_targets = &.{},
        .size = scene.size,
    }) catch |err| switch (err) {
        // A swapchain out of date mid-resize rebuilds itself; the next frame draws.
        error.AttachmentUnavailable => return,
        else => return err,
    };
    defer cmd_buffer.endRenderPass();
    try cmd_buffer.bindPipeline(pipeline);
    {
        const bytes = count * @sizeOf(Record);
        const write = try cmd_buffer.beginBufferWrite(self.records.handle, 0, bytes);
        errdefer cmd_buffer.cancelBufferWrite(write);
        @memcpy(write.bytes[0..bytes], std.mem.sliceAsBytes(self.lines.items));
        try cmd_buffer.endBufferWrite(write);
    }
    const constants: PushConstants = .{
        .view_projection = @bitCast(view_projection),
        .lines = try cmd_buffer.gpuAddress(self.records.handle),
        .size = .{ @floatFromInt(scene.size.width), @floatFromInt(scene.size.height) },
        .encode_srgb = @intFromBool(!output_format.isSrgb()),
    };
    try cmd_buffer.setShaderConstants(self.pipeline_layout, 0, std.mem.asBytes(&constants));
    try cmd_buffer.draw(@intCast(count * 6), 1, 0, 0);
}

fn createPipeline(gpu: Gpu.Context, color_format: Gpu.Format.Color, pipeline_layout: Gpu.PipelineLayout.Handle) Gpu.Context.Error!Gpu.Pipeline.Handle {
    const vertex: []const u32 = @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("lines_vert_shader")));
    const fragment: []const u32 = @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("lines_frag_shader")));
    return gpu.createGraphicsPipeline(.{
        .layout = pipeline_layout,
        .color_formats = &.{color_format},
        .depth_format = SceneImages.depth_format,
        // Hidden behind what is nearer, never written: lines do not hide each other.
        .depth_state = .{ .write_enable = false, .compare_op = .less_or_equal },
        .blend = .alpha,
        .vertex_shader = .{ .code = vertex },
        .fragment_shader = .{ .code = fragment },
        // No vertex input: `lines.vert` pulls its lines through an address.
        .vertex_layout = .{ .stride = 0, .attributes = &.{} },
    });
}
