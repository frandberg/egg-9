const std = @import("std");
const vk = @import("vulkan");
const math = @import("math");

const engine_core = @import("core");
const Gpu = engine_core.Gpu;
const core = @import("../core.zig");
const Buffer = @import("Buffer.zig");
const Image = @import("Image.zig");
const PipelineLayout = @import("PipelineLayout.zig");
const Pipeline = @import("Pipeline.zig");
const Texture = @import("Texture.zig");
const Sampler = @import("Sampler.zig");
const ShaderData = @import("ShaderData.zig");
const Target = @import("Target.zig");
const Queue = @import("../Queue.zig");
const TransferContext = @import("../TransferContext.zig");
const Swapchain = @import("Swapchain.zig").Swapchain;
const format = @import("../format.zig");
const utils = @import("utils");

const assert = utils.assert;
const log = std.log.scoped(.vulkan_resource_manager);
/// Owns the lifetime of every GPU resource behind an engine handle.
///
/// Generic over `frames` (`VulkanConfig.max_frames_in_flight`) only because three of its maps hold
/// per-frame types: buffers, swapchains and offscreen targets each carry one entry per frame slot.
/// Nothing else here depends on the pacing depth — `shader_data_set_pools` once did, back when it
/// held a transient per-frame pool, and does not now.
pub fn ResourceManager(comptime frames: u32) type {
    return struct {
        const Self = @This();

        const BufferMap = std.AutoHashMapUnmanaged(Gpu.Buffer.Handle, Buffer.Slots(frames));
        const PipelineLayoutMap = std.AutoHashMapUnmanaged(Gpu.PipelineLayout.Handle, PipelineLayout);
        const PipelineMap = std.AutoHashMapUnmanaged(Gpu.Pipeline.Handle, Pipeline);
        const TextureMap = std.AutoHashMapUnmanaged(Gpu.Texture.Handle, Texture);
        const SamplerMap = std.AutoHashMapUnmanaged(Gpu.Sampler.Handle, Sampler);
        const ShaderDataLayoutMap = std.AutoHashMapUnmanaged(Gpu.ShaderData.LayoutHandle, ShaderData.Layout);
        const ShaderDataSetPoolMap = std.AutoHashMapUnmanaged(Gpu.ShaderData.SetPoolHandle, ShaderData.SetPool);
        const ShaderDataSetMap = std.AutoArrayHashMapUnmanaged(Gpu.ShaderData.SetHandle, ShaderData.Set);
        const SwapchainMap = std.AutoHashMapUnmanaged(Gpu.Surface.Handle, Swapchain(frames));
        const OffscreenTargetMap = std.AutoHashMapUnmanaged(Gpu.OffscreenTarget.Handle, Target.OffscreenTarget(frames));

        /// An offscreen target is one image *per frame in flight*, so putting one into a bindless
        /// binding consumes `frames` consecutive elements rather than one. These three track that:
        /// which run a target was given, how far each binding's high-water mark has advanced, and
        /// which runs destroyed targets handed back.
        const OffscreenPlacementKey = struct {
            set: Gpu.ShaderData.SetHandle,
            target: Gpu.OffscreenTarget.Handle,
        };
        /// The binding travels with the base because giving a run back needs to know whose space it
        /// came from.
        const OffscreenPlacement = struct {
            base: u32,
            binding: u32,
        };
        const OffscreenPlacementMap = std.AutoArrayHashMapUnmanaged(OffscreenPlacementKey, OffscreenPlacement);
        /// Where the next *fresh* run may start, per binding. Runs below it that nothing holds are on
        /// `offscreen_free_runs`.
        const OffscreenBindingKey = struct {
            set: Gpu.ShaderData.SetHandle,
            binding: u32,
        };
        const OffscreenNextSlotMap = std.AutoArrayHashMapUnmanaged(OffscreenBindingKey, u32);
        /// Runs handed back by destroyed targets, reused before the cursor advances. Without this a
        /// window resize leaks a run per recreation and eventually exhausts the binding.
        ///
        /// A flat list rather than a list per binding: there is one entry per live target per set, so
        /// a scan costs nothing, and a single `ensureUnusedCapacity` up front is what lets a release
        /// hand a run back without being able to fail.
        const OffscreenFreeRun = struct {
            key: OffscreenBindingKey,
            base: u32,
        };

        const BufferHandle = Gpu.Buffer.Handle;

        allocator: std.mem.Allocator,
        core_handles: core.Handles,

        buffers: BufferMap = .empty,
        textures: TextureMap = .empty,
        samplers: SamplerMap = .empty,
        shader_data_layouts: ShaderDataLayoutMap = .empty,
        shader_data_set_pools: ShaderDataSetPoolMap = .empty,
        shader_data_sets: ShaderDataSetMap = .empty,
        swapchains: SwapchainMap = .empty,
        active_writes: ActiveWriteStore = .{},
        pipeline_layouts: PipelineLayoutMap = .empty,
        pipelines: PipelineMap = .empty,
        offscreen_targets: OffscreenTargetMap = .empty,
        offscreen_placements: OffscreenPlacementMap = .empty,
        offscreen_next_slot: OffscreenNextSlotMap = .empty,
        offscreen_free_runs: std.ArrayListUnmanaged(OffscreenFreeRun) = .empty,

        pub fn init(allocator: std.mem.Allocator, core_handles: core.Handles) Self {
            return .{
                .allocator = allocator,
                .core_handles = core_handles,
            };
        }

        pub fn deinit(self: *Self) void {
            assert(self.active_writes.count() == 0, "Cannot deinit Vulkan resources with active GPU writes", .{});

            var offscreen_target_it = self.offscreen_targets.iterator();
            while (offscreen_target_it.next()) |kv| {
                kv.value_ptr.destroy(&self.core_handles);
            }
            self.offscreen_targets.deinit(self.allocator);
            self.offscreen_placements.deinit(self.allocator);
            self.offscreen_next_slot.deinit(self.allocator);
            self.offscreen_free_runs.deinit(self.allocator);

            var swapchain_it = self.swapchains.iterator();
            while (swapchain_it.next()) |kv| {
                kv.value_ptr.deinit(&self.core_handles);
            }
            self.swapchains.deinit(self.allocator);

            var pipeline_it = self.pipelines.iterator();
            while (pipeline_it.next()) |kv| {
                kv.value_ptr.destroy(self.core_handles.device, self.core_handles.vk_allocator);
            }
            self.pipelines.deinit(self.allocator);

            var pipeline_layout_it = self.pipeline_layouts.iterator();
            while (pipeline_layout_it.next()) |kv| {
                kv.value_ptr.destroy(self.allocator, self.core_handles.device, self.core_handles.vk_allocator);
            }
            self.pipeline_layouts.deinit(self.allocator);

            self.shader_data_sets.deinit(self.allocator);

            var shader_data_set_pool_it = self.shader_data_set_pools.iterator();
            while (shader_data_set_pool_it.next()) |kv| {
                kv.value_ptr.destroy(&self.core_handles);
            }
            self.shader_data_set_pools.deinit(self.allocator);

            var shader_data_layout_it = self.shader_data_layouts.iterator();
            while (shader_data_layout_it.next()) |kv| {
                kv.value_ptr.destroy(self.allocator, &self.core_handles);
            }
            self.shader_data_layouts.deinit(self.allocator);

            var sampler_it = self.samplers.iterator();
            while (sampler_it.next()) |kv| {
                kv.value_ptr.destroy(&self.core_handles);
            }
            self.samplers.deinit(self.allocator);

            var texture_it = self.textures.iterator();
            while (texture_it.next()) |kv| {
                kv.value_ptr.destroy(&self.core_handles);
            }
            self.textures.deinit(self.allocator);

            var buffer_it = self.buffers.iterator();
            while (buffer_it.next()) |kv| {
                kv.value_ptr.destroy(&self.core_handles);
            }
            self.buffers.deinit(self.allocator);
            self.active_writes.deinit(self.allocator);
        }

        /// One allocation, written through the transfer queue and shared by every frame. Nothing rewrites
        /// it per frame, so there is nothing to double-buffer.
        pub fn createStaticBuffer(self: *Self, buffer_handle: BufferHandle, binding: Gpu.Buffer.Binding, size: usize) !void {
            return try self.createBuffer(buffer_handle, &.{
                .size = @intCast(size),
                .usage_set = .{ .binding = binding, .transfer_dst = true },
                .memory_kind = .device_local,
                .initial_usage = .transfer_dst,
            }, .static);
        }

        /// One allocation **per frame slot**. "Dynamic" means the CPU rewrites it every frame, so a single
        /// allocation would be overwritten while earlier frames still read it — see `Buffer.Slots`.
        pub fn createDynamicBuffer(self: *Self, buffer_handle: BufferHandle, binding: Gpu.Buffer.Binding, size: usize) !void {
            try self.createBuffer(buffer_handle, &.{
                .size = @intCast(size),
                .usage_set = .{ .binding = binding },
                .memory_kind = .host_visible,
                .initial_usage = .{ .binding = binding },
            }, .dynamic);
        }

        /// A buffer the GPU copies into and the CPU reads back — the destination of
        /// `copyOffscreenTargetToBuffer`.
        ///
        /// One allocation, not one per frame slot: a readback is an occasional, synchronous event (a
        /// screenshot, a test), and `readbackBytes` drains the device before reading, so there is no
        /// in-flight frame for a second copy to race. Its own memory kind because every other mapping
        /// in this backend may be write-combined — see `memory_usage.Kind.host_readback`.
        pub fn createReadbackBuffer(self: *Self, buffer_handle: BufferHandle, size: usize) !void {
            try self.createBuffer(buffer_handle, &.{
                .size = @intCast(size),
                .usage_set = .{ .transfer_dst = true },
                .memory_kind = .host_readback,
                .initial_usage = .transfer_dst,
            }, .static);
        }

        /// The bytes a readback buffer holds, valid until the next copy into it.
        ///
        /// **Waits for device idle**, like the four stalling `destroy*` calls and for the same reason:
        /// there is no per-copy ticket to wait on instead, and a readback is not a per-frame operation.
        /// So a copy recorded in a frame that has been submitted is always visible here; one recorded
        /// in the frame still being recorded is not, and nothing can detect that.
        pub fn readbackBytes(self: *Self, buffer_handle: BufferHandle) ![]const u8 {
            const buffer = (try self.getBuffer(buffer_handle, null)) orelse return error.BufferNotFound;
            if (!buffer.host_readable) return error.BufferNotReadable;

            try self.core_handles.device.deviceWaitIdle();
            // A no-op on host-coherent memory; on non-coherent memory, without it the CPU reads stale
            // cache lines.
            try self.core_handles.memory_allocator.invalidateAllocation(buffer.allocation, 0, vk.WHOLE_SIZE);
            return buffer.mapped_data.?;
        }

        /// Record a copy of `target`'s image *for this frame slot* into a readback buffer.
        ///
        /// The slot is why this is a recorder call: a copy issued through `Context` after the frame
        /// could not know which of the target's images the frame drew into, and at a depth above 1
        /// would silently read an earlier frame's.
        pub fn copyOffscreenTargetToBuffer(
            self: *Self,
            cmd_buffer: vk.CommandBufferProxy,
            target_handle: Gpu.OffscreenTarget.Handle,
            buffer_handle: BufferHandle,
            frame_index: usize,
        ) !void {
            const target = self.getOffscreenTarget(target_handle) orelse return error.OffscreenTargetNotFound;
            if (!target.readable) return error.OffscreenTargetNotReadable;
            // `readable` targets are rejected at creation unless their format has a size.
            const needed = Gpu.OffscreenTarget.readbackSize(target.size, target.format).?;

            const buffer = (try self.getBuffer(buffer_handle, null)) orelse return error.BufferNotFound;
            if (!buffer.host_readable) return error.BufferNotReadable;
            if (buffer.size < needed) return error.ReadbackBufferTooSmall;

            const image = target.imageForFrame(frame_index);
            // Its contents are undefined until a pass has written it; copying them out is a bug in the
            // caller, not a frame of garbage worth returning.
            if (image.last_usage == .undefined) return error.OffscreenTargetNeverRendered;

            image.transition(cmd_buffer, .transfer_src);
            // An earlier frame's copy into the same buffer is a write-after-write that `transition`
            // would skip, since the usage is unchanged.
            if (buffer.currentUsageIsTransferDst()) {
                buffer.barrierBetweenTransfers(cmd_buffer);
            } else {
                try buffer.transition(cmd_buffer, .transfer_dst);
            }

            const region = vk.BufferImageCopy{
                .buffer_offset = 0,
                // Zero means tightly packed, which is what `readbackSize` promises.
                .buffer_row_length = 0,
                .buffer_image_height = 0,
                .image_subresource = .{
                    .aspect_mask = .{ .color = true },
                    .mip_level = 0,
                    .base_array_layer = 0,
                    .layer_count = 1,
                },
                .image_offset = .{ .x = 0, .y = 0, .z = 0 },
                .image_extent = .{ .width = target.size.width, .height = target.size.height, .depth = 1 },
            };
            cmd_buffer.copyImageToBuffer(image.handle, .transfer_src_optimal, buffer.handle, &.{region});

            // A fence or idle wait alone does not make device writes visible to the host; the copy's
            // writes have to be made available to the host domain explicitly.
            const to_host = vk.BufferMemoryBarrier2{
                .src_stage_mask = .{ .copy = true },
                .src_access_mask = .{ .transfer_write = true },
                .dst_stage_mask = .{ .host = true },
                .dst_access_mask = .{ .host_read = true },
                .src_queue_family_index = vk.QUEUE_FAMILY_IGNORED,
                .dst_queue_family_index = vk.QUEUE_FAMILY_IGNORED,
                .buffer = buffer.handle,
                .offset = 0,
                .size = vk.WHOLE_SIZE,
            };
            cmd_buffer.pipelineBarrier2(&.{
                .buffer_memory_barrier_count = 1,
                .p_buffer_memory_barriers = @ptrCast(&to_host),
            });
        }

        pub fn destroyBuffer(self: *Self, buffer_handle: BufferHandle) void {
            // A caller can break this, so it is a logged refusal rather than an assert — in ReleaseFast
            // an assert is nothing, and destroying here would leave the open write's bytes dangling.
            if (self.active_writes.hasBuffer(buffer_handle)) {
                log.err("cannot destroy buffer {f} while it has an open write; end or cancel the write first", .{buffer_handle});
                return;
            }

            const buffer = if (self.buffers.fetchRemove(buffer_handle)) |kv|
                kv.value
            else {
                log.err("Trying to remove non-existent buffer: {f}", .{buffer_handle});
                return;
            };

            // A dynamic buffer is one allocation per frame slot, and up to `frames` submissions may
            // still be reading them. There is no deferred-destruction queue, so this is the same blunt
            // instrument `destroyOffscreenTarget` and `destroySurface` use, for the same reason: buffers
            // are destroyed on teardown and on `BatchRenderer.grow`, never per frame.
            self.core_handles.device.deviceWaitIdle() catch |err| {
                log.err("failed to wait for device idle before destroying buffer: {}", .{err});
            };

            buffer.destroy(&self.core_handles);
        }

        /// The buffer backing `buffer_handle` for a given frame. A static buffer has one slot and ignores
        /// the index; a dynamic one requires it.
        pub fn getBuffer(self: *const Self, buffer_handle: BufferHandle, frame_index: ?usize) !?*Buffer {
            const slots = self.buffers.getPtr(buffer_handle) orelse return null;
            return try slots.forFrame(frame_index);
        }

        /// The address of `buffer_handle`'s allocation for a frame. `null` means "not inside a frame",
        /// which a dynamic buffer rejects for the reason `getBuffer` does.
        pub fn gpuAddress(self: *const Self, buffer_handle: BufferHandle, frame_index: ?usize) !u64 {
            const buffer = (try self.getBuffer(buffer_handle, frame_index)) orelse return error.BufferNotFound;
            return buffer.device_address orelse error.BufferNotAddressable;
        }

        /// `frame_index` names the slot to write. Null means "not inside a frame", which is legal only for
        /// a buffer with a single slot — a per-frame buffer rejects it rather than defaulting to slot 0.
        pub fn beginBufferWrite(self: *Self, transfer_ctx: *TransferContext, buffer_handle: BufferHandle, offset: u64, size: usize, frame_index: ?usize) !Gpu.Buffer.WriteDesc {
            if (size == 0) return error.EmptyUpload;

            const buffer = (try self.getBuffer(buffer_handle, frame_index)) orelse return error.BufferNotFound;
            const offset_usize: usize = @intCast(offset);
            if (offset_usize > buffer.size or size > buffer.size - offset_usize) return error.UploadOutOfBounds;

            if (buffer.mapped_data) |mapped_memory| {
                const handle = try self.active_writes.add(self.allocator, .{ .mapped_buffer = buffer_handle });
                return .{
                    .handle = handle,
                    .bytes = mapped_memory[offset_usize..][0..size],
                };
            }

            const allocation = try transfer_ctx.beginBufferWrite(buffer, offset, size);
            const handle = self.active_writes.add(self.allocator, .{ .staged_buffer = .{
                .buffer_handle = buffer_handle,
                .offset = offset,
                .allocation = allocation,
            } }) catch |err| {
                transfer_ctx.cancelWrite(allocation);
                return err;
            };

            return .{
                .handle = handle,
                .bytes = allocation.bytes,
            };
        }

        pub fn endBufferWrite(self: *Self, transfer_ctx: *TransferContext, write: Gpu.Buffer.WriteDesc) !void {
            const active_write = try self.active_writes.get(write.handle);

            switch (active_write) {
                .mapped_buffer => {},
                .staged_buffer => |staged| {
                    // Staged writes only ever target static buffers: staging means device-local, and a
                    // dynamic buffer is host-visible by construction. So there is no slot to resolve.
                    const buffer = (try self.getBuffer(staged.buffer_handle, null)) orelse return error.BufferNotFound;
                    try transfer_ctx.endBufferWrite(buffer, staged.offset, staged.allocation);
                },
                .staged_texture => return error.InvalidWriteKind,
            }

            _ = try self.active_writes.take(write.handle);
        }

        pub fn cancelBufferWrite(self: *Self, transfer_ctx: *TransferContext, write: Gpu.Buffer.WriteDesc) void {
            const active_write = self.active_writes.take(write.handle) catch |err| {
                log.err("invalid buffer write cancel {f}: {}", .{ write.handle, err });
                return;
            };
            switch (active_write) {
                .mapped_buffer => {},
                .staged_buffer => |staged| transfer_ctx.cancelWrite(staged.allocation),
                // Not reachable from a correct caller, and it leaks the staging allocation if it ever is
                // — which is why it says so rather than asserting into nothing in a release build.
                .staged_texture => log.err("texture write {f} passed to cancelBufferWrite; staging not released", .{write.handle}),
            }
        }

        /// Begin a frame-scoped write into a dynamic buffer's slot for `frame_index`.
        ///
        /// Dynamic buffers are host-visible and VMA keeps them mapped, so this is a plain memcpy target:
        /// no staging, no transfer queue, and hence no `TransferContext` and no upload lock. A buffer that
        /// would need staging is device-local, which makes it static — those go through `beginBufferWrite`.
        pub fn beginFrameBufferWrite(self: *Self, buffer_handle: BufferHandle, offset: u64, size: usize, frame_index: usize) !Gpu.Buffer.WriteDesc {
            if (size == 0) return error.EmptyUpload;

            const buffer = (try self.getBuffer(buffer_handle, frame_index)) orelse return error.BufferNotFound;
            const offset_usize: usize = @intCast(offset);
            if (offset_usize > buffer.size or size > buffer.size - offset_usize) return error.UploadOutOfBounds;

            const mapped_memory = buffer.mapped_data orelse return error.BufferIsNotHostVisible;

            const handle = try self.active_writes.add(self.allocator, .{ .mapped_buffer = buffer_handle });

            return .{
                .handle = handle,
                .bytes = mapped_memory[offset_usize..][0..size],
            };
        }

        pub fn endFrameBufferWrite(self: *Self, write: Gpu.Buffer.WriteDesc) !void {
            switch (try self.active_writes.get(write.handle)) {
                .mapped_buffer => {},
                .staged_buffer, .staged_texture => return error.InvalidWriteKind,
            }
            _ = try self.active_writes.take(write.handle);
        }

        pub fn cancelFrameBufferWrite(self: *Self, write: Gpu.Buffer.WriteDesc) void {
            _ = self.active_writes.take(write.handle) catch |err| {
                log.err("invalid frame buffer write cancel {f}: {}", .{ write.handle, err });
            };
        }

        pub fn createTexture(self: *Self, texture_handle: Gpu.Texture.Handle, desc: Gpu.Texture.Desc) !void {
            if (self.textures.contains(texture_handle)) return error.TextureAlreadyExists;

            const texture = try Texture.create(&self.core_handles, desc);
            errdefer texture.destroy(&self.core_handles);

            try self.textures.put(self.allocator, texture_handle, texture);
        }

        pub fn getTexture(self: *const Self, texture_handle: Gpu.Texture.Handle) ?*Texture {
            return self.textures.getPtr(texture_handle);
        }

        pub fn destroyTexture(self: *Self, texture_handle: Gpu.Texture.Handle) void {
            if (self.active_writes.hasTexture(texture_handle)) {
                log.err("cannot destroy texture {f} while it has an open write; end or cancel the write first", .{texture_handle});
                return;
            }

            const texture = if (self.textures.fetchRemove(texture_handle)) |kv| kv.value else {
                log.err("Trying to destroy non-existent texture: {f}", .{texture_handle});
                return;
            };

            // The same blunt instrument `destroyBuffer`, `destroyOffscreenTarget` and `destroySurface`
            // use, and for the same reason: there is no deferred-destruction queue, and a texture may be
            // named by an in-flight frame's bindless descriptor or be the destination of a copy that has
            // been submitted but not finished. The assert above covers only an *open* write and
            // `hasPendingBatch` only an *unsubmitted* batch; neither covers either of those.
            //
            // Affordable because every caller is teardown, a load error path, or `unload` — never a
            // frame. **Eviction is what breaks that**: a streaming engine unloads constantly, and a
            // device stall per eviction is pathological. That is the point at which this has to become a
            // deferred-destruction queue keyed on frame completion rather than a wait, for every
            // `destroy*` that currently stalls.
            self.core_handles.device.deviceWaitIdle() catch |err| {
                log.err("failed to wait for device idle before destroying texture: {}", .{err});
            };

            texture.destroy(&self.core_handles);
        }

        pub fn beginTextureWrite(self: *Self, transfer_ctx: *TransferContext, texture_handle: Gpu.Texture.Handle, desc: Gpu.Texture.UploadDesc) !Gpu.Texture.WriteDesc {
            const texture = self.getTexture(texture_handle) orelse return error.TextureNotFound;
            const transfer_write = try transfer_ctx.beginTextureWrite(texture, desc);
            const handle = self.active_writes.add(self.allocator, .{ .staged_texture = .{
                .texture_handle = texture_handle,
                .allocation = transfer_write.allocation,
                .size = transfer_write.size,
                .row_pitch = transfer_write.row_pitch,
                .texel_size = transfer_write.texel_size,
            } }) catch |err| {
                transfer_ctx.cancelWrite(transfer_write.allocation);
                return err;
            };

            return .{
                .handle = handle,
                .bytes = transfer_write.allocation.bytes,
                .bytes_per_row = transfer_write.row_pitch,
            };
        }

        pub fn endTextureWrite(self: *Self, transfer_ctx: *TransferContext, write: Gpu.Texture.WriteDesc) !void {
            const active_write = try self.active_writes.get(write.handle);

            switch (active_write) {
                .mapped_buffer, .staged_buffer => return error.InvalidWriteKind,
                .staged_texture => |staged| {
                    const texture = self.getTexture(staged.texture_handle) orelse return error.TextureNotFound;
                    try transfer_ctx.endTextureWrite(texture, .{
                        .allocation = staged.allocation,
                        .size = staged.size,
                        .row_pitch = staged.row_pitch,
                        .texel_size = staged.texel_size,
                    });
                },
            }

            _ = try self.active_writes.take(write.handle);
        }

        pub fn cancelTextureWrite(self: *Self, transfer_ctx: *TransferContext, write: Gpu.Texture.WriteDesc) void {
            const active_write = self.active_writes.take(write.handle) catch |err| {
                log.err("invalid texture write cancel {f}: {}", .{ write.handle, err });
                return;
            };
            switch (active_write) {
                // As above: the staging allocation goes unreleased, so this must not be invisible.
                .mapped_buffer, .staged_buffer => log.err("buffer write {f} passed to cancelTextureWrite; staging not released", .{write.handle}),
                .staged_texture => |staged| transfer_ctx.cancelWrite(staged.allocation),
            }
        }

        pub fn createSampler(self: *Self, sampler_handle: Gpu.Sampler.Handle, desc: Gpu.Sampler.Desc) !void {
            if (self.samplers.contains(sampler_handle)) return error.SamplerAlreadyExists;

            const sampler = try Sampler.create(&self.core_handles, desc);
            errdefer sampler.destroy(&self.core_handles);

            try self.samplers.put(self.allocator, sampler_handle, sampler);
        }

        pub fn getSampler(self: *const Self, sampler_handle: Gpu.Sampler.Handle) ?*Sampler {
            return self.samplers.getPtr(sampler_handle);
        }

        pub fn destroySampler(self: *Self, sampler_handle: Gpu.Sampler.Handle) void {
            const sampler = if (self.samplers.fetchRemove(sampler_handle)) |kv| kv.value else {
                log.err("Trying to destroy non-existent sampler: {f}", .{sampler_handle});
                return;
            };

            // Vulkan requires every submitted command that refers to a sampler to have completed
            // before it is destroyed (`VUID-vkDestroySampler-sampler-01082`): the bindless set that
            // holds it is read by in-flight frames. See `destroyPipeline`.
            self.core_handles.device.deviceWaitIdle() catch |err| {
                log.err("failed to wait for device idle before destroying sampler: {}", .{err});
            };
            sampler.destroy(&self.core_handles);
        }

        pub fn createShaderDataLayout(self: *Self, layout_handle: Gpu.ShaderData.LayoutHandle, desc: Gpu.ShaderData.LayoutDesc) !void {
            if (self.shader_data_layouts.contains(layout_handle)) return error.ShaderDataLayoutAlreadyExists;

            const layout = try ShaderData.Layout.create(self.allocator, &self.core_handles, desc);
            errdefer layout.destroy(self.allocator, &self.core_handles);

            try self.shader_data_layouts.put(self.allocator, layout_handle, layout);
        }

        pub fn getShaderDataLayout(self: *const Self, layout_handle: Gpu.ShaderData.LayoutHandle) ?*const ShaderData.Layout {
            return self.shader_data_layouts.getPtr(layout_handle);
        }

        pub fn destroyShaderDataLayout(self: *Self, layout_handle: Gpu.ShaderData.LayoutHandle) void {
            const layout = if (self.shader_data_layouts.fetchRemove(layout_handle)) |kv| kv.value else {
                log.err("Trying to destroy non-existent shader data layout: {f}", .{layout_handle});
                return;
            };

            layout.destroy(self.allocator, &self.core_handles);
        }

        pub fn createShaderDataSetPool(self: *Self, pool_handle: Gpu.ShaderData.SetPoolHandle, desc: Gpu.ShaderData.SetPoolDesc) !void {
            if (self.shader_data_set_pools.contains(pool_handle)) return error.ShaderDataSetPoolAlreadyExists;

            const pool = try ShaderData.SetPool.create(self.allocator, &self.core_handles, desc.capacity, desc.bindless);
            errdefer pool.destroy(&self.core_handles);

            try self.shader_data_set_pools.put(self.allocator, pool_handle, pool);
        }

        pub fn destroyShaderDataSetPool(self: *Self, pool_handle: Gpu.ShaderData.SetPoolHandle) void {
            const pool = if (self.shader_data_set_pools.fetchRemove(pool_handle)) |kv| kv.value else {
                log.err("Trying to destroy non-existent shader data set pool: {f}", .{pool_handle});
                return;
            };

            // Destroying a pool frees its sets, and Vulkan requires every submitted command that refers
            // to one of them to have completed first (`VUID-vkDestroyDescriptorPool-descriptorPool-00303`).
            // See `destroyPipeline`.
            self.core_handles.device.deviceWaitIdle() catch |err| {
                log.err("failed to wait for device idle before destroying shader data set pool: {}", .{err});
            };
            self.removeShaderDataSetsForPool(pool_handle);
            pool.destroy(&self.core_handles);
        }

        pub fn allocateShaderDataSet(self: *Self, set_handle: Gpu.ShaderData.SetHandle, pool_handle: Gpu.ShaderData.SetPoolHandle, layout_handle: Gpu.ShaderData.LayoutHandle) !void {
            if (self.shader_data_sets.contains(set_handle)) return error.ShaderDataSetAlreadyExists;
            const layout = self.getShaderDataLayout(layout_handle) orelse return error.ShaderDataLayoutNotFound;
            const pool = self.shader_data_set_pools.getPtr(pool_handle) orelse return error.ShaderDataSetPoolNotFound;
            const cost = ShaderData.layoutCost(layout);

            const descriptor_set = try pool.allocate(&self.core_handles, layout, cost);
            errdefer pool.free(&self.core_handles, descriptor_set, cost);

            try self.shader_data_sets.put(self.allocator, set_handle, .{
                .handle = descriptor_set,
                .layout_handle = layout_handle,
                .pool_handle = pool_handle,
                .cost = cost,
            });
        }

        pub fn getShaderDataSet(self: *const Self, set_handle: Gpu.ShaderData.SetHandle) ?*const ShaderData.Set {
            return self.shader_data_sets.getPtr(set_handle);
        }

        /// Frame-independent, and it cannot name an offscreen target: one of those is an image *per*
        /// frame slot, so a single descriptor cannot stand for it and `resolveTextureSourceView`
        /// rejects it with `error.OffscreenTargetNeedsBindlessBinding`. `writeOffscreenTarget` is the
        /// one that fans a target out over every slot.
        pub fn writeShaderData(
            self: *Self,
            set_handle: Gpu.ShaderData.SetHandle,
            writes: []const Gpu.ShaderData.Write,
        ) !void {
            const set = self.getShaderDataSet(set_handle) orelse return error.ShaderDataSetNotFound;
            const layout = self.getShaderDataLayout(set.layout_handle) orelse return error.ShaderDataLayoutNotFound;

            var arena_state = std.heap.ArenaAllocator.init(self.allocator);
            defer arena_state.deinit();
            const arena = arena_state.allocator();

            var resolved: std.ArrayList(ShaderData.ResolvedWrite) = .empty;
            try resolved.ensureUnusedCapacity(arena, writes.len);

            for (writes) |write| {
                try resolved.append(arena, .{
                    .binding = write.binding,
                    .array_element = write.array_element,
                    .value = try self.resolveShaderDataValue(write.value),
                });
            }

            try ShaderData.writeSet(self.allocator, &self.core_handles, set, layout, resolved.items);
        }

        /// Put every one of `target`'s per-frame images into a bindless binding, as one run.
        ///
        /// **The backend picks where.** The caller never names an element, which is what keeps the
        /// frame depth invisible above this boundary — a caller choosing a base would have to know
        /// how many elements the run consumes. Idempotent: a target already in this binding is left
        /// where it is, so callers can call this every frame without tracking anything.
        pub fn writeOffscreenTarget(
            self: *Self,
            set_handle: Gpu.ShaderData.SetHandle,
            binding_index: u32,
            target_handle: Gpu.OffscreenTarget.Handle,
        ) !void {
            const set = self.getShaderDataSet(set_handle) orelse return error.ShaderDataSetNotFound;
            const layout = self.getShaderDataLayout(set.layout_handle) orelse return error.ShaderDataLayoutNotFound;
            const binding = layout.binding(binding_index) orelse return error.ShaderDataBindingNotFound;
            if (!binding.bindless) return error.OffscreenTargetNeedsBindlessBinding;

            const target = self.getOffscreenTarget(target_handle) orelse return error.OffscreenTargetNotFound;
            if (!target.sampled) return error.OffscreenTargetNotSampled;

            const placement_key = OffscreenPlacementKey{ .set = set_handle, .target = target_handle };
            if (self.offscreen_placements.contains(placement_key)) return;

            const binding_key = OffscreenBindingKey{ .set = set_handle, .binding = binding_index };

            // A run handed back by a destroyed target first; only then fresh ground. Noted, not taken:
            // the descriptor write below can fail, and taking it here is how the earlier version lost
            // a run when it did.
            var free_index: ?usize = null;
            var base: u32 = self.offscreen_next_slot.get(binding_key) orelse 0;
            for (self.offscreen_free_runs.items, 0..) |free_run, i| {
                if (std.meta.eql(free_run.key, binding_key)) {
                    free_index = i;
                    base = free_run.base;
                    break;
                }
            }
            if (base + frames > binding.count) return error.OffscreenTableFull;

            // Bought before anything is recorded, so the bookkeeping at the end cannot fail — and
            // neither can the `releaseOffscreenRuns` that eventually hands this run back. A recycled
            // run already occupies a free-list slot, so it does not need another.
            try self.offscreen_placements.ensureUnusedCapacity(self.allocator, 1);
            try self.offscreen_next_slot.ensureUnusedCapacity(self.allocator, 1);
            if (free_index == null) try self.offscreen_free_runs.ensureUnusedCapacity(self.allocator, 1);

            var arena_state = std.heap.ArenaAllocator.init(self.allocator);
            defer arena_state.deinit();
            const arena = arena_state.allocator();

            const resolved = try arena.alloc(ShaderData.ResolvedWrite, frames);
            for (resolved, 0..) |*write, slot| {
                write.* = .{
                    .binding = binding_index,
                    .array_element = base + @as(u32, @intCast(slot)),
                    .value = .{ .texture = .{ .image_view = target.imageForFrame(slot).view } },
                };
            }

            // The only fallible step past this point, and nothing has been recorded yet, so a failure
            // here leaves the run exactly as available as it was.
            try ShaderData.writeSet(self.allocator, &self.core_handles, set, layout, resolved);

            if (free_index) |index| {
                _ = self.offscreen_free_runs.swapRemove(index);
            } else {
                self.offscreen_next_slot.putAssumeCapacity(binding_key, base + frames);
            }
            self.offscreen_placements.putAssumeCapacity(placement_key, .{ .base = base, .binding = binding_index });
        }

        /// The table element naming `target`'s image for the frame currently recording.
        ///
        /// The base element came from the write; the backend adds the frame slot. Doing that addition
        /// here rather than handing the caller a slot number is what keeps the app from ever learning
        /// how many frames are in flight.
        pub fn offscreenTextureIndex(
            self: *const Self,
            set_handle: Gpu.ShaderData.SetHandle,
            target_handle: Gpu.OffscreenTarget.Handle,
            frame_index: usize,
        ) !u32 {
            const placement = self.offscreen_placements.get(.{
                .set = set_handle,
                .target = target_handle,
            }) orelse return error.OffscreenTargetNotInShaderData;
            return placement.base + @as(u32, @intCast(frame_index));
        }

        /// The one place a sampled-image binding becomes a view.
        ///
        /// An offscreen target is rejected rather than resolved: it is one image per frame slot, and a
        /// descriptor write is not frame-scoped, so there is no single view to return.
        /// `writeOffscreenTarget` is what puts every slot's image into a bindless run instead.
        fn resolveTextureSourceView(self: *Self, source: Gpu.ShaderData.TextureSource) !vk.ImageView {
            return switch (source) {
                .texture => |texture_handle| blk: {
                    const texture = self.textures.getPtr(texture_handle) orelse return error.TextureNotFound;
                    break :blk texture.image.view;
                },
                .offscreen => error.OffscreenTargetNeedsBindlessBinding,
            };
        }

        fn resolveShaderDataValue(self: *Self, value: Gpu.ShaderData.Value) !ShaderData.ResolvedValue {
            return switch (value) {
                .uniform_buffer => |range| blk: {
                    // A *dynamic* buffer is one allocation per frame slot, so a descriptor naming one
                    // would have to name a slot — which descriptor writes no longer do. `getBuffer`
                    // with a null frame rejects it, and that is deliberate: supporting it means a
                    // bindless *buffer* table, the same shape `writeOffscreenTarget` is for images.
                    const buffer = (try self.getBuffer(range.buffer, null)) orelse return error.BufferNotFound;
                    break :blk .{ .uniform_buffer = .{
                        .buffer = buffer.handle,
                        .offset = range.offset,
                        .size = range.size,
                    } };
                },
                .storage_buffer => |range| blk: {
                    // Same rule as the uniform buffer above.
                    const buffer = (try self.getBuffer(range.buffer, null)) orelse return error.BufferNotFound;
                    break :blk .{ .storage_buffer = .{
                        .buffer = buffer.handle,
                        .offset = range.offset,
                        .size = range.size,
                    } };
                },
                .texture => |source| blk: {
                    break :blk .{ .texture = .{
                        .image_view = try self.resolveTextureSourceView(source),
                    } };
                },
                .sampler => |sampler_handle| blk: {
                    const sampler = self.samplers.getPtr(sampler_handle) orelse return error.SamplerNotFound;
                    break :blk .{ .sampler = sampler.handle };
                },
                .texture_sampler => |pair| blk: {
                    const sampler = self.samplers.getPtr(pair.sampler) orelse return error.SamplerNotFound;
                    break :blk .{ .texture_sampler = .{
                        .image_view = try self.resolveTextureSourceView(pair.texture),
                        .sampler = sampler.handle,
                    } };
                },
            };
        }

        pub fn freeShaderDataSet(self: *Self, set_handle: Gpu.ShaderData.SetHandle) void {
            const set = self.shader_data_sets.get(set_handle) orelse {
                log.err("Trying to destroy non-existent shader data set: {f}", .{set_handle});
                return;
            };
            _ = self.shader_data_sets.swapRemove(set_handle);

            const pool = self.shader_data_set_pools.getPtr(set.pool_handle) orelse {
                log.err("Trying to free shader data set {f} from missing pool: {f}", .{ set_handle, set.pool_handle });
                return;
            };

            self.releaseOffscreenRunsForSet(set_handle);
            pool.free(&self.core_handles, set.handle, set.cost);
        }

        pub fn createOffscreenTarget(self: *Self, target_handle: Gpu.OffscreenTarget.Handle, desc: Gpu.OffscreenTarget.Desc) !void {
            if (self.offscreen_targets.contains(target_handle)) return error.OffscreenTargetAlreadyExists;

            const target = try Target.OffscreenTarget(frames).create(&self.core_handles, desc);
            errdefer target.destroy(&self.core_handles);

            try self.offscreen_targets.put(self.allocator, target_handle, target);
        }

        pub fn destroyOffscreenTarget(self: *Self, target_handle: Gpu.OffscreenTarget.Handle) void {
            const target = if (self.offscreen_targets.fetchRemove(target_handle)) |kv| kv.value else {
                log.err("Trying to destroy non-existent offscreen target: {f}", .{target_handle});
                return;
            };

            // Its images may still be in flight, and there is no deferred-destruction queue. Same blunt
            // instrument `destroySurface` uses for swapchain images, and for the same reason: this happens
            // on resize and teardown, not per frame.
            self.core_handles.device.deviceWaitIdle() catch |err| {
                log.err("failed to wait for device idle before destroying offscreen target: {}", .{err});
            };

            self.releaseOffscreenRunsForTarget(target_handle);
            target.destroy(&self.core_handles);
        }

        /// Give back every table run this target held, so a resize does not leak one per recreation.
        ///
        /// The descriptors are left pointing at the destroyed views. That is safe only because the
        /// binding is partially-bound and nothing samples an element it was not handed an index for —
        /// and the run is overwritten before it is handed out again.
        /// Hand back every run `target` holds, in every set, for reuse.
        ///
        /// `SceneTarget.resize` destroys and recreates its target, so without this each resize leaks a
        /// run and a handful of them exhaust the binding. The appends cannot fail: capacity for each
        /// was reserved when the placement was made. The descriptors are left pointing at destroyed
        /// views, which is safe only because the binding is partially-bound, nothing samples an
        /// element it was not handed an index for, and a run is overwritten before it is handed out
        /// again.
        fn releaseOffscreenRunsForTarget(self: *Self, target_handle: Gpu.OffscreenTarget.Handle) void {
            var index = self.offscreen_placements.count();
            while (index > 0) {
                index -= 1;
                const key = self.offscreen_placements.keys()[index];
                if (!key.target.eql(target_handle)) continue;

                const placement = self.offscreen_placements.values()[index];
                self.offscreen_placements.swapRemoveAt(index);
                self.offscreen_free_runs.appendAssumeCapacity(.{
                    .key = .{ .set = key.set, .binding = placement.binding },
                    .base = placement.base,
                });
            }
        }

        /// Forget everything recorded against `set`, without recycling: the set is gone, so its table
        /// space goes with it.
        ///
        /// Nothing did this before, so entries keyed by a freed set handle survived for the rest of the
        /// process — and `FullscreenPass.deinit` destroys its pool with a live placement every run.
        fn releaseOffscreenRunsForSet(self: *Self, set_handle: Gpu.ShaderData.SetHandle) void {
            var index = self.offscreen_placements.count();
            while (index > 0) {
                index -= 1;
                if (self.offscreen_placements.keys()[index].set.eql(set_handle)) {
                    self.offscreen_placements.swapRemoveAt(index);
                }
            }

            var slot_index = self.offscreen_next_slot.count();
            while (slot_index > 0) {
                slot_index -= 1;
                if (self.offscreen_next_slot.keys()[slot_index].set.eql(set_handle)) {
                    self.offscreen_next_slot.swapRemoveAt(slot_index);
                }
            }

            var free_index: usize = 0;
            while (free_index < self.offscreen_free_runs.items.len) {
                if (self.offscreen_free_runs.items[free_index].key.set.eql(set_handle)) {
                    _ = self.offscreen_free_runs.swapRemove(free_index);
                } else {
                    free_index += 1;
                }
            }
        }

        pub fn getOffscreenTarget(self: *Self, target_handle: Gpu.OffscreenTarget.Handle) ?*Target.OffscreenTarget(frames) {
            return self.offscreen_targets.getPtr(target_handle);
        }

        /// Drop every set the pool owned, and the table runs recorded against them.
        ///
        /// Those runs used to survive here: `FullscreenPass.deinit` destroys its pool with a live
        /// placement every run, and the entries stayed keyed by a freed set handle for the rest of the
        /// process.
        fn removeShaderDataSetsForPool(self: *Self, pool_handle: Gpu.ShaderData.SetPoolHandle) void {
            var index = self.shader_data_sets.count();
            while (index > 0) {
                index -= 1;
                if (!self.shader_data_sets.values()[index].pool_handle.eql(pool_handle)) continue;

                self.releaseOffscreenRunsForSet(self.shader_data_sets.keys()[index]);
                self.shader_data_sets.swapRemoveAt(index);
            }
        }

        pub fn createPipelineLayout(self: *Self, layout_handle: Gpu.PipelineLayout.Handle, desc: Gpu.PipelineLayout.Desc) !void {
            if (self.pipeline_layouts.contains(layout_handle)) return error.PipelineLayoutAlreadyExists;

            const shader_data_layouts = try self.allocator.alloc(vk.DescriptorSetLayout, desc.shader_data_layouts.len);
            defer self.allocator.free(shader_data_layouts);
            for (desc.shader_data_layouts, shader_data_layouts) |shader_data_layout_handle, *out_layout| {
                const layout = self.getShaderDataLayout(shader_data_layout_handle) orelse return error.ShaderDataLayoutNotFound;
                out_layout.* = layout.handle;
            }

            const pipeline_layout = try PipelineLayout.create(self.allocator, self.core_handles.device, .{
                .shader_data_layouts = shader_data_layouts,
                .shader_constants = desc.shader_constants,
            }, self.core_handles.vk_allocator);
            errdefer pipeline_layout.destroy(self.allocator, self.core_handles.device, self.core_handles.vk_allocator);

            try self.pipeline_layouts.put(self.allocator, layout_handle, pipeline_layout);
        }

        pub fn getPipelineLayout(self: *const Self, layout_handle: Gpu.PipelineLayout.Handle) ?*const PipelineLayout {
            return self.pipeline_layouts.getPtr(layout_handle);
        }

        pub fn destroyPipelineLayout(self: *Self, layout_handle: Gpu.PipelineLayout.Handle) void {
            if (self.pipelineLayoutInUse(layout_handle)) {
                log.err("cannot destroy pipeline layout {f} while pipelines still reference it; destroy them first", .{layout_handle});
                return;
            }

            const layout = if (self.pipeline_layouts.fetchRemove(layout_handle)) |kv| kv.value else {
                log.err("Trying to destroy non-existent pipeline layout: {f}", .{layout_handle});
                return;
            };

            layout.destroy(self.allocator, self.core_handles.device, self.core_handles.vk_allocator);
        }

        fn createBuffer(self: *Self, buffer_handle: BufferHandle, create_info: *const Buffer.CreateInfo, kind: Buffer.Slots(frames).Kind) !void {
            if (self.buffers.contains(buffer_handle)) return error.BufferAlreadyExists;

            // Host-visible buffers come back from VMA already mapped, so there is nothing to map here.
            const slots = try Buffer.Slots(frames).create(&self.core_handles, create_info, kind);
            errdefer slots.destroy(&self.core_handles);

            try self.buffers.put(self.allocator, buffer_handle, slots);
        }

        pub fn createSurface(self: *Self, surface_handle: Gpu.Surface.Handle, surface: vk.SurfaceKHR, size: math.Size2Du) !void {
            if (self.swapchains.contains(surface_handle)) {
                self.core_handles.instance.destroySurfaceKHR(surface, null);
                return error.SurfaceAlreadyExists;
            }

            const swapchain = try Swapchain(frames).init(&self.core_handles, surface, size);
            errdefer swapchain.deinit(&self.core_handles);

            try self.swapchains.put(self.allocator, surface_handle, swapchain);
        }

        pub fn destroySurface(self: *Self, surface_handle: Gpu.Surface.Handle) void {
            self.core_handles.device.deviceWaitIdle() catch |err| {
                log.err("failed to wait for device idle before destroying surface {f}: {}", .{ surface_handle, err });
            };

            var swapchain = if (self.swapchains.fetchRemove(surface_handle)) |kv| kv.value else {
                log.err("Trying to destroy non-existent surface: {f}", .{surface_handle});
                return;
            };

            swapchain.deinit(&self.core_handles);
        }

        pub fn surfaceSize(self: *Self, surface_handle: Gpu.Surface.Handle) !math.Size2Du {
            const swapchain = self.getSwapchain(surface_handle) orelse return error.MissingSurface;
            return swapchain.size;
        }

        pub fn surfaceFormat(self: *Self, surface_handle: Gpu.Surface.Handle) !Gpu.Format.Color {
            const swapchain = self.getSwapchain(surface_handle) orelse return error.MissingSurface;
            return try format.fromVulkanColor(swapchain.format);
        }

        pub fn resizeSurface(self: *Self, surface_handle: Gpu.Surface.Handle, size: math.Size2Du) !void {
            const swapchain = self.getSwapchain(surface_handle) orelse return error.MissingSurface;
            swapchain.resize(size);
        }

        pub fn acquireSurfaceImage(self: *Self, surface_handle: Gpu.Surface.Handle) !?*Image {
            const swapchain = self.getSwapchain(surface_handle) orelse return error.MissingSurface;
            return try swapchain.getAttachment(&self.core_handles);
        }

        /// Gather presentation sync for every swapchain with an acquired image. Paired with
        /// `setSwapchainSubmissionTicket`, which hands the resulting ticket back once the submit succeeded.
        pub fn collectSwapchainSync(
            self: *Self,
            allocator: std.mem.Allocator,
            waits: *std.ArrayList(Queue.BinaryWait),
            signals: *std.ArrayList(vk.Semaphore),
        ) !void {
            var swapchain_it = self.swapchains.iterator();
            while (swapchain_it.next()) |kv| {
                if (kv.value_ptr.hasAcquiredImage()) {
                    try kv.value_ptr.collectSync(allocator, waits, signals);
                }
            }
        }

        pub fn setSwapchainSubmissionTicket(self: *Self, ticket: Queue.SubmissionTicket) void {
            var swapchain_it = self.swapchains.iterator();
            while (swapchain_it.next()) |kv| {
                kv.value_ptr.setSubmissionTicket(ticket);
            }
        }

        pub fn presentSurfaces(self: *Self) !void {
            const present_queue = self.core_handles.present_queue orelse return error.MissingPresentQueue;
            var dirty_surfaces: std.ArrayList(Gpu.Surface.Handle) = .empty;
            defer dirty_surfaces.deinit(self.allocator);

            var first_error: ?anyerror = null;
            var present_it = self.swapchains.iterator();
            while (present_it.next()) |kv| {
                kv.value_ptr.present(present_queue) catch |err| {
                    log.err("failed to present surface {f}: {}", .{ kv.key_ptr.*, err });
                    if (first_error == null) first_error = err;
                };
                if (kv.value_ptr.dirty) {
                    try dirty_surfaces.append(self.allocator, kv.key_ptr.*);
                }
            }

            if (dirty_surfaces.items.len > 0) {
                try self.core_handles.device.queueWaitIdle(present_queue.handle.handle);

                for (dirty_surfaces.items) |surface_handle| {
                    const swapchain = self.getSwapchain(surface_handle) orelse continue;
                    try swapchain.reinit(&self.core_handles);
                }
            }

            if (first_error) |err| return err;
        }

        fn getSwapchain(self: *Self, surface_handle: Gpu.Surface.Handle) ?*Swapchain(frames) {
            return self.swapchains.getPtr(surface_handle);
        }

        pub fn createGraphicsPipeline(self: *Self, pipeline_handle: Gpu.Pipeline.Handle, desc: Gpu.Pipeline.GraphicsDesc) !void {
            if (self.pipelines.contains(pipeline_handle)) return error.PipelineAlreadyExists;

            const layout = self.getPipelineLayout(desc.layout) orelse return error.PipelineLayoutNotFound;
            const pipeline_desc = Pipeline.GraphicsDesc.fromGraphicsDesc(desc);
            const pipeline = try Pipeline.createGraphics(self.allocator, self.core_handles.device, pipeline_desc, layout.handle, self.core_handles.vk_allocator);
            errdefer pipeline.destroy(self.core_handles.device, self.core_handles.vk_allocator);

            try self.pipelines.put(self.allocator, pipeline_handle, pipeline);
        }

        pub fn getPipeline(self: *const Self, pipeline_handle: Gpu.Pipeline.Handle) ?*const Pipeline {
            return self.pipelines.getPtr(pipeline_handle);
        }

        pub fn destroyPipeline(self: *Self, pipeline_handle: Gpu.Pipeline.Handle) void {
            const pipeline = if (self.pipelines.fetchRemove(pipeline_handle)) |kv| kv.value else {
                log.err("Trying to destroy non-existent pipeline", .{});
                return;
            };

            // **This waits, and it once did not.** The reasoning was that nothing reads through a
            // pipeline after the command buffer that bound it is recorded — true of a *layout*, false of
            // the pipeline itself: Vulkan requires every submitted command that refers to it to have
            // completed (`VUID-vkDestroyPipeline-pipeline-00765`), and on MoltenVK destroying one under a
            // pending frame loses the device ("Invalid Resource"). The golden test hit it the first time
            // a render system was torn down straight after a submit with nothing stalling in between.
            // The same blunt instrument as `destroyTexture`, for the same reason: there is no deferred
            // destruction queue yet.
            self.core_handles.device.deviceWaitIdle() catch |err| {
                log.err("failed to wait for device idle before destroying pipeline: {}", .{err});
            };
            pipeline.destroy(self.core_handles.device, self.core_handles.vk_allocator);
        }

        fn pipelineLayoutInUse(self: *const Self, layout_handle: Gpu.PipelineLayout.Handle) bool {
            var it = self.pipelines.iterator();
            while (it.next()) |kv| {
                if (kv.value_ptr.layout.eql(layout_handle)) return true;
            }
            return false;
        }

        const ActiveWrite = union(enum) {
            mapped_buffer: Gpu.Buffer.Handle,
            staged_buffer: struct {
                buffer_handle: Gpu.Buffer.Handle,
                offset: u64,
                allocation: TransferContext.StagingAllocation,
            },
            staged_texture: struct {
                texture_handle: Gpu.Texture.Handle,
                allocation: TransferContext.StagingAllocation,
                size: Gpu.Texture.UploadDesc,
                row_pitch: usize,
                texel_size: usize,
            },
        };

        const ActiveWriteStore = struct {
            slots: std.ArrayList(Slot) = .empty,
            first_free: ?u32 = null,
            occupied_count: usize = 0,

            const Handle = Gpu.Write.Handle;

            const SlotState = union(enum) {
                occupied,
                free: ?u32,
            };

            const Slot = struct {
                generation: u32,
                state: SlotState,
                value: ActiveWrite,
            };

            pub fn deinit(self: *ActiveWriteStore, allocator: std.mem.Allocator) void {
                self.slots.deinit(allocator);
                self.* = undefined;
            }

            pub fn count(self: *const ActiveWriteStore) usize {
                return self.occupied_count;
            }

            pub fn add(self: *ActiveWriteStore, allocator: std.mem.Allocator, value: ActiveWrite) !Handle {
                if (self.first_free) |free_index| {
                    const index: usize = free_index;
                    self.first_free = switch (self.slots.items[index].state) {
                        .free => |next| next,
                        .occupied => unreachable,
                    };
                    self.slots.items[index].state = .occupied;
                    self.slots.items[index].value = value;
                    self.occupied_count += 1;
                    return .{
                        .index = free_index,
                        .generation = self.slots.items[index].generation,
                    };
                }

                const index: u32 = @intCast(self.slots.items.len);
                try self.slots.append(allocator, .{
                    .generation = 0,
                    .state = .occupied,
                    .value = value,
                });
                self.occupied_count += 1;
                return .{ .index = index, .generation = 0 };
            }

            pub fn get(self: *const ActiveWriteStore, handle: Handle) !ActiveWrite {
                const index = try self.validate(handle);
                return self.slots.items[index].value;
            }

            pub fn take(self: *ActiveWriteStore, handle: Handle) !ActiveWrite {
                const index = try self.validate(handle);
                const value = self.slots.items[index].value;
                self.slots.items[index].generation +%= 1;
                self.slots.items[index].state = .{ .free = self.first_free };
                self.first_free = handle.index;
                self.occupied_count -= 1;
                return value;
            }

            pub fn hasBuffer(self: *const ActiveWriteStore, buffer_handle: Gpu.Buffer.Handle) bool {
                for (self.slots.items) |slot| {
                    if (std.meta.activeTag(slot.state) != .occupied) continue;
                    switch (slot.value) {
                        .mapped_buffer => |mapped| if (mapped.eql(buffer_handle)) return true,
                        .staged_buffer => |write| if (write.buffer_handle.eql(buffer_handle)) return true,
                        .staged_texture => {},
                    }
                }
                return false;
            }

            pub fn hasTexture(self: *const ActiveWriteStore, texture_handle: Gpu.Texture.Handle) bool {
                for (self.slots.items) |slot| {
                    if (std.meta.activeTag(slot.state) != .occupied) continue;
                    switch (slot.value) {
                        .mapped_buffer, .staged_buffer => {},
                        .staged_texture => |write| if (write.texture_handle.eql(texture_handle)) return true,
                    }
                }
                return false;
            }

            fn validate(self: *const ActiveWriteStore, handle: Handle) !usize {
                if (handle.index >= self.slots.items.len) return error.InvalidWriteHandle;

                const index: usize = handle.index;
                const slot = &self.slots.items[index];
                if (slot.generation != handle.generation) return error.StaleWriteHandle;
                if (std.meta.activeTag(slot.state) != .occupied) return error.InvalidWriteHandle;

                return index;
            }
        };
    };
}
