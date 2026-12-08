//! Draws ImGui's output through the engine's `Gpu.Context`, on any backend: one pipeline, one
//! per-frame buffer, a scissor per command, and the textures ImGui asks for.
//!
//! **Textures follow ImGui 1.92's protocol** (`ImGuiBackendFlags_RendererHasTextures`): ImGui asks
//! for textures to be created, updated and destroyed, and the font atlas is one of them. An
//! `ImTextureID` is the texture's index in the device's global table (`Gpu.Context.textureIndex`)
//! plus one, so zero stays `ImTextureID_Invalid` — any engine texture already has an id
//! (`textureId`), with nothing registered.
//!
//! **An offscreen target is an image too** (`offscreenTextureId`): a scene rendered for a dockable
//! window. Its id carries the target's handle, and `render` resolves which frame slot's image it
//! reads while recording.
//!
//! **User callbacks are not supported**: a draw command carrying one (`ImDrawList::AddCallback`) fails
//! `render` with `error.ImGuiDrawCallbackUnsupported`.
//!
//! `Gui` owns one, and an app reaches it through `Gui`.

const std = @import("std");
const math = @import("math");
const core = @import("core");
const ig = @import("dear_imgui");

const Gpu = core.Gpu;
const rendering = core.rendering;
const Frame = rendering.Frame;

/// What `render` fails with: recording the frame, and the refusals its doc names.
pub const RenderError = rendering.CommandBuffer.Error || error{ OutputFormatChanged, ImGuiDrawCallbackUnsupported, ImGuiTextureFormatUnsupported, ImGuiTextureInvalid };

const Renderer = @This();

allocator: std.mem.Allocator,
gpu: Gpu.Context,
/// The color format the pipeline is built for, and so the one every output `render` is handed must
/// have — the output itself is handed per frame, since whoever provides it may replace it.
format: Gpu.Format.Color,
decode_srgb: bool,
/// Clamped and linear: ImGui's glyphs are sampled inside their rects, and its own anti-aliasing
/// assumes bilinear filtering of the font atlas. For ImGui's own textures only.
sampler: Gpu.Sampler.Handle,
/// For the app's images — engine textures and offscreen targets — with the app's filter: pixel art
/// shown in a panel wants `.nearest`, or a 16 px sprite thumbnail and a viewport blur. Clamped.
image_sampler: Gpu.Sampler.Handle,
/// The offscreen targets this frame's draw data shows, rebuilt each `render`; kept for its capacity.
sampled: std.ArrayList(Gpu.OffscreenTarget.Handle) = .empty,
/// Cleared to before drawing, or `null` to draw over what the output holds. See `Options`.
clear_color: ?rendering.RenderPass.ColorClearValue,
pipeline_layout: Gpu.PipelineLayout.Handle,
pipeline: Gpu.Pipeline.Handle,

/// Vertices then indices, rewritten every frame. `null` until the first frame with geometry.
buffer: ?Gpu.Buffer.Handle = null,
buffer_capacity: usize = 0,

/// Textures this renderer created for ImGui, by id, so `deinit` and `WantDestroy` can free them.
owned: std.AutoHashMapUnmanaged(ig.TextureID, Gpu.Texture.Handle) = .empty,

/// What `imgui.vert` reads as push constants. Pushed per draw command.
const PushConstants = extern struct {
    scale: [2]f32,
    translate: [2]f32,
    vertices: u64,
    indices: u64,
    vertex_base: u32,
    texture_index: u32,
    decode_srgb: u32,
    /// `sampler`'s global index, read by `imgui.frag` at this offset.
    sampler_index: u32,

    comptime {
        std.debug.assert(@offsetOf(PushConstants, "sampler_index") == 44);
    }
};

comptime {
    // `ImDrawVert` is read as five words and `ImDrawIdx` as half-words by `imgui.vert`.
    std.debug.assert(@sizeOf(ig.DrawVert) == 20);
    std.debug.assert(@sizeOf(ig.DrawIdx) == 2);
}

pub const Options = struct {
    /// How the app's images are filtered — see `image_sampler`. ImGui's own text stays linear.
    image_filter: Gpu.Sampler.Filter = .linear,
    /// Clear the output to this before drawing, or `null` to draw over what it holds — the scene a
    /// `Renderer2D` presented there. An app whose scene is in a window of the UI has nothing else
    /// drawing to the surface, so the UI must clear it. Linear, like any clear value.
    clear_color: ?rendering.RenderPass.ColorClearValue = null,
};

/// Must be called with an ImGui context current — `Gui.create` does that. `format` is the color
/// format of the outputs `render` will be handed. Free it with `deinit`, with the context still current.
pub fn init(allocator: std.mem.Allocator, gpu: Gpu.Context, format: Gpu.Format.Color, options: Options) Gpu.Context.Error!Renderer {
    const sampler = try gpu.createSampler(.{ .address_u = .clamp_to_edge, .address_v = .clamp_to_edge });
    errdefer gpu.destroySampler(sampler);
    const image_sampler = try gpu.createSampler(.{
        .min_filter = options.image_filter,
        .mag_filter = options.image_filter,
        .address_u = .clamp_to_edge,
        .address_v = .clamp_to_edge,
    });
    errdefer gpu.destroySampler(image_sampler);

    const pipeline_layout = try gpu.createPipelineLayout(.{
        .shader_constants = &.{.{ .size = @sizeOf(PushConstants), .visibility = .{ .vertex = true, .fragment = true } }},
    });
    errdefer gpu.destroyPipelineLayout(pipeline_layout);

    const pipeline = try gpu.createGraphicsPipeline(.{
        .layout = pipeline_layout,
        .color_formats = &.{format},
        .depth_format = null,
        .depth_state = null,
        .blend = .alpha,
        // Each in every form a backend reads (`build/internal/shaders.zig`, `embedInternal`).
        .primitives = .{ .vertices = .{
            .shader = .{
                .spirv = @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("imgui_vert_spirv"))),
                .msl = @embedFile("imgui_vert_msl"),
            },
            .layout = .{ .stride = 0, .attributes = &.{} },
        } },
        .fragment_shader = .{
            .spirv = @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("imgui_frag_spirv"))),
            .msl = @embedFile("imgui_frag_msl"),
        },
    });
    errdefer gpu.destroyPipeline(pipeline);

    const io = ig.getIO().?;
    io.backend_renderer_name = "egg-9";
    io.backend_flags.renderer_has_textures = true;
    io.backend_flags.renderer_has_vtx_offset = true;

    return .{
        .allocator = allocator,
        .gpu = gpu,
        .format = format,
        .decode_srgb = format.isSrgb(),
        .sampler = sampler,
        .image_sampler = image_sampler,
        .clear_color = options.clear_color,
        .pipeline_layout = pipeline_layout,
        .pipeline = pipeline,
    };
}

pub fn deinit(self: *Renderer) void {
    // ImGui's own textures, so a later context sees them as gone rather than as dangling ids.
    const all = ig.getPlatformIO().?.textures;
    for (all.data[0..@intCast(all.size)]) |tex| {
        if (tex.*.status == .destroyed) continue;
        tex.*.setTexID(invalid_texture_id);
        tex.*.setStatus(.destroyed);
    }
    var it = self.owned.valueIterator();
    while (it.next()) |texture| self.gpu.destroyTexture(texture.*);
    self.owned.deinit(self.allocator);
    self.sampled.deinit(self.allocator);
    if (self.buffer) |buffer| self.gpu.destroyBuffer(buffer);
    self.gpu.destroyPipeline(self.pipeline);
    self.gpu.destroyPipelineLayout(self.pipeline_layout);
    self.gpu.destroySampler(self.image_sampler);
    self.gpu.destroySampler(self.sampler);
}

/// The id ImGui's draw data uses for an engine texture — an atlas page, a loaded sprite: its global
/// table index plus one. Nothing is registered or written; the texture stays owned by whoever
/// created it, and the id is valid until it is destroyed.
pub fn textureId(self: *Renderer, texture: Gpu.Texture.Handle) Gpu.Context.Error!ig.TextureID {
    return idForIndex(try self.gpu.textureIndex(texture));
}

/// The id ImGui's draw data uses for a sampled offscreen target: its handle, tagged in the top bit. A
/// texture id is a table index plus one and never reaches that bit (`max_textures` is far below it),
/// so the two cannot collide. The target must be created `sampled`, in the output's color encoding
/// — an `_srgb` target for an sRGB output — or the image shows washed out.
pub fn offscreenTextureId(target: Gpu.OffscreenTarget.Handle) ig.TextureID {
    return offscreen_tag | @as(ig.TextureID, target.value);
}

const offscreen_tag: ig.TextureID = 1 << 63;

const Source = union(enum) {
    /// An index in the device's global texture table.
    texture: u32,
    offscreen: Gpu.OffscreenTarget.Handle,
};

fn sourceOf(id: ig.TextureID) !Source {
    if (id & offscreen_tag != 0) return .{ .offscreen = .{ .value = @intCast(id & ~offscreen_tag) } };
    return .{ .texture = try indexForId(id) };
}

/// Record `draw_data` into `frame`, drawn over whatever `output` already holds, or onto it cleared to
/// `Options.clear_color`. ImGui's pending texture requests are served first.
///
/// Call after `ig.render`, and after anything else that draws to the same output this frame — the
/// runtime submits command buffers in the order they were vended, so this lands on top. A surface
/// that cannot be acquired (mid-resize) skips the frame without an error.
///
/// `error.OutputFormatChanged` when `output` is not in the format the renderer was made for;
/// `error.ImGuiDrawCallbackUnsupported` for a draw command with a user callback;
/// `error.ImGuiTextureFormatUnsupported` when ImGui asks for a texture that is not RGBA32;
/// `error.ImGuiTextureInvalid` for a draw command with `ImTextureID_Invalid`.
pub fn render(self: *Renderer, frame: Frame, draw_data: *ig.DrawData, output: rendering.RenderTarget) RenderError!void {
    switch (try output.findFormat(self.gpu)) {
        .color => |color| if (color != self.format) return error.OutputFormatChanged,
        else => return error.OutputFormatChanged,
    }

    if (draw_data.textures) |textures| {
        for (textures.*.data[0..@intCast(textures.*.size)]) |tex| {
            if (tex.*.status != .ok) try self.updateTexture(tex);
        }
    }

    const fb_width = draw_data.display_size.x * draw_data.framebuffer_scale.x;
    const fb_height = draw_data.display_size.y * draw_data.framebuffer_scale.y;
    if (fb_width <= 0 or fb_height <= 0) return;
    // Nothing to draw still clears, when asked to: the output would otherwise show stale images.
    if (draw_data.total_vtx_count == 0) {
        if (self.clear_color != null) try self.clearOnly(frame, output);
        return;
    }

    const vertex_bytes = @as(usize, @intCast(draw_data.total_vtx_count)) * @sizeOf(ig.DrawVert);
    // Indices start on a word boundary, since the shader reads them as words.
    const index_offset = std.mem.alignForward(usize, vertex_bytes, 4);
    const index_bytes = @as(usize, @intCast(draw_data.total_idx_count)) * @sizeOf(ig.DrawIdx);
    const total = std.mem.alignForward(usize, index_offset + index_bytes, 4);
    try self.ensureCapacity(total);
    const buffer = self.buffer.?;

    const lists = draw_data.cmd_lists.data[0..@intCast(draw_data.cmd_lists.size)];
    const cmd = try frame.commandBuffer();
    // Scoped so the errdefer cannot cancel the write after `endBufferWrite` has closed it.
    {
        const write = try cmd.beginBufferWrite(buffer, 0, total);
        errdefer cmd.cancelBufferWrite(write);
        var vertex_cursor: usize = 0;
        var index_cursor: usize = index_offset;
        for (lists) |list| {
            const vertices = std.mem.sliceAsBytes(list.*.vtx_buffer.data[0..@intCast(list.*.vtx_buffer.size)]);
            @memcpy(write.bytes[vertex_cursor..][0..vertices.len], vertices);
            vertex_cursor += vertices.len;
            const indices = std.mem.sliceAsBytes(list.*.idx_buffer.data[0..@intCast(list.*.idx_buffer.size)]);
            @memcpy(write.bytes[index_cursor..][0..indices.len], indices);
            index_cursor += indices.len;
        }
        try cmd.endBufferWrite(write);
    }

    // Every offscreen target the frame shows, once each: the pass lists them so they are moved to
    // `shader_read` before it begins, the only point dynamic rendering allows.
    self.sampled.clearRetainingCapacity();
    for (lists) |list| for (list.*.cmd_buffer.data[0..@intCast(list.*.cmd_buffer.size)]) |*draw_cmd| {
        switch (try sourceOf(draw_cmd.getTexID())) {
            .offscreen => |target| {
                for (self.sampled.items) |listed| {
                    if (listed.eql(target)) break;
                } else try self.sampled.append(self.allocator, target);
            },
            .texture => {},
        }
    };

    const size = try output.findSize(self.gpu);
    cmd.beginRenderPass(.{
        // A `null` clear loads: the UI draws over what the output already holds.
        .color_attachments = &.{.{ .target = output, .clear_value = self.clear_color }},
        .depth_stencil_attachment = null,
        .sampled_targets = self.sampled.items,
        .size = size,
    }) catch |err| switch (err) {
        // A surface out of date mid-resize, as in the post pass (`renderer2d/PostPass.zig`): skip the frame, it rebuilds.
        error.AttachmentUnavailable => return,
        else => return err,
    };
    defer cmd.endRenderPass();

    // The global tables come with the pipeline.
    try cmd.bindPipeline(self.pipeline);

    const address = try cmd.gpuAddress(buffer);
    const scale = [2]f32{ 2.0 / draw_data.display_size.x, 2.0 / draw_data.display_size.y };
    var push = PushConstants{
        .scale = scale,
        // ImGui's y grows downward and so does Vulkan's NDC, so there is no flip — only the offset.
        .translate = .{ -1.0 - draw_data.display_pos.x * scale[0], -1.0 - draw_data.display_pos.y * scale[1] },
        .vertices = address,
        .indices = address + index_offset,
        .vertex_base = 0,
        .texture_index = 0,
        .decode_srgb = @intFromBool(self.decode_srgb),
        .sampler_index = 0,
    };
    const imgui_sampler = try self.gpu.samplerIndex(self.sampler);
    const app_sampler = try self.gpu.samplerIndex(self.image_sampler);

    var list_vertex_base: u32 = 0;
    var list_index_base: u32 = 0;
    for (lists) |list| {
        for (list.*.cmd_buffer.data[0..@intCast(list.*.cmd_buffer.size)]) |*draw_cmd| {
            if (hasUserCallback(draw_cmd)) return error.ImGuiDrawCallbackUnsupported;
            const clip = clipRect(draw_cmd.clip_rect, draw_data.display_pos, draw_data.framebuffer_scale, size) orelse continue;
            try cmd.setScissor(clip);

            push.vertex_base = list_vertex_base + draw_cmd.vtx_offset;
            const id = draw_cmd.getTexID();
            push.texture_index = switch (try sourceOf(id)) {
                .texture => |index| index,
                // Resolved here, while recording: which frame slot's image this frame reads.
                .offscreen => |target| try cmd.offscreenTextureIndex(target),
            };
            // ImGui's own textures — the font atlas — are the ones it asked this renderer to make.
            push.sampler_index = if (self.owned.contains(id)) imgui_sampler else app_sampler;
            try cmd.setShaderConstants(self.pipeline_layout, 0, std.mem.asBytes(&push));
            try cmd.draw(draw_cmd.elem_count, 1, list_index_base + draw_cmd.idx_offset, 0);
        }
        list_vertex_base += @intCast(list.*.vtx_buffer.size);
        list_index_base += @intCast(list.*.idx_buffer.size);
    }
}

fn clearOnly(self: *Renderer, frame: Frame, output: rendering.RenderTarget) !void {
    const cmd = try frame.commandBuffer();
    cmd.beginRenderPass(.{
        .color_attachments = &.{.{ .target = output, .clear_value = self.clear_color }},
        .depth_stencil_attachment = null,
        .size = try output.findSize(self.gpu),
    }) catch |err| switch (err) {
        error.AttachmentUnavailable => return,
        else => return err,
    };
    cmd.endRenderPass();
}

/// An ImGui clip rectangle — display coordinates, as min/max corners — as a scissor in output pixels,
/// clamped to the output. `null` when nothing of it is visible, so the command can be skipped.
fn clipRect(rect: ig.Vec4, display_pos: ig.Vec2, framebuffer_scale: ig.Vec2, output: math.Size2Du) ?math.Recti {
    const width: f32 = @floatFromInt(output.width);
    const height: f32 = @floatFromInt(output.height);
    const min_x = std.math.clamp((rect.x - display_pos.x) * framebuffer_scale.x, 0, width);
    const min_y = std.math.clamp((rect.y - display_pos.y) * framebuffer_scale.y, 0, height);
    const max_x = std.math.clamp((rect.z - display_pos.x) * framebuffer_scale.x, 0, width);
    const max_y = std.math.clamp((rect.w - display_pos.y) * framebuffer_scale.y, 0, height);
    if (max_x <= min_x or max_y <= min_y) return null;
    return .{
        .origin = .{ .x = @intFromFloat(min_x), .y = @intFromFloat(min_y) },
        .size = .{ .width = @intFromFloat(@ceil(max_x - @floor(min_x))), .height = @intFromFloat(@ceil(max_y - @floor(min_y))) },
    };
}

/// Grow the per-frame buffer to hold at least `needed` bytes, doubling. The old buffer is freed once
/// the frames reading it finish, which is what makes replacing it safe — and growth is rare, since a
/// UI's geometry plateaus within a few frames.
fn ensureCapacity(self: *Renderer, needed: usize) !void {
    if (self.buffer != null and self.buffer_capacity >= needed) return;
    var capacity = @max(self.buffer_capacity, 64 * 1024);
    while (capacity < needed) capacity *= 2;
    const buffer = try self.gpu.createDynamicBuffer(.storage, capacity);
    if (self.buffer) |old| self.gpu.destroyBuffer(old);
    self.buffer = buffer;
    self.buffer_capacity = capacity;
}

/// `ImTextureID_Invalid`. The bindings keep it file-private, so it is restated here; zero is part of
/// ImGui's API contract, not a detail that could change under us.
const invalid_texture_id: ig.TextureID = 0;

/// Whether ImGui asked for a user callback on this command. Read as a raw word because the bindings
/// type `user_callback` as a non-optional function pointer while ImGui leaves it null for every
/// ordinary command: a null check does not compile, and `@intFromPtr` on a non-optional pointer may
/// be folded to "non-zero". Reading the field's bytes sees what C stored.
fn hasUserCallback(draw_cmd: *const ig.DrawCmd) bool {
    const word: *const usize = @ptrCast(&draw_cmd.user_callback);
    return word.* != 0;
}

/// One step of ImGui's texture protocol for `tex`.
fn updateTexture(self: *Renderer, tex: *ig.TextureData) !void {
    switch (tex.status) {
        .want_create => {
            tex.setTexID(try self.createTexture(tex));
            tex.setStatus(.ok);
        },
        // Recreated, not patched: a sub-rect copy would race the frames still sampling the image
        // (`src/imgui/CLAUDE.md`, textures).
        .want_updates => {
            const old_id = tex.tex_id;
            tex.setTexID(try self.createTexture(tex));
            tex.setStatus(.ok);
            self.destroyOwned(old_id);
        },
        .want_destroy => {
            // `UnusedFrames > 0` is ImGui's own guard; `destroyTexture` waiting for the device covers
            // the frames still in flight.
            if (tex.unused_frames == 0) return;
            if (tex.tex_id != invalid_texture_id) self.destroyOwned(tex.tex_id);
            tex.setTexID(invalid_texture_id);
            tex.setStatus(.destroyed);
        },
        else => {},
    }
}

/// Create a GPU texture holding `tex`'s pixels, wait until it is resident, and return its id.
///
/// Waits because a frame may sample it the moment this returns, and the frame's only guard against
/// an unfinished upload is the residency check a caller makes — ImGui makes none. Startup and the
/// rare glyph-size change are the only times this runs.
fn createTexture(self: *Renderer, tex: *ig.TextureData) !ig.TextureID {
    if (tex.format != .rgba32) return error.ImGuiTextureFormatUnsupported;
    const size = math.Size2Du{ .width = @intCast(tex.width), .height = @intCast(tex.height) };
    // Unorm, not sRGB: the atlas is white glyphs with coverage in alpha, and ImGui's colors are
    // decoded in the vertex shader instead.
    const texture = try self.gpu.createTexture(.{ .size = size, .format = .r8g8b8a8_unorm });
    errdefer self.gpu.destroyTexture(texture);

    // Scoped so the errdefer cannot cancel the write after `endTextureWrite` has closed it.
    {
        const write = try self.gpu.beginTextureWrite(texture, .{ .region = .{ .size = size } });
        errdefer self.gpu.cancelTextureWrite(write);
        const pixels: [*]const u8 = @ptrCast(tex.getPixels());
        const pitch: usize = @intCast(tex.getPitch());
        const row_bytes = @as(usize, size.width) * 4;
        const level = write.levels.constSlice()[0];
        for (0..size.height) |row| {
            @memcpy(level.bytes[row * level.bytes_per_row ..][0..row_bytes], pixels[row * pitch ..][0..row_bytes]);
        }
        try self.gpu.endTextureWrite(write);
    }
    const ticket = self.gpu.pendingUploadTicket();
    try self.gpu.waitForUploads(ticket);

    const id = idForIndex(try self.gpu.textureIndex(texture));
    try self.owned.put(self.allocator, id, texture);
    return id;
}

/// Destroy a texture this renderer created for ImGui. Its global index goes back to the device's
/// table only once no frame in flight can still be sampling it (`Gpu.Context`, Destroying resources).
fn destroyOwned(self: *Renderer, id: ig.TextureID) void {
    const texture = self.owned.fetchRemove(id) orelse return;
    self.gpu.destroyTexture(texture.value);
}

fn idForIndex(index: u32) ig.TextureID {
    return @as(ig.TextureID, index) + 1;
}

fn indexForId(id: ig.TextureID) !u32 {
    if (id == invalid_texture_id) return error.ImGuiTextureInvalid;
    return @intCast(id - 1);
}

test "a clip rectangle becomes a scissor in framebuffer pixels, clamped to the output" {
    const output = math.Size2Du{ .width = 200, .height = 100 };
    // Display offset (10, 20) and a 2x framebuffer: (15, 25)-(40, 45) becomes (10, 10)-(60, 50).
    const scissor = clipRect(.{ .x = 15, .y = 25, .z = 40, .w = 45 }, .{ .x = 10, .y = 20 }, .{ .x = 2, .y = 2 }, output).?;
    try std.testing.expectEqual(math.Recti{ .origin = .{ .x = 10, .y = 10 }, .size = .{ .width = 50, .height = 40 } }, scissor);

    // Hanging off the bottom-right is clamped, not rejected.
    const clamped = clipRect(.{ .x = 150, .y = 50, .z = 400, .w = 400 }, .{ .x = 0, .y = 0 }, .{ .x = 1, .y = 1 }, output).?;
    try std.testing.expectEqual(math.Recti{ .origin = .{ .x = 150, .y = 50 }, .size = .{ .width = 50, .height = 50 } }, clamped);
}

test "a clip rectangle entirely outside the output, or empty, is skipped" {
    const output = math.Size2Du{ .width = 200, .height = 100 };
    try std.testing.expectEqual(@as(?math.Recti, null), clipRect(.{ .x = -50, .y = 0, .z = -10, .w = 50 }, .{ .x = 0, .y = 0 }, .{ .x = 1, .y = 1 }, output));
    try std.testing.expectEqual(@as(?math.Recti, null), clipRect(.{ .x = 30, .y = 30, .z = 30, .w = 60 }, .{ .x = 0, .y = 0 }, .{ .x = 1, .y = 1 }, output));
}

test "an offscreen target's id carries its handle and never reads as a texture's" {
    const target: Gpu.OffscreenTarget.Handle = .{ .value = 5 };
    const id = offscreenTextureId(target);
    try std.testing.expect((try sourceOf(id)).offscreen.eql(target));
    // A texture's id is untouched by the tag, at the top of what a table could hold and beyond.
    try std.testing.expectEqual(@as(u32, 41), (try sourceOf(idForIndex(41))).texture);
    try std.testing.expectEqual(@as(u32, std.math.maxInt(u32) - 1), (try sourceOf(idForIndex(std.math.maxInt(u32) - 1))).texture);
}

test "texture ids keep zero for ImGui's invalid id" {
    try std.testing.expectEqual(@as(ig.TextureID, 1), idForIndex(0));
    try std.testing.expectEqual(@as(u32, 41), try indexForId(idForIndex(41)));
    try std.testing.expectError(error.ImGuiTextureInvalid, indexForId(invalid_texture_id));
}
