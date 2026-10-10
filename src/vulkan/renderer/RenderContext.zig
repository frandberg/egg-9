const std = @import("std");
const vk = @import("vulkan");
const engine_core = @import("core");
const utils = @import("utils");

const core = @import("../core.zig");
const RenderPass = @import("RenderPass.zig").RenderPass;
const FrameContext = @import("FrameContext.zig");
const ResourceManager = @import("../Resources/Manager.zig").ResourceManager;
const CommandPool = @import("../Resources/CommandPool.zig");
const Queue = @import("../Queue.zig");

const Gfx = engine_core.Graphics;
const rendering = engine_core.rendering;
const assert = utils.assert;
const log = std.log.scoped(.vk_render_context);

/// Owns the frame loop's per-slot state: one `FrameContext` and one command pool per frame in
/// flight, exactly `VulkanConfig.max_frames_in_flight` of each.
pub fn RenderContext(comptime frames: u32) type {
    return struct {
        const Self = @This();

        allocator: std.mem.Allocator,
        core_handles: core.Handles,
        frame_ctxs: [frames]FrameContext,
        frame_ctx_idx: ?usize = null,
        recorders: std.ArrayList(*Recorder) = .empty,
        frame_index: usize = 0,
        /// The pool every command buffer this frame is vended from.
        ///
        /// Owned here rather than by the systems that record — a command pool has no configuration to
        /// differ by (one queue family, one set of flags), so there is nothing for a caller to own. What it
        /// does have is a frame slot, which only this type knows, and eventually a recording *thread*:
        /// Vulkan command pools are externally synchronised, so the granularity that matters is one pool per
        /// (thread × frame slot), never one per render system. Per-system pools cost a `vkResetCommandPool`
        /// each per frame and still would not make concurrent recording safe.
        ///
        /// One pool vends as many buffers as a frame asks for — `acquire` grows lazily and `reset` rewinds —
        /// so sharing costs no capacity and shares one free list instead of fragmenting it per system.
        command_pool: CommandPool.PerFrameCommandPool(frames),

        /// What a `core.rendering.CommandBuffer` fat pointer points at.
        ///
        /// One per vended command buffer, allocated from the frame arena so it stays put for the frame.
        /// Holding `render_pass` here rather than on `Self` is what makes "one render pass at a
        /// time" a property of each command buffer instead of the whole frame. `frame_index` is what
        /// lets a dynamic buffer's write and `offscreenTextureIndex` find the recording slot without
        /// asking whether a frame is active.
        pub const Recorder = struct {
            cmd_buffer: vk.CommandBufferProxy,
            resource_manager: *ResourceManager(frames),
            frame_ctx: *FrameContext,
            frame_index: usize,
            render_pass: ?RenderPass(frames) = null,

            pub fn beginRenderPass(self: *Recorder, desc: rendering.RenderPass.Desc) !void {
                if (self.render_pass != null) return error.RenderPassAlreadyActive;
                self.render_pass = try RenderPass(frames).begin(self.resource_manager, self.frame_ctx, self.cmd_buffer, self.frame_index, desc);
            }

            /// Tolerant of there being no active pass, unlike the recording calls: this is what both
            /// consumers `defer`, so it runs on paths where `beginRenderPass` failed.
            pub fn endRenderPass(self: *Recorder) void {
                const render_pass = self.activeRenderPass() orelse {
                    log.err("endRenderPass with no active render pass", .{});
                    return;
                };
                render_pass.end();
                self.render_pass = null;
            }

            pub fn activeRenderPass(self: *Recorder) ?*RenderPass(frames) {
                return if (self.render_pass) |*render_pass| render_pass else null;
            }
        };

        pub fn init(allocator: std.mem.Allocator, core_handles: core.Handles) !Self {
            var frame_ctxs: [frames]FrameContext = undefined;
            for (&frame_ctxs) |*frame| {
                frame.* = .init(allocator);
            }

            const command_pool = try CommandPool.PerFrameCommandPool(frames).create(
                &core_handles,
                core_handles.graphics_queue.family_index,
            );

            return .{
                .allocator = allocator,
                .core_handles = core_handles,
                .frame_ctxs = frame_ctxs,
                .command_pool = command_pool,
            };
        }

        pub fn deinit(self: *Self) void {
            for (&self.frame_ctxs) |*frame| {
                if (frame.ticket) |ticket| {
                    ticket.wait(self.core_handles.device, std.math.maxInt(u64)) catch |err| {
                        log.err("failed to wait for frame submission before freeing its command pool: {}", .{err});
                    };
                    frame.ticket = null;
                }
                frame.deinit();
            }

            // After the waits above: freeing a pool's buffers while a submission still references them is
            // use-after-free.
            self.command_pool.destroy(self.allocator, &self.core_handles);
        }

        /// Takes no `ResourceManager`: its only use here was resetting transient descriptor pools,
        /// and there are none any more.
        pub fn begin(self: *Self) !void {
            if (self.frame_ctx_idx != null) return error.FrameAlreadyActive;

            const frame_ctx_idx = self.frame_index % frames;

            const frame_ctx = &self.frame_ctxs[frame_ctx_idx];

            // Everything below recycles this slot's per-frame state, so it has to come after the wait.
            if (frame_ctx.ticket) |ticket| {
                try ticket.wait(self.core_handles.device, std.math.maxInt(u64));
                frame_ctx.ticket = null;
            }
            try self.command_pool.reset(&self.core_handles, frame_ctx_idx);

            frame_ctx.begin();

            // Lives in the frame arena, which `frame_ctx.begin` just reset.
            self.recorders = .empty;
            self.frame_ctx_idx = frame_ctx_idx;
        }

        pub fn currentFrameContext(self: *Self) ?*FrameContext {
            const frame_ctx_index = self.frame_ctx_idx orelse return null;
            return &self.frame_ctxs[frame_ctx_index];
        }

        /// Vend a command buffer for the active frame and start recording into it.
        pub fn commandBuffer(
            self: *Self,
            resource_manager: *ResourceManager(frames),
        ) !rendering.CommandBuffer {
            const frame_ctx_idx = self.frame_ctx_idx orelse return error.NoActiveFrame;
            const frame_ctx = &self.frame_ctxs[frame_ctx_idx];

            const cmd_buffer = try self.command_pool.acquire(self.allocator, &self.core_handles, frame_ctx_idx);
            try cmd_buffer.beginCommandBuffer(&.{});

            const allocator = frame_ctx.allocator();
            const recorder = try allocator.create(Recorder);
            recorder.* = .{
                .cmd_buffer = cmd_buffer,
                .resource_manager = resource_manager,
                .frame_ctx = frame_ctx,
                .frame_index = frame_ctx_idx,
            };
            try self.recorders.append(allocator, recorder);

            return .{ .ctx = recorder, .vtab = &command_buffer_vtab };
        }

        pub fn end(self: *Self) !void {
            const frame_context = self.currentFrameContext() orelse return error.NoActiveFrame;

            for (self.recorders.items) |recorder| {
                if (recorder.render_pass != null) return error.RenderPassStillActive;
            }

            // Targets must be restored after all the work that used them, so they go into the last
            // command buffer recorded this frame. A frame that acquired a target always has one.
            if (self.recorders.items.len > 0) {
                frame_context.end(self.recorders.items[self.recorders.items.len - 1].cmd_buffer);
            } else {
                assert(
                    frame_context.acquired_targets.items.len == 0,
                    "Frame acquired targets without vending a command buffer",
                    .{},
                );
            }

            for (self.recorders.items) |recorder| {
                try recorder.cmd_buffer.endCommandBuffer();
            }
        }

        /// The command buffers recorded this frame, in the order they were vended. Valid until the frame
        /// ends; the caller composes them into a submission rather than this pushing into a shared builder.
        pub fn commandBuffers(self: *Self, out: *std.ArrayList(vk.CommandBuffer), allocator: std.mem.Allocator) !void {
            for (self.recorders.items) |recorder| {
                try out.append(allocator, recorder.cmd_buffer.handle);
            }
        }

        /// Hand the frame its ticket and close it. Called after the submission actually succeeded, so a
        /// failed submit simply leaves the frame without one.
        pub fn finishFrame(self: *Self, ticket: Queue.SubmissionTicket) void {
            if (self.currentFrameContext()) |frame_context| {
                frame_context.ticket = ticket;
            }
            self.frame_index += 1;
            self.frame_ctx_idx = null;
            self.recorders = .empty;
        }

        /// The arena backing this frame's scratch, for callers composing its submission.
        pub fn frameAllocator(self: *Self) ?std.mem.Allocator {
            const frame_context = self.currentFrameContext() orelse return null;
            return frame_context.allocator();
        }

        pub fn cancelFrame(self: *Self) void {
            if (self.currentFrameContext()) |frame| {
                frame.ticket = null;
            }
            self.frame_ctx_idx = null;
            self.recorders = .empty;
        }

        //############ CommandBuffer interface ##########################################

        fn recorderFrom(ctx: *anyopaque) *Recorder {
            return @ptrCast(@alignCast(ctx));
        }

        fn beginRenderPass(ctx: *anyopaque, desc: rendering.RenderPass.Desc) anyerror!void {
            try recorderFrom(ctx).beginRenderPass(desc);
        }

        fn endRenderPass(ctx: *anyopaque) void {
            recorderFrom(ctx).endRenderPass();
        }

        /// Every recording call goes through here, so this is the one place "outside a render pass"
        /// becomes an error rather than an abort.
        fn activeRenderPass(ctx: *anyopaque) !*RenderPass(frames) {
            return recorderFrom(ctx).activeRenderPass() orelse error.NoActiveRenderPass;
        }

        fn bindPipeline(ctx: *anyopaque, pipeline_handle: Gfx.Pipeline.Handle) anyerror!void {
            try (try activeRenderPass(ctx)).bindPipeline(pipeline_handle);
        }

        fn bindVertexBuffer(ctx: *anyopaque, buffer_handle: Gfx.Buffer.Handle, offset: u64) anyerror!void {
            try (try activeRenderPass(ctx)).bindVertexBuffer(buffer_handle, offset);
        }

        fn bindIndexBuffer(ctx: *anyopaque, buffer_handle: Gfx.Buffer.Handle, offset: u64, index_type: rendering.IndexType) anyerror!void {
            try (try activeRenderPass(ctx)).bindIndexBuffer(buffer_handle, offset, index_type);
        }

        fn bindShaderData(ctx: *anyopaque, layout_handle: Gfx.PipelineLayout.Handle, slot: u32, set_handle: Gfx.ShaderData.SetHandle) anyerror!void {
            try (try activeRenderPass(ctx)).bindShaderData(layout_handle, set_handle, slot);
        }

        /// The table element naming this offscreen target's image for the frame being recorded.
        ///
        /// Lives on the recorder because only it knows the frame. The addition happens in the
        /// backend rather than the caller so the app never learns a slot number, which is what keeps
        /// the frame depth invisible above this boundary.
        fn offscreenTextureIndex(
            ctx: *anyopaque,
            set_handle: Gfx.ShaderData.SetHandle,
            target_handle: Gfx.OffscreenTarget.Handle,
        ) anyerror!u32 {
            const recorder = recorderFrom(ctx);
            return try recorder.resource_manager.offscreenTextureIndex(
                set_handle,
                target_handle,
                recorder.frame_index,
            );
        }

        fn beginBufferWrite(ctx: *anyopaque, buffer_handle: Gfx.Buffer.Handle, offset: u64, size: usize) anyerror!Gfx.Buffer.WriteDesc {
            const recorder = recorderFrom(ctx);
            return try recorder.resource_manager.beginFrameBufferWrite(buffer_handle, offset, size, recorder.frame_index);
        }

        fn endBufferWrite(ctx: *anyopaque, write: Gfx.Buffer.WriteDesc) anyerror!void {
            try recorderFrom(ctx).resource_manager.endFrameBufferWrite(write);
        }

        fn cancelBufferWrite(ctx: *anyopaque, write: Gfx.Buffer.WriteDesc) void {
            recorderFrom(ctx).resource_manager.cancelFrameBufferWrite(write);
        }

        fn copyOffscreenTargetToBuffer(ctx: *anyopaque, target_handle: Gfx.OffscreenTarget.Handle, buffer_handle: Gfx.Buffer.Handle) anyerror!void {
            const recorder = recorderFrom(ctx);
            if (recorder.render_pass != null) return error.RenderPassStillActive;
            try recorder.resource_manager.copyOffscreenTargetToBuffer(recorder.cmd_buffer, target_handle, buffer_handle, recorder.frame_index);
        }

        fn setShaderConstants(ctx: *anyopaque, layout_handle: Gfx.PipelineLayout.Handle, offset: u32, bytes: []const u8) anyerror!void {
            try (try activeRenderPass(ctx)).setShaderConstants(layout_handle, offset, bytes);
        }

        fn draw(ctx: *anyopaque, vertex_count: u32, instance_count: u32, first_vertex: u32, first_instance: u32) anyerror!void {
            (try activeRenderPass(ctx)).draw(vertex_count, instance_count, first_vertex, first_instance);
        }

        fn drawIndexed(ctx: *anyopaque, index_count: u32, instance_count: u32, first_index: u32, vertex_offset: i32, first_instance: u32) anyerror!void {
            (try activeRenderPass(ctx)).drawIndexed(index_count, instance_count, first_index, vertex_offset, first_instance);
        }

        const command_buffer_vtab = rendering.CommandBuffer.VTab{
            .beginRenderPass = &beginRenderPass,
            .endRenderPass = &endRenderPass,
            .bindPipeline = &bindPipeline,
            .bindVertexBuffer = &bindVertexBuffer,
            .bindIndexBuffer = &bindIndexBuffer,
            .bindShaderData = &bindShaderData,
            .offscreenTextureIndex = &offscreenTextureIndex,
            .beginBufferWrite = &beginBufferWrite,
            .endBufferWrite = &endBufferWrite,
            .cancelBufferWrite = &cancelBufferWrite,
            .copyOffscreenTargetToBuffer = &copyOffscreenTargetToBuffer,
            .setShaderConstants = &setShaderConstants,
            .draw = &draw,
            .drawIndexed = &drawIndexed,
        };
    };
}

/// Enough frames to wrap every slot twice, each clearing a colour and a depth target — no window,
/// no swapchain. What is under test is the frame loop's own synchronisation: slot reuse waits on
/// the right ticket, attachments transition correctly from whatever layout the last frame left, and
/// none of it trips the validation layer (which fails the test through the runner's error log).
fn expectCleanOffscreenFrames(comptime frames: u32) !void {
    const gpu = @import("../testing.zig");
    const backend = try gpu.device(gpu.headless(frames));
    const graphics = backend.graphicsContext();

    const size = @import("math").Size2Du{ .width = 16, .height = 16 };
    const color = try graphics.createOffscreenTarget(.{ .size = size, .format = .{ .color = .r8g8b8a8_unorm } });
    defer graphics.destroyOffscreenTarget(color);
    const depth = try graphics.createOffscreenTarget(.{ .size = size, .format = .{ .depth = .d32_sfloat } });
    defer graphics.destroyOffscreenTarget(depth);

    for (0..2 * frames + 1) |_| {
        const frame = try backend.beginRendering();
        errdefer gpu.abandonFrame(backend);
        const cmd = try frame.commandBuffer();
        try cmd.beginRenderPass(.{
            .color_attachments = &.{.{ .target = .{ .offscreen = color }, .clear_value = .{ .float = .{ 0.25, 0.5, 0.75, 1 } } }},
            .depth_stencil_attachment = .{ .target = .{ .offscreen = depth } },
            .size = size,
        });
        cmd.endRenderPass();
        try backend.endRendering();
        try backend.submit();
    }
    try backend.waitIdle();
}

test "offscreen frames run headless and validation-clean" {
    try expectCleanOffscreenFrames(1);
    try expectCleanOffscreenFrames(3);
}

/// Each frame clears a readable target to its own colour, copies it out, and reads it back. Every
/// channel is a whole number of 255ths, so the clear converts back to exactly that byte on any
/// driver and the comparison needs no tolerance.
///
/// At depth 3 this is what pins the copy to the *recording frame's* image: a copy that always took
/// slot 0 would hand frame 1 the colour frame 0 cleared.
fn expectReadbackOfEachFrame(comptime frames: u32) !void {
    const gpu = @import("../testing.zig");
    const backend = try gpu.device(gpu.headless(frames));
    const graphics = backend.graphicsContext();

    const size = @import("math").Size2Du{ .width = 4, .height = 2 };
    const format = Gfx.Format{ .color = .r8g8b8a8_unorm };
    const target = try graphics.createOffscreenTarget(.{ .size = size, .format = format, .readable = true });
    defer graphics.destroyOffscreenTarget(target);
    const readback = try graphics.createReadbackBuffer(Gfx.OffscreenTarget.readbackSize(size, format).?);
    defer graphics.destroyBuffer(readback);

    const palette = [_][4]u8{ .{ 255, 0, 51, 255 }, .{ 0, 153, 255, 0 }, .{ 51, 51, 204, 255 }, .{ 102, 0, 0, 153 } };
    for (0..2 * frames + 1) |frame_number| {
        const expected = palette[frame_number % palette.len];
        var clear: [4]f32 = undefined;
        for (&clear, expected) |*channel, byte| channel.* = @as(f32, @floatFromInt(byte)) / 255.0;

        const frame = try backend.beginRendering();

        errdefer gpu.abandonFrame(backend);
        const cmd = try frame.commandBuffer();
        try cmd.beginRenderPass(.{
            .color_attachments = &.{.{ .target = .{ .offscreen = target }, .clear_value = .{ .float = clear } }},
            .depth_stencil_attachment = null,
            .size = size,
        });
        cmd.endRenderPass();
        try cmd.copyOffscreenTargetToBuffer(target, readback);
        try backend.endRendering();
        try backend.submit();

        const bytes = try graphics.readbackBytes(readback);
        for (0..size.width * size.height) |texel| {
            std.testing.expectEqualSlices(u8, &expected, bytes[texel * 4 ..][0..4]) catch |err| {
                std.debug.print("depth {}, frame {}, texel {}\n", .{ frames, frame_number, texel });
                return err;
            };
        }
    }
}

test "a readback copies the recording frame's own image" {
    try expectReadbackOfEachFrame(1);
    try expectReadbackOfEachFrame(3);
}

test "a readback refuses what it cannot copy" {
    const gpu = @import("../testing.zig");
    const backend = try gpu.device(gpu.headless(3));
    const graphics = backend.graphicsContext();

    const size = @import("math").Size2Du{ .width = 4, .height = 4 };
    const format = Gfx.Format{ .color = .r8g8b8a8_unorm };
    try std.testing.expectError(error.ReadbackFormatUnsupported, graphics.createOffscreenTarget(.{
        .size = size,
        .format = .{ .depth = .d32_sfloat },
        .readable = true,
    }));

    const unreadable = try graphics.createOffscreenTarget(.{ .size = size, .format = format });
    defer graphics.destroyOffscreenTarget(unreadable);
    const target = try graphics.createOffscreenTarget(.{ .size = size, .format = format, .readable = true });
    defer graphics.destroyOffscreenTarget(target);
    const small = try graphics.createReadbackBuffer(4);
    defer graphics.destroyBuffer(small);
    const readback = try graphics.createReadbackBuffer(Gfx.OffscreenTarget.readbackSize(size, format).?);
    defer graphics.destroyBuffer(readback);
    const not_readback = try graphics.createStaticBuffer(.vertex, 64);
    defer graphics.destroyBuffer(not_readback);

    const frame = try backend.beginRendering();

    errdefer gpu.abandonFrame(backend);
    const cmd = try frame.commandBuffer();
    try std.testing.expectError(error.OffscreenTargetNotReadable, cmd.copyOffscreenTargetToBuffer(unreadable, readback));
    try std.testing.expectError(error.OffscreenTargetNeverRendered, cmd.copyOffscreenTargetToBuffer(target, readback));
    try cmd.beginRenderPass(.{
        .color_attachments = &.{.{ .target = .{ .offscreen = target }, .clear_value = .{ .float = .{ 0, 0, 0, 1 } } }},
        .depth_stencil_attachment = null,
        .size = size,
    });
    try std.testing.expectError(error.RenderPassStillActive, cmd.copyOffscreenTargetToBuffer(target, readback));
    cmd.endRenderPass();
    try std.testing.expectError(error.ReadbackBufferTooSmall, cmd.copyOffscreenTargetToBuffer(target, small));
    try std.testing.expectError(error.BufferNotReadable, cmd.copyOffscreenTargetToBuffer(target, not_readback));
    try backend.endRendering();
    try backend.submit();
    try std.testing.expectError(error.BufferNotReadable, graphics.readbackBytes(not_readback));
}
