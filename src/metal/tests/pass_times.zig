//! A pass's time on the GPU: recorded into the slot its pass names, read once its frame has finished,
//! the newest such frame's, and every refusal by name.

const std = @import("std");
const math = @import("math");
const Gpu = @import("core").Gpu;
const harness = @import("harness.zig");

const size = math.Size2Du{ .width = 512, .height = 512 };
const format: Gpu.Format.Color = .r8g8b8a8_unorm;

// A triangle over the whole target, and a fragment stage with some arithmetic in it, so each draw
// costs a measurable time.
const vertex_msl =
    \\#include <metal_stdlib>
    \\using namespace metal;
    \\struct Out { float4 position [[position]]; };
    \\vertex Out main0(uint vertex_index [[vertex_id]]) {
    \\    Out out;
    \\    float2 corner = float2(float((vertex_index << 1) & 2), float(vertex_index & 2));
    \\    out.position = float4(corner * 2.0 - 1.0, 0, 1);
    \\    return out;
    \\}
;
const fragment_msl =
    \\#include <metal_stdlib>
    \\using namespace metal;
    \\fragment float4 main0(float4 position [[position]]) {
    \\    float value = position.x * 0.001;
    \\    for (int step = 0; step < 64; step++) value = fract(sin(value * 12.9898 + float(step)) * 43758.5453);
    \\    return float4(value * 0.001, 0, 0, 1);
    \\}
;

const Scene = struct {
    gpu: Gpu.Context,
    target: Gpu.OffscreenTarget.Handle,
    layout: Gpu.PipelineLayout.Handle,
    pipeline: Gpu.Pipeline.Handle,

    fn init(gpu: Gpu.Context) !Scene {
        const target = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = format } });
        errdefer gpu.destroyOffscreenTarget(target);
        const layout = try gpu.createPipelineLayout(.{});
        errdefer gpu.destroyPipelineLayout(layout);
        // Blended, so a tiled GPU cannot skip a draw another hides.
        const pipeline = try gpu.createGraphicsPipeline(.{
            .layout = layout,
            .primitives = .{ .vertices = .{ .shader = .{ .spirv = &.{}, .msl = vertex_msl }, .layout = .{ .stride = 0, .attributes = &.{} } } },
            .fragment_shader = .{ .spirv = &.{}, .msl = fragment_msl },
            .color_formats = &.{format},
            .blend = .additive,
        });
        return .{ .gpu = gpu, .target = target, .layout = layout, .pipeline = pipeline };
    }

    fn deinit(self: Scene) void {
        self.gpu.destroyPipeline(self.pipeline);
        self.gpu.destroyPipelineLayout(self.layout);
        self.gpu.destroyOffscreenTarget(self.target);
    }

    /// A pass drawing the triangle `draws` times, timed into `timed`.
    fn pass(self: Scene, cmd: anytype, timed: ?Gpu.PassTimes.Slot, draws: u32) !void {
        try cmd.beginRenderPass(.{
            .color_attachments = &.{.{ .target = .{ .offscreen = self.target }, .clear_value = .{ .float = .{ 0, 0, 0, 1 } } }},
            .depth_stencil_attachment = null,
            .size = size,
            .timed = timed,
        });
        defer cmd.endRenderPass();
        try cmd.bindPipeline(self.pipeline);
        for (0..draws) |_| try cmd.draw(3, 1, 0, 0);
    }
};

// A slot no pass named reads none; a time read before its frame finished would be a sample not yet
// written.
test "a timed pass reads its time once its frame has finished, and a slot no pass named reads none" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    if (!gpu.limits().pass_times) return error.SkipZigTest;
    try backend.waitIdle();
    const scene = try Scene.init(gpu);
    defer scene.deinit();
    const times = try gpu.createPassTimes(.{ .count = 3 });
    defer gpu.destroyPassTimes(times);

    var out: [3]?std.Io.Duration = .{ null, null, null };
    try std.testing.expectEqual(null, try gpu.readPassTimes(times, &out));

    const frame = try backend.beginRendering();
    errdefer harness.abandonFrame(backend);
    const cmd = try frame.commandBuffer();
    try scene.pass(cmd, .{ .times = times, .index = 0 }, 1);
    try scene.pass(cmd, .{ .times = times, .index = 2 }, 256);
    try std.testing.expectEqual(null, try gpu.readPassTimes(times, &out));
    try backend.endRendering();
    try backend.submit();
    const ticket = backend.graphics.pendingValue() - 1;
    // Read at once, while the frame most likely still runs: a time read then is one only if the frame
    // had finished.
    if (try gpu.readPassTimes(times, &out) != null) try std.testing.expect(backend.graphics.completedValue() >= ticket);
    try backend.waitIdle();

    try std.testing.expect(try gpu.readPassTimes(times, &out) != null);
    try std.testing.expect(out[0] != null and out[0].?.nanoseconds > 0);
    try std.testing.expectEqual(null, out[1]);
    try std.testing.expect(out[2] != null and out[2].?.nanoseconds > 0);
}

// Times that measured nothing — the same for any pass — would pass the test above; these must grow
// with the work.
test "a pass drawing sixty-four times reads longer than one drawing once" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    if (!gpu.limits().pass_times) return error.SkipZigTest;
    const scene = try Scene.init(gpu);
    defer scene.deinit();
    const times = try gpu.createPassTimes(.{ .count = 2 });
    defer gpu.destroyPassTimes(times);

    const frame = try backend.beginRendering();
    errdefer harness.abandonFrame(backend);
    const cmd = try frame.commandBuffer();
    try scene.pass(cmd, .{ .times = times, .index = 0 }, 1);
    try scene.pass(cmd, .{ .times = times, .index = 1 }, 64);
    try backend.endRendering();
    try backend.submit();
    try backend.waitIdle();

    var out: [2]?std.Io.Duration = undefined;
    _ = (try gpu.readPassTimes(times, &out)).?;
    try std.testing.expect(out[1].?.nanoseconds > 4 * out[0].?.nanoseconds);
}

// The newest finished frame is the one read: an older frame's slot would read a pass this one did not
// run, and a canceled frame's samples were never written.
test "the newest finished frame is read, what it did not name reads none, and a canceled frame is not read" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    if (!gpu.limits().pass_times) return error.SkipZigTest;
    const scene = try Scene.init(gpu);
    defer scene.deinit();
    const times = try gpu.createPassTimes(.{ .count = 2 });
    defer gpu.destroyPassTimes(times);

    var numbers: [2]u64 = undefined;
    for (&numbers, [_]u32{ 0, 1 }) |*number, index| {
        const frame = try backend.beginRendering();
        errdefer harness.abandonFrame(backend);
        try scene.pass(try frame.commandBuffer(), .{ .times = times, .index = index }, 1);
        try backend.endRendering();
        try backend.submit();
        try backend.waitIdle();
        var out: [2]?std.Io.Duration = undefined;
        number.* = (try gpu.readPassTimes(times, &out)).?;
    }
    try std.testing.expect(numbers[1] > numbers[0]);

    var out: [2]?std.Io.Duration = undefined;
    try std.testing.expectEqual(numbers[1], try gpu.readPassTimes(times, &out));
    try std.testing.expectEqual(null, out[0]);
    try std.testing.expect(out[1] != null);

    const canceled = try backend.beginRendering();
    errdefer harness.abandonFrame(backend);
    try scene.pass(try canceled.commandBuffer(), .{ .times = times, .index = 0 }, 1);
    backend.cancelFrame();
    // A frame naming nothing, on the canceled one's slot: what the canceled frame named is not its.
    _ = try backend.beginRendering();
    try backend.endRendering();
    try backend.submit();
    try backend.waitIdle();
    try std.testing.expectEqual(numbers[1], try gpu.readPassTimes(times, &out));
}

// A program running frames ahead of the GPU reuses each slot as soon as its frame finishes: read after
// its next submit, the frame would always be gone. At a depth of one the slot is reused by the very
// next frame.
test "a finished frame's times are kept when its slot is recorded again" {
    const backend = try harness.device(harness.headless(1));
    const gpu = backend.gpuContext();
    if (!gpu.limits().pass_times) return error.SkipZigTest;
    const scene = try Scene.init(gpu);
    defer scene.deinit();
    const times = try gpu.createPassTimes(.{ .count = 2 });
    defer gpu.destroyPassTimes(times);

    var out: [2]?std.Io.Duration = undefined;
    const first = first: {
        const frame = try backend.beginRendering();
        errdefer harness.abandonFrame(backend);
        try scene.pass(try frame.commandBuffer(), .{ .times = times, .index = 0 }, 1);
        try backend.endRendering();
        try backend.submit();
        try backend.waitIdle();
        break :first (try gpu.readPassTimes(times, &out)).?;
    };

    const frame = try backend.beginRendering();
    errdefer harness.abandonFrame(backend);
    try scene.pass(try frame.commandBuffer(), .{ .times = times, .index = 1 }, 1);
    try std.testing.expectEqual(first, try gpu.readPassTimes(times, &out));
    try std.testing.expect(out[0] != null);
    try std.testing.expectEqual(null, out[1]);
    try backend.endRendering();
    try backend.submit();
}

test "a set of no slots, an output of another length, a slot past the set, a slot named twice and a destroyed set are refused" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    if (!gpu.limits().pass_times) return error.SkipZigTest;
    const scene = try Scene.init(gpu);
    defer scene.deinit();

    try std.testing.expectError(error.PassTimesCountInvalid, gpu.createPassTimes(.{ .count = 0 }));
    const times = try gpu.createPassTimes(.{ .count = 2 });
    var short: [1]?std.Io.Duration = undefined;
    try std.testing.expectError(error.PassTimesOutputInvalid, gpu.readPassTimes(times, &short));

    const frame = try backend.beginRendering();
    errdefer harness.abandonFrame(backend);
    const cmd = try frame.commandBuffer();
    try std.testing.expectError(error.PassTimesSlotOutOfRange, scene.pass(cmd, .{ .times = times, .index = 2 }, 1));
    try scene.pass(cmd, .{ .times = times, .index = 1 }, 1);
    try std.testing.expectError(error.PassTimesSlotRepeated, scene.pass(cmd, .{ .times = times, .index = 1 }, 1));
    gpu.destroyPassTimes(times);
    try std.testing.expectError(error.PassTimesNotFound, scene.pass(cmd, .{ .times = times, .index = 0 }, 1));
    try backend.endRendering();
    try backend.submit();

    var out: [2]?std.Io.Duration = undefined;
    try std.testing.expectError(error.PassTimesNotFound, gpu.readPassTimes(times, &out));
}
