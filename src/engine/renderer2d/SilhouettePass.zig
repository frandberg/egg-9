//! Draws a frame's silhouettes — every rig group of the frame, each a region of one set of images at the
//! output's resolution — before the sprites: each group's parts flat into the images' color, each toned by
//! its slot, each pixel's slot rank beside it (a sprite pass of its own, `Target.ranked`), then each
//! region's effects over them into the images' effect color — the outline round the whole silhouette, the
//! shade, the inner edge, each slot's cast shadow (`silhouette.vert`, `silhouette.frag`). The sprite pass then composites
//! each region back among the sprites at its figure's depth, keeping each run's pixels by their rank
//! (`SpritePass.QuadData.silhouette`). Private to the renderer (`src/engine/CLAUDE.md`, the rig's
//! figure).
//!
//! Immediate, as the other passes: `addRegion` and the flat pass's draws record, `render` draws and
//! forgets. Regions are packed into the images as they are added, in rows, at fixed places in pixels, so
//! the images growing to hold them moves none.

const std = @import("std");
const shader_code = @import("../render_parts/shader_code.zig");
const math = @import("math");
const core = @import("core");

const Gpu = core.Gpu;
const rendering = core.rendering;
const Frame = rendering.Frame;
const SpritePass = @import("SpritePass.zig");
const RecordBuffer = @import("../render_parts/record_buffer.zig").RecordBuffer;

const SilhouettePass = @This();

/// The silhouette images' color format: the scene's linear fp16, so a group composited keeps what its
/// parts would have drawn.
pub const image_format: Gpu.Format.Color = .r16g16b16a16_sfloat;

/// The silhouette images: a region of each per group, the flat color and both ranks the sprite pass
/// draws (`SpritePass.Ranked`), and the effect color this pass makes of them.
const Images = struct {
    flat: Gpu.OffscreenTarget.Handle,
    ranks: Gpu.OffscreenTarget.Handle,
    shown: Gpu.OffscreenTarget.Handle,
    effect: Gpu.OffscreenTarget.Handle,
    size: math.Size2Du,

    fn destroy(self: Images, gpu: Gpu.Context) void {
        gpu.destroyOffscreenTarget(self.effect);
        gpu.destroyOffscreenTarget(self.shown);
        gpu.destroyOffscreenTarget(self.ranks);
        gpu.destroyOffscreenTarget(self.flat);
    }
};

/// A region's effects, in the images' pixels.
pub const RegionLook = struct {
    /// 0 for none.
    outline_width: f32 = 0,
    outline_color: math.Color = .black,
    /// 0 for none.
    edge_width: f32 = 0,
    edge_color: math.Color = .black,
    /// Toward the light, unit length, y down.
    toward_light: math.Vec2f = .{ .x = 0, .y = 0 },
    shade_offset: f32 = 0,
    /// 0 for none.
    shade_darkness: f32 = 0,
};

/// A slot's effects, by its rank in its region, in the images' pixels.
pub const MemberLook = struct {
    tone: f32 = 1,
    /// Whether it draws the region's inner edge on the earlier slots it lies over.
    edge: bool = true,
    /// Where its tone fades in from, and how far it takes to; `null` tones it whole.
    tone_gradient: ?struct { from: math.Vec2f, distance: f32 } = null,
    /// Where its inner edge fades from, none within `near`, all from `far`; `null` draws it whole.
    edge_fade: ?struct { from: math.Vec2f, near: f32, far: f32 } = null,
    shadow_offset: f32 = 0,
    /// 0 casts none.
    shadow_darkness: f32 = 0,
};

/// One region as `silhouette.vert` and `silhouette.frag` read it, std430.
const GpuRegion = extern struct {
    /// Its rectangle in the images' pixels: x, y, width, height.
    rect: [4]i32,
    outline_color: [4]f32,
    edge_color: [4]f32,
    toward_light: [2]f32,
    outline_width: f32,
    edge_width: f32,
    shade_offset: f32,
    shade_darkness: f32,
    /// Its slots' records start here, one per rank from 1.
    first_member: u32,
    member_count: u32,

    comptime {
        std.debug.assert(@sizeOf(GpuRegion) == 80);
        std.debug.assert(@offsetOf(GpuRegion, "outline_color") == 16);
        std.debug.assert(@offsetOf(GpuRegion, "edge_color") == 32);
        std.debug.assert(@offsetOf(GpuRegion, "toward_light") == 48);
        std.debug.assert(@offsetOf(GpuRegion, "shade_offset") == 64);
        std.debug.assert(@offsetOf(GpuRegion, "first_member") == 72);
    }
};

/// One slot of a region as `batch_ranked.frag` and `silhouette.frag` read it (`silhouette_member.glsl`),
/// std430.
const GpuMember = extern struct {
    tone_from: [2]f32,
    tone: f32,
    tone_distance: f32,
    edge_from: [2]f32,
    edge_near: f32,
    edge_far: f32,
    shadow_offset: f32,
    shadow_darkness: f32,
    /// `tone_gradient_bit`, `edge_fade_bit` and `edge_bit`.
    flags: u32,
    _padding: u32 = 0,

    const tone_gradient_bit: u32 = 1;
    const edge_fade_bit: u32 = 2;
    const edge_bit: u32 = 4;

    comptime {
        std.debug.assert(@sizeOf(GpuMember) == 48);
        std.debug.assert(@offsetOf(GpuMember, "edge_from") == 16);
        std.debug.assert(@offsetOf(GpuMember, "shadow_offset") == 32);
        std.debug.assert(@offsetOf(GpuMember, "flags") == 40);
    }
};

const PushConstants = extern struct {
    /// The images' size in pixels.
    size: [2]f32,
    regions: u64,
    members: u64,
    flat_index: u32,
    ranks_index: u32,
    shown_index: u32,
    sampler_index: u32,

    comptime {
        std.debug.assert(@offsetOf(PushConstants, "regions") == 8);
        std.debug.assert(@offsetOf(PushConstants, "flat_index") == 24);
        std.debug.assert(@offsetOf(PushConstants, "shown_index") == 32);
        std.debug.assert(@offsetOf(PushConstants, "sampler_index") == 36);
    }
};

allocator: std.mem.Allocator,
gpu: Gpu.Context,
/// Draws each group's parts flat into the images, their ranks beside them.
flat: SpritePass,
images: ?Images = null,
regions: std.ArrayList(GpuRegion) = .empty,
members: std.ArrayList(GpuMember) = .empty,
region_records: RecordBuffer(GpuRegion),
member_records: RecordBuffer(GpuMember),
pipeline_layout: Gpu.PipelineLayout.Handle,
pipeline: Gpu.Pipeline.Handle,
/// Each texel is fetched by its coordinates: the filter never applies, but a texture is read through a
/// sampler.
sampler: Gpu.Sampler.Handle,
/// The rows regions are packed in: as wide as `begin` makes them, each as tall as its tallest.
packer: Packer = .{},
/// Frames in a row whose regions needed at most half the images' height.
frames_oversized: u32 = 0,

/// Rows of regions from the top-left, each region where the last left off, a new row once one does not
/// fit, a pixel apart so nothing filtered reads a neighbor.
pub const Packer = struct {
    width: u32 = 0,
    /// The most the images reach down.
    max_height: u32 = 0,
    x: u32 = 0,
    y: u32 = 0,
    row_height: u32 = 0,
    /// How far down the regions reach: what the images must hold.
    bottom: u32 = 0,

    const gap = 1;

    /// Where a region of `size` goes, or `null` where none of the room left holds it.
    pub fn place(self: *Packer, size: math.Size2Du) ?[2]u32 {
        if (size.width == 0 or size.height == 0 or size.width > self.width) return null;
        if (self.x + size.width > self.width) {
            self.y += self.row_height + gap;
            self.x = 0;
            self.row_height = 0;
        }
        if (self.y + size.height > self.max_height) return null;
        const at: [2]u32 = .{ self.x, self.y };
        self.x += size.width + gap;
        self.row_height = @max(self.row_height, size.height);
        self.bottom = @max(self.bottom, self.y + size.height);
        return at;
    }
};

pub fn init(allocator: std.mem.Allocator, gpu: Gpu.Context) SpritePass.InitError!SilhouettePass {
    // Cleared to nothing: a region's pixels no slot covers are the outside of its silhouette.
    var flat = try SpritePass.init(allocator, gpu, .{ .max_quads = 64, .max_triangles = 64, .clear_color = .{ .float = .{ 0, 0, 0, 0 } } });
    errdefer flat.deinit();
    const region_records = try RecordBuffer(GpuRegion).init(gpu, 16);
    errdefer region_records.deinit(gpu);
    const member_records = try RecordBuffer(GpuMember).init(gpu, 64);
    errdefer member_records.deinit(gpu);
    const pipeline_layout = try gpu.createPipelineLayout(.{ .shader_constants = &.{.{
        .offset = 0,
        .size = @sizeOf(PushConstants),
        .visibility = .{ .vertex = true, .fragment = true },
    }} });
    errdefer gpu.destroyPipelineLayout(pipeline_layout);
    const sampler = try gpu.createSampler(.{ .min_filter = .nearest, .mag_filter = .nearest, .address_u = .clamp_to_edge, .address_v = .clamp_to_edge });
    errdefer gpu.destroySampler(sampler);
    const pipeline = try gpu.createGraphicsPipeline(.{
        .layout = pipeline_layout,
        .color_formats = &.{image_format},
        .depth_format = null,
        .depth_state = null,
        // Every pixel of a region is written, never composited.
        .blend = null,
        .primitives = .{ .vertices = .{ .shader = shader_code.embed("silhouette_vert"), .layout = .{ .stride = 0, .attributes = &.{} } } },
        .fragment_shader = shader_code.embed("silhouette_frag"),
    });
    return .{
        .allocator = allocator,
        .gpu = gpu,
        .flat = flat,
        .region_records = region_records,
        .member_records = member_records,
        .pipeline_layout = pipeline_layout,
        .pipeline = pipeline,
        .sampler = sampler,
    };
}

pub fn deinit(self: *SilhouettePass) void {
    self.regions.deinit(self.allocator);
    self.members.deinit(self.allocator);
    self.gpu.destroyPipeline(self.pipeline);
    self.gpu.destroySampler(self.sampler);
    self.gpu.destroyPipelineLayout(self.pipeline_layout);
    self.member_records.deinit(self.gpu);
    self.region_records.deinit(self.gpu);
    if (self.images) |images| images.destroy(self.gpu);
    self.flat.deinit();
}

/// Ready for a frame drawn onto an output of `size`: the rows as wide as a region of the whole output
/// and its effects round it, their room `max_heights` such outputs tall — what the device allows at
/// most — so a frame of figures filling the output twice over draws the rest as their parts rather
/// than holding images many outputs large.
pub fn begin(self: *SilhouettePass, size: math.Size2Du) void {
    const max_side = self.gpu.limits().max_texture_2d_size;
    self.packer = .{ .width = @min(@max(size.width + 64, 256), max_side), .max_height = @min(max_heights * size.height + 64, max_side) };
}

/// How many outputs tall the images' room is (`begin`).
pub const max_heights = 2;
/// How many frames in a row the images may hold more than twice what each needs before they are made
/// again at what is needed (`fitImages`).
pub const shrink_after_frames = 120;

/// Where `addRegion` put a region.
pub const Placement = struct {
    /// Its top-left in the images, in their pixels from their top-left.
    origin: [2]u32,
    /// Its first slot's record among the frame's: the slot of rank `r` is `first_member + r - 1`, which
    /// its draw through `flat` names (`SpritePass.drawRanked`).
    first_member: u32,
};

/// A region for a group drawn over `rect` of the output, its look, and one look per slot in rank order,
/// their places in the output's pixels: where it is in the images, or `null` where the images have no
/// room for it — which the caller draws without its silhouette. Its parts are drawn into the region
/// through `flat`, moved as the region is.
pub fn addRegion(self: *SilhouettePass, rect: math.Recti, look: RegionLook, members: []const MemberLook) std.mem.Allocator.Error!?Placement {
    std.debug.assert(members.len > 0 and members.len <= 255);
    try self.regions.ensureUnusedCapacity(self.allocator, 1);
    try self.members.ensureUnusedCapacity(self.allocator, members.len);
    const at = self.packer.place(rect.size) orelse return null;
    const shift: math.Vec2f = .{ .x = @as(f32, @floatFromInt(at[0])) - @as(f32, @floatFromInt(rect.origin.x)), .y = @as(f32, @floatFromInt(at[1])) - @as(f32, @floatFromInt(rect.origin.y)) };
    const first_member: u32 = @intCast(self.members.items.len);
    self.regions.appendAssumeCapacity(packRegion(.{ .origin = .{ .x = @intCast(at[0]), .y = @intCast(at[1]) }, .size = rect.size }, look, first_member, @intCast(members.len)));
    for (members) |member| self.members.appendAssumeCapacity(packMember(member, shift));
    return .{ .origin = at, .first_member = first_member };
}

/// Drops this frame's regions and draws without rendering them.
pub fn discard(self: *SilhouettePass) void {
    self.regions.clearRetainingCapacity();
    self.members.clearRetainingCapacity();
    self.packer.x = 0;
    self.packer.y = 0;
    self.packer.row_height = 0;
    self.packer.bottom = 0;
    self.flat.discard();
}

/// Draws this frame's regions — their parts flat, then their effects — and forgets them: the images the
/// sprite pass composites them from, or `null` for a frame with none.
pub fn render(self: *SilhouettePass, frame: Frame) rendering.CommandBuffer.Error!?SpritePass.Silhouettes {
    defer self.discard();
    if (self.regions.items.len == 0) return null;
    const images = try self.fitImages(.{ .width = self.packer.width, .height = self.packer.bottom });

    // Room for the records before the flat pass names their buffer: the flat pass tones each slot by its
    // own, the effect pass reads both.
    const count = self.regions.items.len;
    try self.region_records.reserve(self.gpu, @intCast(count));
    try self.member_records.reserve(self.gpu, @intCast(self.members.items.len));

    // One pixel of the images a unit, y down from their top-left, clip space's -1 at the top row.
    const width: f32 = @floatFromInt(images.size.width);
    const height: f32 = @floatFromInt(images.size.height);
    const view_projection: math.Mat4f = .{ .{ 2 / width, 0, 0, 0 }, .{ 0, 2 / height, 0, 0 }, .{ 0, 0, 1, 0 }, .{ -1, -1, 0, 1 } };
    try self.flat.render(frame, view_projection, .{
        .color = .{ .offscreen = images.flat },
        .color_format = image_format,
        .ranked = .{ .ranks = .{ .offscreen = images.ranks }, .shown = .{ .offscreen = images.shown }, .members = self.member_records.handle },
        .size = images.size,
    });

    // Vended after the flat pass's, so it runs after it — the images it reads are drawn by then. The
    // records are written through it all the same: a frame-scoped write lands in the frame slot's mapped
    // memory as it is made, read by every pass of the frame once it runs.
    const cmd_buffer = try frame.commandBuffer();
    inline for (.{ .{ self.region_records.handle, self.regions.items }, .{ self.member_records.handle, self.members.items } }) |pair| {
        const bytes = std.mem.sliceAsBytes(pair[1]);
        const write = try cmd_buffer.beginBufferWrite(pair[0], 0, bytes.len);
        errdefer cmd_buffer.cancelBufferWrite(write);
        @memcpy(write.bytes[0..bytes.len], bytes);
        try cmd_buffer.endBufferWrite(write);
    }
    try cmd_buffer.beginRenderPass(.{
        .color_attachments = &.{.{ .target = .{ .offscreen = images.effect }, .clear_value = .{ .float = .{ 0, 0, 0, 0 } } }},
        .depth_stencil_attachment = null,
        // Read by each region's pixels, so moved to `shader_read` before the pass opens.
        .sampled_targets = &.{ images.flat, images.ranks, images.shown },
        .size = images.size,
    });
    defer cmd_buffer.endRenderPass();
    try cmd_buffer.bindPipeline(self.pipeline);
    const constants: PushConstants = .{
        .size = .{ width, height },
        .regions = try cmd_buffer.gpuAddress(self.region_records.handle),
        .members = try cmd_buffer.gpuAddress(self.member_records.handle),
        .flat_index = try cmd_buffer.offscreenTextureIndex(images.flat),
        .ranks_index = try cmd_buffer.offscreenTextureIndex(images.ranks),
        .shown_index = try cmd_buffer.offscreenTextureIndex(images.shown),
        .sampler_index = try self.gpu.samplerIndex(self.sampler),
    };
    try cmd_buffer.setShaderConstants(self.pipeline_layout, 0, std.mem.asBytes(&constants));
    try cmd_buffer.draw(@intCast(count * 6), 1, 0, 0);
    return .{ .color = images.effect, .ranks = images.ranks };
}

/// The images holding at least `needed`: kept while they do, else made again — before the old ones are
/// destroyed, freed once the frames reading them finish. Made larger, they are as wide as the rows and
/// the next power of two down, never smaller than they were; after `shrink_after_frames` frames in a
/// row of needing at most half their height, they are made again at what the frame needs, so a moment
/// of many figures does not hold its images for the rest of the run.
fn fitImages(self: *SilhouettePass, needed: math.Size2Du) !Images {
    const max_side = self.gpu.limits().max_texture_2d_size;
    const fitted = @min(std.math.ceilPowerOfTwoAssert(u32, @max(needed.height, 64)), max_side);
    var old: math.Size2Du = .{ .width = 0, .height = 0 };
    if (self.images) |images| {
        const holds = images.size.width >= needed.width and images.size.height >= needed.height;
        self.frames_oversized = if (holds and fitted * 2 <= images.size.height) self.frames_oversized + 1 else 0;
        if (holds and self.frames_oversized < shrink_after_frames) return images;
        // Shrinking starts again from what this frame needs, wide as its rows.
        if (!holds) old = images.size;
    }
    self.frames_oversized = 0;
    const size: math.Size2Du = .{ .width = @max(old.width, needed.width), .height = @max(old.height, fitted) };
    const flat = try self.gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = image_format }, .sampled = true });
    errdefer self.gpu.destroyOffscreenTarget(flat);
    const ranks = try self.gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = SpritePass.ranks_format }, .sampled = true });
    errdefer self.gpu.destroyOffscreenTarget(ranks);
    const shown = try self.gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = SpritePass.ranks_format }, .sampled = true });
    errdefer self.gpu.destroyOffscreenTarget(shown);
    const effect = try self.gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = image_format }, .sampled = true });
    if (self.images) |images| images.destroy(self.gpu);
    self.images = .{ .flat = flat, .ranks = ranks, .shown = shown, .effect = effect, .size = size };
    return self.images.?;
}

/// A region as the shaders read it: its rectangle, its look, and where its slots' records are.
fn packRegion(rect: math.Recti, look: RegionLook, first_member: u32, member_count: u32) GpuRegion {
    return .{
        .rect = .{ rect.origin.x, rect.origin.y, @intCast(rect.size.width), @intCast(rect.size.height) },
        .outline_color = look.outline_color.toArray(),
        .edge_color = look.edge_color.toArray(),
        .toward_light = .{ look.toward_light.x, look.toward_light.y },
        .outline_width = look.outline_width,
        .edge_width = look.edge_width,
        .shade_offset = look.shade_offset,
        .shade_darkness = look.shade_darkness,
        .first_member = first_member,
        .member_count = member_count,
    };
}

/// A slot as the shaders read it, its fades' places moved by `shift` — from the output's pixels into the
/// images': what it has none of left at values that change nothing, its flags saying which fades it has.
fn packMember(look: MemberLook, shift: math.Vec2f) GpuMember {
    var member: GpuMember = .{
        .tone_from = .{ 0, 0 },
        .tone = look.tone,
        .tone_distance = 0,
        .edge_from = .{ 0, 0 },
        .edge_near = 0,
        .edge_far = 0,
        .shadow_offset = look.shadow_offset,
        .shadow_darkness = look.shadow_darkness,
        .flags = if (look.edge) GpuMember.edge_bit else 0,
    };
    if (look.tone_gradient) |gradient| {
        member.tone_from = .{ gradient.from.x + shift.x, gradient.from.y + shift.y };
        member.tone_distance = gradient.distance;
        member.flags |= GpuMember.tone_gradient_bit;
    }
    if (look.edge_fade) |fade| {
        member.edge_from = .{ fade.from.x + shift.x, fade.from.y + shift.y };
        member.edge_near = fade.near;
        member.edge_far = fade.far;
        member.flags |= GpuMember.edge_fade_bit;
    }
    return member;
}

test "a region packs its rectangle, look and slots' place; a slot its fades only with their flags, and its edge's" {
    const region = packRegion(.{ .origin = .{ .x = 3, .y = 4 }, .size = .{ .width = 20, .height = 10 } }, .{
        .outline_width = 2,
        .outline_color = .red,
        .toward_light = .{ .x = -1, .y = 0 },
        .shade_offset = 1.5,
        .shade_darkness = 0.25,
    }, 7, 3);
    try std.testing.expectEqual([4]i32{ 3, 4, 20, 10 }, region.rect);
    try std.testing.expectEqual([4]f32{ 1, 0, 0, 1 }, region.outline_color);
    try std.testing.expectEqual([2]f32{ -1, 0 }, region.toward_light);
    try std.testing.expectEqual(@as(f32, 0), region.edge_width);
    try std.testing.expectEqual(@as(u32, 7), region.first_member);
    try std.testing.expectEqual(@as(u32, 3), region.member_count);

    const plain = packMember(.{ .tone = 0.5, .edge = false }, .{ .x = 0, .y = 0 });
    try std.testing.expectEqual(@as(u32, 0), plain.flags);
    try std.testing.expectEqual(@as(f32, 0.5), plain.tone);
    try std.testing.expectEqual(@as(f32, 0), plain.shadow_darkness);
    const faded = packMember(.{ .tone_gradient = .{ .from = .{ .x = 1, .y = 2 }, .distance = 6 }, .edge_fade = .{ .from = .{ .x = 5, .y = 6 }, .near = 2, .far = 4 }, .shadow_offset = 3, .shadow_darkness = 0.5 }, .{ .x = 10, .y = -1 });
    try std.testing.expectEqual(GpuMember.tone_gradient_bit | GpuMember.edge_fade_bit | GpuMember.edge_bit, faded.flags);
    // Each place moved from the output into the images with its region.
    try std.testing.expectEqual([2]f32{ 11, 1 }, faded.tone_from);
    try std.testing.expectEqual(@as(f32, 6), faded.tone_distance);
    try std.testing.expectEqual([2]f32{ 15, 5 }, faded.edge_from);
    try std.testing.expectEqual(@as(f32, 4), faded.edge_far);
    try std.testing.expectEqual(@as(f32, 3), faded.shadow_offset);
}

test "regions pack in rows a pixel apart, a new row when one does not fit, none past the room" {
    var packer: Packer = .{ .width = 32, .max_height = 24 };
    try std.testing.expectEqual([2]u32{ 0, 0 }, packer.place(.{ .width = 10, .height = 8 }).?);
    try std.testing.expectEqual([2]u32{ 11, 0 }, packer.place(.{ .width = 10, .height = 4 }).?);
    // 22 + 12 is past 32: the next row, under the first's tallest and a pixel.
    try std.testing.expectEqual([2]u32{ 0, 9 }, packer.place(.{ .width = 12, .height = 6 }).?);
    try std.testing.expectEqual(@as(u32, 15), packer.bottom);
    // Wider than a row, and taller than the room left.
    try std.testing.expectEqual(@as(?[2]u32, null), packer.place(.{ .width = 33, .height = 1 }));
    try std.testing.expectEqual(@as(?[2]u32, null), packer.place(.{ .width = 4, .height = 20 }));
    try std.testing.expectEqual(@as(?[2]u32, null), packer.place(.{ .width = 0, .height = 2 }));
}
