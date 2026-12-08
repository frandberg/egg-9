//! Mesh shaders: a pipeline whose threadgroups write their own vertices and triangles, drawn as many
//! times as a dispatch counted, its constants reaching the mesh stage, and every refusal by name.

const std = @import("std");
const math = @import("math");
const gpu_parts = @import("gpu_parts");
const Gpu = @import("core").Gpu;
const harness = @import("harness.zig");

const size = math.Size2Du{ .width = 16, .height = 2 };
const format: Gpu.Format.Color = .r8g8b8a8_unorm;
const count_group = gpu_parts.spirv.makeTestModule(.{ 64, 1, 1 });
const mesh_group = gpu_parts.spirv.makeTestModule(.{ 32, 1, 1 });

/// One thread of the first group writes the draw's other two counts; each of `count` threads adds one to
/// its threadgroups along x, word 0 — so the count is what ran.
const count_msl =
    \\#include <metal_stdlib>
    \\using namespace metal;
    \\struct Constants { device uint* args; uint count; };
    \\kernel void main0(constant Constants& c [[buffer(0)]], uint3 id [[thread_position_in_grid]]) {
    \\    if (id.x == 0) { c.args[1] = 1; c.args[2] = 1; }
    \\    if (id.x < c.count) atomic_fetch_add_explicit((device atomic_uint*)&c.args[0], 1u, memory_order_relaxed);
    \\}
;
/// Threadgroup `g` a quad over column `g` of a 16-wide target: four vertices, written by four threads,
/// and two triangles over them — the corners they share written once — in the color its constants say.
const column_msl =
    \\#include <metal_stdlib>
    \\using namespace metal;
    \\struct Vertex { float4 position [[position]]; float4 color [[user(locn0)]]; };
    \\using Mesh = metal::mesh<Vertex, void, 4, 2, topology::triangle>;
    \\struct Constants { float4 color; };
    \\[[mesh]] void main0(Mesh output, constant Constants& c [[buffer(0)]], uint g [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]]) {
    \\    if (t == 0) output.set_primitive_count(2);
    \\    if (t < 4) {
    \\        Vertex v;
    \\        v.position = float4((float(g) + float(t & 1)) / 8.0 - 1.0, float(t >> 1) * 2.0 - 1.0, 0, 1);
    \\        v.color = c.color;
    \\        output.set_vertex(t, v);
    \\    }
    \\    const uchar corners[6] = { 0, 1, 2, 2, 1, 3 };
    \\    if (t < 6) output.set_index(t, corners[t]);
    \\}
;
const color_msl =
    \\#include <metal_stdlib>
    \\using namespace metal;
    \\struct In { float4 color [[user(locn0)]]; };
    \\fragment float4 main0(In in [[stage_in]]) { return in.color; }
;
/// A pipeline of vertices, bound where a mesh one is wanted.
const vertex_msl =
    \\#include <metal_stdlib>
    \\using namespace metal;
    \\vertex float4 main0(uint v [[vertex_id]]) { return float4(float(v & 1), float(v >> 1), 0, 1); }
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
    mesh_layout: Gpu.PipelineLayout.Handle,
    columns: Gpu.Pipeline.Handle,
    arguments: Gpu.Buffer.Handle,
    target: Gpu.OffscreenTarget.Handle,
    readback: Gpu.Buffer.Handle,

    const CountConstants = extern struct { args: u64, count: u32, _: u32 = 0 };
    const MeshConstants = extern struct { color: [4]f32 };

    fn init(gpu: Gpu.Context) !Scene {
        const compute_layout = try gpu.createPipelineLayout(.{ .shader_constants = &.{.{ .size = @sizeOf(CountConstants), .visibility = .{ .compute = true } }} });
        const count = try gpu.createComputePipeline(.{ .layout = compute_layout, .shader = .{ .spirv = &count_group, .msl = count_msl } });
        const mesh_layout = try gpu.createPipelineLayout(.{ .shader_constants = &.{.{ .size = @sizeOf(MeshConstants), .visibility = .{ .mesh = true } }} });
        const columns = try gpu.createGraphicsPipeline(.{
            .layout = mesh_layout,
            .primitives = .{ .mesh = .{ .spirv = &mesh_group, .msl = column_msl } },
            .fragment_shader = .{ .spirv = &.{}, .msl = color_msl },
            .color_formats = &.{format},
        });
        const arguments = try gpu.createStaticBuffer(.storage, 16);
        const target = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = format }, .readable = true });
        const readback = try gpu.createReadbackBuffer(Gpu.OffscreenTarget.computeReadbackSize(size, .{ .color = format }).?);
        return .{ .gpu = gpu, .compute_layout = compute_layout, .count = count, .mesh_layout = mesh_layout, .columns = columns, .arguments = arguments, .target = target, .readback = readback };
    }

    fn deinit(self: Scene) void {
        const gpu = self.gpu;
        gpu.destroyBuffer(self.readback);
        gpu.destroyOffscreenTarget(self.target);
        gpu.destroyBuffer(self.arguments);
        gpu.destroyPipeline(self.columns);
        gpu.destroyPipelineLayout(self.mesh_layout);
        gpu.destroyPipeline(self.count);
        gpu.destroyPipelineLayout(self.compute_layout);
    }

    fn beginPass(self: Scene, cmd: anytype) !void {
        try cmd.beginRenderPass(.{
            .color_attachments = &.{.{ .target = .{ .offscreen = self.target }, .clear_value = .{ .float = .{ 0, 0, 0, 1 } } }},
            .depth_stencil_attachment = null,
            .size = size,
        });
    }

    /// The arguments cleared, `count` threads counting the threadgroups, and the columns drawn through
    /// them in `color`; the target's first row.
    fn drawCounted(self: Scene, backend: anytype, count: u32, color: [4]f32) ![]const u8 {
        const frame = try backend.beginRendering();
        errdefer harness.abandonFrame(backend);
        const cmd = try frame.commandBuffer();
        try cmd.clearBuffer(self.arguments, 0, 16);
        try cmd.beginComputePass(.{ .writes = &.{.{ .buffer = self.arguments }} });
        try cmd.bindPipeline(self.count);
        const counting: CountConstants = .{ .args = try cmd.gpuAddress(self.arguments), .count = count };
        try cmd.setShaderConstants(self.compute_layout, 0, std.mem.asBytes(&counting));
        try cmd.dispatch(1, 1, 1);
        cmd.endComputePass();
        try self.beginPass(cmd);
        try cmd.bindPipeline(self.columns);
        const constants: MeshConstants = .{ .color = color };
        try cmd.setShaderConstants(self.mesh_layout, 0, std.mem.asBytes(&constants));
        try cmd.drawMeshIndirect(self.arguments, 0);
        cmd.endRenderPass();
        try cmd.copyOffscreenTargetToBuffer(self.target, self.readback);
        try backend.endRendering();
        try backend.submit();
        return (try self.gpu.readbackBytes(self.readback))[0 .. size.width * 4];
    }
};

// A draw running a group count of its own, or reading the count before the dispatch wrote it, lights
// the wrong number of columns; a threadgroup's triangles not over its shared corners leave half a
// column dark; constants not reaching the mesh stage draw the columns black. Each is the color pushed,
// its green 0.5 of 255, 127.5, written 128.
test "a mesh pipeline draws as many threadgroups as a dispatch counted, each its own vertices and the triangles over them, in the color its constants say" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    if (!gpu.limits().mesh_shaders or !gpu.limits().compute) return error.SkipZigTest;
    const scene = try Scene.init(gpu);
    defer scene.deinit();
    try std.testing.expectEqual([3]u32{ 32, 1, 1 }, backend.resources.getPipeline(scene.columns).?.mesh_group_size.?);
    for ([_]u32{ 5, 11, 3, 16 }) |count| {
        const row = try scene.drawCounted(backend, count, .{ 1, 0.5, 0, 1 });
        for (0..size.width) |column| {
            const pixel = row[column * 4 ..][0..4].*;
            try std.testing.expectEqual(if (column < count) [4]u8{ 255, 128, 0, 255 } else [4]u8{ 0, 0, 0, 255 }, pixel);
        }
    }
}

test "a mesh pipeline of no code or no group size, a mesh draw outside a pass, with no pipeline or one of vertices bound or from a buffer of no address or past its end, and a draw of vertices with a mesh pipeline bound are refused by name" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    if (!gpu.limits().mesh_shaders or !gpu.limits().compute) return error.SkipZigTest;
    const scene = try Scene.init(gpu);
    defer scene.deinit();
    var desc: Gpu.Pipeline.GraphicsDesc = .{
        .layout = scene.mesh_layout,
        .primitives = .{ .mesh = .{ .spirv = &mesh_group, .msl = "" } },
        .fragment_shader = .{ .spirv = &.{}, .msl = color_msl },
        .color_formats = &.{format},
    };
    try std.testing.expectError(error.MeshShaderCodeMissing, gpu.createGraphicsPipeline(desc));
    const no_group = gpu_parts.spirv.makeTestModule(null);
    desc.primitives = .{ .mesh = .{ .spirv = &no_group, .msl = column_msl } };
    try std.testing.expectError(error.MeshShaderInvalid, gpu.createGraphicsPipeline(desc));

    const plain_layout = try gpu.createPipelineLayout(.{});
    defer gpu.destroyPipelineLayout(plain_layout);
    const vertices = try gpu.createGraphicsPipeline(.{
        .layout = plain_layout,
        .primitives = .{ .vertices = .{ .shader = .{ .spirv = &.{}, .msl = vertex_msl }, .layout = .{ .stride = 0, .attributes = &.{} } } },
        .fragment_shader = .{ .spirv = &.{}, .msl = white_msl },
        .color_formats = &.{format},
    });
    defer gpu.destroyPipeline(vertices);
    const indices = try gpu.createStaticBuffer(.index, 16);
    defer gpu.destroyBuffer(indices);

    const frame = try backend.beginRendering();
    errdefer harness.abandonFrame(backend);
    const cmd = try frame.commandBuffer();
    try std.testing.expectError(error.RenderPassInactive, cmd.drawMeshIndirect(scene.arguments, 0));
    try scene.beginPass(cmd);
    try std.testing.expectError(error.PipelineNotFound, cmd.drawMeshIndirect(scene.arguments, 0));
    try cmd.bindPipeline(vertices);
    try std.testing.expectError(error.PipelineKindInvalid, cmd.drawMeshIndirect(scene.arguments, 0));
    try cmd.bindPipeline(scene.columns);
    try std.testing.expectError(error.IndirectBufferInvalid, cmd.drawMeshIndirect(indices, 0));
    try std.testing.expectError(error.IndirectBufferInvalid, cmd.drawMeshIndirect(scene.arguments, 8));
    try std.testing.expectError(error.PipelineKindInvalid, cmd.draw(3, 1, 0, 0));
    try std.testing.expectError(error.PipelineKindInvalid, cmd.drawIndirect(scene.arguments, 0));
    cmd.endRenderPass();
    try backend.endRendering();
    try backend.submit();
}
