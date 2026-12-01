//! The sun's shadow: every caster drawn depth-only from the sun into a shadow map the forward pass
//! samples (`shading.glsl`'s `findSunLight`), filtered there by hand over the texels around each point.
//!
//! **The map covers the camera's view out to the shadow distance**, bounded by a sphere
//! (`fitSphere`): a sphere is the same whichever way the camera turns, so turning does not resize the
//! map's texels and set its edges swimming. **And it moves only by whole texels** (`fitLightView`): the
//! sun's view is snapped to the map's grid, so a shadow's edge stays on the same texels as the camera
//! moves rather than shimmering across them.

const std = @import("std");
const math = @import("math");
const core = @import("core");

const Gpu = core.Gpu;
const rendering = core.rendering;
const CommandBuffer = rendering.CommandBuffer;
const DrawList = @import("DrawList.zig");
const SceneImages = @import("SceneImages.zig");
const PipelineCache = @import("../render_parts/pipeline_cache.zig").PipelineCache;

const ShadowPass = @This();

allocator: std.mem.Allocator,
gpu: Gpu.Context,
/// The map's side, in texels.
size: u32,
/// Made the first time a frame is shadowed, and kept.
map: ?Gpu.OffscreenTarget.Handle = null,
/// Nearest and clamped: the forward pass compares each texel's depth itself.
sampler: Gpu.Sampler.Handle,
pipeline_layout: Gpu.PipelineLayout.Handle,
pipelines: PipelineCache(DrawList.Variant) = .{},
list: DrawList,

pub fn init(allocator: std.mem.Allocator, gpu: Gpu.Context, size: u32) Gpu.Context.Error!ShadowPass {
    const sampler = try gpu.createSampler(.{ .min_filter = .nearest, .mag_filter = .nearest, .mipmap_filter = .nearest, .address_u = .clamp_to_edge, .address_v = .clamp_to_edge });
    errdefer gpu.destroySampler(sampler);
    const pipeline_layout = try DrawList.createLayout(gpu);
    errdefer gpu.destroyPipelineLayout(pipeline_layout);
    const list: DrawList = try .init(allocator, gpu);
    return .{ .allocator = allocator, .gpu = gpu, .size = size, .sampler = sampler, .pipeline_layout = pipeline_layout, .list = list };
}

pub fn deinit(self: *ShadowPass) void {
    self.list.deinit(self.gpu);
    self.pipelines.deinit(self.allocator, self.gpu);
    self.gpu.destroyPipelineLayout(self.pipeline_layout);
    self.gpu.destroySampler(self.sampler);
    if (self.map) |map| self.gpu.destroyOffscreenTarget(map);
}

/// The recorded casters drawn through `view_projection` into the map, cleared first — and forgotten,
/// on every path. The map, sampled by the forward pass after it.
pub fn render(self: *ShadowPass, frame: rendering.Frame, view_projection: math.Mat4f) CommandBuffer.Error!Gpu.OffscreenTarget.Handle {
    defer self.list.discard();
    const map = self.map orelse made: {
        const made = try self.gpu.createOffscreenTarget(.{ .size = .{ .width = self.size, .height = self.size }, .format = .{ .depth = SceneImages.depth_format }, .sampled = true });
        self.map = made;
        break :made made;
    };
    const cmd_buffer = try frame.commandBuffer();
    var push = DrawList.pushView(view_projection);
    push.draws = try self.list.write(self.gpu, cmd_buffer);
    try cmd_buffer.beginRenderPass(.{
        .color_attachments = &.{},
        .depth_stencil_attachment = .{ .target = .{ .offscreen = map } },
        .sampled_targets = &.{},
        .size = .{ .width = self.size, .height = self.size },
    });
    defer cmd_buffer.endRenderPass();
    try self.list.draw(self.gpu, cmd_buffer, &self.pipelines, self.pipeline_layout, createPipeline, push);
    return map;
}

/// Depth alone — no fragment stage — but for a masked material, whose holes cast none.
fn createPipeline(gpu: Gpu.Context, variant: DrawList.Variant, pipeline_layout: Gpu.PipelineLayout.Handle) Gpu.Context.Error!Gpu.Pipeline.Handle {
    const vertex: []const u32 = @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("shadow_vert_shader")));
    const mask: []const u32 = @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("shadow_mask_frag_shader")));
    const cull_mode, const front_face = variant.culling();
    return gpu.createGraphicsPipeline(.{
        .layout = pipeline_layout,
        .color_formats = &.{},
        .depth_format = SceneImages.depth_format,
        .depth_state = .{},
        .cull_mode = cull_mode,
        .front_face = front_face,
        // Steeper surfaces are pushed further back, so a surface does not shadow itself where its depth
        // rounds across a texel; the forward pass's normal offset does the rest.
        .depth_bias = .{ .constant = 1, .slope = 2 },
        .vertex_shader = .{ .code = vertex },
        .fragment_shader = if (variant.mask) .{ .code = mask } else null,
        .vertex_layout = .{ .stride = 0, .attributes = &.{} },
    });
}

/// A sphere around what the camera sees out to the shadow distance.
pub const Sphere = struct {
    centre: math.Vec3f,
    radius: f32,
};

/// The sphere around `corners` — a view's eight, from `Camera.frustumCorners` — centred on their mean,
/// as small as reaches the farthest.
pub fn fitSphere(corners: [8]math.Vec3f) Sphere {
    var sum: @Vector(3, f32) = @splat(0);
    for (corners) |corner| sum += @Vector(3, f32){ corner.x, corner.y, corner.z };
    const centre = sum / @as(@Vector(3, f32), @splat(8));
    var radius: f32 = 0;
    for (corners) |corner| {
        const offset = @Vector(3, f32){ corner.x, corner.y, corner.z } - centre;
        radius = @max(radius, @sqrt(@reduce(.Add, offset * offset)));
    }
    return .{ .centre = .{ .x = centre[0], .y = centre[1], .z = centre[2] }, .radius = radius };
}

/// The sun's view-projection: an orthographic view along `forward` holding `sphere`, its square
/// `map_size` texels a side, and `reach_back` further towards the sun, for casters outside the sphere
/// whose shadows fall into it. Its centre is snapped to the map's texels.
pub fn fitLightView(sphere: Sphere, forward: math.Vec3f, map_size: u32, reach_back: f32) math.Mat4f {
    const rotation = math.Quat.fromLookDirection(forward, .{ .x = 0, .y = 1, .z = 0 });
    const turn: math.Transform3D = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = rotation };
    const right = turn.right();
    const up = turn.up();
    const along = turn.forward();
    const r = sphere.radius;
    const texel = 2 * r / @as(f32, @floatFromInt(map_size));
    const c = sphere.centre;
    const snapped_x = @round(math.Vector.dot(c, right) / texel) * texel;
    const snapped_y = @round(math.Vector.dot(c, up) / texel) * texel;
    const depth = math.Vector.dot(c, along) - r - reach_back;
    const eye: math.Vec3f = .{
        .x = right.x * snapped_x + up.x * snapped_y + along.x * depth,
        .y = right.y * snapped_x + up.y * snapped_y + along.y * depth,
        .z = right.z * snapped_x + up.z * snapped_y + along.z * depth,
    };
    const view = (math.Transform3D{ .position = eye, .rotation = rotation }).inverseMat4();
    const projection = math.makeOrthographic(-r, r, -r, r, 0, 2 * r + reach_back);
    return math.Matrix.mulMat(projection, view);
}

test "a view's sphere holds every corner and touches the farthest" {
    // A box 2 by 2 by 10, its far corners furthest from its middle: √(1 + 1 + 25) = 5.196.
    var corners: [8]math.Vec3f = undefined;
    for (&corners, 0..) |*corner, index| corner.* = .{
        .x = if (index & 1 == 0) -1 else 1,
        .y = if (index & 2 == 0) -1 else 1,
        .z = if (index & 4 == 0) -5 else 5,
    };
    corners[0].x = -1.5;
    const sphere = fitSphere(corners);
    var farthest: f32 = 0;
    for (corners) |corner| {
        const reach = @sqrt((corner.x - sphere.centre.x) * (corner.x - sphere.centre.x) + (corner.y - sphere.centre.y) * (corner.y - sphere.centre.y) + (corner.z - sphere.centre.z) * (corner.z - sphere.centre.z));
        try std.testing.expect(reach <= sphere.radius + 1e-5);
        farthest = @max(farthest, reach);
    }
    // Tight: a radius of ±1e9 holds every corner too.
    try std.testing.expectApproxEqAbs(farthest, sphere.radius, 1e-5);
}

test "the sun's view moves by whole texels, however little its sphere moves" {
    // A map of 64 texels over a sphere of radius 4: a texel is 0.125. The world's origin is drawn at a
    // whole number of texels from the map's centre for every centre — so a sphere moved by a fraction
    // of a texel moves the view by none, or by a whole one.
    const forward = math.Vector.normalize(math.Vec3f{ .x = 0.3, .y = -1, .z = 0.4 });
    const texel_ndc = 2.0 / 64.0;
    for ([_]f32{ 0, 0.01, 0.03, 0.06, 0.11 }) |shift| {
        const view = fitLightView(.{ .centre = .{ .x = 1 + shift, .y = 2, .z = 3 - shift }, .radius = 4 }, forward, 64, 10);
        const origin = math.Matrix.mulVec(view, math.Vec4f{ .x = 0, .y = 0, .z = 0, .w = 1 });
        inline for (.{ origin.x, origin.y }) |ndc| {
            const texels = ndc / texel_ndc;
            try std.testing.expectApproxEqAbs(@round(texels), texels, 1e-3);
        }
    }
}
