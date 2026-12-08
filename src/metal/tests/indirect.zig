//! Draws whose arguments a dispatch wrote, a buffer cleared between frames, and every refusal by name.

const std = @import("std");
const math = @import("math");
const gpu_parts = @import("gpu_parts");
const Gpu = @import("core").Gpu;
const harness = @import("harness.zig");

const size = math.Size2Du{ .width = 16, .height = 2 };
const format: Gpu.Format.Color = .r8g8b8a8_unorm;
const group = gpu_parts.spirv.makeTestModule(.{ 64, 1, 1 });

/// One thread of the first group writes the draw's other arguments; each of `count` threads adds one to
/// its instance count, word 1 — so the count is what ran, and accumulates unless it is cleared.
const count_msl =
    \\#include <metal_stdlib>
    \\using namespace metal;
    \\struct Constants { device uint* args; uint count; };
    \\kernel void main0(constant Constants& c [[buffer(0)]], uint3 id [[thread_position_in_grid]]) {
    \\    if (id.x == 0) { c.args[0] = 6; c.args[2] = 0; c.args[3] = 0; c.args[4] = 0; }
    \\    if (id.x < c.count) atomic_fetch_add_explicit((device atomic_uint*)&c.args[1], 1u, memory_order_relaxed);
    \\}
;
/// Instance `i` a quad over column `i` of a 16-wide target, of six vertices — drawn directly or through
/// the indices 0 to 5.
const column_msl =
    \\#include <metal_stdlib>
    \\using namespace metal;
    \\vertex float4 main0(uint v [[vertex_id]], uint i [[instance_id]]) {
    \\    const float2 corners[6] = { float2(0, 0), float2(1, 0), float2(1, 1), float2(1, 1), float2(0, 1), float2(0, 0) };
    \\    float2 corner = corners[v];
    \\    return float4((float(i) + corner.x) / 8.0 - 1.0, corner.y * 2.0 - 1.0, 0, 1);
    \\}
;
const white_msl =
    \\#include <metal_stdlib>
    \\using namespace metal;
    \\fragment float4 main0() { return float4(1); }
;

const Scene = struct {
    gpu: Gpu.Context,
    compute_layout: Gpu.PipelineLayout.Handle,
    count: Gpu.Pipeline.Handle,
    draw_layout: Gpu.PipelineLayout.Handle,
    columns: Gpu.Pipeline.Handle,
    arguments: Gpu.Buffer.Handle,
    indices: Gpu.Buffer.Handle,
    target: Gpu.OffscreenTarget.Handle,
    readback: Gpu.Buffer.Handle,

    const Constants = extern struct { args: u64, count: u32, _: u32 = 0 };

    fn init(gpu: Gpu.Context) !Scene {
        const compute_layout = try gpu.createPipelineLayout(.{ .shader_constants = &.{.{ .size = @sizeOf(Constants), .visibility = .{ .compute = true } }} });
        const count = try gpu.createComputePipeline(.{ .layout = compute_layout, .shader = .{ .spirv = &group, .msl = count_msl } });
        const draw_layout = try gpu.createPipelineLayout(.{});
        const columns = try gpu.createGraphicsPipeline(.{
            .layout = draw_layout,
            .primitives = .{ .vertices = .{ .shader = .{ .spirv = &.{}, .msl = column_msl }, .layout = .{ .stride = 0, .attributes = &.{} } } },
            .fragment_shader = .{ .spirv = &.{}, .msl = white_msl },
            .color_formats = &.{format},
        });
        const arguments = try gpu.createStaticBuffer(.storage, 32);
        const indices = try gpu.createStaticBuffer(.index, 6 * 4);
        const ticket = gpu.pendingUploadTicket();
        try gpu.uploadBufferSlice(u32, indices, 0, &.{ 0, 1, 2, 3, 4, 5 });
        try gpu.waitForUploads(ticket);
        const target = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = format }, .readable = true });
        const readback = try gpu.createReadbackBuffer(Gpu.OffscreenTarget.computeReadbackSize(size, .{ .color = format }).?);
        return .{ .gpu = gpu, .compute_layout = compute_layout, .count = count, .draw_layout = draw_layout, .columns = columns, .arguments = arguments, .indices = indices, .target = target, .readback = readback };
    }

    fn deinit(self: Scene) void {
        const gpu = self.gpu;
        gpu.destroyBuffer(self.readback);
        gpu.destroyOffscreenTarget(self.target);
        gpu.destroyBuffer(self.indices);
        gpu.destroyBuffer(self.arguments);
        gpu.destroyPipeline(self.columns);
        gpu.destroyPipelineLayout(self.draw_layout);
        gpu.destroyPipeline(self.count);
        gpu.destroyPipelineLayout(self.compute_layout);
    }

    /// The arguments cleared, `count` threads counting the instances, and the columns drawn through
    /// them — indexed or not; how many of the 16 are lit.
    fn drawCounted(self: Scene, backend: anytype, count: u32, indexed: bool) !usize {
        const frame = try backend.beginRendering();
        errdefer harness.abandonFrame(backend);
        const cmd = try frame.commandBuffer();
        try cmd.clearBuffer(self.arguments, 0, 32);
        try cmd.beginComputePass(.{ .writes = &.{.{ .buffer = self.arguments }} });
        try cmd.bindPipeline(self.count);
        const constants: Constants = .{ .args = try cmd.gpuAddress(self.arguments), .count = count };
        try cmd.setShaderConstants(self.compute_layout, 0, std.mem.asBytes(&constants));
        try cmd.dispatch(1, 1, 1);
        cmd.endComputePass();
        try cmd.beginRenderPass(.{
            .color_attachments = &.{.{ .target = .{ .offscreen = self.target }, .clear_value = .{ .float = .{ 0, 0, 0, 1 } } }},
            .depth_stencil_attachment = null,
            .size = size,
        });
        try cmd.bindPipeline(self.columns);
        if (indexed) {
            try cmd.bindIndexBuffer(self.indices, 0, .u32);
            try cmd.drawIndexedIndirect(self.arguments, 0);
        } else try cmd.drawIndirect(self.arguments, 0);
        cmd.endRenderPass();
        try cmd.copyOffscreenTargetToBuffer(self.target, self.readback);
        try backend.endRendering();
        try backend.submit();
        const pixels = try self.gpu.readbackBytes(self.readback);
        var lit: usize = 0;
        for (0..size.width) |column| {
            if (pixels[column * 4] == 255) lit += 1;
        }
        return lit;
    }
};

// A draw reading its instance count as recorded — before the dispatch ran — draws none, and one reading
// it without the clear draws the last frame's count as well: so each frame lights exactly as many
// columns as threads it counted, drawn either way.
test "a draw takes the instance count a dispatch wrote, cleared each frame, indexed or not" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    if (!gpu.limits().compute) return error.SkipZigTest;
    const scene = try Scene.init(gpu);
    defer scene.deinit();
    for ([_]u32{ 5, 11, 3, 16 }) |count| {
        try std.testing.expectEqual(@as(usize, count), try scene.drawCounted(backend, count, false));
        try std.testing.expectEqual(@as(usize, count), try scene.drawCounted(backend, count, true));
    }
}

test "an indirect draw outside a pass, from a buffer of no address or past its end, or indexed with no index buffer, and a clear inside a pass or past a buffer's end are refused by name" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    if (!gpu.limits().compute) return error.SkipZigTest;
    const scene = try Scene.init(gpu);
    defer scene.deinit();
    const frame = try backend.beginRendering();
    errdefer harness.abandonFrame(backend);
    const cmd = try frame.commandBuffer();
    try std.testing.expectError(error.RenderPassInactive, cmd.drawIndirect(scene.arguments, 0));
    try std.testing.expectError(error.BufferRangeOutOfBounds, cmd.clearBuffer(scene.arguments, 16, 32));
    try cmd.beginComputePass(.{});
    try std.testing.expectError(error.ComputePassStillActive, cmd.clearBuffer(scene.arguments, 0, 32));
    try std.testing.expectError(error.ComputePassStillActive, cmd.copyOffscreenTargetToBuffer(scene.target, scene.readback));
    cmd.endComputePass();
    try cmd.beginRenderPass(.{
        .color_attachments = &.{.{ .target = .{ .offscreen = scene.target }, .clear_value = .{ .float = .{ 0, 0, 0, 1 } } }},
        .depth_stencil_attachment = null,
        .size = size,
    });
    try cmd.bindPipeline(scene.columns);
    try std.testing.expectError(error.IndirectBufferInvalid, cmd.drawIndirect(scene.indices, 0));
    try std.testing.expectError(error.IndirectBufferInvalid, cmd.drawIndirect(scene.arguments, 24));
    try std.testing.expectError(error.BufferNotFound, cmd.drawIndexedIndirect(scene.arguments, 0));
    try std.testing.expectError(error.RenderPassStillActive, cmd.clearBuffer(scene.arguments, 0, 32));
    cmd.endRenderPass();
    try backend.endRendering();
    try backend.submit();
}
