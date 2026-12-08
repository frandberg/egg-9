//! Compute: a pipeline dispatched in groups of the size its SPIR-V declares, writing what it reaches by
//! address, a pass after it reading what it wrote, and every refusal by name.

const std = @import("std");
const gpu_parts = @import("gpu_parts");
const Gpu = @import("core").Gpu;
const harness = @import("harness.zig");

/// What the converter writes for `layout(local_size_x = 64) in;` and constants of a buffer's address, a
/// count and an addend: the kernel writing `index * 2 + addend` where a thread's index is below the count,
/// and adding one to a counter for each.
const write_msl =
    \\#include <metal_stdlib>
    \\using namespace metal;
    \\struct Constants { device uint* out; device atomic_uint* counter; uint count; uint addend; };
    \\kernel void main0(constant Constants& c [[buffer(0)]], uint3 id [[thread_position_in_grid]]) {
    \\    if (id.x >= c.count) return;
    \\    c.out[id.x] = id.x * 2 + c.addend;
    \\    atomic_fetch_add_explicit(c.counter, 1u, memory_order_relaxed);
    \\}
;
/// Each element of one buffer, plus one, into another.
const add_msl =
    \\#include <metal_stdlib>
    \\using namespace metal;
    \\struct Constants { device uint* from; device uint* to; uint count; };
    \\kernel void main0(constant Constants& c [[buffer(0)]], uint3 id [[thread_position_in_grid]]) {
    \\    if (id.x >= c.count) return;
    \\    c.to[id.x] = c.from[id.x] + 1;
    \\}
;
const group = gpu_parts.spirv.makeTestModule(.{ 64, 1, 1 });
/// A graphics pipeline's two stages, for binding where a compute pipeline is wanted.
const vertex_msl =
    \\#include <metal_stdlib>
    \\using namespace metal;
    \\vertex float4 main0(uint index [[vertex_id]]) { return float4(float(index & 1), float(index >> 1), 0, 1); }
;
const fragment_msl =
    \\#include <metal_stdlib>
    \\using namespace metal;
    \\fragment float4 main0() { return float4(1); }
;

const WriteConstants = extern struct { out: u64, counter: u64, count: u32, addend: u32 };
const AddConstants = extern struct { from: u64, to: u64, count: u32, _: u32 = 0 };

fn makeLayout(gpu: Gpu.Context, size: u32) !Gpu.PipelineLayout.Handle {
    return gpu.createPipelineLayout(.{ .shader_constants = &.{.{ .size = size, .visibility = .{ .compute = true } }} });
}

// A dispatch that wrote nothing, or wrote some threads' and not others' — a group size the dispatch did
// not take from the shader — reads back wrong; the counter says every thread below the count ran once.
test "a dispatch writes what each thread computes, each thread once, in groups of the size its shader declares" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    if (!gpu.limits().compute) return error.SkipZigTest;
    const layout = try makeLayout(gpu, @sizeOf(WriteConstants));
    defer gpu.destroyPipelineLayout(layout);
    const pipeline = try gpu.createComputePipeline(.{ .layout = layout, .shader = .{ .spirv = &group, .msl = write_msl } });
    defer gpu.destroyPipeline(pipeline);
    // 1000 threads: 16 groups of 64, the last 24 past the count.
    const count = 1000;
    const out = try gpu.createReadbackBuffer(count * 4);
    defer gpu.destroyBuffer(out);
    const counter = try gpu.createReadbackBuffer(16);
    defer gpu.destroyBuffer(counter);

    const frame = try backend.beginRendering();
    errdefer harness.abandonFrame(backend);
    const cmd = try frame.commandBuffer();
    try cmd.beginComputePass(.{ .writes = &.{ .{ .buffer = out }, .{ .buffer = counter } } });
    try cmd.bindPipeline(pipeline);
    const constants: WriteConstants = .{ .out = try cmd.gpuAddress(out), .counter = try cmd.gpuAddress(counter), .count = count, .addend = 7 };
    try cmd.setShaderConstants(layout, 0, std.mem.asBytes(&constants));
    try cmd.dispatch(16, 1, 1);
    cmd.endComputePass();
    try backend.endRendering();
    try backend.submit();

    const written: []align(1) const u32 = std.mem.bytesAsSlice(u32, try gpu.readbackBytes(out));
    for (written, 0..) |value, index| try std.testing.expectEqual(@as(u32, @intCast(index * 2 + 7)), value);
    try std.testing.expectEqual(@as(u32, count), std.mem.readInt(u32, (try gpu.readbackBytes(counter))[0..4], .little));
}

// A pass reading what one before it wrote, ordered by what each names: run beside it, the second reads
// what the buffer held before — the last frame's — and adds one to that. Over several frames at depths
// one and three, each frame's first pass writing a new addend.
test "a pass reads what the pass before it wrote, frame after frame" {
    inline for (.{ 1, 3 }) |depth| {
        const backend = try harness.device(harness.headless(depth));
        const gpu = backend.gpuContext();
        if (!gpu.limits().compute) return error.SkipZigTest;
        const write_layout = try makeLayout(gpu, @sizeOf(WriteConstants));
        defer gpu.destroyPipelineLayout(write_layout);
        const add_layout = try makeLayout(gpu, @sizeOf(AddConstants));
        defer gpu.destroyPipelineLayout(add_layout);
        const write = try gpu.createComputePipeline(.{ .layout = write_layout, .shader = .{ .spirv = &group, .msl = write_msl } });
        defer gpu.destroyPipeline(write);
        const add = try gpu.createComputePipeline(.{ .layout = add_layout, .shader = .{ .spirv = &group, .msl = add_msl } });
        defer gpu.destroyPipeline(add);
        const count = 4096;
        const middle = try gpu.createStaticBuffer(.storage, count * 4);
        defer gpu.destroyBuffer(middle);
        const counter = try gpu.createStaticBuffer(.storage, 16);
        defer gpu.destroyBuffer(counter);
        const out = try gpu.createReadbackBuffer(count * 4);
        defer gpu.destroyBuffer(out);

        for (0..6) |frame_number| {
            const addend: u32 = @intCast(frame_number * 1000);
            const frame = try backend.beginRendering();
            errdefer harness.abandonFrame(backend);
            const cmd = try frame.commandBuffer();
            try cmd.beginComputePass(.{ .writes = &.{ .{ .buffer = middle }, .{ .buffer = counter } } });
            try cmd.bindPipeline(write);
            const writing: WriteConstants = .{ .out = try cmd.gpuAddress(middle), .counter = try cmd.gpuAddress(counter), .count = count, .addend = addend };
            try cmd.setShaderConstants(write_layout, 0, std.mem.asBytes(&writing));
            try cmd.dispatch(count / 64, 1, 1);
            cmd.endComputePass();
            try cmd.beginComputePass(.{ .reads = &.{.{ .buffer = middle }}, .writes = &.{.{ .buffer = out }} });
            try cmd.bindPipeline(add);
            const adding: AddConstants = .{ .from = try cmd.gpuAddress(middle), .to = try cmd.gpuAddress(out), .count = count };
            try cmd.setShaderConstants(add_layout, 0, std.mem.asBytes(&adding));
            try cmd.dispatch(count / 64, 1, 1);
            cmd.endComputePass();
            try backend.endRendering();
            try backend.submit();
            const read: []align(1) const u32 = std.mem.bytesAsSlice(u32, try gpu.readbackBytes(out));
            for (read, 0..) |value, index| try std.testing.expectEqual(@as(u32, @intCast(index * 2)) + addend + 1, value);
        }
    }
}

test "a compute shader with no code or no group size, a dispatch outside a pass or with no pipeline, a pass inside another, a pipeline of the other kind, and a resource that is none are refused by name" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    if (!gpu.limits().compute) return error.SkipZigTest;
    const layout = try makeLayout(gpu, @sizeOf(WriteConstants));
    defer gpu.destroyPipelineLayout(layout);
    try std.testing.expectError(error.ComputeShaderCodeMissing, gpu.createComputePipeline(.{ .layout = layout, .shader = .{ .spirv = &group, .msl = "" } }));
    try std.testing.expectError(error.ComputeShaderInvalid, gpu.createComputePipeline(.{ .layout = layout, .shader = .{ .spirv = &gpu_parts.spirv.makeTestModule(null), .msl = write_msl } }));
    const pipeline = try gpu.createComputePipeline(.{ .layout = layout, .shader = .{ .spirv = &group, .msl = write_msl } });
    defer gpu.destroyPipeline(pipeline);
    const target = try gpu.createOffscreenTarget(.{ .size = .{ .width = 4, .height = 4 }, .format = .{ .color = .r8g8b8a8_unorm } });
    defer gpu.destroyOffscreenTarget(target);
    const gone = try gpu.createStaticBuffer(.storage, 16);
    gpu.destroyBuffer(gone);

    const frame = try backend.beginRendering();
    errdefer harness.abandonFrame(backend);
    const cmd = try frame.commandBuffer();
    try std.testing.expectError(error.ComputePassInactive, cmd.dispatch(1, 1, 1));
    try std.testing.expectError(error.BufferNotFound, cmd.beginComputePass(.{ .reads = &.{.{ .buffer = gone }} }));
    const graphics = try gpu.createGraphicsPipeline(.{
        .layout = layout,
        .primitives = .{ .vertices = .{ .shader = .{ .spirv = &.{}, .msl = vertex_msl }, .layout = .{ .stride = 0, .attributes = &.{} } } },
        .fragment_shader = .{ .spirv = &.{}, .msl = fragment_msl },
        .color_formats = &.{.r8g8b8a8_unorm},
    });
    defer gpu.destroyPipeline(graphics);
    try cmd.beginComputePass(.{});
    try std.testing.expectError(error.PipelineNotFound, cmd.dispatch(1, 1, 1));
    try std.testing.expectError(error.PipelineKindInvalid, cmd.bindPipeline(graphics));
    try std.testing.expectError(error.ComputePassAlreadyActive, cmd.beginComputePass(.{}));
    try std.testing.expectError(error.ComputePassAlreadyActive, cmd.beginRenderPass(.{ .color_attachments = &.{.{ .target = .{ .offscreen = target }, .clear_value = null }}, .depth_stencil_attachment = null, .size = .{ .width = 4, .height = 4 } }));
    try std.testing.expectError(error.RenderPassInactive, cmd.draw(3, 1, 0, 0));
    cmd.endComputePass();
    try cmd.beginRenderPass(.{ .color_attachments = &.{.{ .target = .{ .offscreen = target }, .clear_value = null }}, .depth_stencil_attachment = null, .size = .{ .width = 4, .height = 4 } });
    try std.testing.expectError(error.RenderPassAlreadyActive, cmd.beginComputePass(.{}));
    try std.testing.expectError(error.PipelineKindInvalid, cmd.bindPipeline(pipeline));
    cmd.endRenderPass();
    try backend.endRendering();
    try backend.submit();
}
