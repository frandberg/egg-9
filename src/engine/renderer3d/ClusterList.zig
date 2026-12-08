//! A pass's clustered submeshes — those whose mesh is cut into a hierarchy of clusters
//! (`asset.MeshLayout.Cluster`) — each drawn as the clusters a cut through its hierarchy and the view
//! leave: recorded by the mesh set as instances, culled on the GPU a cluster a thread
//! (`cluster_cull.comp`) into a list per pipeline, and drawn by one indirect draw per pipeline whose
//! instance count the cull wrote, an instance a cluster (`cluster.vert`). A submesh's placement and
//! material are a record of the pass's `DrawList`, which the fragment stage reads as a submesh's.
//!
//! **The cut is chosen per cluster, on the GPU, every frame**: a cluster is drawn when its own
//! deviation spans no more than the bound and its parent's spans more (`Detail.measureSpherePixels`,
//! written again in the shader), so the clusters drawn cover each surface once wherever the camera is.

const std = @import("std");
const math = @import("math");
const core = @import("core");
const asset = @import("asset");

const Gpu = core.Gpu;
const CommandBuffer = core.rendering.CommandBuffer;
const DrawList = @import("DrawList.zig");
const Detail = @import("mesh/Detail.zig");
const culling = @import("../render_parts/culling.zig");
const shader_code = @import("../render_parts/shader_code.zig");
const PipelineCache = @import("../render_parts/pipeline_cache.zig").PipelineCache;
const RecordBuffer = @import("../render_parts/record_buffer.zig").RecordBuffer;

const ClusterList = @This();

/// One list, and one indirect draw, per pipeline a cluster may be drawn by (`DrawList.Variant.order`).
const list_count = 8;
/// The clusters one group of the cull tests: `cluster_cull.comp`'s `local_size_x`.
const chunk_size = 64;

/// A clustered submesh drawn: `clusters.glsl`'s `ClusterInstance`.
pub const Instance = extern struct {
    /// The mesh's vertices, clusters, indices from where a cluster's `first_index` counts and cluster
    /// triangles from where its `first_triangle` counts, by address.
    vertices: u64,
    clusters: u64,
    indices: u64,
    triangles: u64,
    /// Its record in the pass's draw list.
    draw: u32,
    /// The pipeline it is drawn by (`DrawList.Variant.order`), and where that pipeline's list starts.
    list: u32,
    visible_offset: u32 = 0,
    /// Its run of the mesh's clusters.
    first_cluster: u32,
    cluster_count: u32,
    /// Its placement's largest scale, which a deviation and a radius are stretched by.
    scale: f32,

    comptime {
        std.debug.assert(@sizeOf(Instance) == 56);
        std.debug.assert(@offsetOf(Instance, "draw") == 32);
        std.debug.assert(@offsetOf(Instance, "scale") == 52);
    }
};

/// Where a cull counts what it keeps: two counters of a set from `first` — the clusters, then their
/// triangles.
pub const Counted = struct {
    counters: Gpu.Counters.Handle,
    first: u32,
};

/// What a pass's cull tests by: `clusters.glsl`'s `CullFrame`, std430.
const CullFrame = extern struct {
    planes: [6][4]f32,
    eye_pixels_per_unit: [4]f32,
    w_per_depth: f32,
    w_constant: f32,
    max_pixels: f32,
    /// Non-zero when the cull counts what it keeps into `counted`.
    counting: u32,
    chunks: u64,
    instances: u64,
    draws: u64,
    visible: u64,
    args: u64,
    /// Two counters: the clusters kept, and their triangles.
    counted: u64,

    comptime {
        std.debug.assert(@offsetOf(CullFrame, "w_per_depth") == 112);
        std.debug.assert(@offsetOf(CullFrame, "chunks") == 128);
        std.debug.assert(@sizeOf(CullFrame) == 176);
    }
};

/// A cluster pipeline's push constants (`mesh.glsl` with `CLUSTERS`): its visible list where a
/// submesh's reads its vertices, and the instances after the frame, the draws and the frame where a
/// submesh's are, so the fragment stages read them alike.
const PushConstants = extern struct {
    view_projection: [16]f32,
    visible: u64,
    draws: u64,
    frames: u64,
    instances: u64,

    comptime {
        std.debug.assert(@offsetOf(PushConstants, "draws") == @offsetOf(DrawList.PushConstants, "draws"));
        std.debug.assert(@offsetOf(PushConstants, "frames") == @offsetOf(DrawList.PushConstants, "frames"));
        std.debug.assert(@sizeOf(PushConstants) == 96);
    }
};

allocator: std.mem.Allocator,
/// This frame's instances, and the chunks of 64 clusters the cull is dispatched over.
instances: std.ArrayList(Instance) = .empty,
chunks: std.ArrayList([2]u32) = .empty,
/// How many clusters each pipeline's instances hold — the most its list may need — and where each list
/// starts in the visible buffer, from the last `cull`.
list_clusters: [list_count]u32 = @splat(0),
list_offsets: [list_count]u32 = @splat(0),
instance_buffer: RecordBuffer(Instance),
chunk_buffer: RecordBuffer([2]u32),
frame_buffer: RecordBuffer(CullFrame),
/// Written by the cull alone: each pipeline's clusters to draw, and its indirect draw.
visible_buffer: RecordBuffer([2]u32),
args_buffer: RecordBuffer(CommandBuffer.DrawIndirectArgs),
cull_layout: Gpu.PipelineLayout.Handle,
cull_pipeline: Gpu.Pipeline.Handle,

/// Needs a device with compute (`Gpu.Limits.compute`).
pub fn init(allocator: std.mem.Allocator, gpu: Gpu.Context) Gpu.Context.Error!ClusterList {
    const cull_layout = try gpu.createPipelineLayout(.{ .shader_constants = &.{.{ .size = @sizeOf(u64), .visibility = .{ .compute = true } }} });
    errdefer gpu.destroyPipelineLayout(cull_layout);
    const cull_pipeline = try gpu.createComputePipeline(.{ .layout = cull_layout, .shader = shader_code.embed("cluster_cull_comp") });
    errdefer gpu.destroyPipeline(cull_pipeline);
    var instance_buffer: RecordBuffer(Instance) = try .init(gpu, 64);
    errdefer instance_buffer.deinit(gpu);
    var chunk_buffer: RecordBuffer([2]u32) = try .init(gpu, 256);
    errdefer chunk_buffer.deinit(gpu);
    var frame_buffer: RecordBuffer(CullFrame) = try .init(gpu, 1);
    errdefer frame_buffer.deinit(gpu);
    var visible_buffer: RecordBuffer([2]u32) = try .init(gpu, 4096);
    errdefer visible_buffer.deinit(gpu);
    const args_buffer: RecordBuffer(CommandBuffer.DrawIndirectArgs) = try .init(gpu, list_count);
    return .{
        .allocator = allocator,
        .instance_buffer = instance_buffer,
        .chunk_buffer = chunk_buffer,
        .frame_buffer = frame_buffer,
        .visible_buffer = visible_buffer,
        .args_buffer = args_buffer,
        .cull_layout = cull_layout,
        .cull_pipeline = cull_pipeline,
    };
}

pub fn deinit(self: *ClusterList, gpu: Gpu.Context) void {
    self.args_buffer.deinit(gpu);
    self.visible_buffer.deinit(gpu);
    self.frame_buffer.deinit(gpu);
    self.chunk_buffer.deinit(gpu);
    self.instance_buffer.deinit(gpu);
    gpu.destroyPipeline(self.cull_pipeline);
    gpu.destroyPipelineLayout(self.cull_layout);
    self.chunks.deinit(self.allocator);
    self.instances.deinit(self.allocator);
}

/// `instance` culled and drawn by the next frame.
pub fn record(self: *ClusterList, instance: Instance) std.mem.Allocator.Error!void {
    const index: u32 = @intCast(self.instances.items.len);
    const chunk_count = std.math.divCeil(u32, instance.cluster_count, chunk_size) catch unreachable;
    try self.chunks.ensureUnusedCapacity(self.allocator, chunk_count);
    try self.instances.append(self.allocator, instance);
    for (0..chunk_count) |chunk| self.chunks.appendAssumeCapacity(.{ index, @intCast(chunk * chunk_size) });
    self.list_clusters[instance.list] += instance.cluster_count;
}

/// How many instances are recorded.
pub fn countInstances(self: *const ClusterList) u32 {
    return @intCast(self.instances.items.len);
}

/// Every recorded instance forgotten.
pub fn discard(self: *ClusterList) void {
    self.instances.clearRetainingCapacity();
    self.chunks.clearRetainingCapacity();
    self.list_clusters = @splat(0);
}

/// The recorded instances' clusters tested in a compute pass of their own, outside any render pass:
/// the cut `detail` chooses through `view_projection`'s view, each instance placed by its record among
/// `draws` — the draw list's records, by address. Nothing for no instances. Its time on the GPU
/// recorded into `timed`, and the clusters it keeps and their triangles counted into `counted`, when
/// given — asked for this frame whether or not there are instances, so a frame drawing none counts
/// none.
pub fn cull(self: *ClusterList, gpu: Gpu.Context, cmd_buffer: CommandBuffer, view_projection: math.Mat4f, detail: Detail, draws: u64, timed: ?Gpu.PassTimes.Slot, counted: ?Counted) CommandBuffer.Error!void {
    const counted_address: u64 = if (counted) |to| try cmd_buffer.countersAddress(to.counters) + @as(u64, to.first) * @sizeOf(u32) else 0;
    if (self.instances.items.len == 0) return;
    var total: u32 = 0;
    for (&self.list_offsets, self.list_clusters) |*offset, clusters| {
        offset.* = total;
        total += clusters;
    }
    for (self.instances.items) |*instance| instance.visible_offset = self.list_offsets[instance.list];

    try self.instance_buffer.reserve(gpu, @intCast(self.instances.items.len));
    try DrawList.writeBytes(cmd_buffer, self.instance_buffer.handle, std.mem.sliceAsBytes(self.instances.items));
    try self.chunk_buffer.reserve(gpu, @intCast(self.chunks.items.len));
    try DrawList.writeBytes(cmd_buffer, self.chunk_buffer.handle, std.mem.sliceAsBytes(self.chunks.items));
    try self.visible_buffer.reserve(gpu, total);
    // Each pipeline's draw: a cluster's most triangles an instance, no instance until the cull counts one.
    const empty: CommandBuffer.DrawIndirectArgs = .{ .vertex_count = asset.MeshLayout.cluster_max_triangles * 3, .instance_count = 0, .first_vertex = 0, .first_instance = 0 };
    const args: [list_count]CommandBuffer.DrawIndirectArgs = @splat(empty);
    try DrawList.writeBytes(cmd_buffer, self.args_buffer.handle, std.mem.asBytes(&args));
    const frame: CullFrame = .{
        .planes = culling.findPlanes(view_projection),
        .eye_pixels_per_unit = .{ detail.eye.x, detail.eye.y, detail.eye.z, detail.pixels_per_unit },
        .w_per_depth = detail.w_per_depth,
        .w_constant = detail.w_constant,
        .max_pixels = detail.max_pixels,
        .chunks = try cmd_buffer.gpuAddress(self.chunk_buffer.handle),
        .instances = try cmd_buffer.gpuAddress(self.instance_buffer.handle),
        .draws = draws,
        .visible = try cmd_buffer.gpuAddress(self.visible_buffer.handle),
        .args = try cmd_buffer.gpuAddress(self.args_buffer.handle),
        .counting = @intFromBool(counted != null),
        .counted = counted_address,
    };
    try DrawList.writeBytes(cmd_buffer, self.frame_buffer.handle, std.mem.asBytes(&frame));
    const frame_address = try cmd_buffer.gpuAddress(self.frame_buffer.handle);

    try cmd_buffer.beginComputePass(.{ .writes = &.{ .{ .buffer = self.visible_buffer.handle }, .{ .buffer = self.args_buffer.handle } }, .timed = timed });
    defer cmd_buffer.endComputePass();
    try cmd_buffer.bindPipeline(self.cull_pipeline);
    try cmd_buffer.setShaderConstants(self.cull_layout, 0, std.mem.asBytes(&frame_address));
    try cmd_buffer.dispatch(@intCast(self.chunks.items.len), 1, 1);
}

/// What a render pass drawing the culled clusters reads that the cull wrote, for its
/// `RenderPass.Desc.read_buffers`: nothing while no instance is recorded.
pub fn findReadBuffers(self: *const ClusterList) []const Gpu.Buffer.Handle {
    return if (self.instances.items.len == 0) &.{} else (&self.visible_buffer.handle)[0..1];
}

/// Each pipeline's culled clusters drawn, inside a render pass begun after `cull`: each pipeline made
/// by `create` through `pipelines` for its variant with `clusters` set, `push`'s view, draws and frame
/// carried over.
pub fn draw(
    self: *ClusterList,
    gpu: Gpu.Context,
    cmd_buffer: CommandBuffer,
    pipelines: *PipelineCache(DrawList.Variant),
    layout: Gpu.PipelineLayout.Handle,
    comptime create: PipelineCache(DrawList.Variant).Create,
    push: DrawList.PushConstants,
) CommandBuffer.Error!void {
    if (self.instances.items.len == 0) return;
    const visible = try cmd_buffer.gpuAddress(self.visible_buffer.handle);
    const instances = try cmd_buffer.gpuAddress(self.instance_buffer.handle);
    for (self.list_clusters, self.list_offsets, 0..) |clusters, offset, list| {
        if (clusters == 0) continue;
        const variant: DrawList.Variant = .{ .mask = list & 4 != 0, .double_sided = list & 2 != 0, .mirrored = list & 1 != 0, .clusters = true };
        std.debug.assert(variant.order() == list);
        try cmd_buffer.bindPipeline(try pipelines.findOrCreate(self.allocator, gpu, variant, layout, create));
        const constants: PushConstants = .{
            .view_projection = push.view_projection,
            .visible = visible + @as(u64, offset) * @sizeOf([2]u32),
            .draws = push.draws,
            .frames = push.frames,
            .instances = instances,
        };
        try cmd_buffer.setShaderConstants(layout, 0, std.mem.asBytes(&constants));
        try cmd_buffer.drawIndirect(self.args_buffer.handle, list * @sizeOf(CommandBuffer.DrawIndirectArgs));
    }
}
