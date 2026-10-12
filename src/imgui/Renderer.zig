const std = @import("std");
const math = @import("math");
const core = @import("core");
const engine = @import("egg-9");
const ig = @import("dear_imgui");

const Gpu = core.Gpu;
const rendering = core.rendering;
const Frame = rendering.Frame;

const Renderer = @This();

/// Draws ImGui's output with the engine's GPU interface — no `imgui_impl_vulkan`.
///
/// **On `Gpu.Context`, not a backend's own ImGui renderer.** The stock Vulkan backend wants the raw
/// device, queue and descriptor pool, which `core` deliberately does not hand out, and it would tie
/// the editor to Vulkan where everything else in the engine is backend-agnostic. What ImGui needs is
/// small: textures, one pipeline, one per-frame buffer, a scissor per command.
///
/// **Vertices and indices are pulled through a GPU address**, as `BatchRenderer`'s quads are: both go
/// into one dynamic storage buffer each frame and `imgui.vert` reads them as words. No vertex or
/// index buffer is bound, and nothing about the buffer outlives the frame.
///
/// **Textures follow ImGui 1.92's protocol** (`ImGuiBackendFlags_RendererHasTextures`): ImGui asks
/// for textures to be created, updated and destroyed, and the font atlas is just one of them. An
/// `ImTextureID` here is a slot in this renderer's bindless table, plus one so that zero stays
/// `ImTextureID_Invalid`.
allocator: std.mem.Allocator,
gpu: Gpu.Context,
output: rendering.RenderTarget,
decode_srgb: bool,
textures: engine.TextureTable,
pipeline_layout: Gpu.PipelineLayout.Handle,
pipeline: Gpu.Pipeline.Handle,

/// Vertices then indices, rewritten every frame. `null` until the first frame with geometry.
buffer: ?Gpu.Buffer.Handle = null,
buffer_capacity: usize = 0,

/// Table slots never handed out, and slots whose texture has been destroyed. A slot is reused only
/// after its texture's `destroyTexture`, which waits for the device — so no in-flight frame can still
/// be sampling it when a new texture is written there.
free_slots: std.ArrayList(u32) = .empty,
next_slot: u32 = 0,
/// Textures this renderer created for ImGui, by slot, so `deinit` and `WantDestroy` can free them.
owned: std.AutoHashMapUnmanaged(u32, Gpu.Texture.Handle) = .empty,
/// Engine textures the app registered with `textureId`, so a second call returns the same id.
registered: std.AutoHashMapUnmanaged(Gpu.Texture.Handle, u32) = .empty,

pub const Desc = struct {
    /// Bindless slots: the font atlas plus whatever the app shows with `textureId`. Every slot costs
    /// one descriptor, and partially-bound means unused ones cost nothing at draw time.
    max_textures: u32 = 256,
};

/// What `imgui.vert` reads as push constants. Pushed per draw command.
const PushConstants = extern struct {
    scale: [2]f32,
    translate: [2]f32,
    vertices: u64,
    indices: u64,
    vertex_base: u32,
    texture_index: u32,
    decode_srgb: u32,
    _padding: u32 = 0,
};

comptime {
    // `ImDrawVert` is read as five words and `ImDrawIdx` as half-words by `imgui.vert`.
    std.debug.assert(@sizeOf(ig.DrawVert) == 20);
    std.debug.assert(@sizeOf(ig.DrawIdx) == 2);
}

/// Must be called with an ImGui context current — `Gui.init` does that.
pub fn init(allocator: std.mem.Allocator, gpu: Gpu.Context, output: rendering.RenderTarget, desc: Desc) !Renderer {
    // Clamped and linear: ImGui's glyphs and images are sampled inside their rects, and its own
    // anti-aliasing assumes bilinear filtering of the font atlas.
    const textures = try engine.TextureTable.init(gpu, desc.max_textures, .{
        .address_u = .clamp_to_edge,
        .address_v = .clamp_to_edge,
    });
    errdefer textures.deinit(gpu);

    const color_format = switch (try output.getFormat(gpu)) {
        .color => |color| color,
        else => return error.UnsupportedRenderTargetFormat,
    };

    const pipeline_layout = try gpu.createPipelineLayout(.{
        .shader_data_layouts = &.{textures.layout},
        .shader_constants = &.{.{ .size = @sizeOf(PushConstants), .visibility = .{ .vertex = true } }},
    });
    errdefer gpu.destroyPipelineLayout(pipeline_layout);

    const vertex_code: []const u32 = @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("imgui_vert_shader")));
    const fragment_code: []const u32 = @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("imgui_frag_shader")));
    const pipeline = try gpu.createGraphicsPipeline(.{
        .layout = pipeline_layout,
        .color_formats = &.{color_format},
        .depth_format = null,
        .depth_state = null,
        .blend = .alpha,
        .vertex_shader = .{ .code = vertex_code },
        .fragment_shader = .{ .code = fragment_code },
        .vertex_layout = .{ .stride = 0, .attributes = &.{} },
    });
    errdefer gpu.destroyPipeline(pipeline);

    const io = ig.getIO().?;
    io.backend_renderer_name = "egg-9";
    io.backend_flags.renderer_has_textures = true;
    io.backend_flags.renderer_has_vtx_offset = true;

    return .{
        .allocator = allocator,
        .gpu = gpu,
        .output = output,
        .decode_srgb = color_format.isSrgb(),
        .textures = textures,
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
    self.registered.deinit(self.allocator);
    self.free_slots.deinit(self.allocator);
    if (self.buffer) |buffer| self.gpu.destroyBuffer(buffer);
    self.gpu.destroyPipeline(self.pipeline);
    self.gpu.destroyPipelineLayout(self.pipeline_layout);
    self.textures.deinit(self.gpu);
}

/// The id ImGui's draw data uses for an engine texture — an atlas page, a loaded sprite.
///
/// Assigned once per texture and kept: the slot is never reclaimed while this renderer lives, for the
/// reason `BatchRenderer`'s are not — releasing one safely needs to know no in-flight frame still
/// samples it, which is eviction's problem. The texture stays owned by whoever created it.
pub fn textureId(self: *Renderer, texture: Gpu.Texture.Handle) !ig.TextureID {
    const entry = try self.registered.getOrPut(self.allocator, texture);
    if (entry.found_existing) return idForSlot(entry.value_ptr.*);
    errdefer _ = self.registered.remove(texture);
    const slot = try self.takeSlot();
    errdefer self.free_slots.appendAssumeCapacity(slot);
    try self.textures.writeTexture(self.gpu, slot, texture);
    entry.value_ptr.* = slot;
    return idForSlot(slot);
}

/// Record `draw_data` into `frame`, drawn over whatever the output already holds.
///
/// Call after `ig.render`, and after anything else that draws to the same output this frame — the
/// runtime submits command buffers in the order they were vended, so this lands on top.
pub fn render(self: *Renderer, frame: Frame, draw_data: *ig.DrawData) !void {
    if (draw_data.textures) |textures| {
        for (textures.*.data[0..@intCast(textures.*.size)]) |tex| {
            if (tex.*.status != .ok) try self.updateTexture(tex);
        }
    }

    const fb_width = draw_data.display_size.x * draw_data.framebuffer_scale.x;
    const fb_height = draw_data.display_size.y * draw_data.framebuffer_scale.y;
    if (fb_width <= 0 or fb_height <= 0 or draw_data.total_vtx_count == 0) return;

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

    const size = try self.output.getSize(self.gpu);
    cmd.beginRenderPass(.{
        // No clear: this draws over the scene already presented to the output.
        .color_attachments = &.{.{ .target = self.output, .clear_value = null }},
        .depth_stencil_attachment = null,
        .size = size,
    }) catch |err| switch (err) {
        // A surface out of date mid-resize, as in `FullscreenPass`: skip the frame, it rebuilds.
        error.FailedToAcquireAttachment => return,
        else => return err,
    };
    defer cmd.endRenderPass();

    try cmd.bindPipeline(self.pipeline);
    try cmd.bindShaderData(self.pipeline_layout, 0, self.textures.set);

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
    };

    var list_vertex_base: u32 = 0;
    var list_index_base: u32 = 0;
    for (lists) |list| {
        for (list.*.cmd_buffer.data[0..@intCast(list.*.cmd_buffer.size)]) |*draw_cmd| {
            if (hasUserCallback(draw_cmd)) return error.ImGuiDrawCallbackUnsupported;
            const clip = clipRect(draw_cmd.clip_rect, draw_data.display_pos, draw_data.framebuffer_scale, size) orelse continue;
            try cmd.setScissor(clip);

            push.vertex_base = list_vertex_base + draw_cmd.vtx_offset;
            push.texture_index = try slotForId(draw_cmd.getTexID());
            try cmd.setShaderConstants(self.pipeline_layout, 0, std.mem.asBytes(&push));
            try cmd.draw(draw_cmd.elem_count, 1, list_index_base + draw_cmd.idx_offset, 0);
        }
        list_vertex_base += @intCast(list.*.vtx_buffer.size);
        list_index_base += @intCast(list.*.idx_buffer.size);
    }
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

/// Grow the per-frame buffer to hold at least `needed` bytes, doubling. Destroying the old buffer
/// waits for the device, which is what makes replacing it safe while frames may still read it —
/// and growth is rare, since a UI's geometry plateaus within a few frames.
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
            const slot = try self.createTexture(tex);
            tex.setTexID(idForSlot(slot));
            tex.setStatus(.ok);
        },
        // **Recreated, not patched.** ImGui only ever writes regions no frame has sampled, so a
        // sub-rect copy would be safe in principle — but the copy runs on the transfer queue while
        // in-flight frames sample the same image on the graphics queue, and the image cannot change
        // layout for the copy without racing them. A fresh texture in a fresh slot races nothing;
        // destroying the old one waits for the device, which is affordable because updates are rare
        // (a new glyph size), not per-frame. A frame-ordered region upload is the fix if they stop
        // being rare.
        .want_updates => {
            const old_slot = try slotForId(tex.tex_id);
            const slot = try self.createTexture(tex);
            tex.setTexID(idForSlot(slot));
            tex.setStatus(.ok);
            self.destroySlot(old_slot);
        },
        .want_destroy => {
            // `UnusedFrames > 0` is ImGui's own guard; `destroyTexture` waiting for the device covers
            // the frames still in flight.
            if (tex.unused_frames == 0) return;
            if (tex.tex_id != invalid_texture_id) self.destroySlot(try slotForId(tex.tex_id));
            tex.setTexID(invalid_texture_id);
            tex.setStatus(.destroyed);
        },
        else => {},
    }
}

/// Create a GPU texture holding `tex`'s pixels, wait until it is resident, and put it in a slot.
///
/// Waits because a frame may sample it the moment this returns, and the frame's only guard against
/// an unfinished upload is the residency check a caller makes — ImGui makes none. Startup and the
/// rare glyph-size change are the only times this runs.
fn createTexture(self: *Renderer, tex: *ig.TextureData) !u32 {
    if (tex.format != .rgba32) return error.UnsupportedImGuiTextureFormat;
    const size = math.Size2Du{ .width = @intCast(tex.width), .height = @intCast(tex.height) };
    // Unorm, not sRGB: the atlas is white glyphs with coverage in alpha, and ImGui's colours are
    // decoded in the vertex shader instead.
    const texture = try self.gpu.createTexture(.{ .size = size, .format = .r8g8b8a8_unorm });
    errdefer self.gpu.destroyTexture(texture);

    const write = try self.gpu.beginTextureWrite(texture, .{ .size = size });
    errdefer self.gpu.cancelTextureWrite(write);
    const pixels: [*]const u8 = @ptrCast(tex.getPixels());
    const pitch: usize = @intCast(tex.getPitch());
    const row_bytes = @as(usize, size.width) * 4;
    for (0..size.height) |row| {
        @memcpy(write.bytes[row * write.bytes_per_row ..][0..row_bytes], pixels[row * pitch ..][0..row_bytes]);
    }
    try self.gpu.endTextureWrite(write);
    const ticket = self.gpu.pendingUploadTicket();
    try self.gpu.waitForUploads(ticket);

    const slot = try self.takeSlot();
    errdefer self.free_slots.appendAssumeCapacity(slot);
    try self.textures.writeTexture(self.gpu, slot, texture);
    try self.owned.put(self.allocator, slot, texture);
    return slot;
}

fn destroySlot(self: *Renderer, slot: u32) void {
    const texture = self.owned.fetchRemove(slot) orelse return;
    self.gpu.destroyTexture(texture.value);
    // Capacity was reserved by `takeSlot`, so this cannot fail.
    self.free_slots.appendAssumeCapacity(slot);
}

/// A free slot, reserving room on the free list so returning it later cannot fail.
fn takeSlot(self: *Renderer) !u32 {
    try self.free_slots.ensureTotalCapacity(self.allocator, self.next_slot + 1);
    if (self.free_slots.pop()) |slot| return slot;
    if (self.next_slot >= self.textures.capacity) return error.TextureTableFull;
    defer self.next_slot += 1;
    return self.next_slot;
}

fn idForSlot(slot: u32) ig.TextureID {
    return @as(ig.TextureID, slot) + 1;
}

fn slotForId(id: ig.TextureID) !u32 {
    if (id == invalid_texture_id) return error.InvalidImGuiTexture;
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

test "texture ids keep zero for ImGui's invalid id" {
    try std.testing.expectEqual(@as(ig.TextureID, 1), idForSlot(0));
    try std.testing.expectEqual(@as(u32, 41), try slotForId(idForSlot(41)));
    try std.testing.expectError(error.InvalidImGuiTexture, slotForId(invalid_texture_id));
}
