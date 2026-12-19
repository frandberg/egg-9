//! The frame side: one slot per frame in flight, a command buffer per recorder a frame vends, and the
//! render pass each recorder has open — a render command encoder.

const std = @import("std");
const darwin = @import("darwin");
const math = @import("math");
const core = @import("core");
const gpu_parts = @import("gpu_parts");
const Queue = @import("../device/Queue.zig");
const resource_manager = @import("../resources/resource_manager.zig");
const GlobalTables = @import("../resources/GlobalTables.zig");
const Pipeline = @import("../resources/Pipeline.zig");
const ComputePipeline = @import("../resources/ComputePipeline.zig");

const metal = darwin.metal;
const objc = darwin.objc;
const Gpu = core.Gpu;
const rendering = core.rendering;
const log = std.log.scoped(.metal);

/// What starting a frame refuses: its slot's last submission never finishing, and a frame already
/// begun.
pub const BeginError = Queue.WaitError || error{FrameAlreadyActive};

/// What ending a frame refuses: no frame begun, and a pass still open.
pub const EndError = error{ FrameInactive, RenderPassStillActive, ComputePassStillActive };

pub fn RenderContext(comptime frames: u32) type {
    return struct {
        const Self = @This();
        const ResourceManager = resource_manager.ResourceManager(frames);

        allocator: std.mem.Allocator,
        slots: [frames]Slot,
        /// The slot recording, `null` between frames.
        current: ?usize = null,
        /// Frames submitted so far; the next frame's slot is this modulo `frames`.
        frames_submitted: usize = 0,
        /// The recorders this frame vended, in order, in the slot's arena.
        recorders: std.ArrayList(*Recorder) = .empty,
        /// Whether the last frame submitted presented a drawable.
        presented: bool = false,

        const Slot = struct {
            /// The graphics queue's value its last submission signals.
            ticket: ?u64 = null,
            /// The frame's scratch: its recorders and their pushes.
            arena: std.heap.ArenaAllocator,
        };

        /// What a `rendering.CommandBuffer` points at: one per vended command buffer, in the frame's
        /// arena, its render pass its own, so "one pass at a time" holds per command buffer.
        pub const Recorder = struct {
            command_buffer: *metal.CommandBuffer,
            resources: *ResourceManager,
            arena: std.mem.Allocator,
            frame_index: usize,
            pass: ?Pass = null,
            compute: ?ComputePass = null,

            const ComputePass = struct {
                encoder: *metal.ComputeCommandEncoder,
                pipeline: ?*const ComputePipeline = null,
                /// The constants pushed for `constants_layout`, from its start, sent again to each
                /// pipeline bound after them.
                constants: []u8 = &.{},
                constants_layout: ?Gpu.PipelineLayout.Handle = null,
            };

            const Pass = struct {
                encoder: *metal.RenderCommandEncoder,
                size: math.Size2Du,
                pipeline: ?*const Pipeline = null,
                index_buffer: ?struct { buffer: *metal.Buffer, offset: usize, index_type: metal.IndexType } = null,
                /// The constants pushed for `constants_layout`, from its start, sent again to each pipeline
                /// bound after them — as Vulkan's push constants outlive a bind.
                constants: []u8 = &.{},
                constants_layout: ?Gpu.PipelineLayout.Handle = null,
                constants_stages: Gpu.ShaderConstants.Visibility = .{},
            };
        };

        pub fn init(allocator: std.mem.Allocator) Self {
            var slots: [frames]Slot = undefined;
            for (&slots) |*slot| slot.* = .{ .arena = .init(allocator) };
            return .{ .allocator = allocator, .slots = slots };
        }

        /// The graphics queue is idle by now.
        pub fn deinit(self: *Self) void {
            for (self.recorders.items) |recorder| releaseRecorder(recorder);
            for (&self.slots) |*slot| slot.arena.deinit();
        }

        /// Open the next frame on its slot, once that slot's last submission has finished.
        pub fn begin(self: *Self, graphics: *const Queue) BeginError!void {
            if (self.current != null) return error.FrameAlreadyActive;
            const index = self.frames_submitted % frames;
            const slot = &self.slots[index];
            if (slot.ticket) |ticket| {
                try graphics.wait(ticket);
                slot.ticket = null;
            }
            _ = slot.arena.reset(.retain_capacity);
            self.recorders = .empty;
            self.current = index;
        }

        pub fn isRecording(self: *const Self) bool {
            return self.current != null;
        }

        /// What vending a command buffer fails with: out of memory, and no frame begun.
        pub const CommandBufferError = std.mem.Allocator.Error || error{ FrameInactive, OutOfDeviceMemory };

        /// Vend a command buffer for the frame. Committed at `submit` in the order they were vended,
        /// which is the order the queue runs them. Not enqueued here: a command buffer enqueued and
        /// never committed — a canceled frame's — stalls every one after it on the queue.
        pub fn commandBuffer(self: *Self, graphics: *Queue, resources: *ResourceManager) CommandBufferError!rendering.CommandBuffer {
            const index = self.current orelse return error.FrameInactive;
            const arena = self.slots[index].arena.allocator();
            const recorder = try arena.create(Recorder);
            try self.recorders.ensureUnusedCapacity(arena, 1);
            recorder.* = .{
                .command_buffer = try makeCommandBuffer(graphics),
                .resources = resources,
                .arena = arena,
                .frame_index = index,
            };
            self.recorders.appendAssumeCapacity(recorder);
            return .{ .ctx = recorder, .vtab = &command_buffer_vtab };
        }

        pub fn end(self: *Self) EndError!void {
            if (self.current == null) return error.FrameInactive;
            for (self.recorders.items) |recorder| {
                if (recorder.pass != null) return error.RenderPassStillActive;
                if (recorder.compute != null) return error.ComputePassStillActive;
            }
        }

        /// Commit the frame's command buffers in order, the last presenting what the frame acquired and
        /// signaling the frame's value, which the slot keeps.
        pub fn submit(self: *Self, graphics: *Queue, resources: *ResourceManager) error{ FrameInactive, OutOfDeviceMemory }!u64 {
            const index = self.current orelse return error.FrameInactive;
            // A frame that recorded nothing still signals its value, which its slot waits for.
            const own: ?*metal.CommandBuffer = if (self.recorders.items.len == 0) try makeCommandBuffer(graphics) else null;
            defer if (own) |command_buffer| command_buffer.release();
            const last = own orelse self.recorders.items[self.recorders.items.len - 1].command_buffer;
            resources.commitResidency();
            self.presented = resources.presentDrawables(last);
            const ticket = graphics.signalNext(last);
            for (self.recorders.items) |recorder| {
                recorder.command_buffer.commit();
                releaseRecorder(recorder);
            }
            if (own) |command_buffer| command_buffer.commit();
            self.slots[index].ticket = ticket;
            self.frames_submitted += 1;
            self.current = null;
            self.recorders = .empty;
            return ticket;
        }

        /// Drop the open frame: nothing it recorded runs.
        pub fn cancel(self: *Self, resources: *ResourceManager) void {
            if (self.current == null) return;
            for (self.recorders.items) |recorder| {
                if (recorder.pass) |pass| {
                    pass.encoder.endEncoding();
                    pass.encoder.release();
                    recorder.pass = null;
                }
                if (recorder.compute) |pass| {
                    pass.encoder.endEncoding();
                    pass.encoder.release();
                    recorder.compute = null;
                }
                releaseRecorder(recorder);
            }
            resources.dropDrawables();
            self.presented = false;
            self.current = null;
            self.recorders = .empty;
        }

        fn makeCommandBuffer(graphics: *Queue) error{OutOfDeviceMemory}!*metal.CommandBuffer {
            // Autoreleased: kept past the pool by a retain.
            const pool = objc.autoreleasePoolPush();
            defer objc.autoreleasePoolPop(pool);
            return objc.retainObject(graphics.queue.commandBuffer() orelse return error.OutOfDeviceMemory);
        }

        fn releaseRecorder(recorder: *Recorder) void {
            recorder.command_buffer.release();
        }

        //############ CommandBuffer interface ##########################################

        fn recorderFrom(ctx: *anyopaque) *Recorder {
            return @ptrCast(@alignCast(ctx));
        }

        /// Every recording call goes through here, so "outside a render pass" is an error, not an abort.
        fn activePass(ctx: *anyopaque) !*Recorder.Pass {
            const recorder = recorderFrom(ctx);
            return if (recorder.pass) |*pass| pass else error.RenderPassInactive;
        }

        fn beginRenderPass(ctx: *anyopaque, desc: rendering.RenderPass.Desc) !void {
            const recorder = recorderFrom(ctx);
            if (recorder.pass != null) return error.RenderPassAlreadyActive;
            if (recorder.compute != null) return error.ComputePassAlreadyActive;
            const resources = recorder.resources;

            // Every reason to refuse the pass is checked before anything is recorded, so a refused pass
            // leaves the targets it named as they were.
            try gpu_parts.render_pass.checkSampledTargets(desc);
            for (desc.sampled_targets) |target| {
                if (resources.getOffscreenTarget(target) == null) return error.OffscreenTargetNotFound;
            }
            var samples: gpu_parts.render_pass.Samples = .{};
            const colors = try recorder.arena.alloc(Attachment, desc.color_attachments.len);
            const color_resolves = try recorder.arena.alloc(?Attachment, desc.color_attachments.len);
            for (desc.color_attachments, colors, color_resolves) |attachment, *color, *resolve| {
                color.* = try acquire(recorder, attachment.target) orelse return error.AttachmentUnavailable;
                if (color.kind != .color) return error.TargetNotColorAttachment;
                if (!color.size.eql(desc.size)) return error.RenderPassSizeInvalid;
                try samples.check(color.samples);
                resolve.* = if (attachment.resolve) |target| try acquireResolve(recorder, color.*, target) else null;
            }
            const depth: ?Attachment, const depth_resolve: ?Attachment = if (desc.depth_stencil_attachment) |attachment| depth: {
                const acquired = try acquire(recorder, attachment.target) orelse return error.AttachmentUnavailable;
                if (acquired.kind != .depth) return error.TargetNotDepthStencilAttachment;
                if (!acquired.size.eql(desc.size)) return error.RenderPassSizeInvalid;
                try samples.check(acquired.samples);
                const resolve = if (attachment.resolve) |target| try acquireResolve(recorder, acquired, target) else null;
                break :depth .{ acquired, resolve };
            } else .{ null, null };
            const timed = try findTimed(recorder, desc.timed);
            for (desc.read_buffers) |handle| _ = try (resources.getBuffer(handle) orelse return error.BufferNotFound).forFrame(recorder.frame_index);

            const pool = objc.autoreleasePoolPush();
            defer objc.autoreleasePoolPop(pool);
            const descriptor = metal.RenderPassDescriptor.renderPassDescriptor();
            if (timed) |set| {
                // Where the pass's first stage starts and its last ends: the stage boundaries every Apple
                // GPU samples at.
                const index = desc.timed.?.index;
                const attachment = descriptor.sampleBufferAttachments().objectAtIndexedSubscript(0);
                attachment.setSampleBuffer(set.samples[recorder.frame_index]);
                attachment.setStartOfVertexSampleIndex(index * 2);
                attachment.setEndOfVertexSampleIndex(resource_manager.counter_dont_sample);
                attachment.setStartOfFragmentSampleIndex(resource_manager.counter_dont_sample);
                attachment.setEndOfFragmentSampleIndex(index * 2 + 1);
            }
            for (desc.color_attachments, colors, color_resolves, 0..) |attachment, color, resolve, index| {
                const slot = descriptor.colorAttachments().objectAtIndexedSubscript(index);
                slot.setTexture(color.texture);
                // A resolved attachment's samples are not kept: on a tiled GPU, never written out.
                if (resolve) |target| {
                    slot.setResolveTexture(target.texture);
                    slot.setStoreAction(.multisample_resolve);
                } else slot.setStoreAction(.store);
                if (attachment.clear_value) |clear| {
                    slot.setLoadAction(.clear);
                    slot.setClearColor(switch (clear) {
                        .float => |c| .{ .red = c[0], .green = c[1], .blue = c[2], .alpha = c[3] },
                        .uint => |c| .{ .red = @floatFromInt(c[0]), .green = @floatFromInt(c[1]), .blue = @floatFromInt(c[2]), .alpha = @floatFromInt(c[3]) },
                        .int => |c| .{ .red = @floatFromInt(c[0]), .green = @floatFromInt(c[1]), .blue = @floatFromInt(c[2]), .alpha = @floatFromInt(c[3]) },
                    });
                } else slot.setLoadAction(.load);
            }
            if (depth) |attachment| {
                const slot = descriptor.depthAttachment();
                slot.setTexture(attachment.texture);
                if (depth_resolve) |target| {
                    slot.setResolveTexture(target.texture);
                    // Sample zero: the one depth resolve every device has.
                    slot.setDepthResolveFilter(.sample0);
                    slot.setStoreAction(.multisample_resolve);
                } else slot.setStoreAction(.store);
                if (desc.depth_stencil_attachment.?.clear_value) |clear| {
                    slot.setLoadAction(.clear);
                    slot.setClearDepth(clear.depth);
                } else slot.setLoadAction(.load);
            }
            const encoder = objc.retainObject(recorder.command_buffer.renderCommandEncoderWithDescriptor(descriptor) orelse return error.OutOfDeviceMemory);
            if (timed) |set| markTimed(recorder, set, desc.timed.?.index);
            // What its shaders read by address that a pass before it wrote, named as a compute pass's
            // reads are.
            for (desc.read_buffers) |handle| {
                const allocation = try resources.getBuffer(handle).?.forFrame(recorder.frame_index);
                encoder.useResourceUsageStages(allocation, .{ .read = true }, .{ .vertex = true, .mesh = true, .fragment = true });
            }

            // What the pass samples through the table, Metal cannot see: named here, so it orders the
            // pass after the one that drew it.
            for (desc.sampled_targets) |target| {
                const texture = resources.getOffscreenTarget(target).?.textures[recorder.frame_index];
                encoder.useResourceUsageStages(texture, .{ .read = true }, .{ .vertex = true, .mesh = true, .fragment = true });
            }
            for (colors, color_resolves) |color, resolve| {
                if (color.target) |target| target.rendered[recorder.frame_index] = true;
                if (color.surface) |surface| surface.drawn = true;
                if (resolve) |resolved| {
                    if (resolved.target) |target| target.rendered[recorder.frame_index] = true;
                    if (resolved.surface) |surface| surface.drawn = true;
                }
            }
            if (depth) |attachment| if (attachment.target) |target| {
                target.rendered[recorder.frame_index] = true;
            };
            if (depth_resolve) |resolved| if (resolved.target) |target| {
                target.rendered[recorder.frame_index] = true;
            };

            const viewport: math.Viewport = desc.viewport orelse .{
                .area = .{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = @floatFromInt(desc.size.width), .height = @floatFromInt(desc.size.height) } },
                .depth = .{ .min = 0, .max = 1 },
            };
            encoder.setViewport(.{
                .origin_x = viewport.area.origin.x,
                .origin_y = viewport.area.origin.y,
                .width = viewport.area.size.width,
                .height = viewport.area.size.height,
                .znear = viewport.depth.min,
                .zfar = viewport.depth.max,
            });
            encoder.setScissorRect(.{ .x = 0, .y = 0, .width = desc.size.width, .height = desc.size.height });
            recorder.pass = .{ .encoder = encoder, .size = desc.size };
        }

        /// The set `slot` names, refused as a pass names one: a set that is none, a slot past it, or one a
        /// pass of this frame already named.
        fn findTimed(recorder: *Recorder, slot: ?Gpu.PassTimes.Slot) !?*resource_manager.PassTimes(frames) {
            const named = slot orelse return null;
            const set = recorder.resources.getPassTimes(named.times) orelse return error.PassTimesNotFound;
            if (named.index >= set.count) return error.PassTimesSlotOutOfRange;
            // Named by an earlier pass of this frame; what an earlier frame on the slot named is forgotten
            // when this frame first names one.
            if (set.readings.isRecording(recorder.frame_index) and set.namedIn(recorder.frame_index)[named.index]) return error.PassTimesSlotRepeated;
            return set;
        }

        fn markTimed(recorder: *Recorder, set: *resource_manager.PassTimes(frames), index: u32) void {
            if (!set.readings.isRecording(recorder.frame_index)) set.beginNaming(recorder.frame_index);
            set.namedIn(recorder.frame_index)[index] = true;
        }

        fn beginComputePass(ctx: *anyopaque, desc: rendering.ComputePass.Desc) !void {
            const recorder = recorderFrom(ctx);
            if (recorder.compute != null) return error.ComputePassAlreadyActive;
            if (recorder.pass != null) return error.RenderPassAlreadyActive;
            // Every reason to refuse the pass is checked before anything is recorded.
            for ([_][]const rendering.ComputePass.Resource{ desc.reads, desc.writes }) |named| {
                for (named) |resource| _ = try findAllocation(recorder, resource);
            }
            const timed = try findTimed(recorder, desc.timed);

            const pool = objc.autoreleasePoolPush();
            defer objc.autoreleasePoolPop(pool);
            const descriptor = metal.ComputePassDescriptor.computePassDescriptor();
            if (timed) |set| {
                const index = desc.timed.?.index;
                const attachment = descriptor.sampleBufferAttachments().objectAtIndexedSubscript(0);
                attachment.setSampleBuffer(set.samples[recorder.frame_index]);
                attachment.setStartOfEncoderSampleIndex(index * 2);
                attachment.setEndOfEncoderSampleIndex(index * 2 + 1);
            }
            const encoder = objc.retainObject(recorder.command_buffer.computeCommandEncoderWithDescriptor(descriptor) orelse return error.OutOfDeviceMemory);
            if (timed) |set| markTimed(recorder, set, desc.timed.?.index);
            // What the pass reaches by address or table element, Metal cannot see: named here, so it orders
            // this pass after what wrote them and what reads them after this.
            for (desc.reads) |resource| encoder.useResource(try findAllocation(recorder, resource), .{ .read = true });
            for (desc.writes) |resource| encoder.useResource(try findAllocation(recorder, resource), .{ .read = true, .write = true });
            recorder.compute = .{ .encoder = encoder };
        }

        /// The allocation `resource` names for the recording frame.
        fn findAllocation(recorder: *Recorder, resource: rendering.ComputePass.Resource) !*metal.Resource {
            return switch (resource) {
                .buffer => |handle| (try (recorder.resources.getBuffer(handle) orelse return error.BufferNotFound).forFrame(recorder.frame_index)).as(metal.Resource),
                .offscreen => |handle| (recorder.resources.getOffscreenTarget(handle) orelse return error.OffscreenTargetNotFound).textures[recorder.frame_index].as(metal.Resource),
            };
        }

        /// Tolerant of there being no pass, as `endRenderPass` is.
        fn endComputePass(ctx: *anyopaque) void {
            const recorder = recorderFrom(ctx);
            const pass = recorder.compute orelse {
                log.err("endComputePass with no active compute pass", .{});
                return;
            };
            pass.encoder.endEncoding();
            pass.encoder.release();
            recorder.compute = null;
        }

        fn dispatch(ctx: *anyopaque, x: u32, y: u32, z: u32) !void {
            const recorder = recorderFrom(ctx);
            const pass = if (recorder.compute) |*pass| pass else return error.ComputePassInactive;
            const pipeline = pass.pipeline orelse return error.PipelineNotFound;
            pass.encoder.dispatchThreadgroups(.{ .width = x, .height = y, .depth = z }, .{ .width = pipeline.threads[0], .height = pipeline.threads[1], .depth = pipeline.threads[2] });
        }

        fn bindComputePipeline(recorder: *Recorder, pass: *Recorder.ComputePass, handle: Gpu.Pipeline.Handle) !void {
            const pipeline = recorder.resources.getComputePipeline(handle) orelse
                return if (recorder.resources.getPipeline(handle) != null) error.PipelineKindInvalid else error.PipelineNotFound;
            if (recorder.resources.getPipelineLayout(pipeline.layout) == null) return error.PipelineLayoutNotFound;
            pass.encoder.setComputePipelineState(pipeline.state);
            if (pipeline.stage.reads_tables) {
                const tables = &recorder.resources.global_tables;
                pass.encoder.setBufferOffsetAtIndex(tables.textures_buffer, 0, GlobalTables.textures_index);
                pass.encoder.setBufferOffsetAtIndex(tables.samplers_buffer, 0, GlobalTables.samplers_index);
            }
            pass.pipeline = pipeline;
            if (pass.constants_layout) |layout| if (layout.eql(pipeline.layout)) {
                if (pipeline.stage.constants_index) |index| pass.encoder.setBytesLengthAtIndex(pass.constants, index);
            };
        }

        fn setComputeConstants(recorder: *Recorder, pass: *Recorder.ComputePass, handle: Gpu.PipelineLayout.Handle, offset: u32, bytes: []const u8) !void {
            const layout = recorder.resources.getPipelineLayout(handle) orelse return error.PipelineLayoutNotFound;
            const stages = try gpu_parts.shader_constants.findStages(layout.shader_constants, offset, @intCast(bytes.len));
            if (!stages.compute) return error.ShaderConstantsRangeNotFound;
            const same_layout = if (pass.constants_layout) |current| current.eql(handle) else false;
            if (!same_layout) {
                pass.constants = try recorder.arena.alloc(u8, layout.size);
                @memset(pass.constants, 0);
                pass.constants_layout = handle;
            }
            @memcpy(pass.constants[offset..][0..bytes.len], bytes);
            if (pass.pipeline) |pipeline| if (pipeline.layout.eql(handle)) {
                if (pipeline.stage.constants_index) |index| pass.encoder.setBytesLengthAtIndex(pass.constants, index);
            };
        }

        const Attachment = struct {
            texture: *metal.Texture,
            size: math.Size2Du,
            kind: enum { color, depth },
            samples: Gpu.Samples,
            /// The offscreen target it is a slot of, `null` for a surface's drawable.
            target: ?*resource_manager.OffscreenTarget(frames),
            /// The surface whose drawable it is, `null` for an offscreen target's slot.
            surface: ?*resource_manager.Surface = null,
        };

        fn acquire(recorder: *Recorder, target: rendering.RenderTarget) !?Attachment {
            switch (target) {
                .surface => |surface_handle| {
                    const texture = try recorder.resources.acquireSurfaceTexture(surface_handle) orelse return null;
                    const surface = recorder.resources.getSurface(surface_handle).?;
                    return .{ .texture = texture, .size = surface.size, .kind = .color, .samples = .one, .target = null, .surface = surface };
                },
                .offscreen => |target_handle| {
                    const offscreen = recorder.resources.getOffscreenTarget(target_handle) orelse return error.OffscreenTargetNotFound;
                    return .{
                        .texture = offscreen.textures[recorder.frame_index],
                        .size = offscreen.size,
                        .kind = if (offscreen.format == .color) .color else .depth,
                        .samples = offscreen.samples,
                        .target = offscreen,
                    };
                },
            }
        }

        /// `target`, as what `attachment` resolves into: one sample, where `attachment` has four, of its
        /// kind, format and size.
        fn acquireResolve(recorder: *Recorder, attachment: Attachment, target: rendering.RenderTarget) !Attachment {
            const resolve = try acquire(recorder, target) orelse return error.AttachmentUnavailable;
            if (attachment.samples == .one or resolve.samples != .one) return error.ResolveTargetInvalid;
            if (resolve.kind != attachment.kind or !resolve.size.eql(attachment.size)) return error.ResolveTargetInvalid;
            if (resolve.texture.pixelFormat() != attachment.texture.pixelFormat()) return error.ResolveTargetInvalid;
            return resolve;
        }

        /// Tolerant of there being no pass, so a caller reaching it on an unusual path ends nothing.
        fn endRenderPass(ctx: *anyopaque) void {
            const recorder = recorderFrom(ctx);
            const pass = recorder.pass orelse {
                log.err("endRenderPass with no active render pass", .{});
                return;
            };
            pass.encoder.endEncoding();
            pass.encoder.release();
            recorder.pass = null;
        }

        fn bindPipeline(ctx: *anyopaque, handle: Gpu.Pipeline.Handle) !void {
            const recorder = recorderFrom(ctx);
            if (recorder.compute) |*compute| return bindComputePipeline(recorder, compute, handle);
            const pass = try activePass(ctx);
            const pipeline = recorder.resources.getPipeline(handle) orelse
                return if (recorder.resources.getComputePipeline(handle) != null) error.PipelineKindInvalid else error.PipelineNotFound;
            if (recorder.resources.getPipelineLayout(pipeline.layout) == null) return error.PipelineLayoutNotFound;
            const encoder = pass.encoder;
            encoder.setRenderPipelineState(pipeline.state);
            encoder.setDepthStencilState(pipeline.depth_stencil);
            encoder.setCullMode(pipeline.cull_mode);
            encoder.setFrontFacingWinding(pipeline.winding);
            encoder.setDepthBias(pipeline.depth_bias.constant, pipeline.depth_bias.slope, 0);
            // The global tables come with the pipeline, to each stage that reads them.
            const tables = &recorder.resources.global_tables;
            if (pipeline.primitives.reads_tables) {
                if (pipeline.mesh_group_size == null) {
                    encoder.setVertexBufferOffsetAtIndex(tables.textures_buffer, 0, GlobalTables.textures_index);
                    encoder.setVertexBufferOffsetAtIndex(tables.samplers_buffer, 0, GlobalTables.samplers_index);
                } else {
                    encoder.setMeshBuffer(tables.textures_buffer, 0, GlobalTables.textures_index);
                    encoder.setMeshBuffer(tables.samplers_buffer, 0, GlobalTables.samplers_index);
                }
            }
            if (pipeline.fragment.reads_tables) {
                encoder.setFragmentBuffer(tables.textures_buffer, 0, GlobalTables.textures_index);
                encoder.setFragmentBuffer(tables.samplers_buffer, 0, GlobalTables.samplers_index);
            }
            pass.pipeline = pipeline;
            // Constants pushed before the bind reach it, where its layout is theirs.
            if (pass.constants_layout) |layout| if (layout.eql(pipeline.layout)) pushConstants(pass, pass.constants_stages);
        }

        /// Send the pass's constants to the bound pipeline's `stages`, at the index each stage's function
        /// reads them from: the vertex stage's to a pipeline of vertices, the mesh stage's to a mesh one.
        fn pushConstants(pass: *Recorder.Pass, stages: Gpu.ShaderConstants.Visibility) void {
            const pipeline = pass.pipeline orelse return;
            if (pipeline.primitives.constants_index) |index| {
                if (pipeline.mesh_group_size == null) {
                    if (stages.vertex) pass.encoder.setVertexBytesLengthAtIndex(pass.constants, index);
                } else if (stages.mesh) pass.encoder.setMeshBytes(pass.constants, index);
            }
            if (stages.fragment) if (pipeline.fragment.constants_index) |index| pass.encoder.setFragmentBytes(pass.constants, index);
        }

        fn setShaderConstants(ctx: *anyopaque, handle: Gpu.PipelineLayout.Handle, offset: u32, bytes: []const u8) !void {
            const recorder = recorderFrom(ctx);
            if (recorder.compute) |*compute| return if (bytes.len == 0) {} else setComputeConstants(recorder, compute, handle, offset, bytes);
            const pass = try activePass(ctx);
            if (bytes.len == 0) return;
            const layout = recorder.resources.getPipelineLayout(handle) orelse return error.PipelineLayoutNotFound;
            const stages = try gpu_parts.shader_constants.findStages(layout.shader_constants, offset, @intCast(bytes.len));
            const same_layout = if (pass.constants_layout) |current| current.eql(handle) else false;
            if (!same_layout) {
                pass.constants = try recorder.arena.alloc(u8, layout.size);
                @memset(pass.constants, 0);
                pass.constants_layout = handle;
                pass.constants_stages = .{};
            }
            @memcpy(pass.constants[offset..][0..bytes.len], bytes);
            pass.constants_stages.vertex = pass.constants_stages.vertex or stages.vertex;
            pass.constants_stages.mesh = pass.constants_stages.mesh or stages.mesh;
            pass.constants_stages.fragment = pass.constants_stages.fragment or stages.fragment;
            if (pass.pipeline) |pipeline| if (pipeline.layout.eql(handle)) pushConstants(pass, stages);
        }

        fn bindVertexBuffer(ctx: *anyopaque, handle: Gpu.Buffer.Handle, offset: u64) !void {
            const recorder = recorderFrom(ctx);
            const pass = try activePass(ctx);
            const buffer = recorder.resources.getBuffer(handle) orelse return error.BufferNotFound;
            pass.encoder.setVertexBufferOffsetAtIndex(try buffer.forFrame(recorder.frame_index), @intCast(offset), Pipeline.vertex_buffer_index);
        }

        fn bindIndexBuffer(ctx: *anyopaque, handle: Gpu.Buffer.Handle, offset: u64, index_type: rendering.CommandBuffer.IndexType) !void {
            const recorder = recorderFrom(ctx);
            const pass = try activePass(ctx);
            const buffer = recorder.resources.getBuffer(handle) orelse return error.BufferNotFound;
            pass.index_buffer = .{
                .buffer = try buffer.forFrame(recorder.frame_index),
                .offset = @intCast(offset),
                .index_type = switch (index_type) {
                    .u16 => .int16,
                    .u32 => .int32,
                },
            };
        }

        fn setScissor(ctx: *anyopaque, rect: math.Recti) !void {
            const pass = try activePass(ctx);
            if (rect.origin.x < 0 or rect.origin.y < 0) return error.ScissorInvalid;
            // Past the attachment is legal and clips there; Metal wants it inside.
            const x = @min(@as(u32, @intCast(rect.origin.x)), pass.size.width);
            const y = @min(@as(u32, @intCast(rect.origin.y)), pass.size.height);
            pass.encoder.setScissorRect(.{
                .x = x,
                .y = y,
                .width = @min(rect.size.width, pass.size.width - x),
                .height = @min(rect.size.height, pass.size.height - y),
            });
        }

        /// The active pass, refused when the pipeline bound draws a mesh shader's primitives, which a draw
        /// of vertices cannot feed.
        fn vertexPass(ctx: *anyopaque) !*Recorder.Pass {
            const pass = try activePass(ctx);
            if (pass.pipeline) |pipeline| if (pipeline.mesh_group_size != null) return error.PipelineKindInvalid;
            return pass;
        }

        fn draw(ctx: *anyopaque, vertex_count: u32, instance_count: u32, first_vertex: u32, first_instance: u32) !void {
            const pass = try vertexPass(ctx);
            pass.encoder.drawPrimitivesVertexStartVertexCountInstanceCountBaseInstance(.triangle, first_vertex, vertex_count, instance_count, first_instance);
        }

        fn drawIndexed(ctx: *anyopaque, index_count: u32, instance_count: u32, first_index: u32, vertex_offset: i32, first_instance: u32) !void {
            const pass = try vertexPass(ctx);
            const index_buffer = pass.index_buffer orelse return error.BufferNotFound;
            const index_size: usize = if (index_buffer.index_type == .int16) 2 else 4;
            pass.encoder.drawIndexedPrimitivesIndexCountIndexTypeIndexBufferIndexBufferOffsetInstanceCountBaseVertexBaseInstance(
                .triangle,
                index_count,
                index_buffer.index_type,
                index_buffer.buffer,
                index_buffer.offset + first_index * index_size,
                instance_count,
                vertex_offset,
                first_instance,
            );
        }

        fn offscreenTextureIndex(ctx: *anyopaque, handle: Gpu.OffscreenTarget.Handle) !u32 {
            const recorder = recorderFrom(ctx);
            return try recorder.resources.offscreenTextureIndex(handle, recorder.frame_index);
        }

        fn gpuAddress(ctx: *anyopaque, handle: Gpu.Buffer.Handle) !u64 {
            const recorder = recorderFrom(ctx);
            return try recorder.resources.gpuAddress(handle, recorder.frame_index);
        }

        /// The set's slot for this frame, zeroed the first time the frame asks.
        fn countersAddress(ctx: *anyopaque, handle: Gpu.Counters.Handle) !u64 {
            const recorder = recorderFrom(ctx);
            const set = recorder.resources.getCounters(handle) orelse return error.CountersNotFound;
            if (!set.readings.isRecording(recorder.frame_index)) set.beginCounting(recorder.frame_index);
            return set.buffers[recorder.frame_index].gpuAddress();
        }

        fn beginBufferWrite(ctx: *anyopaque, handle: Gpu.Buffer.Handle, offset: u64, size: usize) !Gpu.Buffer.WriteDesc {
            const recorder = recorderFrom(ctx);
            return try recorder.resources.beginFrameBufferWrite(handle, offset, size, recorder.frame_index);
        }

        fn endBufferWrite(ctx: *anyopaque, write: Gpu.Buffer.WriteDesc) !void {
            try recorderFrom(ctx).resources.endFrameBufferWrite(write);
        }

        fn cancelBufferWrite(ctx: *anyopaque, write: Gpu.Buffer.WriteDesc) void {
            recorderFrom(ctx).resources.cancelFrameBufferWrite(write);
        }

        fn copyOffscreenTargetToBuffer(ctx: *anyopaque, target_handle: Gpu.OffscreenTarget.Handle, buffer_handle: Gpu.Buffer.Handle) !void {
            const recorder = recorderFrom(ctx);
            if (recorder.pass != null) return error.RenderPassStillActive;
            if (recorder.compute != null) return error.ComputePassStillActive;
            const resources = recorder.resources;
            const target = resources.getOffscreenTarget(target_handle) orelse return error.OffscreenTargetNotFound;
            if (!target.readable) return error.OffscreenTargetNotReadable;
            // `readable` targets are refused at creation unless their format has a size.
            const needed = Gpu.OffscreenTarget.computeReadbackSize(target.size, target.format).?;
            const buffer = resources.getBuffer(buffer_handle) orelse return error.BufferNotFound;
            const allocation = try buffer.forFrame(null);
            if (buffer.host != .readable) return error.BufferNotReadable;
            if (buffer.size < needed) return error.ReadbackBufferTooSmall;
            // Its contents are undefined until a pass has written it.
            if (!target.rendered[recorder.frame_index]) return error.OffscreenTargetNeverRendered;

            const pool = objc.autoreleasePoolPush();
            defer objc.autoreleasePoolPop(pool);
            const encoder = recorder.command_buffer.blitCommandEncoder() orelse return error.OutOfDeviceMemory;
            const row = needed / target.size.height;
            encoder.copyFromTextureSourceSliceSourceLevelSourceOriginSourceSizeToBufferDestinationOffsetDestinationBytesPerRowDestinationBytesPerImage(
                target.textures[recorder.frame_index],
                0,
                0,
                .{ .x = 0, .y = 0, .z = 0 },
                .{ .width = target.size.width, .height = target.size.height, .depth = 1 },
                allocation,
                0,
                row,
                needed,
            );
            encoder.endEncoding();
        }

        fn copySurfaceToBuffer(ctx: *anyopaque, surface_handle: Gpu.Surface.Handle, buffer_handle: Gpu.Buffer.Handle) !void {
            const recorder = recorderFrom(ctx);
            if (recorder.pass != null) return error.RenderPassStillActive;
            if (recorder.compute != null) return error.ComputePassStillActive;
            const resources = recorder.resources;
            const surface = resources.getSurface(surface_handle) orelse return error.SurfaceMissing;
            const needed = Gpu.OffscreenTarget.computeReadbackSize(surface.size, .{ .color = surface.format }).?;
            const buffer = resources.getBuffer(buffer_handle) orelse return error.BufferNotFound;
            const allocation = try buffer.forFrame(null);
            if (buffer.host != .readable) return error.BufferNotReadable;
            if (buffer.size < needed) return error.ReadbackBufferTooSmall;
            const texture = try resources.acquireSurfaceTexture(surface_handle) orelse return error.AttachmentUnavailable;
            // A drawable handed over before its layer was resized is not yet the surface's size, and
            // the passes drawing it were refused theirs.
            if (texture.width() != surface.size.width or texture.height() != surface.size.height) return error.AttachmentUnavailable;
            if (!surface.drawn) return error.SurfaceNeverRendered;
            // Every surface's drawables are readable (`ResourceManager.createSurface`); Metal copies one
            // that is not without a word unless its validation layer is on.
            std.debug.assert(!texture.isFramebufferOnly());

            const pool = objc.autoreleasePoolPush();
            defer objc.autoreleasePoolPop(pool);
            const encoder = recorder.command_buffer.blitCommandEncoder() orelse return error.OutOfDeviceMemory;
            const row = needed / surface.size.height;
            encoder.copyFromTextureSourceSliceSourceLevelSourceOriginSourceSizeToBufferDestinationOffsetDestinationBytesPerRowDestinationBytesPerImage(
                texture,
                0,
                0,
                .{ .x = 0, .y = 0, .z = 0 },
                .{ .width = surface.size.width, .height = surface.size.height, .depth = 1 },
                allocation,
                0,
                row,
                needed,
            );
            encoder.endEncoding();
        }

        /// The allocation of `handle` that indirect arguments of `size` bytes are read from at `offset`.
        fn findIndirect(recorder: *Recorder, handle: Gpu.Buffer.Handle, offset: u64, size: usize) !*metal.Buffer {
            const buffer = recorder.resources.getBuffer(handle) orelse return error.BufferNotFound;
            if (buffer.binding != .storage or offset > buffer.size or size > buffer.size - offset) return error.IndirectBufferInvalid;
            return buffer.forFrame(recorder.frame_index);
        }

        fn drawIndirect(ctx: *anyopaque, handle: Gpu.Buffer.Handle, offset: u64) !void {
            const recorder = recorderFrom(ctx);
            const pass = try vertexPass(ctx);
            const arguments = try findIndirect(recorder, handle, offset, @sizeOf(rendering.CommandBuffer.DrawIndirectArgs));
            pass.encoder.drawPrimitivesIndirectBufferIndirectBufferOffset(.triangle, arguments, @intCast(offset));
        }

        fn drawIndexedIndirect(ctx: *anyopaque, handle: Gpu.Buffer.Handle, offset: u64) !void {
            const recorder = recorderFrom(ctx);
            const pass = try vertexPass(ctx);
            const index_buffer = pass.index_buffer orelse return error.BufferNotFound;
            const arguments = try findIndirect(recorder, handle, offset, @sizeOf(rendering.CommandBuffer.DrawIndexedIndirectArgs));
            pass.encoder.drawIndexedPrimitivesIndexTypeIndexBufferIndexBufferOffsetIndirectBufferIndirectBufferOffset(.triangle, index_buffer.index_type, index_buffer.buffer, index_buffer.offset, arguments, @intCast(offset));
        }

        /// The bound mesh pipeline's threadgroups, each of the size its function runs in; no object
        /// function, so its threadgroup size is one.
        fn drawMeshIndirect(ctx: *anyopaque, handle: Gpu.Buffer.Handle, offset: u64) !void {
            const recorder = recorderFrom(ctx);
            const pass = try activePass(ctx);
            const pipeline = pass.pipeline orelse return error.PipelineNotFound;
            const group = pipeline.mesh_group_size orelse return error.PipelineKindInvalid;
            const arguments = try findIndirect(recorder, handle, offset, @sizeOf(rendering.CommandBuffer.DrawMeshIndirectArgs));
            pass.encoder.drawMeshThreadgroupsWithIndirectBuffer(arguments, @intCast(offset), .{ .width = 1, .height = 1, .depth = 1 }, .{ .width = group[0], .height = group[1], .depth = group[2] });
        }

        fn clearBuffer(ctx: *anyopaque, handle: Gpu.Buffer.Handle, offset: u64, size: u64) !void {
            const recorder = recorderFrom(ctx);
            if (recorder.pass != null) return error.RenderPassStillActive;
            if (recorder.compute != null) return error.ComputePassStillActive;
            const buffer = recorder.resources.getBuffer(handle) orelse return error.BufferNotFound;
            if (offset > buffer.size or size > buffer.size - offset) return error.BufferRangeOutOfBounds;
            const allocation = try buffer.forFrame(recorder.frame_index);
            if (size == 0) return;
            const pool = objc.autoreleasePoolPush();
            defer objc.autoreleasePoolPop(pool);
            const encoder = recorder.command_buffer.blitCommandEncoder() orelse return error.OutOfDeviceMemory;
            encoder.fillBuffer(allocation, .{ .location = @intCast(offset), .length = @intCast(size) }, 0);
            encoder.endEncoding();
        }

        const command_buffer_vtab = core.boundary.implement(rendering.CommandBuffer.VTab, .{
            .beginRenderPass = &beginRenderPass,
            .endRenderPass = &endRenderPass,
            .bindPipeline = &bindPipeline,
            .bindVertexBuffer = &bindVertexBuffer,
            .bindIndexBuffer = &bindIndexBuffer,
            .offscreenTextureIndex = &offscreenTextureIndex,
            .gpuAddress = &gpuAddress,
            .countersAddress = &countersAddress,
            .beginBufferWrite = &beginBufferWrite,
            .endBufferWrite = &endBufferWrite,
            .cancelBufferWrite = &cancelBufferWrite,
            .copyOffscreenTargetToBuffer = &copyOffscreenTargetToBuffer,
            .copySurfaceToBuffer = &copySurfaceToBuffer,
            .setScissor = &setScissor,
            .setShaderConstants = &setShaderConstants,
            .draw = &draw,
            .drawIndexed = &drawIndexed,
            .beginComputePass = &beginComputePass,
            .endComputePass = &endComputePass,
            .dispatch = &dispatch,
            .drawIndirect = &drawIndirect,
            .drawIndexedIndirect = &drawIndexedIndirect,
            .drawMeshIndirect = &drawMeshIndirect,
            .clearBuffer = &clearBuffer,
        });
    };
}
