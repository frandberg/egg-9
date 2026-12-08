//! A frame's submeshes to draw, each a call and its record — what the forward pass and the shadow pass
//! both draw from (`ForwardPass`, `ShadowPass`): recorded by the mesh set, written to a per-frame buffer
//! the shaders read by address, drawn ordered by pipeline then mesh, and forgotten.
//!
//! **Nothing is bound but an index buffer.** A mesh's vertices are pulled through their buffer's address
//! (`mesh.vert`, `shadow.vert`), each draw's record is read by address and named by the draw's first
//! instance (`gl_InstanceIndex`), so a draw costs an indexed draw call, and a mesh's buffers are bound
//! only when the mesh changes.

const std = @import("std");
const math = @import("math");
const core = @import("core");

const Gpu = core.Gpu;
const CommandBuffer = core.rendering.CommandBuffer;
const PipelineCache = @import("../render_parts/pipeline_cache.zig").PipelineCache;
const RecordBuffer = @import("../render_parts/record_buffer.zig").RecordBuffer;

const DrawList = @This();

/// A material as the fragment stage reads it (`mesh.glsl`'s `Draw`, after the placement): factors,
/// each texture's global index and the index of the sampler it is read through.
pub const Material = extern struct {
    base_color: [4]f32,
    emissive_cutoff: [4]f32,
    /// Metallic, roughness, the normal texture's scale, occlusion's strength.
    factors: [4]f32,
    /// Base color, metallic-roughness, normal, occlusion: `no_texture` for none.
    textures: [4]u32,
    /// Emissive, then the flags (`flag_double_sided`), then the level a submesh drawn by its levels is
    /// drawn at, then nothing.
    more_textures: [4]u32,
    samplers: [4]u32,
    more_samplers: [4]u32,
    /// The detail map's color and normal textures, `no_texture` for none, then their samplers
    /// (`mesh.DetailMap`).
    detail: [4]u32,
    /// How many times the detail repeats in one of the mesh's units, its strength, then nothing.
    detail_factors: [4]f32,

    pub const no_texture: u32 = std.math.maxInt(u32);
    pub const flag_double_sided: u32 = 1;
};

/// One submesh drawn: `mesh.glsl`'s `Draw`, std430.
pub const Draw = extern struct {
    model: [16]f32,
    /// The model's upper 3x3's cofactors, as columns, times its determinant's sign — in `w` of the first.
    normal_matrix: [3][4]f32,
    material: Material,

    comptime {
        std.debug.assert(@sizeOf(Draw) == 256);
        std.debug.assert(@offsetOf(Draw, "normal_matrix") == 64);
        std.debug.assert(@offsetOf(Draw, "material") == 112);
        std.debug.assert(@offsetOf(Material, "textures") == 48);
        std.debug.assert(@offsetOf(Material, "more_samplers") == 96);
        std.debug.assert(@offsetOf(Material, "detail_factors") == 128);
    }
};

/// `mesh.glsl`'s push constants: the view and the three buffers, by address. The shadow pass leaves
/// `frames` 0, reading no frame.
pub const PushConstants = extern struct {
    view_projection: [16]f32,
    vertices: u64 = 0,
    draws: u64 = 0,
    frames: u64 = 0,

    comptime {
        std.debug.assert(@offsetOf(PushConstants, "vertices") == 64);
        std.debug.assert(@sizeOf(PushConstants) == 88);
    }
};

/// The most a pipeline's push constants hold: a cluster pipeline's (`ClusterList.PushConstants`), whose
/// draws and frame sit where these do.
const max_push_size = 96;

/// What a draw's pipeline differs by: a masked material discards, a double-sided one culls nothing, and
/// a mirrored placement turns its triangles round, so its front faces wind the other way. A cluster
/// pipeline pulls its vertices through a cluster's triangles (`ClusterList`).
pub const Variant = struct {
    mask: bool = false,
    double_sided: bool = false,
    mirrored: bool = false,
    clusters: bool = false,

    /// Its place among the variants of one way of pulling vertices: what the draws are ordered by, and
    /// which of a cluster pass's lists it is drawn from.
    pub fn order(self: Variant) u3 {
        return @as(u3, @intFromBool(self.mask)) << 2 | @as(u3, @intFromBool(self.double_sided)) << 1 | @intFromBool(self.mirrored);
    }

    /// The faces a pipeline of this variant culls, and which winding is in front.
    pub fn culling(self: Variant) struct { Gpu.Pipeline.CullMode, Gpu.Pipeline.FrontFace } {
        // A triangle's front goes round counterclockwise seen from in front (`asset.MeshLayout`), which a
        // mirror turns round.
        return .{ if (self.double_sided) .none else .back, if (self.mirrored) .clockwise else .counter_clockwise };
    }
};

/// A submesh to draw: its pipeline, its mesh's buffers and its run of indices.
pub const Call = struct {
    variant: Variant,
    vertices: Gpu.Buffer.Handle,
    indices: Gpu.Buffer.Handle,
    first_index: u32,
    index_count: u32,
};

allocator: std.mem.Allocator,
records_buffer: RecordBuffer(Draw),
/// This frame's draws, each with the record it is placed and shaded by, and the records, in the order
/// recorded.
calls: std.ArrayList(Recorded) = .empty,
records: std.ArrayList(Draw) = .empty,
/// Scratch, kept for its capacity: the calls in the order they are drawn.
order: std.ArrayList(u32) = .empty,
/// What the last `draw` bound: how many times a pipeline and a mesh's buffers changed.
bound: Bound = .{},

const Recorded = struct {
    call: Call,
    record: u32,
};

pub const Bound = struct {
    pipelines: u32 = 0,
    meshes: u32 = 0,
};

pub fn init(allocator: std.mem.Allocator, gpu: Gpu.Context) Gpu.Context.Error!DrawList {
    return .{ .allocator = allocator, .records_buffer = try .init(gpu, 256) };
}

pub fn deinit(self: *DrawList, gpu: Gpu.Context) void {
    self.order.deinit(self.allocator);
    self.records.deinit(self.allocator);
    self.calls.deinit(self.allocator);
    self.records_buffer.deinit(gpu);
}

/// `call` drawn by the next `draw`, placed and shaded as `record` says.
pub fn record(self: *DrawList, call: Call, draw_record: Draw) std.mem.Allocator.Error!void {
    try self.calls.ensureUnusedCapacity(self.allocator, 1);
    self.calls.appendAssumeCapacity(.{ .call = call, .record = try self.addRecord(draw_record) });
}

/// `draw_record` written with the next frame's records, with no call of its own: what a submesh drawn
/// another way — by its clusters — is placed and shaded by. Its index among them.
pub fn addRecord(self: *DrawList, draw_record: Draw) std.mem.Allocator.Error!u32 {
    const index: u32 = @intCast(self.records.items.len);
    try self.records.append(self.allocator, draw_record);
    return index;
}

/// How many triangles the recorded calls draw.
pub fn countTriangles(self: *const DrawList) u64 {
    var indices: u64 = 0;
    for (self.calls.items) |recorded| indices += recorded.call.index_count;
    return indices / 3;
}

/// Every recorded draw forgotten.
pub fn discard(self: *DrawList) void {
    self.calls.clearRetainingCapacity();
    self.records.clearRetainingCapacity();
}

/// The records written to the recording frame's buffer — through the recorder, since the buffer is one
/// allocation per frame slot — and its address, for `push.draws`.
pub fn write(self: *DrawList, gpu: Gpu.Context, cmd_buffer: CommandBuffer) CommandBuffer.Error!u64 {
    const count: u32 = @intCast(self.records.items.len);
    try self.records_buffer.reserve(gpu, @max(count, 1));
    if (count > 0) try writeBytes(cmd_buffer, self.records_buffer.handle, std.mem.sliceAsBytes(self.records.items));
    return cmd_buffer.gpuAddress(self.records_buffer.handle);
}

/// Every recorded call drawn, inside a render pass already begun, by pipeline then mesh: each
/// pipeline made by `create` through `pipelines`, `push` set with each mesh's vertices.
pub fn draw(
    self: *DrawList,
    gpu: Gpu.Context,
    cmd_buffer: CommandBuffer,
    pipelines: *PipelineCache(Variant),
    layout: Gpu.PipelineLayout.Handle,
    comptime create: PipelineCache(Variant).Create,
    push: PushConstants,
) CommandBuffer.Error!void {
    self.bound = .{};
    const count: u32 = @intCast(self.calls.items.len);
    if (count == 0) return;
    try self.order.resize(self.allocator, count);
    for (self.order.items, 0..) |*slot, index| slot.* = @intCast(index);
    std.mem.sort(u32, self.order.items, self.calls.items, struct {
        fn lessThan(calls: []const Recorded, a: u32, b: u32) bool {
            const first = calls[a].call;
            const second = calls[b].call;
            if (first.variant.order() != second.variant.order()) return first.variant.order() < second.variant.order();
            return first.vertices.value < second.vertices.value;
        }
    }.lessThan);

    var constants = push;
    var bound_variant: ?Variant = null;
    var bound_mesh: ?Gpu.Buffer.Handle = null;
    for (self.order.items) |index| {
        const call = self.calls.items[index].call;
        if (bound_variant == null or bound_variant.?.order() != call.variant.order()) {
            try cmd_buffer.bindPipeline(try pipelines.findOrCreate(self.allocator, gpu, call.variant, layout, create));
            bound_variant = call.variant;
            self.bound.pipelines += 1;
        }
        if (bound_mesh == null or bound_mesh.?.value != call.vertices.value) {
            constants.vertices = try gpu.gpuAddress(call.vertices);
            try cmd_buffer.setShaderConstants(layout, 0, std.mem.asBytes(&constants));
            try cmd_buffer.bindIndexBuffer(call.indices, 0, .u32);
            bound_mesh = call.vertices;
            self.bound.meshes += 1;
        }
        // The first instance names the draw's record.
        try cmd_buffer.drawIndexed(call.index_count, 1, call.first_index, 0, self.calls.items[index].record);
    }
}

/// `bytes` over the start of `buffer`'s recording frame slot.
pub fn writeBytes(cmd_buffer: CommandBuffer, buffer: Gpu.Buffer.Handle, bytes: []const u8) CommandBuffer.Error!void {
    const buffer_write = try cmd_buffer.beginBufferWrite(buffer, 0, bytes.len);
    errdefer cmd_buffer.cancelBufferWrite(buffer_write);
    @memcpy(buffer_write.bytes, bytes);
    try cmd_buffer.endBufferWrite(buffer_write);
}

/// The layout both passes draw with: `PushConstants`, or a cluster pipeline's, seen by every stage — the
/// mesh stage too where `clusters` are drawn.
pub fn createLayout(gpu: Gpu.Context, clusters: bool) Gpu.Context.Error!Gpu.PipelineLayout.Handle {
    return gpu.createPipelineLayout(.{
        .shader_constants = &.{.{ .offset = 0, .size = max_push_size, .visibility = .{ .vertex = true, .fragment = true, .mesh = clusters } }},
    });
}

/// `view_projection` as push constants carry it.
pub fn pushView(view_projection: math.Mat4f) PushConstants {
    return .{ .view_projection = @bitCast(view_projection) };
}
