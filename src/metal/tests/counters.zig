//! Counters: what a frame's shaders add into them read once the frame has finished, from zero each
//! frame, the newest such frame's, and every refusal by name.

const std = @import("std");
const gpu_parts = @import("gpu_parts");
const Gpu = @import("core").Gpu;
const harness = @import("harness.zig");

/// What the converter writes for `layout(local_size_x = 64) in;` and constants of the counters' address
/// and a count: each thread below the count adding one to the first counter and its index to the second.
const count_msl =
    \\#include <metal_stdlib>
    \\using namespace metal;
    \\struct Constants { device atomic_uint* counters; uint count; uint _pad; };
    \\kernel void main0(constant Constants& c [[buffer(0)]], uint3 id [[thread_position_in_grid]]) {
    \\    if (id.x >= c.count) return;
    \\    atomic_fetch_add_explicit(&c.counters[0], 1u, memory_order_relaxed);
    \\    atomic_fetch_add_explicit(&c.counters[1], id.x, memory_order_relaxed);
    \\}
;
const group = gpu_parts.spirv.makeTestModule(.{ 64, 1, 1 });

const Constants = extern struct { counters: u64, count: u32, _: u32 = 0 };

const Counting = struct {
    gpu: Gpu.Context,
    layout: Gpu.PipelineLayout.Handle,
    pipeline: Gpu.Pipeline.Handle,

    fn init(gpu: Gpu.Context) !Counting {
        const layout = try gpu.createPipelineLayout(.{ .shader_constants = &.{.{ .size = @sizeOf(Constants), .visibility = .{ .compute = true } }} });
        errdefer gpu.destroyPipelineLayout(layout);
        const pipeline = try gpu.createComputePipeline(.{ .layout = layout, .shader = .{ .spirv = &group, .msl = count_msl } });
        return .{ .gpu = gpu, .layout = layout, .pipeline = pipeline };
    }

    fn deinit(self: Counting) void {
        self.gpu.destroyPipeline(self.pipeline);
        self.gpu.destroyPipelineLayout(self.layout);
    }

    /// A dispatch counting `count` threads into `counters`, in the frame `cmd` records.
    fn dispatch(self: Counting, cmd: anytype, counters: Gpu.Counters.Handle, count: u32) !void {
        try cmd.beginComputePass(.{});
        defer cmd.endComputePass();
        try cmd.bindPipeline(self.pipeline);
        const constants: Constants = .{ .counters = try cmd.countersAddress(counters), .count = count };
        try cmd.setShaderConstants(self.layout, 0, std.mem.asBytes(&constants));
        try cmd.dispatch((count + 63) / 64, 1, 1);
    }

    /// A frame counting `count` threads, submitted and waited for.
    fn frame(self: Counting, backend: anytype, counters: Gpu.Counters.Handle, count: u32) !void {
        const recording = try backend.beginRendering();
        errdefer harness.abandonFrame(backend);
        try self.dispatch(try recording.commandBuffer(), counters, count);
        try backend.endRendering();
        try backend.submit();
        try backend.waitIdle();
    }
};

// A count read before its frame finished would be one not yet added; a frame's count added to the one
// before it would be a slot never zeroed.
test "counters read what a frame's shaders added once it has finished, from zero each frame" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    if (!gpu.limits().counters or !gpu.limits().compute) return error.SkipZigTest;
    const counting = try Counting.init(gpu);
    defer counting.deinit();
    const counters = try gpu.createCounters(.{ .count = 2 });
    defer gpu.destroyCounters(counters);

    var out: [2]u32 = .{ 7, 7 };
    try std.testing.expectEqual(null, try gpu.readCounters(counters, &out));
    try std.testing.expectEqual([2]u32{ 7, 7 }, out);

    const frame = try backend.beginRendering();
    errdefer harness.abandonFrame(backend);
    try counting.dispatch(try frame.commandBuffer(), counters, 100);
    try backend.endRendering();
    try backend.submit();
    const ticket = backend.graphics.pendingValue() - 1;
    if (try gpu.readCounters(counters, &out) != null) try std.testing.expect(backend.graphics.completedValue() >= ticket);
    try backend.waitIdle();
    const first = (try gpu.readCounters(counters, &out)).?;
    // 100 threads, their indices summing to 99 · 100 / 2.
    try std.testing.expectEqual([2]u32{ 100, 4950 }, out);

    // Around the slots and back to the first's: each frame from zero.
    for ([_]u32{ 10, 3, 1, 64 }) |count| {
        try counting.frame(backend, counters, count);
        try std.testing.expect((try gpu.readCounters(counters, &out)).? > first);
        try std.testing.expectEqual([2]u32{ count, count * (count - 1) / 2 }, out);
    }
}

// An older frame's counts, a frame's that never asked for the set, or a canceled frame's never added,
// would each read as the newest.
test "the newest frame that asked is read, past a frame that did not, and a canceled frame is not" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    if (!gpu.limits().counters or !gpu.limits().compute) return error.SkipZigTest;
    const counting = try Counting.init(gpu);
    defer counting.deinit();
    const counters = try gpu.createCounters(.{ .count = 2 });
    defer gpu.destroyCounters(counters);

    var out: [2]u32 = undefined;
    try counting.frame(backend, counters, 5);
    const asked = (try gpu.readCounters(counters, &out)).?;

    _ = try backend.beginRendering();
    try backend.endRendering();
    try backend.submit();
    try backend.waitIdle();
    try std.testing.expectEqual(asked, try gpu.readCounters(counters, &out));
    try std.testing.expectEqual([2]u32{ 5, 10 }, out);

    const canceled = try backend.beginRendering();
    errdefer harness.abandonFrame(backend);
    try counting.dispatch(try canceled.commandBuffer(), counters, 40);
    backend.cancelFrame();
    // A frame asking nothing, on the canceled one's slot: what the canceled frame asked for is not its.
    _ = try backend.beginRendering();
    try backend.endRendering();
    try backend.submit();
    try backend.waitIdle();
    try std.testing.expectEqual(asked, try gpu.readCounters(counters, &out));
    try std.testing.expectEqual([2]u32{ 5, 10 }, out);
}

// A program running frames ahead of the GPU reuses each slot as soon as its frame finishes: read after
// its next submit, the frame would always be gone. At a depth of one the slot is reused by the very next
// frame, which zeroes it.
test "a finished frame's counts are kept when its slot is asked for again" {
    const backend = try harness.device(harness.headless(1));
    const gpu = backend.gpuContext();
    if (!gpu.limits().counters or !gpu.limits().compute) return error.SkipZigTest;
    const counting = try Counting.init(gpu);
    defer counting.deinit();
    const counters = try gpu.createCounters(.{ .count = 2 });
    defer gpu.destroyCounters(counters);

    var out: [2]u32 = undefined;
    try counting.frame(backend, counters, 8);
    const first = (try gpu.readCounters(counters, &out)).?;

    const frame = try backend.beginRendering();
    errdefer harness.abandonFrame(backend);
    try counting.dispatch(try frame.commandBuffer(), counters, 2);
    try std.testing.expectEqual(first, try gpu.readCounters(counters, &out));
    try std.testing.expectEqual([2]u32{ 8, 28 }, out);
    try backend.endRendering();
    try backend.submit();
    try backend.waitIdle();
    try std.testing.expect((try gpu.readCounters(counters, &out)).? > first);
    try std.testing.expectEqual([2]u32{ 2, 1 }, out);
}

test "a set of no counters, an output of another length and a destroyed set are refused" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    if (!gpu.limits().counters) return error.SkipZigTest;

    try std.testing.expectError(error.CountersCountInvalid, gpu.createCounters(.{ .count = 0 }));
    const counters = try gpu.createCounters(.{ .count = 2 });
    var short: [1]u32 = undefined;
    try std.testing.expectError(error.CountersOutputInvalid, gpu.readCounters(counters, &short));

    const frame = try backend.beginRendering();
    errdefer harness.abandonFrame(backend);
    const cmd = try frame.commandBuffer();
    _ = try cmd.countersAddress(counters);
    gpu.destroyCounters(counters);
    try std.testing.expectError(error.CountersNotFound, cmd.countersAddress(counters));
    try backend.endRendering();
    try backend.submit();

    var out: [2]u32 = undefined;
    try std.testing.expectError(error.CountersNotFound, gpu.readCounters(counters, &out));
}
