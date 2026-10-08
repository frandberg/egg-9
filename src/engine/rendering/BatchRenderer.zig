const std = @import("std");
const math = @import("math");
const core = @import("core");

const Graphics = core.Graphics;
const rendering = core.rendering;
const Frame = rendering.Frame;
const CommandBuffer = rendering.CommandBuffer;
const camera = @import("../camera/camera.zig");
const OrthographicCamera = camera.Orthographic;
const SceneTarget = @import("SceneTarget.zig");

const BatchRenderer = @This();

pub const Desc = struct {
    /// How many quads one frame may draw. Sizes the vertex and index buffers, and grows on demand
    /// rather than capping — see `grow`.
    ///
    /// A quad costs 160 B of vertex data (`@sizeOf(Vertex) * 4`), and the vertex buffer is *dynamic*,
    /// so that multiplies by `VulkanConfig.max_frames_in_flight`: 1024 quads is 480 KB at the default
    /// depth of 3, 100k quads is 48 MB. The index buffer is static and costs 24 B per quad. Growth is
    /// amortised doubling, so this is a starting point rather than a limit.
    max_quads: u32 = 1024,
    /// How many distinct textures this renderer can have in its bindless table at once.
    ///
    /// Roughly 100 KB of descriptors, and partially-bound means the unwritten ones cost nothing at
    /// draw time — so this is sized generously rather than tuned. Exhausting it is
    /// `error.TextureTableFull` rather than a silent cap.
    ///
    /// Checked against `Graphics.Limits.max_bindless_textures` at `init`. The default fits every
    /// device that meets the engine's requirements by a wide margin — the update-after-bind limit is
    /// 1,000,000 on an M4 Pro — but a larger value asked for here would otherwise fail inside
    /// descriptor-set-layout creation, where the number no longer appears.
    max_textures: u32 = 4096,
};

allocator: std.mem.Allocator,
/// How many quads the buffers currently hold. Raised by `grow`, never lowered — a scene that peaked
/// once will peak again, and shrinking would mean another device stall.
max_quads: u32,
/// Where this renderer draws. Borrowed, never owned — several renderers share one scene and one
/// depth buffer, and a pass that reads the result samples the same colour image. Held by pointer so
/// a resize is invisible here: `SceneTarget` swaps its handles in place and keeps its formats, which
/// is what keeps `pipeline` valid across one.
target: *const SceneTarget,
graphics: Graphics.Context,

vertex_buffer: Graphics.Buffer.Handle,
index_buffer: Graphics.Buffer.Handle,

shader_data_layout: Graphics.ShaderData.LayoutHandle,
pipeline_layout: Graphics.PipelineLayout.Handle,
pipeline: Graphics.Pipeline.Handle,

shader_data_set_pool: Graphics.ShaderData.SetPoolHandle,
sampler: Graphics.Sampler.Handle,

/// The bindless set: the sampler at binding 0, every texture this renderer has drawn at binding 1.
///
/// Allocated once and written once per *texture*, never per frame and never per batch. That is the
/// whole difference from the 16-slot array it replaced, which rewrote 17 descriptors for every batch
/// of every frame.
texture_set: Graphics.ShaderData.SetHandle,
/// Which table slot each texture occupies. Owned by this renderer rather than shared engine-wide:
/// see the note in CLAUDE.md for what would force a global table.
texture_indices: std.AutoHashMapUnmanaged(Graphics.Texture.Handle, u32) = .empty,
next_texture_index: u32 = 0,
max_textures: u32,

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
    /// caller already has (`Atlas.Sprite.transform` returns one), and the matrix is needed exactly
    /// once per quad in `writeQuadVertices`, amortised over its four vertices.
    transform: math.Transform2D,
    /// The texture to sample. Resolved to a bindless table index by `render`.
    ///
    /// A plain texture handle, not a `ShaderData.TextureSource`: an offscreen target is one image
    /// *per frame slot*, so the single persistent index this table hands out cannot name one. The
    /// backend can place one — `Context.writeOffscreenTarget` writes a run of `frames` elements and
    /// `CommandBuffer.offscreenTextureIndex` picks this frame's, which is how `FullscreenPass`
    /// samples a scene — but a per-quad index resolved at submission cannot. Sampling an offscreen
    /// target here means reserving per-frame ranges in this table.
    texture: Graphics.Texture.Handle,
    /// Which part of the texture to draw, in 0..1 texture space with the origin at its top-left.
    /// `null` draws all of it.
    ///
    /// Normalised rather than pixels because `texture` may name an offscreen target, whose size this
    /// renderer would have to query per quad. Whatever knows the pixel dimensions — an atlas — can
    /// convert once.
    source: ?math.Rectf = null,
    /// The source rect holds this sprite turned 90° **clockwise**, as atlas packers do to fit
    /// sprites together more tightly. Set it and the texcoords are turned back; `source` must then
    /// be the rect the pixels actually occupy, which is the sprite's rect transposed.
    ///
    /// `core.Atlas.Sprite` reports both, so an atlas sprite passes them straight through.
    source_rotated: bool = false,
    /// Multiplied with the sampled texel. White leaves the texture as it is; alpha scales the whole
    /// sprite's opacity.
    tint: math.Vec4f = .{ .x = 1, .y = 1, .z = 1, .w = 1 },
};

/// One submitted quad, stored column-wise.
///
/// `MultiArrayList` rather than three `ArrayList`s for the correctness first and the layout second:
/// one `len` and one allocation mean the columns cannot disagree in length, where three independent
/// lists could have an append succeed on some and fail on others. The three-list version needed an
/// `ensureUnusedCapacity` on each before appending to any, plus a test pinning their lengths; this
/// makes that state unrepresentable.
///
/// Three fields rather than six because the access patterns differ: `depth` is read `O(n log n)`
/// times by the sort and by nothing else; `texture` once per surviving quad, by `render`; and
/// `quad_data` twice — once by the cull and once by the vertex write. No reader wants all three at
/// one index, which is why they are columns at all. Splitting `quad_data` into its four fields as
/// well would turn each of those two walks into four, since the draw order is sorted and the columns
/// are not walked in step.
const Draw = struct {
    depth: f32,
    /// Resolved to a table slot by `render`, not here: `draw` is a plain append with no device
    /// interaction, which is also what keeps the ordering and culling logic testable without a GPU.
    texture: Graphics.Texture.Handle,
    quad_data: QuadData,
};

/// Everything `writeQuadVertices` reads, and nothing the sort or the batcher does. Kept together so
/// the vertex write is one access into one column rather than three.
const QuadData = struct {
    transform: math.Transform2D,
    source: ?math.Rectf,
    source_rotated: bool,
    tint: math.Vec4f,
};

const Vertex = extern struct {
    position: math.Vec3f,
    texcoord: math.Vec2f,
    texture_index: u32,
    color: math.Vec4f,
};

pub fn init(
    allocator: std.mem.Allocator,
    graphics: Graphics.Context,
    target: *const SceneTarget,
    desc: Desc,
) !BatchRenderer {
    if (desc.max_quads == 0) return error.EmptyBatchCapacity;
    if (desc.max_textures == 0) return error.EmptyTextureTable;
    if (desc.max_textures > graphics.limits().max_bindless_textures) return error.TextureTableTooLarge;

    const buffers = try createQuadBuffers(allocator, graphics, desc.max_quads);
    errdefer destroyQuadBuffers(graphics, buffers);
    const vertex_buffer = buffers.vertex;
    const index_buffer = buffers.index;

    const shader_data_bindings = shaderDataBindings(desc.max_textures);
    const shader_data_layout = try graphics.createShaderDataLayout(.{
        .bindings = &shader_data_bindings,
    });
    errdefer graphics.destroyShaderDataLayout(shader_data_layout);

    const shader_constant_range = Graphics.ShaderConstants.Range{
        .offset = 0,
        .size = @sizeOf(math.Mat4f),
        .visibility = .{ .vertex = true },
    };
    const pipeline_layout = try graphics.createPipelineLayout(.{
        .shader_data_layouts = &.{shader_data_layout},
        .shader_constants = &.{shader_constant_range},
    });
    errdefer graphics.destroyPipelineLayout(pipeline_layout);

    const pipeline = try createPipeline(graphics, target, pipeline_layout);
    errdefer graphics.destroyPipeline(pipeline);

    // `clamp_to_edge`, not the `.repeat` default: repeat is for tiling, and with linear filtering
    // it wraps each edge into the opposite one — a sprite's left edge blends with its right. On a
    // texture with an alpha ramp that shows up as the transparent edge never quite disappearing.
    const sampler = try graphics.createSampler(.{
        .address_u = .clamp_to_edge,
        .address_v = .clamp_to_edge,
    });
    errdefer graphics.destroySampler(sampler);

    // One set, for the renderer's whole life. `persistent` rather than `transient` because nothing
    // here is rebuilt per frame any more: the sampler is written just below and each texture slot is
    // written once, the first time a quad names it.
    const shader_data_set_pool = try graphics.createShaderDataSetPool(.{
        .capacity = .{
            .sets = 1,
            .samplers = 1,
            .textures = desc.max_textures,
        },
        .bindless = true,
    });
    errdefer graphics.destroyShaderDataSetPool(shader_data_set_pool);

    const texture_set = try graphics.allocateShaderDataSet(shader_data_set_pool, shader_data_layout);

    try graphics.writeShaderData(texture_set, &.{.{
        .binding = 0,
        .value = .{ .sampler = sampler },
        .array_element = 0,
    }});

    return BatchRenderer{
        .allocator = allocator,
        .max_quads = desc.max_quads,
        .max_textures = desc.max_textures,
        .texture_set = texture_set,
        .graphics = graphics,
        .target = target,
        .vertex_buffer = vertex_buffer,
        .index_buffer = index_buffer,
        .shader_data_layout = shader_data_layout,
        .pipeline_layout = pipeline_layout,
        .pipeline = pipeline,
        .sampler = sampler,
        .shader_data_set_pool = shader_data_set_pool,
    };
}

pub fn deinit(self: *BatchRenderer) void {
    self.order.deinit(self.allocator);
    self.draws.deinit(self.allocator);
    self.texture_indices.deinit(self.allocator);
    self.graphics.destroyShaderDataSetPool(self.shader_data_set_pool);
    self.graphics.destroySampler(self.sampler);
    self.graphics.destroyPipeline(self.pipeline);
    self.graphics.destroyPipelineLayout(self.pipeline_layout);
    self.graphics.destroyShaderDataLayout(self.shader_data_layout);
    self.graphics.destroyBuffer(self.index_buffer);
    self.graphics.destroyBuffer(self.vertex_buffer);
}

/// This texture's slot in the bindless table, assigning and writing one if it has none yet.
///
/// Called once per drawn quad per frame. The common path is a hash hit and no device call at all;
/// only a texture this renderer has never drawn costs a descriptor write.
///
/// The write is a single descriptor into a set that may already be bound and referenced by pending
/// command buffers. That is legal only because the binding is `bindless` — update-after-bind plus
/// update-unused-while-pending — and because a slot is only ever written while *unused*: indices are
/// handed out monotonically and never reassigned, so no live entry is ever overwritten.
///
/// Slots are not reclaimed when a texture is unloaded. Nothing samples an index it was not handed,
/// so a stale entry is harmless, but an app that churns through more than `max_textures` distinct
/// textures will exhaust the table — that is eviction, and it belongs with streaming.
fn textureIndex(self: *BatchRenderer, texture: Graphics.Texture.Handle) !u32 {
    const entry = try self.texture_indices.getOrPut(self.allocator, texture);
    if (entry.found_existing) return entry.value_ptr.*;
    errdefer _ = self.texture_indices.remove(texture);

    if (self.next_texture_index >= self.max_textures) return error.TextureTableFull;

    const index = self.next_texture_index;
    try self.graphics.writeShaderData(self.texture_set, &.{.{
        .binding = 1,
        .value = .{ .texture = .{ .texture = texture } },
        .array_element = index,
    }});

    self.next_texture_index += 1;
    entry.value_ptr.* = index;
    return index;
}

/// Records a quad to be drawn by the next `render`.
///
/// Immediate, not retained: the quad is copied into this frame's columns and the caller keeps no
/// handle into the renderer. Scene data lives with whatever owns the entities, and every frame walks
/// it and submits — which is why there is no `removeQuad` and nothing to keep in sync.
///
/// A plain append: no device call, which is what keeps the ordering and culling logic testable
/// without a GPU. The texture is resolved to a table slot later, by `render`.
pub fn draw(self: *BatchRenderer, quad: Quad) !void {
    try self.draws.append(self.allocator, .{
        // The sort key, extracted once here rather than gathered from the transform during the sort.
        // Still *derived* rather than supplied, which is what keeps it in agreement with what the
        // depth test sees: `writeQuadVertices` gives every local vertex z = 0 and `Transform2D.mat4`
        // puts translation in column 3, so every vertex of this quad lands on exactly this z.
        .depth = quad.transform.translation.z,
        .texture = quad.texture,
        .quad_data = .{
            .transform = quad.transform,
            .source = quad.source,
            .source_rotated = quad.source_rotated,
            .tint = quad.tint,
        },
    });
}

/// Drops this frame's draws. Called by `render` on every path, including its early returns.
fn reset(self: *BatchRenderer) void {
    self.draws.clearRetainingCapacity();
    // Indices into `draws`, so they are meaningless the moment it is cleared. Both keep their
    // capacity, which is the only reason either lives on the renderer.
    self.order.clearRetainingCapacity();
}

/// The world-space bounds of the unit quad under `transform`.
///
/// `writeQuadVertices` places the local corners at ±0.5, so the half-extents are the absolute linear
/// part of the transform applied to that — exact for an unrotated quad, conservative for a rotated
/// one. Conservative is the only safe direction: keeping an offscreen quad costs one vertex write,
/// dropping a visible one leaves a hole.
///
/// `source` is deliberately not consulted. It moves texture coordinates, never geometry, so a
/// sub-rect draws over the same rectangle as the whole texture would.
fn quadBounds(transform: math.Transform2D) math.AABB2f {
    const cos_abs = @abs(@cos(transform.rotation));
    const sin_abs = @abs(@sin(transform.rotation));
    const scale_x = @abs(transform.scale.x);
    const scale_y = @abs(transform.scale.y);

    const half_x = (cos_abs * scale_x + sin_abs * scale_y) * 0.5;
    const half_y = (sin_abs * scale_x + cos_abs * scale_y) * 0.5;

    return .{
        .min = .{ .x = transform.translation.x - half_x, .y = transform.translation.y - half_y },
        .max = .{ .x = transform.translation.x + half_x, .y = transform.translation.y + half_y },
    };
}

fn farthestFirst(depths: []const f32, lhs: u32, rhs: u32) bool {
    return depths[lhs] > depths[rhs];
}

/// Fills `order` with the draws that overlap `view_bounds`, farthest first.
///
/// Culling happens here rather than in `draw` because that is where the camera is — hoisting it to a
/// field set before the draw loop would put back the begin/draw/end sequencing this API exists
/// without. It runs before the sort, so offscreen quads cost nothing to order either.
///
/// This is a *narrow-phase* cull: by the time a quad is here its entity has already been walked and
/// its quad_data copied. Skipping entities wholesale needs a spatial structure, and that belongs to
/// whoever owns them — the renderer has no idea how the world is laid out.
///
/// `std.mem.sort` is a **stable** block sort, and that is load-bearing rather than incidental: equal
/// z is the common case in 2D (everything at 0), and an unstable sort would let those quads swap
/// between frames, which presents as flicker and is miserable to trace back here. Never
/// `sortUnstable`.
fn computeDrawOrder(
    quad_data: []const QuadData,
    depths: []const f32,
    view_bounds: math.AABB2f,
    order: *std.ArrayList(u32),
    allocator: std.mem.Allocator,
) !void {
    order.clearRetainingCapacity();
    for (quad_data, 0..) |quad, index| {
        if (!view_bounds.overlaps(quadBounds(quad.transform))) continue;
        try order.append(allocator, @intCast(index));
    }
    std.mem.sort(u32, order.items, depths, farthestFirst);
}

pub fn render(self: *BatchRenderer, frame: Frame, ortho_camera: OrthographicCamera) !void {
    // Every path, including the early returns below. Recorded draws are frame-scoped, and one that
    // survived into the next frame would draw twice and then keep accumulating — a slow leak, and a
    // scene that never clears.
    defer self.reset();

    // Hoisted: `items` recomputes a column's slice from the shared allocation on every call, and the
    // size is read by the cull, the projection and the render pass, which all have to agree on it.
    const target_size = self.target.size();
    const quad_data = self.draws.items(.quad_data);

    // Farthest first, so a transparent quad composites against whatever is behind it, and only what
    // the camera can actually see.
    const view_bounds = ortho_camera.worldBounds(target_size);
    try computeDrawOrder(
        quad_data,
        self.draws.items(.depth),
        view_bounds,
        &self.order,
        self.allocator,
    );

    // One draw against one pair of buffers, so the only limit is their capacity. Counted after
    // culling, so what is offscreen does not count against it.
    if (self.order.items.len > self.max_quads) try self.grow(@intCast(self.order.items.len));

    const cmd_buffer = try frame.commandBuffer();

    // No `catch` for the out-of-date case that `FullscreenPass` has to absorb: this draws into a
    // `SceneTarget`, whose attachments are offscreen images that always resolve. Only a surface can
    // fail to acquire, so every error reaching here is real.
    try self.beginRenderPass(cmd_buffer);
    defer cmd_buffer.endRenderPass();

    try cmd_buffer.bindPipeline(self.pipeline);
    try cmd_buffer.bindVertexBuffer(self.vertex_buffer, 0);
    try cmd_buffer.bindIndexBuffer(self.index_buffer, 0, .u32);

    const view_projection = ortho_camera.viewProjectionMatrix(target_size);
    try cmd_buffer.setShaderConstants(self.pipeline_layout, 0, std.mem.asBytes(&view_projection));

    // One draw. With no texture-count limit there is nothing to split a batch on any more — the
    // only bound is buffer capacity, and `grow` above has already ensured it fits.
    const quad_count = self.order.items.len;
    if (quad_count == 0) return;

    // Through the command buffer, not the context: the vertex buffer is dynamic, so it is one
    // allocation per frame slot and only the recorder knows which slot is recording. The context
    // path would write a slot an earlier frame may still be reading.
    const buffer_write = try cmd_buffer.beginBufferWrite(
        self.vertex_buffer,
        0,
        quad_count * 4 * @sizeOf(Vertex),
    );
    errdefer cmd_buffer.cancelBufferWrite(buffer_write);

    const textures = self.draws.items(.texture);

    // Resolved here rather than in `draw`, so only the quads that survived culling cost a lookup —
    // and so `draw` stays free of device calls.
    for (self.order.items, 0..) |draw_index, slot| {
        const texture_index = try self.textureIndex(textures[draw_index]);
        writeQuadVertices(buffer_write, slot * 4, quad_data[draw_index], texture_index);
    }

    try cmd_buffer.endBufferWrite(buffer_write);

    // The set is already populated — written once per texture by `textureIndex`, never here.
    try cmd_buffer.bindShaderData(self.pipeline_layout, 0, self.texture_set);
    try cmd_buffer.drawIndexed(@intCast(quad_count * 6), 1, 0, 0, 0);
}

fn writeQuadVertices(buffer_write: Graphics.Buffer.WriteDesc, vertex_slot: usize, quad_data: QuadData, texture_index: u32) void {
    // Built here rather than stored: the column holds a 24-byte `Transform2D`, and the matrix is
    // wanted exactly once per quad, amortised over the four vertices below.
    const transform = quad_data.transform.mat4();
    const vertex_positions: [4]math.Vec3f = .{
        .{ .x = -0.5, .y = -0.5, .z = 0.0 },
        .{ .x = 0.5, .y = -0.5, .z = 0.0 },
        .{ .x = 0.5, .y = 0.5, .z = 0.0 },
        .{ .x = -0.5, .y = 0.5, .z = 0.0 },
    };

    // The sub-rect, or the whole texture.
    const source = quad_data.source orelse math.Rectf{
        .origin = .{ .x = 0, .y = 0 },
        .size = .{ .width = 1, .height = 1 },
    };
    const u_left = source.origin.x;
    const u_right = source.origin.x + source.size.width;
    // V runs opposite to the vertex Y: texel (0,0) is the image's top-left, and with +y up on screen
    // the quad's top corners are the ones at +0.5. So the rect's *top* edge (smaller v) belongs to
    // those corners. Assign these the other way round and every sprite renders vertically mirrored —
    // which a symmetric texture would hide.
    const v_top = source.origin.y;
    const v_bottom = source.origin.y + source.size.height;

    // The source rect's corners, in the same order as `vertex_positions`.
    const corners: [4]math.Vec2f = .{
        .{ .x = u_left, .y = v_bottom },
        .{ .x = u_right, .y = v_bottom },
        .{ .x = u_right, .y = v_top },
        .{ .x = u_left, .y = v_top },
    };

    // Undoing a clockwise rotation is a shift of the corner assignment, not a change to the rect.
    //
    // A sprite turned 90° clockwise into the page puts its top-left corner at the page rect's
    // *top-right*, its top-right at the bottom-right, and so on — each sprite corner lands one
    // position clockwise from where it started. Sampling therefore reads the corner one position
    // anticlockwise, which is `corners[(i + 3) % 4]`.
    //
    // The direction is a convention this engine picks: the format records *that* a frame is rotated
    // but never which way. See `asset.atlas.Frame.rotated`.
    const texcoords: [4]math.Vec2f = if (quad_data.source_rotated) .{
        corners[3], corners[0], corners[1], corners[2],
    } else corners;

    inline for (0..4) |i| {
        const vertex_index = vertex_slot + i;
        const offset = vertex_index * @sizeOf(Vertex);

        const vertex_position = math.Matrix.mulVecAffine(transform, vertex_positions[i]);
        const vertex = Vertex{
            .position = vertex_position,
            .texcoord = texcoords[i],
            .texture_index = texture_index,
            .color = quad_data.tint,
        };

        @memcpy(buffer_write.bytes[offset .. offset + @sizeOf(Vertex)], std.mem.asBytes(&vertex));
    }
}

fn beginRenderPass(self: *BatchRenderer, cmd_buffer: CommandBuffer) !void {
    const color_attachment = rendering.RenderPass.ColorAttachment{
        .target = self.target.colorTarget(),
        .clear_value = .{ .float = .{ 0.1, 0.1, 0.1, 1.0 } },
    };

    const desc = rendering.RenderPass.Desc{
        .color_attachments = &.{color_attachment},
        .depth_stencil_attachment = if (self.target.depthTarget()) |target| .{
            .target = target,
        } else null,
        // Nothing to declare: quads sample plain textures, never offscreen targets, so there is no
        // layout transition for this pass to arrange.
        .sampled_targets = &.{},
        .size = self.target.size(),
    };
    try cmd_buffer.beginRenderPass(desc);
}

fn uploadIndexData(
    allocator: std.mem.Allocator,
    graphics: Graphics.Context,
    index_buffer: Graphics.Buffer.Handle,
    max_quads: u32,
) !void {
    const index_data = try allocator.alloc(u32, @as(usize, max_quads) * 6);
    defer allocator.free(index_data);

    for (0..max_quads) |i| {
        const base_index: usize = i * 6;
        const base_vertex: u32 = @intCast(i * 4);

        index_data[base_index + 0] = base_vertex + 0;
        index_data[base_index + 1] = base_vertex + 1;
        index_data[base_index + 2] = base_vertex + 2;
        index_data[base_index + 3] = base_vertex + 2;
        index_data[base_index + 4] = base_vertex + 3;
        index_data[base_index + 5] = base_vertex + 0;
    }

    try graphics.uploadBufferSlice(u32, index_buffer, 0, index_data);
}

const QuadBuffers = struct {
    vertex: Graphics.Buffer.Handle,
    index: Graphics.Buffer.Handle,
};

/// The vertex and index buffer pair for `max_quads` quads, with the index pattern already uploaded.
///
/// One function so `init` and `grow` cannot size them differently — the static index buffer addresses
/// quad k's vertices at absolute slots k*4, so a pair that disagrees draws from the wrong vertices.
///
/// It leaves no staged upload behind, which is a precondition of every `destroyQuadBuffers` that
/// follows it: `destroyBuffer` refuses to run while any transfer batch is pending, because it cannot
/// tell our index upload from an asset load mid-flight. Flushing here rather than at each caller is
/// what makes the errdefers in `init` and `grow` safe — `grow` used to flush on its own, *after*
/// declaring the errdefer that needed it, and `init` never flushed at all, so any of its later
/// failures tripped the assert on the way out.
fn createQuadBuffers(
    allocator: std.mem.Allocator,
    graphics: Graphics.Context,
    max_quads: u32,
) !QuadBuffers {
    const vertex_buffer = try graphics.createDynamicBuffer(
        .vertex,
        @as(usize, max_quads) * 4 * @sizeOf(Vertex),
    );
    errdefer graphics.destroyBuffer(vertex_buffer);

    const index_buffer = try graphics.createStaticBuffer(
        .index,
        @as(usize, max_quads) * 6 * @sizeOf(u32),
    );
    errdefer graphics.destroyBuffer(index_buffer);

    try uploadIndexData(allocator, graphics, index_buffer, max_quads);

    // Submit it before returning, so no caller — and none of their errdefers — meets a pending batch.
    try graphics.flushUploads();

    return .{ .vertex = vertex_buffer, .index = index_buffer };
}

fn destroyQuadBuffers(graphics: Graphics.Context, buffers: QuadBuffers) void {
    graphics.destroyBuffer(buffers.index);
    graphics.destroyBuffer(buffers.vertex);
}

/// Resize the buffers to hold at least `needed` quads.
///
/// Doubling rather than exact, so a scene that creeps upward does not stall on every frame. The new
/// pair is built before the old one is destroyed, the same shape `SceneTarget.resize` uses, so a
/// failure here leaves the renderer able to draw at its previous capacity.
///
/// Destroying the old vertex buffer is only safe because `destroyBuffer` waits for the device — a
/// dynamic buffer is one allocation per frame slot and frames may still be reading them. See the note
/// on `ResourceManager.destroyBuffer`.
fn grow(self: *BatchRenderer, needed: u32) !void {
    var next = self.max_quads;
    // Falls back to `needed` exactly if doubling would overflow a `u32`, rather than wrapping. That
    // needs upwards of 2^31 quads in one frame, so it is robustness and not a live bug — but a wrap
    // here would either loop forever or hand back a buffer smaller than `max_quads` then claims, and
    // this stays a growth policy rather than reintroducing a cap: the capacity still ends up at least
    // `needed`, and an absurd one fails in `createQuadBuffers` where an allocation failure belongs.
    while (next < needed) next = std.math.mul(u32, next, 2) catch needed;

    const buffers = try createQuadBuffers(self.allocator, self.graphics, next);
    errdefer destroyQuadBuffers(self.graphics, buffers);

    destroyQuadBuffers(self.graphics, .{ .vertex = self.vertex_buffer, .index = self.index_buffer });
    self.vertex_buffer = buffers.vertex;
    self.index_buffer = buffers.index;
    self.max_quads = next;
}

fn createPipeline(
    graphics: Graphics.Context,
    target: *const SceneTarget,
    pipeline_layout: Graphics.PipelineLayout.Handle,
) !Graphics.Pipeline.Handle {
    const vertex_attributes: [4]Graphics.Pipeline.VertexAttribute = .{
        .{ .location = 0, .data_type = .float3, .offset = @offsetOf(Vertex, "position") },
        .{ .location = 1, .data_type = .float2, .offset = @offsetOf(Vertex, "texcoord") },
        .{ .location = 2, .data_type = .uint, .offset = @offsetOf(Vertex, "texture_index") },
        .{ .location = 3, .data_type = .float4, .offset = @offsetOf(Vertex, "color") },
    };
    const vertex_shader_code: []const u32 = @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("batch_vert_shader")));
    const fragment_shader_code: []const u32 = @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("batch_frag_shader")));

    const vertex_shader = Graphics.Pipeline.ShaderCode{
        .code = vertex_shader_code,
        .entry_point = "main",
    };
    const fragment_shader = Graphics.Pipeline.ShaderCode{
        .code = fragment_shader_code,
        .entry_point = "main",
    };

    // Both formats come from the target rather than being assumed: the pipeline's colour and depth
    // formats have to match the pass's attachments, and `SceneTarget` is the one place they are
    // decided. `resize` preserves them, which is what keeps this pipeline valid across one.
    const color_format = target.desc.color_format;
    const depth_format = target.desc.depth_format;

    const desc = Graphics.Pipeline.GraphicsDesc{
        .layout = pipeline_layout,
        .color_formats = &.{color_format},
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
        .vertex_layout = .{
            .attributes = &vertex_attributes,
            .stride = @sizeOf(Vertex),
        },
    };
    return graphics.createGraphicsPipeline(desc);
}

fn shaderDataBindings(max_textures: u32) [2]Graphics.ShaderData.Binding {
    var bindings: [2]Graphics.ShaderData.Binding = undefined;

    bindings[0] = Graphics.ShaderData.Binding{
        .index = 0,
        .kind = .sampler,
        .visibility = .{ .fragment = true },
        .count = 1,
    };

    // The bindless table. `bindless` is what makes leaving most of it unwritten legal and lets a
    // slot be filled while the set is bound — see `ShaderData.Binding`. The sampler above stays
    // ordinary; mixing the two in one layout is exactly why the flag is per-binding.
    bindings[1] = Graphics.ShaderData.Binding{
        .index = 1,
        .kind = .texture,
        .visibility = .{ .fragment = true },
        .count = max_textures,
        .bindless = true,
    };

    return bindings;
}

/// A renderer with no GPU behind it.
///
/// `draw`, `reset`, `quadBounds` and `computeDrawOrder` touch only the allocator and the recorded
/// columns, so the whole ordering and culling policy is testable this way — `init` needs a device,
/// which is otherwise the only way to get a `BatchRenderer`. Teardown is local for the same reason:
/// `deinit` would try to destroy handles that were never created.
fn testRenderer(allocator: std.mem.Allocator) BatchRenderer {
    var renderer: BatchRenderer = undefined;
    renderer.allocator = allocator;
    renderer.draws = .empty;
    renderer.order = .empty;
    // What `render` reads before it asks for a command buffer. Without these it cannot be called at
    // all, which is why the reset-on-every-path test used to stand in for it.
    renderer.target = &test_scene_target;
    renderer.max_quads = 1024;
    return renderer;
}

fn testRendererDeinit(renderer: *BatchRenderer) void {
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

/// A `SceneTarget` with no device behind it. `render` only ever asks it for `size()`, which reads a
/// plain field, and for the formats — and it never reaches those without a command buffer.
const test_scene_target = SceneTarget{
    // Never dereferenced: `render` fails before it touches the device, and `size()`/the formats come
    // from `desc`.
    .graphics = undefined,
    .desc = .{ .size = .{ .width = 800, .height = 600 } },
    .color = .{ .value = 0 },
    .depth = null,
};

var test_frame_ctx: u8 = 0;

const test_frame_vtab = rendering.Frame.VTab{
    .commandBuffer = &struct {
        fn commandBuffer(_: *anyopaque) anyerror!CommandBuffer {
            return error.TestFrameHasNoCommandBuffer;
        }
    }.commandBuffer,
};

/// A frame that cannot vend a command buffer, so `render` fails at its first device call.
fn testFrame() Frame {
    return .{ .ctx = &test_frame_ctx, .vtab = &test_frame_vtab };
}

fn testDrawOrder(renderer: *BatchRenderer, view_bounds: math.AABB2f) !void {
    try computeDrawOrder(
        renderer.draws.items(.quad_data),
        renderer.draws.items(.depth),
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

test "a rotated quad's bounds contain its corners" {
    const transform = math.Transform2D{
        .translation = .{ .x = 3.0, .y = -2.0, .z = 0.0 },
        .scale = .{ .x = 2.0, .y = 0.5 },
        .rotation = 0.7,
    };

    const bounds = quadBounds(transform);
    const matrix = transform.mat4();

    // The same ±0.5 corners `writeQuadVertices` emits. Bounds failing to contain one of these would
    // cull a quad that is partly on screen — the one direction culling is not allowed to be wrong in.
    for ([_]math.Vec3f{
        .{ .x = -0.5, .y = -0.5, .z = 0.0 },
        .{ .x = 0.5, .y = -0.5, .z = 0.0 },
        .{ .x = 0.5, .y = 0.5, .z = 0.0 },
        .{ .x = -0.5, .y = 0.5, .z = 0.0 },
    }) |corner| {
        const world = math.Matrix.mulVecAffine(matrix, corner);
        try std.testing.expect(world.x >= bounds.min.x - 1e-5);
        try std.testing.expect(world.x <= bounds.max.x + 1e-5);
        try std.testing.expect(world.y >= bounds.min.y - 1e-5);
        try std.testing.expect(world.y <= bounds.max.y + 1e-5);
    }
}

test "a quad's bounds are the tight box around its corners" {
    // The previous version of this test was named for `source` not shrinking the bounds — which
    // `quadBounds` cannot get wrong, because its only parameter is a `Transform2D` and there is no
    // `source` to consult. It asserted that an identity transform gives ±0.5 on x, and would have
    // passed whatever the formula did with rotation or scale.
    //
    // Tightness is what was actually missing: the containment test above is one-sided, so a
    // `quadBounds` returning ±1e9 would satisfy it. Rotated *and* non-uniformly scaled, because a
    // square is the case where a wrong formula is most likely to look right.
    const transform = math.Transform2D{
        .translation = .{ .x = 3.0, .y = -2.0, .z = 0.0 },
        .scale = .{ .x = 2.0, .y = 0.5 },
        .rotation = std.math.pi / 6.0,
    };

    const bounds = quadBounds(transform);

    const matrix = transform.mat4();
    var expected = math.AABB2f{
        .min = .{ .x = std.math.floatMax(f32), .y = std.math.floatMax(f32) },
        .max = .{ .x = -std.math.floatMax(f32), .y = -std.math.floatMax(f32) },
    };
    for ([_]math.Vec3f{
        .{ .x = -0.5, .y = -0.5, .z = 0.0 },
        .{ .x = 0.5, .y = -0.5, .z = 0.0 },
        .{ .x = 0.5, .y = 0.5, .z = 0.0 },
        .{ .x = -0.5, .y = 0.5, .z = 0.0 },
    }) |corner| {
        const world = math.Matrix.mulVecAffine(matrix, corner);
        expected.min.x = @min(expected.min.x, world.x);
        expected.min.y = @min(expected.min.y, world.y);
        expected.max.x = @max(expected.max.x, world.x);
        expected.max.y = @max(expected.max.y, world.y);
    }

    // Equality, not containment: the formula is the exact AABB of the transformed rect, so any slack
    // is a bug rather than conservatism.
    const tolerance = 1e-5;
    try std.testing.expectApproxEqAbs(expected.min.x, bounds.min.x, tolerance);
    try std.testing.expectApproxEqAbs(expected.min.y, bounds.min.y, tolerance);
    try std.testing.expectApproxEqAbs(expected.max.x, bounds.max.x, tolerance);
    try std.testing.expectApproxEqAbs(expected.max.y, bounds.max.y, tolerance);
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
        error.TestFrameHasNoCommandBuffer,
        renderer.render(testFrame(), camera_for_test),
    );

    try std.testing.expectEqual(@as(usize, 0), renderer.draws.len);
}
