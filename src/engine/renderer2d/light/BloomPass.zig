//! Bloom: light brighter than a threshold spilling into its surroundings. A dual filter — the scene
//! downsampled into a chain of half-size images, its first level keeping only what is above the
//! threshold, then each level added back into the one above it, blurred as it is enlarged. The post
//! pass adds level 0 to the scene before exposure and the tonemap.
//!
//! **A chain, not one wide blur.** Each halving doubles how far a tap reaches for the same cost, so a
//! glow wide enough to read costs a few passes over ever smaller images, where one blur that wide would
//! sample hundreds of texels a pixel.

const std = @import("std");
const math = @import("math");
const core = @import("core");

const Gpu = core.Gpu;
const rendering = core.rendering;
const Frame = rendering.Frame;
const CommandBuffer = rendering.CommandBuffer;
const SceneImages = @import("../SceneImages.zig");
const LightPass = @import("LightPass.zig");

const BloomPass = @This();

/// At most this many halvings, and none smaller than a pixel: past six the spread is wider than any
/// glow wants, and the levels cost nothing to stop at.
pub const max_levels = 6;

/// One level of the chain: an fp16 image, half the size of the one above it.
const Level = struct {
    target: Gpu.OffscreenTarget.Handle,
    size: math.Size2Du,
};

/// What both shaders read (`shaders/bloom.glsl`), push-constant layout.
const Params = extern struct {
    source_index: u32,
    sampler_index: u32,
    texel: [2]f32,
    first: u32,
    lit: u32,
    light_index: u32,
    mask_index: u32,
    threshold: f32,

    comptime {
        std.debug.assert(@offsetOf(Params, "texel") == 8);
        std.debug.assert(@offsetOf(Params, "threshold") == 32);
    }
};

allocator: std.mem.Allocator,
gpu: Gpu.Context,
/// Linear and clamped: the filter's taps fall between texels and at the edges.
sampler: Gpu.Sampler.Handle,
pipeline_layout: Gpu.PipelineLayout.Handle,
/// Writes a level from the one above it.
down: Gpu.Pipeline.Handle,
/// Adds a level, enlarged, into the one above it.
up: Gpu.Pipeline.Handle,
/// The chain for `levels_size`, made the first time a frame blooms and remade when the scene resizes.
levels: std.ArrayList(Level) = .empty,
levels_size: math.Size2Du = .{ .width = 0, .height = 0 },

pub fn init(allocator: std.mem.Allocator, gpu: Gpu.Context) !BloomPass {
    const sampler = try gpu.createSampler(.{ .address_u = .clamp_to_edge, .address_v = .clamp_to_edge });
    errdefer gpu.destroySampler(sampler);
    const pipeline_layout = try gpu.createPipelineLayout(.{ .shader_constants = &.{.{
        .offset = 0,
        .size = @sizeOf(Params),
        .visibility = .{ .fragment = true },
    }} });
    errdefer gpu.destroyPipelineLayout(pipeline_layout);
    const down = try createPipeline(gpu, pipeline_layout, @embedFile("bloom_down_frag_shader"), null);
    errdefer gpu.destroyPipeline(down);
    // Added: each level accumulates the blurred levels below it.
    const up = try createPipeline(gpu, pipeline_layout, @embedFile("bloom_up_frag_shader"), .additive);
    return .{ .allocator = allocator, .gpu = gpu, .sampler = sampler, .pipeline_layout = pipeline_layout, .down = down, .up = up };
}

pub fn deinit(self: *BloomPass) void {
    self.destroyLevels();
    self.levels.deinit(self.allocator);
    self.gpu.destroyPipeline(self.up);
    self.gpu.destroyPipeline(self.down);
    self.gpu.destroyPipelineLayout(self.pipeline_layout);
    self.gpu.destroySampler(self.sampler);
}

/// How many levels a scene of `size` gets: a halving for each power of two its shorter side has, up to
/// `max_levels`, and at least one.
pub fn countLevels(size: math.Size2Du) u32 {
    const shorter = @min(size.width, size.height);
    if (shorter < 2) return 1;
    return @min(max_levels, std.math.log2_int(u32, shorter));
}

/// Bloom `scene` — lit by `light` through its mask when it is lit — keeping what is above `threshold`,
/// and return the level the post pass adds: the chain's top, half the scene's size.
pub fn render(self: *BloomPass, frame: Frame, scene: SceneImages, light: ?Gpu.OffscreenTarget.Handle, threshold: f32) !Gpu.OffscreenTarget.Handle {
    const levels = try self.levelsFor(scene.size);
    const cmd_buffer = try frame.commandBuffer();
    const sampler_index = try self.gpu.samplerIndex(self.sampler);

    // Down: the scene into level 0, each level into the next.
    for (levels, 0..) |level, index| {
        const first = index == 0;
        const source = if (first) scene.color else levels[index - 1].target;
        const source_size = if (first) scene.size else levels[index - 1].size;
        const sampled_first = [_]Gpu.OffscreenTarget.Handle{ scene.color, light orelse scene.color, scene.mask };
        const sampled_next = [_]Gpu.OffscreenTarget.Handle{source};
        try cmd_buffer.beginRenderPass(.{
            .color_attachments = &.{.{ .target = .{ .offscreen = level.target }, .clear_value = .{ .float = .{ 0, 0, 0, 1 } } }},
            .depth_stencil_attachment = null,
            .sampled_targets = if (!first) &sampled_next else if (light != null) &sampled_first else sampled_first[0..1],
            .size = level.size,
        });
        defer cmd_buffer.endRenderPass();
        try cmd_buffer.bindPipeline(self.down);
        const params: Params = .{
            .source_index = try cmd_buffer.offscreenTextureIndex(source),
            .sampler_index = sampler_index,
            .texel = texelOf(source_size),
            .first = @intFromBool(first),
            .lit = @intFromBool(first and light != null),
            .light_index = if (first and light != null) try cmd_buffer.offscreenTextureIndex(light.?) else 0,
            .mask_index = if (first and light != null) try cmd_buffer.offscreenTextureIndex(scene.mask) else 0,
            .threshold = threshold,
        };
        try cmd_buffer.setShaderConstants(self.pipeline_layout, 0, std.mem.asBytes(&params));
        try cmd_buffer.draw(3, 1, 0, 0);
    }

    // Up: each level, enlarged and blurred, added into the one above it, from the smallest.
    var index = levels.len - 1;
    while (index > 0) : (index -= 1) {
        const source = levels[index];
        const target = levels[index - 1];
        try cmd_buffer.beginRenderPass(.{
            .color_attachments = &.{.{ .target = .{ .offscreen = target.target }, .clear_value = null }},
            .depth_stencil_attachment = null,
            .sampled_targets = &.{source.target},
            .size = target.size,
        });
        defer cmd_buffer.endRenderPass();
        try cmd_buffer.bindPipeline(self.up);
        const params: Params = .{
            .source_index = try cmd_buffer.offscreenTextureIndex(source.target),
            .sampler_index = sampler_index,
            .texel = texelOf(source.size),
            .first = 0,
            .lit = 0,
            .light_index = 0,
            .mask_index = 0,
            .threshold = 0,
        };
        try cmd_buffer.setShaderConstants(self.pipeline_layout, 0, std.mem.asBytes(&params));
        try cmd_buffer.draw(3, 1, 0, 0);
    }
    return levels[0].target;
}

fn texelOf(size: math.Size2Du) [2]f32 {
    return .{ 1 / @as(f32, @floatFromInt(size.width)), 1 / @as(f32, @floatFromInt(size.height)) };
}

/// The chain for a scene of `size`, remade when the size changes — the new before the old goes, as
/// the scene images are.
fn levelsFor(self: *BloomPass, size: math.Size2Du) ![]const Level {
    if (self.levels.items.len != 0 and self.levels_size.width == size.width and self.levels_size.height == size.height) return self.levels.items;
    var made: std.ArrayList(Level) = .empty;
    errdefer {
        for (made.items) |level| self.gpu.destroyOffscreenTarget(level.target);
        made.deinit(self.allocator);
    }
    var level_size = size;
    for (0..countLevels(size)) |_| {
        level_size = .{ .width = @max(1, level_size.width / 2), .height = @max(1, level_size.height / 2) };
        const target = try self.gpu.createOffscreenTarget(.{ .size = level_size, .format = .{ .color = LightPass.image_format }, .sampled = true });
        made.append(self.allocator, .{ .target = target, .size = level_size }) catch |err| {
            self.gpu.destroyOffscreenTarget(target);
            return err;
        };
    }
    self.destroyLevels();
    self.levels.deinit(self.allocator);
    self.levels = made;
    self.levels_size = size;
    return self.levels.items;
}

fn destroyLevels(self: *BloomPass) void {
    for (self.levels.items) |level| self.gpu.destroyOffscreenTarget(level.target);
    self.levels.clearRetainingCapacity();
}

fn createPipeline(gpu: Gpu.Context, layout: Gpu.PipelineLayout.Handle, comptime fragment: []const u8, blend: ?Gpu.Pipeline.BlendState) !Gpu.Pipeline.Handle {
    const vertex_code: []const u32 = @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("fullscreen_vert_shader")));
    const fragment_code: []const u32 = @alignCast(comptime std.mem.bytesAsSlice(u32, fragment));
    return gpu.createGraphicsPipeline(.{
        .layout = layout,
        .color_formats = &.{LightPass.image_format},
        .depth_format = null,
        .depth_state = null,
        .blend = blend,
        .vertex_shader = .{ .code = vertex_code },
        .fragment_shader = .{ .code = fragment_code },
        .vertex_layout = .{ .stride = 0, .attributes = &.{} },
    });
}

test "a chain has a level for each halving of the shorter side, up to six, and at least one" {
    try std.testing.expectEqual(@as(u32, 4), countLevels(.{ .width = 32, .height = 16 }));
    try std.testing.expectEqual(@as(u32, 6), countLevels(.{ .width = 1920, .height = 1080 }));
    try std.testing.expectEqual(@as(u32, 1), countLevels(.{ .width = 1, .height = 1 }));
    try std.testing.expectEqual(@as(u32, 1), countLevels(.{ .width = 3, .height = 2 }));
}
