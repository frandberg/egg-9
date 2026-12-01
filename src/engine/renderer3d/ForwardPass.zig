//! The 3D renderer's forward pass: each submesh drawn once, depth-tested, into the scene images, shaded
//! where it is drawn. Immediate, as the sprite pass is: `record` takes a frame's draws, `render` draws
//! and forgets them.
//!
//! **Nothing is bound but an index buffer.** A mesh's vertices are pulled through their buffer's address
//! (`mesh.vert`), each draw's placement and material are a record in a per-frame buffer the shaders read
//! by address, and the record is named by the draw's first instance (`gl_InstanceIndex`) — so a draw
//! costs an indexed draw call and nothing more, and a mesh's buffers are bound only when the mesh
//! changes. Draws are ordered by pipeline, then mesh.

const std = @import("std");
const math = @import("math");
const core = @import("core");

const Gpu = core.Gpu;
const rendering = core.rendering;
const CommandBuffer = rendering.CommandBuffer;
const SceneImages = @import("SceneImages.zig");
const PipelineCache = @import("../render_parts/pipeline_cache.zig").PipelineCache;
const RecordBuffer = @import("../render_parts/record_buffer.zig").RecordBuffer;

const ForwardPass = @This();

/// A material as the fragment stage reads it (`mesh.glsl`'s `Draw`, after the placement): factors,
/// each texture's global index and the index of the sampler it is read through.
pub const Material = extern struct {
    base_color: [4]f32,
    emissive_cutoff: [4]f32,
    /// Metallic, roughness, the normal texture's scale, occlusion's strength.
    factors: [4]f32,
    /// Base colour, metallic-roughness, normal, occlusion: `no_texture` for none.
    textures: [4]u32,
    /// Emissive, then the flags (`flag_double_sided`), then nothing.
    more_textures: [4]u32,
    samplers: [4]u32,
    more_samplers: [4]u32,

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
        std.debug.assert(@sizeOf(Draw) == 224);
        std.debug.assert(@offsetOf(Draw, "normal_matrix") == 64);
        std.debug.assert(@offsetOf(Draw, "material") == 112);
        std.debug.assert(@offsetOf(Material, "textures") == 48);
        std.debug.assert(@offsetOf(Material, "more_samplers") == 96);
    }
};

/// What every draw of a frame shares: `mesh.glsl`'s `FrameData`.
const FrameData = extern struct {
    ambient: [4]f32,
    camera_position: [4]f32,
    /// Towards the sun, `w` 1 when there is one.
    sun_direction: [4]f32,
    sun_radiance: [4]f32,
    lights: u64,
    light_count: u32,
    _pad: u32 = 0,

    comptime {
        std.debug.assert(@offsetOf(FrameData, "lights") == 64);
        std.debug.assert(@sizeOf(FrameData) == 80);
    }
};

/// A point light as the shader reads it: `mesh.glsl`'s `PointLight`.
pub const PointLight = extern struct {
    /// Its position, and how far it reaches.
    position_range: [4]f32,
    /// Its colour times its intensity.
    radiance: [4]f32,
};

/// The frame's directional light.
pub const Sun = struct {
    /// Towards it, unit length.
    toward: [3]f32,
    radiance: [3]f32,
};

/// What lights a frame beside its lights: the camera, and the ambient.
pub const View = struct {
    view_projection: math.Mat4f,
    camera_position: math.Vec3f,
    ambient: math.Color,
};

/// `mesh.glsl`'s push constants: the view and the three buffers, by address.
const PushConstants = extern struct {
    view_projection: [16]f32,
    vertices: u64,
    draws: u64,
    frames: u64,

    comptime {
        std.debug.assert(@offsetOf(PushConstants, "vertices") == 64);
        std.debug.assert(@sizeOf(PushConstants) == 88);
    }
};

/// What a draw's pipeline differs by: a masked material discards (`mesh_mask.frag`), a double-sided one
/// culls nothing, and a mirrored placement turns its triangles round, so its front faces wind the other
/// way.
pub const Variant = struct {
    mask: bool = false,
    double_sided: bool = false,
    mirrored: bool = false,

    fn order(self: Variant) u3 {
        return @as(u3, @intFromBool(self.mask)) << 2 | @as(u3, @intFromBool(self.double_sided)) << 1 | @intFromBool(self.mirrored);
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

/// Where a frame is drawn: the scene images, and what fills them first.
pub const Target = struct {
    scene: SceneImages,
    clear_color: math.Color,
};

allocator: std.mem.Allocator,
gpu: Gpu.Context,
pipeline_layout: Gpu.PipelineLayout.Handle,
pipelines: PipelineCache(Variant) = .{},
draws: RecordBuffer(Draw),
frames: RecordBuffer(FrameData),
lights: RecordBuffer(PointLight),
/// This frame's lights: its sun, if its group has one, and its point lights.
sun: ?Sun = null,
point_lights: std.ArrayList(PointLight) = .empty,
/// This frame's draws, and their records, in the order recorded.
calls: std.ArrayList(Call) = .empty,
records: std.ArrayList(Draw) = .empty,
/// Scratch, kept for its capacity: the calls in the order they are drawn.
order: std.ArrayList(u32) = .empty,

pub fn init(allocator: std.mem.Allocator, gpu: Gpu.Context) Gpu.Context.Error!ForwardPass {
    const pipeline_layout = try gpu.createPipelineLayout(.{
        .shader_constants = &.{.{ .offset = 0, .size = @sizeOf(PushConstants), .visibility = .{ .vertex = true, .fragment = true } }},
    });
    errdefer gpu.destroyPipelineLayout(pipeline_layout);
    var draws: RecordBuffer(Draw) = try .init(gpu, 256);
    errdefer draws.deinit(gpu);
    var frames: RecordBuffer(FrameData) = try .init(gpu, 1);
    errdefer frames.deinit(gpu);
    const lights: RecordBuffer(PointLight) = try .init(gpu, 16);
    return .{ .allocator = allocator, .gpu = gpu, .pipeline_layout = pipeline_layout, .draws = draws, .frames = frames, .lights = lights };
}

pub fn deinit(self: *ForwardPass) void {
    self.point_lights.deinit(self.allocator);
    self.order.deinit(self.allocator);
    self.records.deinit(self.allocator);
    self.calls.deinit(self.allocator);
    self.lights.deinit(self.gpu);
    self.frames.deinit(self.gpu);
    self.draws.deinit(self.gpu);
    self.pipelines.deinit(self.allocator, self.gpu);
    self.gpu.destroyPipelineLayout(self.pipeline_layout);
}

/// `call` drawn in the next `render`, placed and shaded as `draw` says.
pub fn record(self: *ForwardPass, call: Call, draw: Draw) std.mem.Allocator.Error!void {
    try self.calls.ensureUnusedCapacity(self.allocator, 1);
    try self.records.append(self.allocator, draw);
    self.calls.appendAssumeCapacity(call);
}

/// `light` lighting the next `render`.
pub fn addLight(self: *ForwardPass, light: PointLight) std.mem.Allocator.Error!void {
    try self.point_lights.append(self.allocator, light);
}

/// Every recorded draw and light forgotten.
pub fn discard(self: *ForwardPass) void {
    self.calls.clearRetainingCapacity();
    self.records.clearRetainingCapacity();
    self.point_lights.clearRetainingCapacity();
    self.sun = null;
}

/// The recorded draws, through `view`, lit by the recorded lights, into `target`'s scene images,
/// cleared first — and forgotten, on every path.
pub fn render(self: *ForwardPass, frame: rendering.Frame, view: View, target: Target) CommandBuffer.Error!void {
    defer self.discard();
    const view_projection = view.view_projection;
    const count: u32 = @intCast(self.calls.items.len);
    const light_count: u32 = @intCast(self.point_lights.items.len);
    try self.draws.reserve(self.gpu, @max(count, 1));
    try self.lights.reserve(self.gpu, @max(light_count, 1));

    const cmd_buffer = try frame.commandBuffer();
    // Through the recorder: the buffers are one allocation per frame slot, and only it knows which.
    if (count > 0) try writeRecords(cmd_buffer, self.draws.handle, std.mem.sliceAsBytes(self.records.items));
    if (light_count > 0) try writeRecords(cmd_buffer, self.lights.handle, std.mem.sliceAsBytes(self.point_lights.items));
    const eye = view.camera_position;
    const frame_data: FrameData = .{
        .ambient = view.ambient.toArray(),
        .camera_position = .{ eye.x, eye.y, eye.z, 1 },
        .sun_direction = if (self.sun) |sun| sun.toward ++ [_]f32{1} else .{ 0, 0, 0, 0 },
        .sun_radiance = if (self.sun) |sun| sun.radiance ++ [_]f32{0} else .{ 0, 0, 0, 0 },
        .lights = try cmd_buffer.gpuAddress(self.lights.handle),
        .light_count = light_count,
    };
    try writeRecords(cmd_buffer, self.frames.handle, std.mem.asBytes(&frame_data));

    try cmd_buffer.beginRenderPass(.{
        .color_attachments = &.{.{ .target = .{ .offscreen = target.scene.color }, .clear_value = .{ .float = target.clear_color.toArray() } }},
        .depth_stencil_attachment = .{ .target = .{ .offscreen = target.scene.depth } },
        .sampled_targets = &.{},
        .size = target.scene.size,
    });
    defer cmd_buffer.endRenderPass();
    if (count == 0) return;

    // By pipeline, then mesh, so each is bound once a run.
    try self.order.resize(self.allocator, count);
    for (self.order.items, 0..) |*slot, index| slot.* = @intCast(index);
    std.mem.sort(u32, self.order.items, self.calls.items, struct {
        fn lessThan(calls: []const Call, a: u32, b: u32) bool {
            const first = calls[a];
            const second = calls[b];
            if (first.variant.order() != second.variant.order()) return first.variant.order() < second.variant.order();
            return first.vertices.value < second.vertices.value;
        }
    }.lessThan);

    var push: PushConstants = .{
        .view_projection = @bitCast(view_projection),
        .vertices = 0,
        .draws = try cmd_buffer.gpuAddress(self.draws.handle),
        .frames = try cmd_buffer.gpuAddress(self.frames.handle),
    };
    var bound_variant: ?Variant = null;
    var bound_mesh: ?Gpu.Buffer.Handle = null;
    for (self.order.items) |index| {
        const call = self.calls.items[index];
        if (bound_variant == null or bound_variant.?.order() != call.variant.order()) {
            try cmd_buffer.bindPipeline(try self.pipelines.findOrCreate(self.allocator, self.gpu, call.variant, self.pipeline_layout, createPipeline));
            bound_variant = call.variant;
        }
        if (bound_mesh == null or bound_mesh.?.value != call.vertices.value) {
            push.vertices = try self.gpu.gpuAddress(call.vertices);
            try cmd_buffer.setShaderConstants(self.pipeline_layout, 0, std.mem.asBytes(&push));
            try cmd_buffer.bindIndexBuffer(call.indices, 0, .u32);
            bound_mesh = call.vertices;
        }
        // The first instance names the draw's record (`mesh.vert`).
        try cmd_buffer.drawIndexed(call.index_count, 1, call.first_index, 0, index);
    }
}

fn writeRecords(cmd_buffer: CommandBuffer, buffer: Gpu.Buffer.Handle, bytes: []const u8) CommandBuffer.Error!void {
    const write = try cmd_buffer.beginBufferWrite(buffer, 0, bytes.len);
    errdefer cmd_buffer.cancelBufferWrite(write);
    @memcpy(write.bytes, bytes);
    try cmd_buffer.endBufferWrite(write);
}

fn createPipeline(gpu: Gpu.Context, variant: Variant, pipeline_layout: Gpu.PipelineLayout.Handle) Gpu.Context.Error!Gpu.Pipeline.Handle {
    const vertex: []const u32 = @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("mesh_vert_shader")));
    const fragment: []const u32 = if (variant.mask)
        @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("mesh_mask_frag_shader")))
    else
        @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("mesh_frag_shader")));
    return gpu.createGraphicsPipeline(.{
        .layout = pipeline_layout,
        .color_formats = &.{SceneImages.color_format},
        .depth_format = SceneImages.depth_format,
        .depth_state = .{},
        .blend = null,
        .cull_mode = if (variant.double_sided) .none else .back,
        // A triangle's front goes round anticlockwise seen from in front (`asset.MeshLayout`), which a
        // mirror turns round.
        .front_face = if (variant.mirrored) .clockwise else .counter_clockwise,
        .vertex_shader = .{ .code = vertex },
        .fragment_shader = .{ .code = fragment },
        // No vertex input: `mesh.vert` pulls its vertices through an address.
        .vertex_layout = .{ .stride = 0, .attributes = &.{} },
    });
}
