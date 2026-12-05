//! Bloom: light brighter than a threshold spilling into its surroundings. A dual filter — the scene
//! downsampled into a chain of half-size images, its first level keeping only what is above the
//! threshold, then each level added back into the one above it, blurred as it is enlarged. A
//! renderer's post pass adds level 0 to its scene before exposure and the tonemap. A chain rather than
//! one wide blur: each halving doubles how far a tap reaches for the same cost.
//!
//! **Every renderer's**: the scene is an image, whatever made it. A renderer whose first level reads
//! more than its scene — the 2D one's light image and unlit mask — hands `init` a first downsample of
//! its own, which reads two images more (`shaders/bloom.glsl`).

const std = @import("std");
const math = @import("math");
const core = @import("core");

const Gpu = core.Gpu;
const rendering = core.rendering;
const Frame = rendering.Frame;
const fullscreen = @import("fullscreen.zig");
const shader_code = @import("shader_code.zig");
const display = @import("display.zig");

const BloomPass = @This();

/// At most this many halvings, and none smaller than a pixel: past six the spread is wider than any
/// glow wants, and the levels cost nothing to stop at.
const max_levels = 6;

/// The most render passes a chain runs: each level drawn down into, and all but the last drawn up into.
pub const max_passes = max_levels * 2 - 1;

/// Where a chain's passes record their time on the GPU: a run of `max_passes` slots from `first`, one
/// a pass, in the order they run. A chain of fewer levels leaves the rest unnamed.
pub const Timed = struct {
    times: Gpu.PassTimes.Handle,
    first: u32,
};

/// One level of the chain: an fp16 image, half the size of the one above it.
const Level = struct {
    target: Gpu.OffscreenTarget.Handle,
    size: math.Size2Du,
};

/// What every bloom shader reads (`shaders/bloom.glsl`), push-constant layout.
const Params = extern struct {
    source_index: u32,
    sampler_index: u32,
    texel: [2]f32,
    first: u32,
    extra_index0: u32,
    extra_index1: u32,
    threshold: f32,

    comptime {
        std.debug.assert(@offsetOf(Params, "texel") == 8);
        std.debug.assert(@offsetOf(Params, "threshold") == 28);
        std.debug.assert(@sizeOf(Params) == 32);
    }
};

allocator: std.mem.Allocator,
gpu: Gpu.Context,
/// Linear and clamped: the filter's taps fall between texels and at the edges.
sampler: Gpu.Sampler.Handle,
pipeline_layout: Gpu.PipelineLayout.Handle,
/// The chain's images' format: the scene's, which bloom adds back into.
image_format: Gpu.Format.Color,
/// Writes a level from the one above it, the first from the scene alone.
down: Gpu.Pipeline.Handle,
/// The renderer's own first downsample, reading two images beside the scene; `null` when it has none.
first_down: ?Gpu.Pipeline.Handle,
/// Adds a level, enlarged, into the one above it.
up: Gpu.Pipeline.Handle,
/// The chain for `levels_size`, made the first time a frame blooms and remade when the scene resizes.
levels: std.ArrayList(Level) = .empty,
levels_size: math.Size2Du = .{ .width = 0, .height = 0 },

/// The pass, its chain in `image_format`, and `first_down` — a renderer's own first downsample, reading
/// `bloom.glsl`'s two extra images — or `null` for the plain one alone.
pub fn init(allocator: std.mem.Allocator, gpu: Gpu.Context, image_format: Gpu.Format.Color, first_down: ?Gpu.Pipeline.ShaderCode) Gpu.Context.Error!BloomPass {
    const sampler = try gpu.createSampler(.{ .address_u = .clamp_to_edge, .address_v = .clamp_to_edge });
    errdefer gpu.destroySampler(sampler);
    const pipeline_layout = try gpu.createPipelineLayout(.{ .shader_constants = &.{.{
        .offset = 0,
        .size = @sizeOf(Params),
        .visibility = .{ .fragment = true },
    }} });
    errdefer gpu.destroyPipelineLayout(pipeline_layout);
    const down = try fullscreen.createPipeline(gpu, pipeline_layout, image_format, shader_code.embed("bloom_down_frag"), null);
    errdefer gpu.destroyPipeline(down);
    const own_first: ?Gpu.Pipeline.Handle = if (first_down) |code| try fullscreen.createPipeline(gpu, pipeline_layout, image_format, code, null) else null;
    errdefer if (own_first) |pipeline| gpu.destroyPipeline(pipeline);
    // Added: each level accumulates the blurred levels below it.
    const up = try fullscreen.createPipeline(gpu, pipeline_layout, image_format, shader_code.embed("bloom_up_frag"), .additive);
    return .{ .allocator = allocator, .gpu = gpu, .sampler = sampler, .pipeline_layout = pipeline_layout, .image_format = image_format, .down = down, .first_down = own_first, .up = up };
}

pub fn deinit(self: *BloomPass) void {
    self.destroyLevels();
    self.levels.deinit(self.allocator);
    self.gpu.destroyPipeline(self.up);
    if (self.first_down) |pipeline| self.gpu.destroyPipeline(pipeline);
    self.gpu.destroyPipeline(self.down);
    self.gpu.destroyPipelineLayout(self.pipeline_layout);
    self.gpu.destroySampler(self.sampler);
}

/// How many levels a scene of `size` gets: a halving for each power of two its shorter side has, up to
/// `max_levels`, and at least one.
fn countBloomLevels(size: math.Size2Du) u32 {
    const shorter = @min(size.width, size.height);
    if (shorter < 2) return 1;
    return @min(max_levels, std.math.log2_int(u32, shorter));
}

/// What a post pass adds of bloom: the chain's top level, at its intensity.
pub const Output = struct {
    image: Gpu.OffscreenTarget.Handle,
    intensity: f32,
};

/// Bloom `scene`, of `size`, as `settings` say — keeping what is above its threshold, its first level
/// through the renderer's own downsample, reading `extra` beside it, when `extra` is given — and return
/// what a post pass adds: the chain's top, half the scene's size, at the settings' intensity. `extra`
/// needs the first downsample `init` was given. Each pass timed into `timed`'s run of slots, when given.
pub fn render(self: *BloomPass, frame: Frame, scene: Gpu.OffscreenTarget.Handle, size: math.Size2Du, settings: display.Bloom, extra: ?[2]Gpu.OffscreenTarget.Handle, timed: ?Timed) rendering.CommandBuffer.Error!Output {
    std.debug.assert(extra == null or self.first_down != null);
    const levels = try self.fitLevels(size);
    const cmd_buffer = try frame.commandBuffer();
    const sampler_index = try self.gpu.samplerIndex(self.sampler);

    // Down: the scene into level 0, each level into the next.
    for (levels, 0..) |level, index| {
        const first = index == 0;
        const source = if (first) scene else levels[index - 1].target;
        const source_size = if (first) size else levels[index - 1].size;
        const own = first and extra != null;
        const sampled_own = if (extra) |images| [_]Gpu.OffscreenTarget.Handle{ scene, images[0], images[1] } else [_]Gpu.OffscreenTarget.Handle{ scene, scene, scene };
        const sampled_one = [_]Gpu.OffscreenTarget.Handle{source};
        try cmd_buffer.beginRenderPass(.{
            .color_attachments = &.{.{ .target = .{ .offscreen = level.target }, .clear_value = .{ .float = .{ 0, 0, 0, 1 } } }},
            .depth_stencil_attachment = null,
            .sampled_targets = if (own) &sampled_own else &sampled_one,
            .size = level.size,
            .timed = if (timed) |run| .{ .times = run.times, .index = run.first + @as(u32, @intCast(index)) } else null,
        });
        defer cmd_buffer.endRenderPass();
        try cmd_buffer.bindPipeline(if (own) self.first_down.? else self.down);
        const params: Params = .{
            .source_index = try cmd_buffer.offscreenTextureIndex(source),
            .sampler_index = sampler_index,
            .texel = measureTexel(source_size),
            .first = @intFromBool(first),
            .extra_index0 = if (own) try cmd_buffer.offscreenTextureIndex(extra.?[0]) else 0,
            .extra_index1 = if (own) try cmd_buffer.offscreenTextureIndex(extra.?[1]) else 0,
            .threshold = settings.threshold,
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
            // After the levels' passes down, the first pass up the next slot.
            .timed = if (timed) |run| .{ .times = run.times, .index = run.first + @as(u32, @intCast(levels.len + levels.len - 1 - index)) } else null,
        });
        defer cmd_buffer.endRenderPass();
        try cmd_buffer.bindPipeline(self.up);
        const params: Params = .{
            .source_index = try cmd_buffer.offscreenTextureIndex(source.target),
            .sampler_index = sampler_index,
            .texel = measureTexel(source.size),
            .first = 0,
            .extra_index0 = 0,
            .extra_index1 = 0,
            .threshold = 0,
        };
        try cmd_buffer.setShaderConstants(self.pipeline_layout, 0, std.mem.asBytes(&params));
        try cmd_buffer.draw(3, 1, 0, 0);
    }
    return .{ .image = levels[0].target, .intensity = settings.intensity };
}

fn measureTexel(size: math.Size2Du) [2]f32 {
    return .{ 1 / @as(f32, @floatFromInt(size.width)), 1 / @as(f32, @floatFromInt(size.height)) };
}

/// The chain for a scene of `size`, remade when the size changes — the new before the old goes, as
/// the scene images are.
fn fitLevels(self: *BloomPass, size: math.Size2Du) ![]const Level {
    if (self.levels.items.len != 0 and self.levels_size.eql(size)) return self.levels.items;
    var made: std.ArrayList(Level) = .empty;
    errdefer {
        for (made.items) |level| self.gpu.destroyOffscreenTarget(level.target);
        made.deinit(self.allocator);
    }
    for (1..countBloomLevels(size) + 1) |level| {
        const level_size = Gpu.Texture.computeLevelSize(size, @intCast(level));
        const target = try self.gpu.createOffscreenTarget(.{ .size = level_size, .format = .{ .color = self.image_format }, .sampled = true });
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

test "a chain has a level for each halving of the shorter side, up to six, and at least one" {
    try std.testing.expectEqual(@as(u32, 4), countBloomLevels(.{ .width = 32, .height = 16 }));
    try std.testing.expectEqual(@as(u32, 6), countBloomLevels(.{ .width = 1920, .height = 1080 }));
    try std.testing.expectEqual(@as(u32, 1), countBloomLevels(.{ .width = 1, .height = 1 }));
    try std.testing.expectEqual(@as(u32, 1), countBloomLevels(.{ .width = 3, .height = 2 }));
}
