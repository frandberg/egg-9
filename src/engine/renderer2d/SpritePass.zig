const std = @import("std");
const math = @import("math");
const core = @import("core");

const Gpu = core.Gpu;
const rendering = core.rendering;
const Frame = rendering.Frame;
const CommandBuffer = rendering.CommandBuffer;
const camera = @import("../camera/camera.zig");
const OrthographicCamera = camera.Orthographic;
const RecordBuffer = @import("record_buffer.zig").RecordBuffer;
const PipelineCache = @import("pipeline_cache.zig").PipelineCache;

const SpritePass = @This();

/// Where a frame's quads are drawn: a colour attachment and perhaps a depth one, one size. The scene
/// images, for the world; the output itself, for the screen layer drawn after the post pass.
pub const Target = struct {
    color: rendering.RenderTarget,
    color_format: Gpu.Format.Color,
    depth: ?rendering.RenderTarget = null,
    depth_format: ?Gpu.Format.Depth = null,
    /// What the light is shaded by, which only the scene has. See `Lit`.
    lit: ?Lit = null,
    size: math.Size2Du,
    /// The colour is display-referred and its format does not encode sRGB on write, so the shader
    /// encodes — an output that is not an sRGB format. Blending then happens on encoded values, the
    /// usual cost of such an output. `false` for the linear scene, and for an sRGB output, which
    /// encodes itself.
    encode_srgb: bool = false,
};

/// The scene's attachments beside its colour, written under the same alpha blend so they follow
/// coverage as the colour does — the top surface wins, a translucent edge mixes.
pub const Lit = struct {
    /// The unlit mask (`mask_format`): where an unlit quad is on top, which the post pass leaves out
    /// of the light.
    mask: rendering.RenderTarget,
    /// The normal buffer (`normals_format`): each pixel's surface normal in the world, `rg` its x and
    /// y as `0..1` for `-1..1`, `b` how much of it is a normal-mapped quad's (1) rather than a flat
    /// one's (0) — what the light pass shades by (`LightPass`).
    normals: rendering.RenderTarget,
};

/// What a pipeline is built for: its attachments' formats. One pipeline per set the pass has drawn
/// to, made the first time — the scene's, an output's.
const Formats = struct {
    color: Gpu.Format.Color,
    depth: ?Gpu.Format.Depth,
    /// The mask and the normal buffer beside the colour (`Lit`), and the shader that writes them
    /// (`batch_lit.frag`).
    lit: bool,
};

/// The unlit mask's format: one channel, 0 lit and 1 unlit, blended as coverage.
pub const mask_format: Gpu.Format.Color = .r8_unorm;
/// The normal buffer's format: eight bits a channel is ample for a direction a light is shaded by.
pub const normals_format: Gpu.Format.Color = .r8g8b8a8_unorm;
/// What the normal buffer is cleared to: no normal at all, weight 0 — what a flat quad writes too.
const flat_normal: [4]f32 = .{ 0.5, 0.5, 0, 0 };

pub const Desc = struct {
    /// How many quads one frame may draw. Sizes the quad buffer, and grows on demand rather than
    /// capping — see `grow`.
    ///
    /// A quad costs 80 B (`@sizeOf(GpuQuad)`), and the buffer is *dynamic*, so that multiplies by
    /// `VulkanConfig.max_frames_in_flight`: 1024 quads is 240 KB at the default depth of 3, 100k quads
    /// is 24 MB. Growth is amortised doubling, so this is a starting point rather than a limit.
    max_quads: u32 = 1024,
    /// What the colour attachment is cleared to, or `null` to keep what an earlier pass drew there —
    /// a background, say. Depth is always cleared: this is the pass that uses it.
    clear_color: ?rendering.RenderPass.ColorClearValue = .{ .float = .{ 0.1, 0.1, 0.1, 1.0 } },
};

allocator: std.mem.Allocator,
/// How many quads the buffer currently holds. Raised by `grow`, never lowered — a scene that peaked
/// once will peak again, and shrinking would mean another device stall.
gpu: Gpu.Context,
/// `Desc.clear_color`: what the scene's colour is cleared to, or `null` to load it.
clear_color: ?rendering.RenderPass.ColorClearValue,

/// One `GpuQuad` per drawn quad, rewritten every frame and read by the vertex shader through its
/// address — see `batch.vert`. Nothing is staged, unlike the vertex/index pair this replaced: the
/// index pattern lives in `batch.vert`, so there is no static upload and no flush that every later
/// `destroyBuffer` had to wait behind.
quads: RecordBuffer(GpuQuad),

pipeline_layout: Gpu.PipelineLayout.Handle,
/// By the formats drawn to, built on first use, as the post pass's are per output format.
pipelines: PipelineCache(Formats) = .{},

/// One clamped sampler per filter — under linear filtering, repeat would wrap a sprite's edge into
/// its opposite one. Both indices in the device's global sampler table ride in the push constants,
/// and each quad says which it samples with (`Quad.filter`, a bit of its record); it also carries its
/// texture's global index (`Gpu.Context.textureIndex`), so nothing is written per frame, per batch or
/// per texture — there is no table here at all.
linear_sampler: Gpu.Sampler.Handle,
nearest_sampler: Gpu.Sampler.Handle,

/// This frame's recorded draws.
///
/// Nothing here outlives a frame: `draw` appends and `render` consumes and clears. That is what
/// separates this from the retained store it replaced — there are no ids into it, nothing to go
/// stale, and no second copy of data an entity already owns. The renderer holds it only to keep its
/// capacity across frames, exactly as it holds `order`.
draws: std.MultiArrayList(Draw) = .empty,
/// Indices into `draws` that survived culling, farthest first. Rebuilt by every `render`.
///
/// Not a column of `draws`: it is a *filtered* subset, so its length is its own.
order: std.ArrayList(u32) = .empty,

/// One quad to draw this frame. Submitted by value to `draw` and copied into the columns above,
/// so the caller keeps no relationship to the renderer once the call returns.
pub const Quad = struct {
    /// A `Transform2D` rather than the `Mat4f` it becomes: 24 bytes against 64, it is what every
    /// caller already has (`Atlas.Sprite.transform` returns one), and its linear part is built once
    /// per quad in `packQuad`.
    transform: math.Transform2D,
    /// The texture to sample, by its global table index (`Gpu.Context.textureIndex`), resolved by
    /// `render` — or `null` for a quad of solid `tint`, what a debug line or a fade is
    /// (`Renderer2D.Lines`). Optional rather than defaulted to a white texture: a solid quad samples
    /// nothing, so it needs no texture loaded to stand for "none", and no default can hide a sprite
    /// whose texture was forgotten — `null` is written out.
    ///
    /// A texture, not an offscreen target. A sampled target does have global indices, one per frame
    /// slot, but which one is current is known only while recording (`offscreenTextureIndex`), so a
    /// quad naming one would carry a target handle that `render` resolves on the recorder — a small
    /// change, waiting for something that draws a render target as a sprite.
    texture: ?Gpu.Texture.Handle,
    /// Which part of the texture to draw, in 0..1 texture space with the origin at its top-left.
    /// `null` draws all of it.
    ///
    /// Normalised rather than pixels, so the pass never needs a texture's size. Whatever knows the
    /// pixel dimensions — an atlas — converts once.
    source: ?math.Rectf = null,
    /// The source rect holds this sprite turned 90° **clockwise**, as atlas packers do to fit
    /// sprites together more tightly. Set it and the texcoords are turned back; `source` must then
    /// be the rect the pixels actually occupy, which is the sprite's rect transposed.
    ///
    /// `core.Assets.Atlas.Sprite` reports both, so an atlas sprite passes them straight through.
    source_rotated: bool = false,
    /// Multiplied with the sampled texel. White leaves the texture as it is; alpha scales the whole
    /// sprite's opacity.
    tint: math.Color = .white,
    /// How the texture is sampled: `.nearest` keeps pixel art's texels hard-edged squares when
    /// magnified. Per quad, not per renderer, because it is the art's — an atlas's
    /// (`atlas.MetaData.filter`), which `sprite.resolve` copies here — and one frame draws art of both
    /// kinds. It was one `filter` for the whole renderer, which every program that drew the same art
    /// had to restate.
    filter: Gpu.Sampler.Filter = .linear,
    /// Which of two quads at the same depth is on top: the lower draws first, so the higher covers it.
    /// Depth always decides first; this breaks its ties, and submission order breaks what is left.
    ///
    /// A key rather than a convention about submission order. "Hand tiles over before sprites" was
    /// that convention, kept by hand in the game and copied into the editor so its view stacked as
    /// Play did; a key is honoured whoever submits and in whatever order. A tilemap's tiles are
    /// `tilemap.backdrop_sort_order` (−1), so a map is the backdrop to what stands at its depth.
    /// `i16`, as Unity's sorting order is: a handful of named bands, never a second depth.
    sort_order: i16 = 0,
    /// Out of the light: drawn at its own colour in a lit scene, as a glow or a lamp is, the ambient
    /// and the lights passing it by. It covers what is beneath it in the unlit mask as its colour
    /// covers it, so a lit quad in front lights it again.
    unlit: bool = false,
    /// What the texel says about the quad: its colour (`.texture`), or how far each point is from an
    /// edge (`.distance_field`, a font's glyph). A solid quad samples nothing, so ignores it.
    coverage: Coverage = .texture,
    /// The texture's normal map, sampled where the texture is — an atlas's normal page
    /// (`Assets.Atlas.normal_page`), which `sprite.resolve` copies here — or `null` for a quad lit
    /// flat, as every quad was before. Its texels are normals in the texture's own frame, x right and
    /// y up in the image; the pass turns them into the world with the quad, turned, flipped and, for a
    /// `source_rotated` sprite, turned back with its texcoords.
    normal_map: ?Gpu.Texture.Handle = null,

    pub const Coverage = union(enum) {
        /// The texel is a colour, multiplied by `tint`.
        texture,
        /// The texel's red is a distance, 0.5 on an edge and more inside — a font's page
        /// (`asset.FontLayout`). The quad is `tint` where the distance is past the edge, edged over one
        /// screen pixel, so it stays crisp at any size it is drawn at; drawn smaller than its texels, each
        /// pixel is covered by how much of it is inside. Sample it `.linear`: the edge is found between
        /// texels.
        distance_field: DistanceField,
    };

    pub const DistanceField = struct {
        /// How many texels the distance takes to run from 0 to 1 — `asset.FontLayout.distance_range`:
        /// what one screen pixel is in distance, once the draw's scale says how many texels it spans.
        range: f32,
    };
};

/// What the sort reads, and nothing else: farthest first, then lowest `sort_order`.
const SortKey = struct {
    depth: f32,
    sort_order: i16,
};

/// One submitted quad, stored column-wise.
///
/// `MultiArrayList` rather than three `ArrayList`s for the correctness first and the layout second:
/// one `len` and one allocation mean the columns cannot disagree in length, where three independent
/// lists could have an append succeed on some and fail on others. The three-list version needed an
/// `ensureUnusedCapacity` on each before appending to any, plus a test pinning their lengths; this
/// makes that state unrepresentable.
///
/// Three fields rather than seven because the access patterns differ: `sort_key` is read `O(n log n)`
/// times by the sort and by nothing else; `texture` once per surviving quad, by `render`; and
/// `quad_data` twice — once by the cull and once by `packQuad`. No reader wants all three at
/// one index, which is why they are columns at all. Splitting `quad_data` into its fields as
/// well would turn each of those two walks into several, since the draw order is sorted and the columns
/// are not walked in step.
const Draw = struct {
    sort_key: SortKey,
    /// Resolved to a table slot by `render`, not here: `draw` is a plain append with no device
    /// interaction, which is also what keeps the ordering and culling logic testable without a GPU.
    texture: ?Gpu.Texture.Handle,
    /// Resolved with `texture`, for the same reason.
    normal_map: ?Gpu.Texture.Handle,
    quad_data: QuadData,
};

/// Everything `packQuad` reads, and nothing the sort or the batcher does. Kept together so the quad
/// write is one access into one column rather than three.
const QuadData = struct {
    transform: math.Transform2D,
    source: ?math.Rectf,
    source_rotated: bool,
    tint: math.Color,
    filter: Gpu.Sampler.Filter = .linear,
    coverage: Quad.Coverage = .texture,
    unlit: bool = false,
};

/// One quad as the vertex shader reads it — `Quad` in `batch.vert`, in std430 layout.
///
/// **One record per quad, not four vertices.** The corners are generated in the shader from
/// `gl_VertexIndex`, so what used to be 160 B of vertices plus 24 B of indices per quad is 64 B, and
/// the static index buffer — and the transfer upload and flush it needed at every growth — is gone.
/// The work moved is four multiply-adds per vertex, which a vertex shader does for free.
///
/// The transform is stored as its 2D linear part plus a translation rather than a `Mat4f`: the other
/// eight entries of a 2D transform's matrix are constants, and 64 B is a cache line.
const GpuQuad = extern struct {
    /// Columns 0 and 1 of `Transform2D.mat4`, xy only: `(axis_x.x, axis_x.y, axis_y.x, axis_y.y)`.
    axes: [4]f32,
    origin: [3]f32,
    /// The table index in the low 27 bits (`index_mask`) and five flags above it: `unlit_bit` for a
    /// quad the light does not reach (`Quad.unlit`), `distance_bit` for a texel that is a distance
    /// (`Quad.Coverage.distance_field`), `nearest_bit` for a quad sampled nearest, `solid_bit` for one
    /// that samples nothing (index 0, unread), and `rotated_bit` for a source rect holding the sprite
    /// turned clockwise — the shaders' `quad_flags.glsl`, which a test reads. 27 bits of index is far
    /// beyond any device's table: the M4 Pro's update-after-bind limit is a million, 20 bits.
    texture_and_flags: u32,
    /// `(u, v, width, height)` of the source rect, top-left origin.
    source: [4]f32,
    tint: [4]f32,
    /// The normal map's index in the global table, or `no_normal_map` for a quad lit flat. A word
    /// of its own, since the texture word has none to spare; the record grows to 80 B, five 16-byte
    /// rows, for it.
    normal_index: u32,
    /// A distance field's `Quad.DistanceField.range`, or 0 for any other quad, unread. In the padding
    /// the normal map's word left, so the record stays 80 B.
    field_range: f32,
    _padding: [2]u32 = .{ 0, 0 },

    const no_normal_map: u32 = std.math.maxInt(u32);
    const index_mask: u32 = (1 << 27) - 1;
    const unlit_bit: u32 = 1 << 27;
    const distance_bit: u32 = 1 << 28;
    const nearest_bit: u32 = 1 << 29;
    const solid_bit: u32 = 1 << 30;
    const rotated_bit: u32 = 1 << 31;

    comptime {
        // std430 offsets of `Quad` in `batch.vert`. A field reordered on one side only would draw
        // garbage with no error anywhere, so this is checked rather than trusted.
        std.debug.assert(@sizeOf(GpuQuad) == 80);
        std.debug.assert(@offsetOf(GpuQuad, "axes") == 0);
        std.debug.assert(@offsetOf(GpuQuad, "origin") == 16);
        std.debug.assert(@offsetOf(GpuQuad, "texture_and_flags") == 28);
        std.debug.assert(@offsetOf(GpuQuad, "source") == 32);
        std.debug.assert(@offsetOf(GpuQuad, "tint") == 48);
        std.debug.assert(@offsetOf(GpuQuad, "normal_index") == 64);
        std.debug.assert(@offsetOf(GpuQuad, "field_range") == 68);
    }
};

/// What `batch.vert` reads as push constants: the camera, and where this frame's quads are.
const PushConstants = extern struct {
    /// `Mat4f` as plain arrays: an `extern struct` cannot hold `@Vector`s, whose in-memory layout
    /// the C ABI does not pin. Same bytes — column-major, four floats per column.
    view_projection: [4][4]f32,
    /// `CommandBuffer.gpuAddress` of this frame's slot of the quad buffer (`quads`).
    quads: u64,
    /// The two samplers' global indices, read by the fragment stage (`sprite.glsl`) at these offsets:
    /// one flag per quad picks between them. A flag rather than a sampler index packed in the record,
    /// so the record stays 64 B and the sampler table's size (`VulkanConfig.max_samplers`) is not
    /// capped by a field width.
    linear_sampler: u32,
    nearest_sampler: u32,
    /// `Target.encode_srgb`, for the fragment stage.
    encode_srgb: u32,

    comptime {
        std.debug.assert(@offsetOf(PushConstants, "linear_sampler") == 72);
        std.debug.assert(@offsetOf(PushConstants, "nearest_sampler") == 76);
        std.debug.assert(@offsetOf(PushConstants, "encode_srgb") == 80);
        // Rounded up to the `u64` address's alignment; the shader's block ends at 84.
        std.debug.assert(@sizeOf(PushConstants) == 88);
    }
};

pub fn init(
    allocator: std.mem.Allocator,
    gpu: Gpu.Context,
    desc: Desc,
) !SpritePass {
    if (desc.max_quads == 0) return error.EmptyBatchCapacity;

    const quads = try RecordBuffer(GpuQuad).init(gpu, desc.max_quads);
    errdefer quads.deinit(gpu);

    const linear_sampler = try gpu.createSampler(.{ .min_filter = .linear, .mag_filter = .linear, .address_u = .clamp_to_edge, .address_v = .clamp_to_edge });
    errdefer gpu.destroySampler(linear_sampler);
    const nearest_sampler = try gpu.createSampler(.{ .min_filter = .nearest, .mag_filter = .nearest, .address_u = .clamp_to_edge, .address_v = .clamp_to_edge });
    errdefer gpu.destroySampler(nearest_sampler);

    const shader_constant_range = Gpu.ShaderConstants.Range{
        .offset = 0,
        .size = @sizeOf(PushConstants),
        .visibility = .{ .vertex = true, .fragment = true },
    };
    const pipeline_layout = try gpu.createPipelineLayout(.{
        .shader_constants = &.{shader_constant_range},
    });
    errdefer gpu.destroyPipelineLayout(pipeline_layout);

    return SpritePass{
        .allocator = allocator,
        .clear_color = desc.clear_color,
        .linear_sampler = linear_sampler,
        .nearest_sampler = nearest_sampler,
        .gpu = gpu,
        .quads = quads,
        .pipeline_layout = pipeline_layout,
    };
}

pub fn deinit(self: *SpritePass) void {
    self.order.deinit(self.allocator);
    self.draws.deinit(self.allocator);
    self.pipelines.deinit(self.allocator, self.gpu);
    self.gpu.destroyPipelineLayout(self.pipeline_layout);
    self.gpu.destroySampler(self.nearest_sampler);
    self.gpu.destroySampler(self.linear_sampler);
    self.quads.deinit(self.gpu);
}

/// Records a quad to be drawn by the next `render`.
///
/// Immediate, not retained: the quad is copied into this frame's columns and the caller keeps no
/// handle into the renderer. Scene data lives with whatever owns the entities, and every frame walks
/// it and submits — which is why there is no `removeQuad` and nothing to keep in sync.
///
/// A plain append: no device call, which is what keeps the ordering and culling logic testable
/// without a GPU. The texture is resolved to a table slot later, by `render`.
pub fn draw(self: *SpritePass, quad: Quad) !void {
    try self.draws.append(self.allocator, .{
        // The sort key, extracted once here rather than gathered from the transform during the sort.
        // Its depth is still *derived* rather than supplied, which is what keeps it in agreement with
        // what the depth test sees: `batch.vert` gives every local corner z = 0 and adds `origin`,
        // which is this translation, so every vertex of this quad lands on exactly this z.
        .sort_key = .{ .depth = quad.transform.translation.z, .sort_order = quad.sort_order },
        .texture = quad.texture,
        .normal_map = quad.normal_map,
        .quad_data = .{
            .transform = quad.transform,
            .source = quad.source,
            .source_rotated = quad.source_rotated,
            .tint = quad.tint,
            .filter = quad.filter,
            .coverage = quad.coverage,
            .unlit = quad.unlit,
        },
    });
}

/// Drops this frame's draws. Called by `render` on every path, including its early returns.
/// Drop this frame's draws without rendering them — a frame skipped because the output has no area.
pub fn discard(self: *SpritePass) void {
    self.reset();
}

fn reset(self: *SpritePass) void {
    self.draws.clearRetainingCapacity();
    // Indices into `draws`, so they are meaningless the moment it is cleared. Both keep their
    // capacity, which is the only reason either lives on the renderer.
    self.order.clearRetainingCapacity();
}

/// Farthest first; between equal depths, lowest `sort_order` first.
fn drawsBefore(keys: []const SortKey, lhs: u32, rhs: u32) bool {
    const a = keys[lhs];
    const b = keys[rhs];
    if (a.depth != b.depth) return a.depth > b.depth;
    return a.sort_order < b.sort_order;
}

/// Fills `order` with the draws that overlap `view_bounds`, farthest first, then by `sort_order`.
///
/// Culling happens here rather than in `draw` because that is where the camera is — hoisting it to a
/// field set before the draw loop would put back the begin/draw/end sequencing this API exists
/// without. It runs before the sort, so offscreen quads cost nothing to order either.
///
/// This is a *narrow-phase* cull: by the time a quad is here its entity has already been walked and
/// its quad_data copied. Skipping entities wholesale needs a spatial structure, and that belongs to
/// whoever owns them — the renderer has no idea how the world is laid out.
///
/// `std.mem.sort` is a **stable** block sort, and that is load-bearing rather than incidental: an equal
/// key is the common case in 2D (everything at 0), and an unstable sort would let those quads swap
/// between frames, which presents as flicker and is miserable to trace back here. Never
/// `sortUnstable`.
fn computeDrawOrder(
    quad_data: []const QuadData,
    keys: []const SortKey,
    view_bounds: math.AABB2f,
    order: *std.ArrayList(u32),
    allocator: std.mem.Allocator,
) !void {
    order.clearRetainingCapacity();
    for (quad_data, 0..) |quad, index| {
        if (!view_bounds.overlaps(quad.transform.bounds())) continue;
        try order.append(allocator, @intCast(index));
    }
    std.mem.sort(u32, order.items, keys, drawsBefore);
}

/// Draw this frame's quads into `target`, through `ortho_camera`, and forget them.
pub fn render(self: *SpritePass, frame: Frame, ortho_camera: OrthographicCamera, target: Target) !void {
    // Every path, including the early returns below. Recorded draws are frame-scoped, and one that
    // survived into the next frame would draw twice and then keep accumulating — a slow leak, and a
    // scene that never clears.
    defer self.reset();

    // Hoisted: `items` recomputes a column's slice from the shared allocation on every call, and the
    // size is read by the cull, the projection and the render pass, which all have to agree on it.
    const target_size = target.size;
    const quad_data = self.draws.items(.quad_data);

    // Farthest first, so a transparent quad composites against whatever is behind it, and only what
    // the camera can actually see.
    const view_bounds = ortho_camera.worldBounds(target_size);
    try computeDrawOrder(
        quad_data,
        self.draws.items(.sort_key),
        view_bounds,
        &self.order,
        self.allocator,
    );

    // One draw against one buffer, so the only limit is its capacity. Counted after
    // culling, so what is offscreen does not count against it.
    try self.quads.reserve(self.gpu, @intCast(self.order.items.len));

    const cmd_buffer = try frame.commandBuffer();
    const pipeline = try self.pipelines.findOrCreate(self.allocator, self.gpu, .{ .color = target.color_format, .depth = target.depth_format, .lit = target.lit != null }, self.pipeline_layout, createPipeline);

    self.beginRenderPass(cmd_buffer, target) catch |err| switch (err) {
        // Drawing onto a surface whose swapchain went out of date mid-resize, as the post pass absorbs:
        // the frame is skipped and the next one draws. The scene images are offscreen and always
        // resolve, so for them every error reaching here is real.
        error.FailedToAcquireAttachment => return,
        else => return err,
    };
    defer cmd_buffer.endRenderPass();

    try cmd_buffer.bindPipeline(pipeline);

    // One draw. With no texture-count limit there is nothing to split a batch on any more — the
    // only bound is buffer capacity, and `grow` above has already ensured it fits.
    const quad_count = self.order.items.len;
    if (quad_count == 0) return;

    // Through the command buffer, not the context: the quad buffer is dynamic, so it is one
    // allocation per frame slot and only the recorder knows which slot is recording. The context
    // path would write a slot an earlier frame may still be reading.
    // A block, so the errdefer is disarmed once `endBufferWrite` succeeds: cancelling a write that
    // is already closed is a stale-handle error the cancel path logs at `.err`.
    {
        const buffer_write = try cmd_buffer.beginBufferWrite(
            self.quads.handle,
            0,
            quad_count * @sizeOf(GpuQuad),
        );
        errdefer cmd_buffer.cancelBufferWrite(buffer_write);

        const textures = self.draws.items(.texture);
        const normal_maps = self.draws.items(.normal_map);

        // Resolved here rather than in `draw`, so only the quads that survived culling cost a lookup —
        // and so `draw` stays free of device calls.
        for (self.order.items, 0..) |draw_index, slot| {
            const texture_index: ?u32 = if (textures[draw_index]) |texture| try self.gpu.textureIndex(texture) else null;
            // The flags take the top five bits; a table that large is not a real configuration.
            if ((texture_index orelse 0) > GpuQuad.index_mask) return error.TextureIndexTooLarge;
            const normal_index: ?u32 = if (normal_maps[draw_index]) |normal_map| try self.gpu.textureIndex(normal_map) else null;
            const quad = packQuad(quad_data[draw_index], texture_index, normal_index);
            const offset = slot * @sizeOf(GpuQuad);
            @memcpy(buffer_write.bytes[offset .. offset + @sizeOf(GpuQuad)], std.mem.asBytes(&quad));
        }

        try cmd_buffer.endBufferWrite(buffer_write);
    }

    // The address of *this frame's* slot, resolved by the recorder exactly as the write above was.
    // Pushed with the draw rather than bound, so nothing outlives the frame and nothing goes stale.
    const push_constants = PushConstants{
        .view_projection = @bitCast(ortho_camera.viewProjectionMatrix(target_size)),
        .quads = try cmd_buffer.gpuAddress(self.quads.handle),
        .linear_sampler = try self.gpu.samplerIndex(self.linear_sampler),
        .nearest_sampler = try self.gpu.samplerIndex(self.nearest_sampler),
        .encode_srgb = @intFromBool(target.encode_srgb),
    };
    // The global tables came with the pipeline; there is nothing else to bind.
    try cmd_buffer.setShaderConstants(self.pipeline_layout, 0, std.mem.asBytes(&push_constants));
    // Six vertices per quad and no buffers bound: `batch.vert` derives the quad and the corner from
    // `gl_VertexIndex`.
    try cmd_buffer.draw(@intCast(quad_count * 6), 1, 0, 0);
}

/// One quad as `batch.vert` reads it. Everything per-vertex — the corners, the V flip, the rotated
/// corner shift — happens in the shader; this is only the per-quad half. A `null` texture index is a
/// solid quad; a `null` normal index, a quad lit flat.
fn packQuad(quad_data: QuadData, texture_index: ?u32, normal_index: ?u32) GpuQuad {
    // `mat4` rather than re-deriving the linear part here, so this and every other consumer of the
    // transform (the camera's inverse, the culling bound's tests) agree on one definition of it.
    const matrix = quad_data.transform.mat4();
    // The sub-rect, or the whole texture.
    const source = quad_data.source orelse math.Rectf{
        .origin = .{ .x = 0, .y = 0 },
        .size = .{ .width = 1, .height = 1 },
    };
    const tint = quad_data.tint;
    return .{
        .axes = .{ matrix[0][0], matrix[0][1], matrix[1][0], matrix[1][1] },
        .origin = .{ matrix[3][0], matrix[3][1], matrix[3][2] },
        .texture_and_flags = (texture_index orelse 0) |
            (if (texture_index == null) GpuQuad.solid_bit else 0) |
            (if (quad_data.filter == .nearest) GpuQuad.nearest_bit else 0) |
            (if (quad_data.coverage == .distance_field) GpuQuad.distance_bit else 0) |
            (if (quad_data.unlit) GpuQuad.unlit_bit else 0) |
            (if (quad_data.source_rotated) GpuQuad.rotated_bit else 0),
        .source = .{ source.origin.x, source.origin.y, source.size.width, source.size.height },
        .tint = .{ tint.r, tint.g, tint.b, tint.a },
        .normal_index = normal_index orelse GpuQuad.no_normal_map,
        .field_range = switch (quad_data.coverage) {
            .texture => 0,
            .distance_field => |field| field.range,
        },
    };
}

fn beginRenderPass(self: *SpritePass, cmd_buffer: CommandBuffer, target: Target) !void {
    const lit = target.lit orelse Lit{ .mask = target.color, .normals = target.color };
    const attachments = [_]rendering.RenderPass.ColorAttachment{
        .{ .target = target.color, .clear_value = self.clear_color },
        // Everything lit until an unlit quad covers it: the background beneath is lit too.
        .{ .target = lit.mask, .clear_value = .{ .float = .{ 0, 0, 0, 0 } } },
        // Flat until a normal-mapped quad covers it: the background beneath is flat too.
        .{ .target = lit.normals, .clear_value = .{ .float = flat_normal } },
    };

    const desc = rendering.RenderPass.Desc{
        .color_attachments = if (target.lit != null) &attachments else attachments[0..1],
        .depth_stencil_attachment = if (target.depth) |depth| .{
            .target = depth,
        } else null,
        // Nothing to declare: quads sample plain textures, never offscreen targets, so there is no
        // layout transition for this pass to arrange.
        .sampled_targets = &.{},
        .size = target.size,
    };
    try cmd_buffer.beginRenderPass(desc);
}

fn createPipeline(
    gpu: Gpu.Context,
    formats: Formats,
    pipeline_layout: Gpu.PipelineLayout.Handle,
) !Gpu.Pipeline.Handle {
    const vertex_shader_code: []const u32 = @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("batch_vert_shader")));
    const fragment_shader_code: []const u32 = if (formats.lit)
        @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("batch_lit_frag_shader")))
    else
        @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("batch_frag_shader")));

    const vertex_shader = Gpu.Pipeline.ShaderCode{
        .code = vertex_shader_code,
        .entry_point = "main",
    };
    const fragment_shader = Gpu.Pipeline.ShaderCode{
        .code = fragment_shader_code,
        .entry_point = "main",
    };

    // Both formats are the target's rather than being assumed: the pipeline's colour and depth formats
    // have to match the pass's attachments. A scene resize keeps them, which is what keeps this
    // pipeline valid across one.
    const color_format = formats.color;
    const depth_format = formats.depth;

    const color_formats = [_]Gpu.Format.Color{ color_format, mask_format, normals_format };
    const desc = Gpu.Pipeline.GraphicsDesc{
        .layout = pipeline_layout,
        .color_formats = if (formats.lit) &color_formats else color_formats[0..1],
        .depth_format = depth_format,
        // `.less_or_equal`, not the `.less` default. Quads are drawn farthest first, so a later
        // quad at the *same* depth is meant to paint over the earlier one — painter's algorithm.
        // Under `.less` it would be rejected instead, which is the common 2D case of co-planar
        // sprites (everything at z = 0) silently occluding each other.
        .depth_state = if (depth_format != null) .{ .compare_op = .less_or_equal } else null,
        // A sprite renderer: transparent texels have to composite against what is behind them.
        .blend = .alpha,
        .vertex_shader = vertex_shader,
        .fragment_shader = fragment_shader,
        // No vertex input: `batch.vert` pulls its quads through an address.
        .vertex_layout = .{ .stride = 0, .attributes = &.{} },
    };
    return gpu.createGraphicsPipeline(desc);
}

/// A renderer with no GPU behind it.
///
/// `draw`, `reset` and `computeDrawOrder` touch only the allocator and the recorded
/// columns, so the whole ordering and culling policy is testable this way — `init` needs a device,
/// which is otherwise the only way to get a `SpritePass`. Teardown is local for the same reason:
/// `deinit` would try to destroy handles that were never created.
fn testRenderer(allocator: std.mem.Allocator) SpritePass {
    var renderer: SpritePass = undefined;
    renderer.allocator = allocator;
    renderer.draws = .empty;
    renderer.order = .empty;
    // What `render` reads before it asks for a command buffer. Without it `render` cannot be called
    // at all, which is why the reset-on-every-path test used to stand in for it.
    renderer.quads.capacity = 1024;
    return renderer;
}

fn testRendererDeinit(renderer: *SpritePass) void {
    renderer.order.deinit(renderer.allocator);
    renderer.draws.deinit(renderer.allocator);
}

/// Wide enough that nothing in a test is culled unless the test means it to be.
const everything_visible = math.AABB2f{
    .min = .{ .x = -1000.0, .y = -1000.0 },
    .max = .{ .x = 1000.0, .y = 1000.0 },
};

fn testQuad(depth: f32) Quad {
    return testQuadAt(0.0, 0.0, depth);
}

fn testQuadAt(x: f32, y: f32, depth: f32) Quad {
    return .{
        .transform = .{
            .translation = .{ .x = x, .y = y, .z = depth },
            .scale = .{ .x = 1.0, .y = 1.0 },
            .rotation = 0.0,
        },
        .texture = .next(),
    };
}

/// A target with no device behind it. `render` reads only `size` before it asks for a command buffer,
/// and the test frame refuses to vend one.
const test_target = Target{
    .color = .{ .offscreen = .{ .value = 0 } },
    .color_format = .r16g16b16a16_sfloat,
    .size = .{ .width = 800, .height = 600 },
};

var test_frame_ctx: u8 = 0;

const test_frame_vtab = rendering.Frame.VTab{
    .commandBuffer = &struct {
        fn commandBuffer(_: *anyopaque) Frame.Error!CommandBuffer {
            return error.NoActiveFrame;
        }
    }.commandBuffer,
};

/// A frame that cannot vend a command buffer, so `render` fails at its first device call.
fn testFrame() Frame {
    return .{ .ctx = &test_frame_ctx, .vtab = &test_frame_vtab };
}

fn testDrawOrder(renderer: *SpritePass, view_bounds: math.AABB2f) !void {
    try computeDrawOrder(
        renderer.draws.items(.quad_data),
        renderer.draws.items(.sort_key),
        view_bounds,
        &renderer.order,
        renderer.allocator,
    );
}

test "draw order is farthest first" {
    var renderer = testRenderer(std.testing.allocator);
    defer testRendererDeinit(&renderer);

    try renderer.draw(testQuad(0.0));
    try renderer.draw(testQuad(0.9));
    try renderer.draw(testQuad(0.5));

    try testDrawOrder(&renderer, everything_visible);

    // Descending z: a transparent quad has to composite against what is behind it, and larger z is
    // farther under this camera's `near = 0, far = 1`.
    try std.testing.expectEqualSlices(u32, &.{ 1, 2, 0 }, renderer.order.items);
}

test "equal depths keep insertion order" {
    var renderer = testRenderer(std.testing.allocator);
    defer testRendererDeinit(&renderer);

    // Enough elements, and ties interleaved with genuinely different depths, that an unstable sort
    // actually reorders them — a handful of all-equal keys would be left alone by `pdq`'s insertion
    // sort and prove nothing.
    const count = 96;
    for (0..count) |i| {
        try renderer.draw(testQuad(if (i % 2 == 0) @as(f32, 0.5) else @as(f32, 0.1)));
    }

    try testDrawOrder(&renderer, everything_visible);

    // Stability is load-bearing, not incidental: everything at one z is the common 2D case, and an
    // unstable sort would let tied quads swap between frames — flicker that is miserable to trace.
    // Within each depth group the original indices must still ascend, which is what makes the order
    // quads were handed to `draw` in the tie-breaker.
    var previous: ?u32 = null;
    for (renderer.order.items[0 .. count / 2]) |index| {
        if (previous) |p| try std.testing.expect(index > p);
        previous = index;
    }
    previous = null;
    for (renderer.order.items[count / 2 ..]) |index| {
        if (previous) |p| try std.testing.expect(index > p);
        previous = index;
    }
}

test "at one depth the lower sort order draws first, whatever order they came in" {
    var renderer = testRenderer(std.testing.allocator);
    defer testRendererDeinit(&renderer);

    var front = testQuad(0.5);
    front.sort_order = 1;
    var back = testQuad(0.5);
    back.sort_order = -1;
    try renderer.draw(front); // 0
    try renderer.draw(testQuad(0.5)); // 1: the default, between them
    try renderer.draw(back); // 2
    try renderer.draw(testQuad(0.9)); // 3: farther, so first whatever its order

    try testDrawOrder(&renderer, everything_visible);

    // Depth first; then the key, so the quad submitted last but ordered back draws before the rest.
    try std.testing.expectEqualSlices(u32, &.{ 3, 2, 1, 0 }, renderer.order.items);
}

test "quads outside the view are culled" {
    var renderer = testRenderer(std.testing.allocator);
    defer testRendererDeinit(&renderer);

    // A 2x2 view centred on the origin, against unit quads — so a quad is visible iff its centre is
    // within 1.5 of the origin on both axes.
    const view_bounds = math.AABB2f{
        .min = .{ .x = -1.0, .y = -1.0 },
        .max = .{ .x = 1.0, .y = 1.0 },
    };

    try renderer.draw(testQuadAt(0.0, 0.0, 0.0)); // 0: centred
    try renderer.draw(testQuadAt(5.0, 0.0, 0.0)); // 1: far off to the right
    try renderer.draw(testQuadAt(1.4, 0.0, 0.0)); // 2: straddling the right edge
    try renderer.draw(testQuadAt(0.0, -9.0, 0.0)); // 3: far below

    try testDrawOrder(&renderer, view_bounds);

    // The straddling quad is kept: culling may never drop something partly on screen, so the test
    // is against the quad's *bounds*, not its centre.
    try std.testing.expectEqualSlices(u32, &.{ 0, 2 }, renderer.order.items);
}

test "culling leaves the surviving quads in depth order" {
    var renderer = testRenderer(std.testing.allocator);
    defer testRendererDeinit(&renderer);

    const view_bounds = math.AABB2f{
        .min = .{ .x = -1.0, .y = -1.0 },
        .max = .{ .x = 1.0, .y = 1.0 },
    };

    try renderer.draw(testQuadAt(0.0, 0.0, 0.1)); // 0: visible, near
    try renderer.draw(testQuadAt(8.0, 0.0, 0.9)); // 1: culled
    try renderer.draw(testQuadAt(0.5, 0.0, 0.7)); // 2: visible, far

    try testDrawOrder(&renderer, view_bounds);

    // Culling runs before the sort, so it removes elements from the order rather than reordering it.
    try std.testing.expectEqualSlices(u32, &.{ 2, 0 }, renderer.order.items);
}

test "draws do not survive a frame that failed" {
    var renderer = testRenderer(std.testing.allocator);
    defer testRendererDeinit(&renderer);

    try renderer.draw(testQuad(0.0));
    try renderer.draw(testQuad(0.5));
    try std.testing.expectEqual(@as(usize, 2), renderer.draws.len);

    // Through `render` itself, on its *error* path, which is the whole point: the reset is a `defer`
    // precisely so the early returns and the failures clear too. A draw that survived would be
    // replayed by the next frame and then accumulate — a slow leak and a scene that never clears.
    //
    // The previous version of this test called `reset()` directly, so deleting `render`'s `defer`
    // left it green. Verified by doing exactly that: all 68 tests passed.
    const camera_for_test = OrthographicCamera.init(.{ .projection = .{ .fixed_scale = 1.0 } });
    try std.testing.expectError(
        error.NoActiveFrame,
        renderer.render(testFrame(), camera_for_test, test_target),
    );

    try std.testing.expectEqual(@as(usize, 0), renderer.draws.len);
}

test "a packed quad carries the transform's linear part and translation as the shader reads them" {
    const quad = packQuad(.{
        .transform = .{ .translation = .{ .x = 1, .y = 2, .z = 0.25 }, .rotation = std.math.pi / 2.0, .scale = .{ .x = 3, .y = 5 } },
        .source = null,
        .source_rotated = false,
        .tint = .white,
    }, 7, null);
    // Turned a quarter anticlockwise: the local x axis now points up (scaled by 3), the local y axis
    // left (scaled by 5). `batch.vert` computes `axes.xy * x + axes.zw * y`.
    try std.testing.expectApproxEqAbs(@as(f32, 0), quad.axes[0], 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 3), quad.axes[1], 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, -5), quad.axes[2], 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0), quad.axes[3], 1e-6);
    try std.testing.expectEqual([3]f32{ 1, 2, 0.25 }, quad.origin);
    // No sub-rect is the whole texture.
    try std.testing.expectEqual([4]f32{ 0, 0, 1, 1 }, quad.source);
    try std.testing.expectEqual(@as(u32, 7), quad.texture_and_flags);
}

test "the texture word keeps the index, the nearest, solid and rotated flags apart" {
    const quad = packQuad(.{
        .transform = .identity,
        .source = null,
        .source_rotated = true,
        .tint = .white,
        .filter = .nearest,
    }, GpuQuad.index_mask, null);
    // Both flags with the largest index: each reads back.
    try std.testing.expectEqual(GpuQuad.index_mask, quad.texture_and_flags & GpuQuad.index_mask);
    try std.testing.expect(quad.texture_and_flags & GpuQuad.nearest_bit != 0);
    try std.testing.expect(quad.texture_and_flags & GpuQuad.rotated_bit != 0);
    // One flag with a small index: it touches neither the index nor the other flag.
    const nearest = packQuad(.{ .transform = .identity, .source = null, .source_rotated = false, .tint = .white, .filter = .nearest }, 3, null);
    try std.testing.expectEqual(@as(u32, 3), nearest.texture_and_flags & GpuQuad.index_mask);
    try std.testing.expect(nearest.texture_and_flags & GpuQuad.nearest_bit != 0);
    try std.testing.expectEqual(@as(u32, 0), nearest.texture_and_flags & GpuQuad.rotated_bit);
    // Linear is no flag at all.
    const linear = packQuad(.{ .transform = .identity, .source = null, .source_rotated = false, .tint = .white }, 3, null);
    try std.testing.expectEqual(@as(u32, 3), linear.texture_and_flags);
    // No texture is the solid flag alone, over index 0, which the shader then never reads.
    const solid = packQuad(.{ .transform = .identity, .source = null, .source_rotated = true, .tint = .white, .filter = .nearest }, null, null);
    try std.testing.expectEqual(GpuQuad.solid_bit | GpuQuad.nearest_bit | GpuQuad.rotated_bit, solid.texture_and_flags);
}

test "a distance-field quad sets its own bit, apart from the index and every other flag, and carries its range" {
    const field = packQuad(.{ .transform = .identity, .source = null, .source_rotated = false, .tint = .white, .coverage = .{ .distance_field = .{ .range = 8 } } }, GpuQuad.index_mask, null);
    try std.testing.expectEqual(GpuQuad.index_mask | GpuQuad.distance_bit, field.texture_and_flags);
    try std.testing.expectEqual(@as(f32, 8), field.field_range);
    // With every other flag set too, each reads back alone.
    const all = packQuad(.{ .transform = .identity, .source = null, .source_rotated = true, .tint = .white, .filter = .nearest, .coverage = .{ .distance_field = .{ .range = 6 } } }, 5, null);
    try std.testing.expectEqual(@as(u32, 5) | GpuQuad.distance_bit | GpuQuad.nearest_bit | GpuQuad.rotated_bit, all.texture_and_flags);
    try std.testing.expectEqual(@as(f32, 6), all.field_range);
}

test "the texture word's bits are the ones the shaders read" {
    // `quad_flags.glsl` is the shaders' half of the agreement; read it, so a bit moved on one side
    // alone fails here rather than drawing the wrong flag with no error anywhere.
    const header = @embedFile("shaders/quad_flags.glsl");
    const bits = .{
        .{ "index_mask", GpuQuad.index_mask },
        .{ "unlit_bit", GpuQuad.unlit_bit },
        .{ "distance_bit", GpuQuad.distance_bit },
        .{ "nearest_bit", GpuQuad.nearest_bit },
        .{ "solid_bit", GpuQuad.solid_bit },
        .{ "rotated_bit", GpuQuad.rotated_bit },
        .{ "no_normal_map", GpuQuad.no_normal_map },
    };
    inline for (bits) |bit| {
        const declared = "const uint " ++ bit[0] ++ " = 0x";
        const at = std.mem.indexOf(u8, header, declared) orelse return error.TestFlagNotDeclared;
        try std.testing.expectEqual(bit[1], try std.fmt.parseInt(u32, header[at + declared.len ..][0..8], 16));
    }
}

test "an unlit quad sets its own bit, apart from the index and every other flag" {
    const unlit = packQuad(.{ .transform = .identity, .source = null, .source_rotated = false, .tint = .white, .unlit = true }, GpuQuad.index_mask, null);
    try std.testing.expectEqual(GpuQuad.index_mask | GpuQuad.unlit_bit, unlit.texture_and_flags);
    const lit = packQuad(.{ .transform = .identity, .source = null, .source_rotated = false, .tint = .white }, GpuQuad.index_mask, null);
    try std.testing.expectEqual(GpuQuad.index_mask, lit.texture_and_flags);
}

test "a normal map's index has a word of its own, and none is the sentinel the shaders read" {
    const mapped = packQuad(.{ .transform = .identity, .source = null, .source_rotated = true, .tint = .white, .filter = .nearest }, 5, 9);
    try std.testing.expectEqual(@as(u32, 9), mapped.normal_index);
    // The texture word is untouched by it.
    try std.testing.expectEqual(@as(u32, 5) | GpuQuad.nearest_bit | GpuQuad.rotated_bit, mapped.texture_and_flags);
    const flat = packQuad(.{ .transform = .identity, .source = null, .source_rotated = false, .tint = .white }, 5, null);
    try std.testing.expectEqual(GpuQuad.no_normal_map, flat.normal_index);
}

test "a rotated source sets the top bit of the texture word and leaves the index intact" {
    const quad = packQuad(.{
        .transform = .identity,
        .source = .{ .origin = .{ .x = 0.25, .y = 0.5 }, .size = .{ .width = 0.125, .height = 0.0625 } },
        .source_rotated = true,
        .tint = .{ .r = 0.5, .g = 0.25, .b = 1, .a = 0.75 },
    }, 4095, null);
    try std.testing.expectEqual(@as(u32, 4095) | GpuQuad.rotated_bit, quad.texture_and_flags);
    try std.testing.expectEqual(@as(u32, 4095), quad.texture_and_flags & ~GpuQuad.rotated_bit);
    try std.testing.expectEqual([4]f32{ 0.25, 0.5, 0.125, 0.0625 }, quad.source);
    try std.testing.expectEqual([4]f32{ 0.5, 0.25, 1, 0.75 }, quad.tint);
}
