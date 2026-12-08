//! The 3D renderer's forward pass: each submesh drawn once, depth-tested, into the scene images, shaded
//! where it is drawn — by the ambient, the frame's sun, shadowed where the shadow pass says, and its
//! point lights. Immediate, as the sprite pass is: the mesh set records into its `list` and the lights
//! into it, `render` draws and forgets them.

const std = @import("std");
const shader_code = @import("../render_parts/shader_code.zig");
const math = @import("math");
const core = @import("core");

const Gpu = core.Gpu;
const rendering = core.rendering;
const CommandBuffer = rendering.CommandBuffer;
const SceneImages = @import("SceneImages.zig");
const DrawList = @import("DrawList.zig");
const ClusterList = @import("ClusterList.zig");
const Detail = @import("mesh/Detail.zig");
const PipelineCache = @import("../render_parts/pipeline_cache.zig").PipelineCache;
const LightClusters = @import("LightClusters.zig");
const RecordBuffer = @import("../render_parts/record_buffer.zig").RecordBuffer;

const ForwardPass = @This();

/// What every draw of a frame shares: `mesh.glsl`'s `FrameData`.
const FrameData = extern struct {
    ambient: [4]f32,
    camera_position: [4]f32,
    /// Toward the sun, `w` 1 when there is one.
    sun_direction: [4]f32,
    sun_radiance: [4]f32,
    lights: u64,
    light_count: u32,
    /// The shadow map's global index, `no_texture` for a sun with none.
    shadow_map: u32,
    shadow_view_projection: [16]f32,
    /// A shadow-map texel's side, in world units.
    shadow_texel: f32,
    /// How far from the camera shadows reach.
    shadow_distance: f32,
    shadow_sampler: u32,
    /// Non-zero at four samples, where a masked material's edge is written as the share of a pixel it
    /// covers rather than cut.
    alpha_to_coverage: u32,
    /// The point lights by cluster (`LightClusters`): each cluster's run, and the runs.
    cluster_cells: u64,
    cluster_lights: u64,
    /// A point's depth ahead of the eye: `dot(xyz, world) + w`.
    depth_axis: [4]f32,
    cluster_tile: [2]f32,
    cluster_slice_scale: f32,
    cluster_slice_bias: f32,
    cluster_logarithmic: u32,
    coloring: Coloring,
    _: [2]u32 = @splat(0),

    comptime {
        std.debug.assert(@offsetOf(FrameData, "lights") == 64);
        std.debug.assert(@offsetOf(FrameData, "shadow_view_projection") == 80);
        std.debug.assert(@offsetOf(FrameData, "cluster_cells") == 160);
        std.debug.assert(@offsetOf(FrameData, "depth_axis") == 176);
        std.debug.assert(@offsetOf(FrameData, "cluster_logarithmic") == 208);
        std.debug.assert(@offsetOf(FrameData, "coloring") == 212);
        std.debug.assert(@sizeOf(FrameData) == 224);
    }
};

/// A point light as the shader reads it: `mesh.glsl`'s `PointLight`.
pub const PointLight = extern struct {
    /// Its position, and how far it reaches.
    position_range: [4]f32,
    /// Its color times its intensity.
    radiance: [4]f32,
};

/// The frame's directional light.
pub const Sun = struct {
    /// Toward it, unit length.
    toward: [3]f32,
    radiance: [3]f32,
};

/// The sun's shadow as the shadow pass made it.
pub const Shadow = struct {
    map: Gpu.OffscreenTarget.Handle,
    view_projection: math.Mat4f,
    texel: f32,
    distance: f32,
    sampler: Gpu.Sampler.Handle,
};

/// What lights a frame beside its lights: the camera, and the ambient.
/// How surfaces are colored (`Renderer3D.Coloring`), its tags `mesh.glsl`'s `coloring_*`.
pub const Coloring = enum(u32) {
    /// By their materials and their lights.
    lit,
    /// Each triangle a flat color of its own: how many triangles the level of detail drew where.
    triangles,
    /// Each cluster a flat color of its own, and a submesh drawn by its levels a color for its level:
    /// what the level of detail chose where, and where the choice changes.
    clusters,
};

pub const View = struct {
    /// The camera's view and projection, and their product.
    view: math.Mat4f,
    projection: math.Mat4f,
    view_projection: math.Mat4f,
    camera_position: math.Vec3f,
    ambient: math.Color,
    /// The cut a clustered submesh is drawn at.
    detail: Detail,
    coloring: Coloring,
};

/// Where a frame is drawn: the scene images, and what fills them first.
pub const Target = struct {
    scene: SceneImages,
    clear_color: math.Color,
};

allocator: std.mem.Allocator,
gpu: Gpu.Context,
pipeline_layout: Gpu.PipelineLayout.Handle,
/// What the scene images hold, and so what every pipeline is made for.
samples: Gpu.Samples,
pipelines: PipelineCache(DrawList.Variant) = .{},
list: DrawList,
/// The clustered submeshes, drawn by their clusters: on a device with compute and mesh shaders, unless
/// the renderer was asked for levels alone.
clusters: ?ClusterList,
frames: RecordBuffer(FrameData),
lights: RecordBuffer(PointLight),
/// The point lights by cluster, made each frame (`LightClusters`).
cluster_cells: RecordBuffer(LightClusters.Cell),
cluster_lights: RecordBuffer(u32),
cells: [LightClusters.cell_count]LightClusters.Cell = undefined,
cluster_indices: std.ArrayList(u32) = .empty,
cluster_pairs: std.ArrayList([2]u32) = .empty,
view_spheres: std.ArrayList(LightClusters.Sphere) = .empty,
/// This frame's lights: its sun, if its group has one, and its point lights.
sun: ?Sun = null,
point_lights: std.ArrayList(PointLight) = .empty,

pub fn init(allocator: std.mem.Allocator, gpu: Gpu.Context, samples: Gpu.Samples, clusters: bool) Gpu.Context.Error!ForwardPass {
    const pipeline_layout = try DrawList.createLayout(gpu, clusters);
    errdefer gpu.destroyPipelineLayout(pipeline_layout);
    var list: DrawList = try .init(allocator, gpu);
    errdefer list.deinit(gpu);
    var cluster_list: ?ClusterList = if (clusters) try .init(allocator, gpu) else null;
    errdefer if (cluster_list) |*made| made.deinit(gpu);
    var frames: RecordBuffer(FrameData) = try .init(gpu, 1);
    errdefer frames.deinit(gpu);
    var lights: RecordBuffer(PointLight) = try .init(gpu, 16);
    errdefer lights.deinit(gpu);
    var cluster_cells: RecordBuffer(LightClusters.Cell) = try .init(gpu, LightClusters.cell_count);
    errdefer cluster_cells.deinit(gpu);
    const cluster_lights: RecordBuffer(u32) = try .init(gpu, 256);
    return .{ .allocator = allocator, .gpu = gpu, .pipeline_layout = pipeline_layout, .samples = samples, .list = list, .clusters = cluster_list, .frames = frames, .lights = lights, .cluster_cells = cluster_cells, .cluster_lights = cluster_lights };
}

pub fn deinit(self: *ForwardPass) void {
    self.view_spheres.deinit(self.allocator);
    self.cluster_pairs.deinit(self.allocator);
    self.cluster_indices.deinit(self.allocator);
    self.cluster_lights.deinit(self.gpu);
    self.cluster_cells.deinit(self.gpu);
    self.point_lights.deinit(self.allocator);
    self.lights.deinit(self.gpu);
    self.frames.deinit(self.gpu);
    if (self.clusters) |*cluster_list| cluster_list.deinit(self.gpu);
    self.list.deinit(self.gpu);
    self.pipelines.deinit(self.allocator, self.gpu);
    self.gpu.destroyPipelineLayout(self.pipeline_layout);
}

/// `light` lighting the next `render`.
pub fn addLight(self: *ForwardPass, light: PointLight) std.mem.Allocator.Error!void {
    try self.point_lights.append(self.allocator, light);
}

/// Every recorded draw and light forgotten.
pub fn discard(self: *ForwardPass) void {
    self.list.discard();
    if (self.clusters) |*cluster_list| cluster_list.discard();
    self.point_lights.clearRetainingCapacity();
    self.sun = null;
}

/// The recorded draws, through `view`, lit by the recorded lights and shadowed by `shadow`, into
/// `target`'s scene images, cleared first — and forgotten, on every path. Its time on the GPU recorded
/// into `timed`, and its clusters' cull's into `cull_timed`, when given.
pub fn render(self: *ForwardPass, frame: rendering.Frame, view: View, shadow: ?Shadow, target: Target, timed: ?Gpu.PassTimes.Slot, cull_timed: ?Gpu.PassTimes.Slot, counted: ?ClusterList.Counted) CommandBuffer.Error!void {
    defer self.discard();
    const light_count: u32 = @intCast(self.point_lights.items.len);
    try self.lights.reserve(self.gpu, @max(light_count, 1));

    const cmd_buffer = try frame.commandBuffer();
    var push = DrawList.pushView(view.view_projection);
    push.draws = try self.list.write(self.gpu, cmd_buffer);
    if (light_count > 0) try DrawList.writeBytes(cmd_buffer, self.lights.handle, std.mem.sliceAsBytes(self.point_lights.items));
    // Each point light listed in the clusters its reach touches.
    try self.view_spheres.resize(self.allocator, light_count);
    for (self.view_spheres.items, self.point_lights.items) |*sphere, light| {
        const p = light.position_range;
        const at = view.view[0] * @as(@Vector(4, f32), @splat(p[0])) + view.view[1] * @as(@Vector(4, f32), @splat(p[1])) + view.view[2] * @as(@Vector(4, f32), @splat(p[2])) + view.view[3];
        sphere.* = .{ .center = .{ .x = at[0], .y = at[1], .z = at[2] }, .radius = p[3] };
    }
    const grid: LightClusters.Grid = .init(view.view, view.projection, target.scene.size, self.view_spheres.items);
    if (light_count > 0) {
        try LightClusters.assign(self.allocator, grid, self.view_spheres.items, &self.cells, &self.cluster_indices, &self.cluster_pairs);
        try DrawList.writeBytes(cmd_buffer, self.cluster_cells.handle, std.mem.sliceAsBytes(&self.cells));
        const listed: u32 = @intCast(self.cluster_indices.items.len);
        try self.cluster_lights.reserve(self.gpu, @max(listed, 1));
        if (listed > 0) try DrawList.writeBytes(cmd_buffer, self.cluster_lights.handle, std.mem.sliceAsBytes(self.cluster_indices.items));
    }
    const slice_scale, const slice_bias = grid.sliceScaleBias();
    const eye = view.camera_position;
    const frame_data: FrameData = .{
        .ambient = view.ambient.toArray(),
        .camera_position = .{ eye.x, eye.y, eye.z, 1 },
        .sun_direction = if (self.sun) |sun| sun.toward ++ [_]f32{1} else .{ 0, 0, 0, 0 },
        .sun_radiance = if (self.sun) |sun| sun.radiance ++ [_]f32{0} else .{ 0, 0, 0, 0 },
        .lights = try cmd_buffer.gpuAddress(self.lights.handle),
        .light_count = light_count,
        // The map's element for the recording frame's slot: a sampled target holds one per slot.
        .shadow_map = if (shadow) |made| try cmd_buffer.offscreenTextureIndex(made.map) else DrawList.Material.no_texture,
        .shadow_view_projection = if (shadow) |made| @bitCast(made.view_projection) else @splat(0),
        .shadow_texel = if (shadow) |made| made.texel else 0,
        .shadow_distance = if (shadow) |made| made.distance else 0,
        .shadow_sampler = if (shadow) |made| try self.gpu.samplerIndex(made.sampler) else 0,
        .alpha_to_coverage = @intFromBool(self.samples != .one),
        .cluster_cells = try cmd_buffer.gpuAddress(self.cluster_cells.handle),
        .cluster_lights = try cmd_buffer.gpuAddress(self.cluster_lights.handle),
        .depth_axis = .{ view.view[0][2], view.view[1][2], view.view[2][2], view.view[3][2] },
        .cluster_tile = grid.tileSize(),
        .cluster_slice_scale = slice_scale,
        .cluster_slice_bias = slice_bias,
        .cluster_logarithmic = @intFromBool(grid.logarithmic),
        .coloring = view.coloring,
    };
    try DrawList.writeBytes(cmd_buffer, self.frames.handle, std.mem.asBytes(&frame_data));
    push.frames = try cmd_buffer.gpuAddress(self.frames.handle);
    // The clusters to draw chosen before the pass that draws them.
    if (self.clusters) |*cluster_list| try cluster_list.cull(self.gpu, cmd_buffer, view.view_projection, view.detail, push.draws, cull_timed, counted);

    var shadow_map: [1]Gpu.OffscreenTarget.Handle = undefined;
    if (shadow) |made| shadow_map[0] = made.map;
    const scene = target.scene;
    // At four samples, drawn into the multisampled pair and resolved into the scene images.
    const color: rendering.RenderPass.ColorAttachment = if (scene.multisampled) |drawn|
        .{ .target = .{ .offscreen = drawn.color }, .clear_value = .{ .float = target.clear_color.toArray() }, .resolve = .{ .offscreen = scene.color } }
    else
        .{ .target = .{ .offscreen = scene.color }, .clear_value = .{ .float = target.clear_color.toArray() } };
    const depth: rendering.RenderPass.DepthStencilAttachment = if (scene.multisampled) |drawn|
        .{ .target = .{ .offscreen = drawn.depth }, .resolve = .{ .offscreen = scene.depth } }
    else
        .{ .target = .{ .offscreen = scene.depth } };
    try cmd_buffer.beginRenderPass(.{
        .color_attachments = &.{color},
        .depth_stencil_attachment = depth,
        // The shadow map moves to `shader_read` before rendering opens, the only legal point.
        .sampled_targets = if (shadow != null) &shadow_map else &.{},
        .read_buffers = if (self.clusters) |*cluster_list| cluster_list.findReadBuffers() else &.{},
        .size = target.scene.size,
        .timed = timed,
    });
    defer cmd_buffer.endRenderPass();
    switch (self.samples) {
        inline else => |samples| {
            try self.list.draw(self.gpu, cmd_buffer, &self.pipelines, self.pipeline_layout, PipelineMaker(samples).create, push);
            if (self.clusters) |*cluster_list| try cluster_list.draw(self.gpu, cmd_buffer, &self.pipelines, self.pipeline_layout, PipelineMaker(samples).create, push);
        },
    }
}

/// How a pipeline is made for scene images of `samples`.
fn PipelineMaker(comptime samples: Gpu.Samples) type {
    return struct {
        fn create(gpu: Gpu.Context, variant: DrawList.Variant, pipeline_layout: Gpu.PipelineLayout.Handle) Gpu.Context.Error!Gpu.Pipeline.Handle {
            return createPipeline(gpu, variant, pipeline_layout, samples);
        }
    };
}

fn createPipeline(gpu: Gpu.Context, variant: DrawList.Variant, pipeline_layout: Gpu.PipelineLayout.Handle, samples: Gpu.Samples) Gpu.Context.Error!Gpu.Pipeline.Handle {
    // A shader that can discard gives up early depth for every draw, so opaque draws keep one that
    // cannot; a cluster's reads its coloring per triangle.
    const fragment = if (variant.clusters)
        (if (variant.mask) shader_code.embed("cluster_mask_frag") else shader_code.embed("cluster_frag"))
    else if (variant.mask) shader_code.embed("mesh_mask_frag") else shader_code.embed("mesh_frag");
    const cull_mode, const front_face = variant.culling();
    return gpu.createGraphicsPipeline(.{
        .layout = pipeline_layout,
        .color_formats = &.{SceneImages.color_format},
        .depth_format = SceneImages.depth_format,
        .depth_state = .{},
        .blend = null,
        .cull_mode = cull_mode,
        .front_face = front_face,
        // No vertex input: `mesh.vert` pulls its vertices through an address, and `cluster.mesh` a
        // cluster's.
        .primitives = if (variant.clusters) .{ .mesh = shader_code.embed("cluster_mesh") } else .{ .vertices = .{ .shader = shader_code.embed("mesh_vert"), .layout = .{ .stride = 0, .attributes = &.{} } } },
        .fragment_shader = fragment,
        .samples = samples,
        // A masked edge's alpha is the share of the pixel it covers (`shading.glsl`).
        .alpha_to_coverage = variant.mask and samples != .one,
    });
}
