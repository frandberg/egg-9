const math = @import("math");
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

const Gpu = engine_core.Gpu;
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

            /// Tolerant of there being no active pass, unlike the recording calls, so a caller that
            /// reaches it on an unusual path ends nothing rather than failing. Every consumer `defer`s it
            /// only after a successful `beginRenderPass`.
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

        fn bindPipeline(ctx: *anyopaque, pipeline_handle: Gpu.Pipeline.Handle) anyerror!void {
            try (try activeRenderPass(ctx)).bindPipeline(pipeline_handle);
        }

        fn bindVertexBuffer(ctx: *anyopaque, buffer_handle: Gpu.Buffer.Handle, offset: u64) anyerror!void {
            try (try activeRenderPass(ctx)).bindVertexBuffer(buffer_handle, offset);
        }

        fn bindIndexBuffer(ctx: *anyopaque, buffer_handle: Gpu.Buffer.Handle, offset: u64, index_type: rendering.IndexType) anyerror!void {
            try (try activeRenderPass(ctx)).bindIndexBuffer(buffer_handle, offset, index_type);
        }

        fn bindShaderData(ctx: *anyopaque, layout_handle: Gpu.PipelineLayout.Handle, slot: u32, set_handle: Gpu.ShaderData.SetHandle) anyerror!void {
            try (try activeRenderPass(ctx)).bindShaderData(layout_handle, set_handle, slot);
        }

        /// The table element naming this offscreen target's image for the frame being recorded.
        ///
        /// Lives on the recorder because only it knows the frame. The addition happens in the
        /// backend rather than the caller so the app never learns a slot number, which is what keeps
        /// the frame depth invisible above this boundary.
        fn offscreenTextureIndex(
            ctx: *anyopaque,
            set_handle: Gpu.ShaderData.SetHandle,
            target_handle: Gpu.OffscreenTarget.Handle,
        ) anyerror!u32 {
            const recorder = recorderFrom(ctx);
            return try recorder.resource_manager.offscreenTextureIndex(
                set_handle,
                target_handle,
                recorder.frame_index,
            );
        }

        fn gpuAddress(ctx: *anyopaque, buffer_handle: Gpu.Buffer.Handle) anyerror!u64 {
            const recorder = recorderFrom(ctx);
            return try recorder.resource_manager.gpuAddress(buffer_handle, recorder.frame_index);
        }

        fn beginBufferWrite(ctx: *anyopaque, buffer_handle: Gpu.Buffer.Handle, offset: u64, size: usize) anyerror!Gpu.Buffer.WriteDesc {
            const recorder = recorderFrom(ctx);
            return try recorder.resource_manager.beginFrameBufferWrite(buffer_handle, offset, size, recorder.frame_index);
        }

        fn endBufferWrite(ctx: *anyopaque, write: Gpu.Buffer.WriteDesc) anyerror!void {
            try recorderFrom(ctx).resource_manager.endFrameBufferWrite(write);
        }

        fn cancelBufferWrite(ctx: *anyopaque, write: Gpu.Buffer.WriteDesc) void {
            recorderFrom(ctx).resource_manager.cancelFrameBufferWrite(write);
        }

        fn copyOffscreenTargetToBuffer(ctx: *anyopaque, target_handle: Gpu.OffscreenTarget.Handle, buffer_handle: Gpu.Buffer.Handle) anyerror!void {
            const recorder = recorderFrom(ctx);
            if (recorder.render_pass != null) return error.RenderPassStillActive;
            try recorder.resource_manager.copyOffscreenTargetToBuffer(recorder.cmd_buffer, target_handle, buffer_handle, recorder.frame_index);
        }

        fn setScissor(ctx: *anyopaque, rect: math.Recti) anyerror!void {
            try (try activeRenderPass(ctx)).setScissor(rect);
        }

        fn setShaderConstants(ctx: *anyopaque, layout_handle: Gpu.PipelineLayout.Handle, offset: u32, bytes: []const u8) anyerror!void {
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
            .gpuAddress = &gpuAddress,
            .beginBufferWrite = &beginBufferWrite,
            .endBufferWrite = &endBufferWrite,
            .cancelBufferWrite = &cancelBufferWrite,
            .copyOffscreenTargetToBuffer = &copyOffscreenTargetToBuffer,
            .setScissor = &setScissor,
            .setShaderConstants = &setShaderConstants,
            .draw = &draw,
            .drawIndexed = &drawIndexed,
        };
    };
}
