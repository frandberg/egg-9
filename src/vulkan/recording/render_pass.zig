const math = @import("math");
const std = @import("std");
const vk = @import("vulkan");
const core = @import("core");

const Gpu = core.Gpu;
const rendering = core.rendering;
const FrameContext = @import("FrameContext.zig");
const ResourceManager = @import("../resources/resource_manager.zig").ResourceManager;
const Image = @import("../resources/Image.zig");
const vk_format = @import("../resources/format.zig");

pub const AcquiredAttachment = struct {
    image: *Image,
    /// What to transition into for this pass. Derived from the target's own format rather than from
    /// which attachment slot it was named in, so a target named in the wrong slot is refused by name.
    attachment_usage: Image.Usage,
    final_usage: Image.Usage,
    samples: Gpu.Samples,
};

/// What `begin` refuses: out of memory, an attachment that is not of its kind, of another size or also
/// sampled, attachments of different sample counts, a resolve target that cannot take its attachment's
/// samples, a target that does not exist, acquiring a surface's image, and a surface with no image to
/// hand over (`error.AttachmentUnavailable` — its window minimized or mid-resize, which only a window
/// causes).
pub const BeginError = std.mem.Allocator.Error || @import("../resources/resource_manager.zig").AcquireSurfaceImageError || error{ TargetIsBothAttachmentAndSampled, OffscreenTargetNotFound, AttachmentUnavailable, TargetNotColorAttachment, TargetNotDepthStencilAttachment, RenderPassSizeInvalid, RenderPassSamplesInvalid, ResolveTargetInvalid, PassTimesNotFound, BufferNotFound, DynamicBufferNeedsFrameScopedWrite };

/// Generic over `frames` (`GpuConfig.max_frames_in_flight`) solely because it holds a
/// `*const ResourceManager`, which is itself generic. Nothing here indexes a frame slot by that
/// bound — `frame_index` is passed in.
pub fn RenderPass(comptime frames: u32) type {
    return struct {
        const Self = @This();

        cmd_buffer: vk.CommandBufferProxy,
        resources: *const ResourceManager(frames),
        /// Which frame slot is recording. A dynamic buffer is one allocation per slot, so binding one has
        /// to name the same slot the write went to.
        frame_index: usize,

        pub fn begin(
            resource_manager: *ResourceManager(frames),
            frame: *FrameContext,
            cmd_buffer: vk.CommandBufferProxy,
            frame_index: usize,
            desc: rendering.RenderPass.Desc,
        ) BeginError!Self {
            const allocator = frame.allocator();

            // Every reason to refuse the pass is checked before anything is recorded, so a refused pass
            // leaves the targets it named as they were.
            // No set of pass times is ever made here (`Limits.pass_times`), so none can be named.
            if (desc.timed != null) return error.PassTimesNotFound;
            // Nothing here writes a buffer a pass reads but the transfer queue, whose writes are ordered
            // already, so a buffer a pass names needs no barrier: only to be one.
            for (desc.read_buffers) |handle| if (try resource_manager.getBuffer(handle, frame_index) == null) return error.BufferNotFound;
            for (desc.sampled_targets) |target_handle| {
                if (isAttachment(desc, target_handle)) return error.TargetIsBothAttachmentAndSampled;
                if (resource_manager.getOffscreenTarget(target_handle) == null) return error.OffscreenTargetNotFound;
            }

            // Every attachment has the samples of the first.
            var samples: ?Gpu.Samples = null;

            const color_images = try allocator.alloc(*Image, desc.color_attachments.len);
            const color_resolves = try allocator.alloc(?*Image, desc.color_attachments.len);
            for (desc.color_attachments, color_images, color_resolves) |attachment, *image, *resolve| {
                const acquired = try acquireOwed(resource_manager, frame, attachment.target, frame_index);
                if (acquired.attachment_usage != .color_attachment) return error.TargetNotColorAttachment;
                if (!acquired.image.size.eql(desc.size)) return error.RenderPassSizeInvalid;
                try checkSamples(&samples, acquired.samples);
                image.* = acquired.image;
                resolve.* = if (attachment.resolve) |target| try acquireResolve(resource_manager, frame, acquired, target, frame_index) else null;
            }

            const depth_image: ?*Image, const depth_resolve: ?*Image = if (desc.depth_stencil_attachment) |attachment| blk: {
                const acquired = try acquireOwed(resource_manager, frame, attachment.target, frame_index);
                if (acquired.attachment_usage != .depth_attachment) return error.TargetNotDepthStencilAttachment;
                if (!acquired.image.size.eql(desc.size)) return error.RenderPassSizeInvalid;
                try checkSamples(&samples, acquired.samples);
                const resolve = if (attachment.resolve) |target| try acquireResolve(resource_manager, frame, acquired, target, frame_index) else null;
                break :blk .{ acquired.image, resolve };
            } else .{ null, null };

            // Targets this pass samples must reach `shader_read` before rendering opens: dynamic rendering
            // forbids layout transitions between `beginRendering` and `endRendering`.
            for (desc.sampled_targets) |target_handle| {
                resource_manager.getOffscreenTarget(target_handle).?.imageForFrame(frame_index).transition(cmd_buffer, .shader_read);
            }

            const color_attachments = try allocator.alloc(vk.RenderingAttachmentInfo, desc.color_attachments.len);
            for (desc.color_attachments, color_images, color_resolves, color_attachments) |attachment, image, resolve, *info| {
                image.transition(cmd_buffer, .color_attachment);
                if (resolve) |target| target.transition(cmd_buffer, .color_attachment);
                info.* = .{
                    .image_view = image.view,
                    .image_layout = .color_attachment_optimal,
                    .resolve_mode = if (resolve != null) .{ .average = true } else .{},
                    .resolve_image_view = if (resolve) |target| target.view else .null_handle,
                    .resolve_image_layout = if (resolve != null) .color_attachment_optimal else .undefined,
                    .load_op = loadOpFor(attachment.clear_value),
                    // A resolved attachment's samples are not kept: on a tiled GPU, never written out.
                    .store_op = if (resolve != null) .dont_care else .store,
                    .clear_value = colorClearValueToVk(attachment.clear_value),
                };
            }

            var depth_aspects: vk.ImageAspectFlags = .{};
            const depth_attachment: ?vk.RenderingAttachmentInfo = if (depth_image) |image| blk: {
                image.transition(cmd_buffer, .depth_attachment);
                if (depth_resolve) |target| target.transition(cmd_buffer, .depth_resolve);
                // Which attachment slots it fills.
                depth_aspects = vk_format.aspectMask(image.format);
                break :blk .{
                    .image_view = image.view,
                    .image_layout = .depth_stencil_attachment_optimal,
                    // Sample zero: the one depth resolve every device has.
                    .resolve_mode = if (depth_resolve != null) .{ .sample_zero = true } else .{},
                    .resolve_image_view = if (depth_resolve) |target| target.view else .null_handle,
                    .resolve_image_layout = if (depth_resolve != null) .depth_stencil_attachment_optimal else .undefined,
                    .load_op = loadOpFor(desc.depth_stencil_attachment.?.clear_value),
                    .store_op = if (depth_resolve != null) .dont_care else .store,
                    .clear_value = depthStencilClearValueToVk(desc.depth_stencil_attachment.?.clear_value),
                };
            } else null;

            const render_area = vk.Rect2D{ .offset = vk.Offset2D{
                .x = 0,
                .y = 0,
            }, .extent = vk.Extent2D{
                .width = desc.size.width,
                .height = desc.size.height,
            } };

            const rendering_info = vk.RenderingInfo{
                .render_area = render_area,
                .layer_count = 1,
                .view_mask = 0,
                .color_attachment_count = @intCast(color_attachments.len),
                .p_color_attachments = if (color_attachments.len == 0) null else @ptrCast(color_attachments.ptr),
                // By the image's aspects, not by which `Desc` slot named it: a stencil-only view is not
                // a valid depth attachment, and a combined format attaches the same view as both.
                .p_depth_attachment = if (depth_attachment) |*attachment| (if (depth_aspects.depth) attachment else null) else null,
                .p_stencil_attachment = if (depth_attachment) |*attachment| (if (depth_aspects.stencil) attachment else null) else null,
            };

            cmd_buffer.beginRendering(&rendering_info);

            const viewport: math.Viewport = desc.viewport orelse @as(math.Viewport, .{
                .area = .{
                    .origin = .{ .x = 0, .y = 0 },
                    .size = .{
                        .width = @as(f32, @floatFromInt(desc.size.width)),
                        .height = @as(f32, @floatFromInt(desc.size.height)),
                    },
                },
                .depth = .{ .min = 0, .max = 1 },
            });

            const vk_viewport = vk.Viewport{
                .x = viewport.area.origin.x,
                .y = viewport.area.origin.y,
                .width = viewport.area.size.width,
                .height = viewport.area.size.height,
                .min_depth = viewport.depth.min,
                .max_depth = viewport.depth.max,
            };
            cmd_buffer.setViewport(0, &.{vk_viewport});
            // The whole render area, not the viewport: a viewport may legally have a negative origin
            // or a flipped (negative) height, which as a scissor is a validation error or a panic in
            // the integer conversion. Rasterization already clips to the viewport.
            cmd_buffer.setScissor(0, &.{render_area});

            return Self{
                .cmd_buffer = cmd_buffer,
                .resources = resource_manager,
                .frame_index = frame_index,
            };
        }

        pub fn end(self: *const Self) void {
            self.cmd_buffer.endRendering();
        }

        pub fn bindPipeline(self: *const Self, pipeline_handle: Gpu.Pipeline.Handle) error{ PipelineLayoutNotFound, PipelineNotFound }!void {
            const pipeline = self.resources.getPipeline(pipeline_handle) orelse return error.PipelineNotFound;
            self.cmd_buffer.bindPipeline(.graphics, pipeline.handle);
            // The global tables are sets 0 and 1 of every layout and come with the pipeline: no render
            // system binds or names them.
            const layout = self.resources.getPipelineLayout(pipeline.layout) orelse return error.PipelineLayoutNotFound;
            self.cmd_buffer.bindDescriptorSets(.graphics, layout.handle, 0, &self.resources.global_tables.sets, &.{});
        }

        pub fn setScissor(self: *const Self, rect: math.Recti) error{ScissorInvalid}!void {
            if (rect.origin.x < 0 or rect.origin.y < 0) return error.ScissorInvalid;
            self.cmd_buffer.setScissor(0, &.{vk.Rect2D{
                .offset = .{ .x = rect.origin.x, .y = rect.origin.y },
                .extent = .{ .width = rect.size.width, .height = rect.size.height },
            }});
        }

        pub fn setShaderConstants(self: *const Self, layout_handle: Gpu.PipelineLayout.Handle, offset: u32, bytes: []const u8) (@import("../resources/PipelineLayout.zig").ConstantsError || error{PipelineLayoutNotFound})!void {
            if (bytes.len == 0) return;
            const layout = self.resources.getPipelineLayout(layout_handle) orelse return error.PipelineLayoutNotFound;
            const size: u32 = @intCast(bytes.len);
            const stages = try layout.findShaderConstantStages(offset, size);
            self.cmd_buffer.pushConstants(layout.handle, stages, offset, size, bytes.ptr);
        }

        pub fn bindVertexBuffer(self: *const Self, buffer_handle: Gpu.Buffer.Handle, offset: u64) error{ DynamicBufferNeedsFrameScopedWrite, BufferNotFound }!void {
            const buffer = (try self.resources.getBuffer(buffer_handle, self.frame_index)) orelse
                return error.BufferNotFound;

            const buffers = [_]vk.Buffer{buffer.handle};
            const offsets = [_]vk.DeviceSize{offset};
            self.cmd_buffer.bindVertexBuffers(0, &buffers, &offsets);
        }

        pub fn bindIndexBuffer(self: *const Self, buffer_handle: Gpu.Buffer.Handle, offset: u64, index_type: rendering.CommandBuffer.IndexType) error{ DynamicBufferNeedsFrameScopedWrite, BufferNotFound }!void {
            const buffer = (try self.resources.getBuffer(buffer_handle, self.frame_index)) orelse
                return error.BufferNotFound;

            self.cmd_buffer.bindIndexBuffer(buffer.handle, offset, indexTypeToVk(index_type));
        }

        pub fn draw(self: *const Self, vertex_count: u32, instance_count: u32, first_vertex: u32, first_instance: u32) void {
            self.cmd_buffer.draw(vertex_count, instance_count, first_vertex, first_instance);
        }

        pub fn drawIndexed(self: *const Self, index_count: u32, instance_count: u32, first_index: u32, vertex_offset: i32, first_instance: u32) void {
            self.cmd_buffer.drawIndexed(index_count, instance_count, first_index, vertex_offset, first_instance);
        }

        /// `target` acquired, refused when there is nothing to draw into. An acquired swapchain image is
        /// owed back in its present layout at frame end, whether or not the pass goes ahead; an
        /// offscreen image keeps its layout, and the next pass that touches it emits the barrier from
        /// `last_usage`.
        fn acquireOwed(
            resource_manager: *ResourceManager(frames),
            frame: *FrameContext,
            target: rendering.RenderTarget,
            frame_index: usize,
        ) !AcquiredAttachment {
            const acquired = (try acquireAttachment(resource_manager, target, frame_index)) orelse
                return error.AttachmentUnavailable;
            if (acquired.final_usage != .undefined) try frame.addTarget(acquired.image, acquired.final_usage);
            return acquired;
        }

        /// `target`, as what `attachment` resolves into: one sample, where `attachment` has four, of its
        /// kind, format and size.
        fn acquireResolve(
            resource_manager: *ResourceManager(frames),
            frame: *FrameContext,
            attachment: AcquiredAttachment,
            target: rendering.RenderTarget,
            frame_index: usize,
        ) !*Image {
            const resolve = try acquireOwed(resource_manager, frame, target, frame_index);
            if (attachment.samples == .one or resolve.samples != .one) return error.ResolveTargetInvalid;
            if (resolve.attachment_usage != attachment.attachment_usage) return error.ResolveTargetInvalid;
            if (resolve.image.format != attachment.image.format or !resolve.image.size.eql(attachment.image.size)) return error.ResolveTargetInvalid;
            return resolve.image;
        }

        fn checkSamples(pass: *?Gpu.Samples, samples: Gpu.Samples) error{RenderPassSamplesInvalid}!void {
            if (pass.*) |first| {
                if (first != samples) return error.RenderPassSamplesInvalid;
            } else pass.* = samples;
        }

        fn acquireAttachment(
            resource_manager: *ResourceManager(frames),
            target: rendering.RenderTarget,
            frame_index: usize,
        ) (@import("../resources/resource_manager.zig").AcquireSurfaceImageError || error{OffscreenTargetNotFound})!?AcquiredAttachment {
            return switch (target) {
                .surface => |surface| acquireSurfaceAttachment(resource_manager, surface),
                .offscreen => |target_handle| blk: {
                    const offscreen = resource_manager.getOffscreenTarget(target_handle) orelse
                        return error.OffscreenTargetNotFound;
                    // `.undefined` means "nothing to restore at frame end" — unlike a swapchain image, an
                    // offscreen image is not owed back to anyone in a particular layout.
                    break :blk AcquiredAttachment{
                        .image = offscreen.imageForFrame(frame_index),
                        .attachment_usage = offscreen.attachmentUsage(),
                        .final_usage = .undefined,
                        .samples = offscreen.samples,
                    };
                },
            };
        }

        fn isAttachment(desc: rendering.RenderPass.Desc, target_handle: Gpu.OffscreenTarget.Handle) bool {
            for (desc.color_attachments) |attachment| {
                if (names(attachment.target, target_handle) or (attachment.resolve != null and names(attachment.resolve.?, target_handle))) return true;
            }
            if (desc.depth_stencil_attachment) |attachment| {
                if (names(attachment.target, target_handle) or (attachment.resolve != null and names(attachment.resolve.?, target_handle))) return true;
            }
            return false;
        }

        fn names(target: rendering.RenderTarget, handle: Gpu.OffscreenTarget.Handle) bool {
            return target == .offscreen and target.offscreen.eql(handle);
        }

        fn acquireSurfaceAttachment(
            resource_manager: *ResourceManager(frames),
            surface_handle: Gpu.Surface.Handle,
        ) @import("../resources/resource_manager.zig").AcquireSurfaceImageError!?AcquiredAttachment {
            const image = try resource_manager.acquireSurfaceImage(surface_handle) orelse return null;
            // A swapchain image is always color, and is owed back in `present` layout at frame end.
            return .{ .image = image, .attachment_usage = .color_attachment, .final_usage = .present, .samples = .one };
        }

        fn loadOpFor(clear_value: anytype) vk.AttachmentLoadOp {
            return if (clear_value == null) .load else .clear;
        }

        /// Vulkan wants a `clear_value` even when the load op is `.load`, where it is ignored.
        fn colorClearValueToVk(clear_value: ?rendering.RenderPass.ColorClearValue) vk.ClearValue {
            const color = clear_value orelse return .{ .color = .{ .float_32 = .{ 0, 0, 0, 0 } } };
            return .{ .color = switch (color) {
                .float => |f| .{ .float_32 = f },
                .int => |i| .{ .int_32 = i },
                .uint => |u| .{ .uint_32 = u },
            } };
        }

        fn depthStencilClearValueToVk(clear_value: ?rendering.RenderPass.DepthStencilClearValue) vk.ClearValue {
            const value = clear_value orelse return .{ .depth_stencil = .{ .depth = 1.0, .stencil = 0 } };
            return .{ .depth_stencil = .{ .depth = value.depth, .stencil = value.stencil } };
        }

        fn indexTypeToVk(index_type: rendering.CommandBuffer.IndexType) vk.IndexType {
            return switch (index_type) {
                .u16 => .uint16,
                .u32 => .uint32,
            };
        }
    };
}
