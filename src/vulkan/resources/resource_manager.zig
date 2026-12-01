const std = @import("std");
const vk = @import("vulkan");
const math = @import("math");

const core = @import("core");
const Gpu = core.Gpu;
const device = @import("../device/device.zig");
const Buffer = @import("Buffer.zig");
const Image = @import("Image.zig");
const PipelineLayout = @import("PipelineLayout.zig");
const Pipeline = @import("Pipeline.zig");
const Texture = @import("Texture.zig");
const Sampler = @import("Sampler.zig");
const ShaderData = @import("shader_data.zig");
const Target = @import("offscreen_target.zig");
const GlobalTables = @import("GlobalTables.zig");
const Queue = @import("../device/Queue.zig");
const TransferContext = @import("../transfer/TransferContext.zig");
const swapchain_file = @import("swapchain.zig");
const Swapchain = swapchain_file.Swapchain;
const vma = @import("vma");
const format = @import("format.zig");
const destruction_queue = @import("destruction_queue.zig");
const utils = @import("utils");

const assert = utils.assert;
const log = std.log.scoped(.vulkan);
/// Owns the lifetime of every GPU resource behind an engine handle.
///
/// Generic over `frames` (`VulkanConfig.max_frames_in_flight`) only because three of its maps hold
/// per-frame types: buffers, swapchains and offscreen targets each carry one entry per frame slot.
/// Nothing else here depends on the pacing depth.
/// What acquiring a surface's image fails with: the swapchain's acquire, and a surface not made.
pub const AcquireSurfaceImageError = swapchain_file.AcquireError || error{MissingSurface};
/// What creating a buffer fails with: allocating it, and out of memory.
pub const CreateBufferError = std.mem.Allocator.Error || vma.Error;
/// What a frame-scoped write's handle refuses: one never issued, one spent, or one of another kind.
pub const WriteHandleError = error{ InvalidHandle, StaleHandle, InvalidWriteKind };
/// The submissions a destroyed resource waits for, and what the queues have reached.
pub const Retire = destruction_queue.Retire;
pub const Completed = destruction_queue.Completed;
/// What a creation that found no room may wait for the destroyed resources holding.
pub const Holding = enum { texture_elements, sampler_elements, shader_data_sets };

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

        const BufferHandle = Gpu.Buffer.Handle;

        allocator: std.mem.Allocator,
        core_handles: device.Handles,

        buffers: BufferMap = .empty,
        textures: TextureMap = .empty,
        samplers: SamplerMap = .empty,
        shader_data_layouts: ShaderDataLayoutMap = .empty,
        shader_data_set_pools: ShaderDataSetPoolMap = .empty,
        shader_data_sets: ShaderDataSetMap = .empty,
        swapchains: SwapchainMap = .empty,
        /// The writes begun and not yet ended or cancelled, behind the handles a `WriteDesc` carries.
        active_writes: ActiveWriteStore,
        pipeline_layouts: PipelineLayoutMap = .empty,
        pipelines: PipelineMap = .empty,
        offscreen_targets: OffscreenTargetMap = .empty,
        /// Every texture, sampler and sampled offscreen target has an element here — see
        /// `GlobalTables`.
        global_tables: GlobalTables,
        /// What was destroyed while a submission may still name it, released once none can.
        retired: destruction_queue.DestructionQueue(Retired) = .{},

        pub fn init(allocator: std.mem.Allocator, core_handles: device.Handles, capacity: GlobalTables.Capacity) GlobalTables.InitError!Self {
            return .{
                .allocator = allocator,
                .core_handles = core_handles,
                .active_writes = .init(allocator),
                .global_tables = try .init(&core_handles, capacity),
            };
        }

        /// Destroys what is still queued as well: the device is idle by now, so nothing can name it.
        pub fn deinit(self: *Self) void {
            assert(self.active_writes.count() == 0, "Cannot deinit Vulkan resources with active GPU writes", .{});

            for (self.retired.entries.items) |entry| self.destroyRetired(entry.resource);
            self.retired.deinit(self.allocator);

            var offscreen_target_it = self.offscreen_targets.iterator();
            while (offscreen_target_it.next()) |kv| {
                kv.value_ptr.destroy(&self.core_handles);
            }
            self.offscreen_targets.deinit(self.allocator);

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
            self.active_writes.deinit();
            self.global_tables.deinit(self.allocator, &self.core_handles);
        }

        /// One allocation, written through the transfer queue and shared by every frame. Nothing rewrites
        /// it per frame, so there is nothing to double-buffer.
        pub fn createStaticBuffer(self: *Self, buffer_handle: BufferHandle, binding: Gpu.Buffer.Binding, size: usize) CreateBufferError!void {
            return try self.createBuffer(buffer_handle, &.{
                .size = @intCast(size),
                .usage_set = .{ .binding = binding, .transfer_dst = true },
                .memory_kind = .device_local,
                .initial_usage = .transfer_dst,
            }, .static);
        }

        /// One allocation **per frame slot**. "Dynamic" means the CPU rewrites it every frame, so a single
        /// allocation would be overwritten while earlier frames still read it — see `Buffer.Slots`.
        pub fn createDynamicBuffer(self: *Self, buffer_handle: BufferHandle, binding: Gpu.Buffer.Binding, size: usize) CreateBufferError!void {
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
        pub fn createReadbackBuffer(self: *Self, buffer_handle: BufferHandle, size: usize) CreateBufferError!void {
            try self.createBuffer(buffer_handle, &.{
                .size = @intCast(size),
                .usage_set = .{ .transfer_dst = true },
                .memory_kind = .host_readback,
                .initial_usage = .transfer_dst,
            }, .static);
        }

        /// The bytes a readback buffer holds, valid until the next copy into it.
        ///
        /// **Waits for device idle**: there is no per-copy ticket to wait on instead, and a readback is
        /// not a per-frame operation.
        /// So a copy recorded in a frame that has been submitted is always visible here; one recorded
        /// in the frame still being recorded is not, and nothing can detect that.
        pub fn readbackBytes(self: *Self, buffer_handle: BufferHandle) (vma.Error || error{ DynamicBufferNeedsFrameScopedWrite, BufferNotFound, BufferNotReadable })![]const u8 {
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
        ) error{ DynamicBufferNeedsFrameScopedWrite, BufferNotFound, BufferNotReadable, OffscreenTargetNotFound, OffscreenTargetNotReadable, ReadbackBufferTooSmall, OffscreenTargetNeverRendered }!void {
            const target = self.getOffscreenTarget(target_handle) orelse return error.OffscreenTargetNotFound;
            if (!target.readable) return error.OffscreenTargetNotReadable;
            // `readable` targets are rejected at creation unless their format has a size.
            const needed = Gpu.OffscreenTarget.computeReadbackSize(target.size, target.format).?;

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
            if (buffer.wasLastCopiedInto()) {
                buffer.barrierBetweenTransfers(cmd_buffer);
            } else {
                buffer.transition(cmd_buffer, .transfer_dst);
            }

            const region = vk.BufferImageCopy{
                .buffer_offset = 0,
                // Zero means tightly packed, which is what `computeReadbackSize` promises.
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

        pub fn destroyBuffer(self: *Self, buffer_handle: BufferHandle, retire: Retire) void {
            // A caller can break this, so it is a logged refusal rather than an assert — in ReleaseFast
            // an assert is nothing, and destroying here would leave the open write's bytes dangling.
            if (self.hasOpenBufferWrite(buffer_handle)) {
                log.err("cannot destroy buffer {f} while it has an open write; end or cancel the write first", .{buffer_handle});
                return;
            }

            const buffer = if (self.buffers.fetchRemove(buffer_handle)) |kv|
                kv.value
            else {
                log.err("Trying to remove non-existent buffer: {f}", .{buffer_handle});
                return;
            };

            // Up to `frames` submissions may still read it.
            self.retired.push(.{ .buffer = buffer }, retire);
        }

        /// The buffer backing `buffer_handle` for a given frame. A static buffer has one slot and ignores
        /// the index; a dynamic one requires it.
        pub fn getBuffer(self: *const Self, buffer_handle: BufferHandle, frame_index: ?usize) error{DynamicBufferNeedsFrameScopedWrite}!?*Buffer {
            const slots = self.buffers.getPtr(buffer_handle) orelse return null;
            return try slots.forFrame(frame_index);
        }

        /// The address of `buffer_handle`'s allocation for a frame. `null` means "not inside a frame",
        /// which a dynamic buffer rejects for the reason `getBuffer` does.
        pub fn gpuAddress(self: *const Self, buffer_handle: BufferHandle, frame_index: ?usize) error{ DynamicBufferNeedsFrameScopedWrite, BufferNotFound, BufferNotAddressable }!u64 {
            const buffer = (try self.getBuffer(buffer_handle, frame_index)) orelse return error.BufferNotFound;
            return buffer.device_address orelse error.BufferNotAddressable;
        }

        /// `frame_index` names the slot to write. Null means "not inside a frame", which is legal only for
        /// a buffer with a single slot — a per-frame buffer rejects it rather than defaulting to slot 0.
        pub fn beginBufferWrite(self: *Self, transfer_ctx: *TransferContext, buffer_handle: BufferHandle, offset: u64, size: usize, frame_index: ?usize) (TransferContext.BeginBufferWriteError || error{ DynamicBufferNeedsFrameScopedWrite, BufferNotFound })!Gpu.Buffer.WriteDesc {
            if (size == 0) return error.EmptyUpload;

            const buffer = (try self.getBuffer(buffer_handle, frame_index)) orelse return error.BufferNotFound;
            const offset_usize: usize = @intCast(offset);
            if (offset_usize > buffer.size or size > buffer.size - offset_usize) return error.UploadOutOfBounds;

            if (buffer.mapped_data) |mapped_memory| {
                const handle = try self.active_writes.create(.{ .mapped_buffer = buffer_handle });
                return .{
                    .handle = handle,
                    .bytes = mapped_memory[offset_usize..][0..size],
                };
            }

            const allocation = try transfer_ctx.beginBufferWrite(buffer, offset, size);
            const handle = self.active_writes.create(.{ .staged_buffer = .{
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

        pub fn endBufferWrite(self: *Self, transfer_ctx: *TransferContext, write: Gpu.Buffer.WriteDesc) (TransferContext.EndWriteError || WriteHandleError || error{ DynamicBufferNeedsFrameScopedWrite, BufferNotFound })!void {
            const active_write = (try self.active_writes.validate(write.handle)).*;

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
        pub fn beginFrameBufferWrite(self: *Self, buffer_handle: BufferHandle, offset: u64, size: usize, frame_index: usize) (std.mem.Allocator.Error || error{ EmptyUpload, UploadOutOfBounds, DynamicBufferNeedsFrameScopedWrite, BufferNotFound, BufferNotHostVisible })!Gpu.Buffer.WriteDesc {
            if (size == 0) return error.EmptyUpload;

            const buffer = (try self.getBuffer(buffer_handle, frame_index)) orelse return error.BufferNotFound;
            const offset_usize: usize = @intCast(offset);
            if (offset_usize > buffer.size or size > buffer.size - offset_usize) return error.UploadOutOfBounds;

            const mapped_memory = buffer.mapped_data orelse return error.BufferNotHostVisible;

            const handle = try self.active_writes.create(.{ .mapped_buffer = buffer_handle });

            return .{
                .handle = handle,
                .bytes = mapped_memory[offset_usize..][0..size],
            };
        }

        pub fn endFrameBufferWrite(self: *Self, write: Gpu.Buffer.WriteDesc) WriteHandleError!void {
            switch ((try self.active_writes.validate(write.handle)).*) {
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

        pub fn createTexture(self: *Self, texture_handle: Gpu.Texture.Handle, desc: Gpu.Texture.Desc) (std.mem.Allocator.Error || Texture.CreateError || error{TextureTableFull})!void {
            assert(!self.textures.contains(texture_handle), "a new texture handle is already in use", .{});

            var texture = try Texture.create(&self.core_handles, desc);
            errdefer texture.destroy(&self.core_handles);

            // Reserve, write, commit: the map slot and the table element are bought first, so nothing
            // after the descriptor write can fail and leave an element written with no owner.
            try self.reserveRetirement();
            try self.textures.ensureUnusedCapacity(self.allocator, 1);
            texture.table_index = self.global_tables.textures.take(1) catch return error.TextureTableFull;
            self.global_tables.writeTextures(&self.core_handles, texture.table_index, &.{texture.image.view});
            self.textures.putAssumeCapacity(texture_handle, texture);
        }

        /// The texture's element in the global table, stable from creation to destruction.
        pub fn textureIndex(self: *const Self, texture_handle: Gpu.Texture.Handle) error{TextureNotFound}!u32 {
            const texture = self.textures.getPtr(texture_handle) orelse return error.TextureNotFound;
            return texture.table_index;
        }

        pub fn getTexture(self: *const Self, texture_handle: Gpu.Texture.Handle) ?*Texture {
            return self.textures.getPtr(texture_handle);
        }

        pub fn destroyTexture(self: *Self, texture_handle: Gpu.Texture.Handle, retire: Retire) void {
            if (self.hasOpenTextureWrite(texture_handle)) {
                log.err("cannot destroy texture {f} while it has an open write; end or cancel the write first", .{texture_handle});
                return;
            }

            const texture = if (self.textures.fetchRemove(texture_handle)) |kv| kv.value else {
                log.err("Trying to destroy non-existent texture: {f}", .{texture_handle});
                return;
            };

            // An in-flight frame may sample it, or a submitted copy still write it (`src/vulkan/CLAUDE.md`).
            self.retired.push(.{ .texture = texture }, retire);
        }

        pub fn beginTextureWrite(self: *Self, transfer_ctx: *TransferContext, texture_handle: Gpu.Texture.Handle, desc: Gpu.Texture.UploadDesc) (TransferContext.BeginTextureWriteError || error{ TextureNotFound, TextureAlreadyWritten })!Gpu.Texture.WriteDesc {
            const texture = self.getTexture(texture_handle) orelse return error.TextureNotFound;
            // Written once: a later copy on the transfer queue could not be ordered against the frames
            // sampling the texture by then.
            if (texture.image.last_usage != .undefined or self.hasOpenTextureWrite(texture_handle)) return error.TextureAlreadyWritten;
            const transfer_write = try transfer_ctx.beginTextureWrite(texture, desc);
            const handle = self.active_writes.create(.{ .staged_texture = .{
                .texture_handle = texture_handle,
                .write = transfer_write,
            } }) catch |err| {
                transfer_ctx.cancelWrite(transfer_write.allocation);
                return err;
            };

            var written: Gpu.Texture.WriteDesc = .{ .handle = handle, .levels = .{} };
            for (transfer_write.levels.constSlice()) |level| {
                // As many as the transfer write holds, of the same capacity.
                written.levels.append(.{
                    .bytes = transfer_write.allocation.bytes[level.offset..][0 .. level.row_pitch * level.size.height],
                    .bytes_per_row = level.row_pitch,
                    .size = level.size,
                }) catch unreachable;
            }
            return written;
        }

        pub fn endTextureWrite(self: *Self, transfer_ctx: *TransferContext, write: Gpu.Texture.WriteDesc) (TransferContext.EndWriteError || WriteHandleError || error{TextureNotFound})!void {
            const active_write = (try self.active_writes.validate(write.handle)).*;

            switch (active_write) {
                .mapped_buffer, .staged_buffer => return error.InvalidWriteKind,
                .staged_texture => |staged| {
                    const texture = self.getTexture(staged.texture_handle) orelse return error.TextureNotFound;
                    try transfer_ctx.endTextureWrite(texture, staged.write);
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
                .staged_texture => |staged| transfer_ctx.cancelWrite(staged.write.allocation),
            }
        }

        pub fn createSampler(self: *Self, sampler_handle: Gpu.Sampler.Handle, desc: Gpu.Sampler.Desc) (std.mem.Allocator.Error || vk.DeviceWrapper.CreateSamplerError || error{SamplerTableFull})!void {
            assert(!self.samplers.contains(sampler_handle), "a new sampler handle is already in use", .{});

            var sampler = try Sampler.create(&self.core_handles, desc);
            errdefer sampler.destroy(&self.core_handles);

            try self.reserveRetirement();
            try self.samplers.ensureUnusedCapacity(self.allocator, 1);
            sampler.table_index = self.global_tables.samplers.take(1) catch return error.SamplerTableFull;
            self.global_tables.writeSampler(&self.core_handles, sampler.table_index, sampler.handle);
            self.samplers.putAssumeCapacity(sampler_handle, sampler);
        }

        /// The sampler's element in the global sampler table, stable from creation to destruction.
        pub fn samplerIndex(self: *const Self, sampler_handle: Gpu.Sampler.Handle) error{SamplerNotFound}!u32 {
            const sampler = self.samplers.getPtr(sampler_handle) orelse return error.SamplerNotFound;
            return sampler.table_index;
        }

        pub fn getSampler(self: *const Self, sampler_handle: Gpu.Sampler.Handle) ?*Sampler {
            return self.samplers.getPtr(sampler_handle);
        }

        pub fn destroySampler(self: *Self, sampler_handle: Gpu.Sampler.Handle, retire: Retire) void {
            const sampler = if (self.samplers.fetchRemove(sampler_handle)) |kv| kv.value else {
                log.err("Trying to destroy non-existent sampler: {f}", .{sampler_handle});
                return;
            };

            // In-flight frames read the table holding it (`VUID-vkDestroySampler-sampler-01082`).
            self.retired.push(.{ .sampler = sampler }, retire);
        }

        pub fn createShaderDataLayout(self: *Self, layout_handle: Gpu.ShaderData.LayoutHandle, desc: Gpu.ShaderData.LayoutDesc) (std.mem.Allocator.Error || vk.DeviceWrapper.CreateDescriptorSetLayoutError || error{ EmptyShaderDataVisibility, EmptyShaderDataBinding })!void {
            assert(!self.shader_data_layouts.contains(layout_handle), "a new shader data layout handle is already in use", .{});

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

        pub fn createShaderDataSetPool(self: *Self, pool_handle: Gpu.ShaderData.SetPoolHandle, desc: Gpu.ShaderData.SetPoolDesc) (std.mem.Allocator.Error || vk.DeviceWrapper.CreateDescriptorPoolError)!void {
            assert(!self.shader_data_set_pools.contains(pool_handle), "a new shader data set pool handle is already in use", .{});

            const pool = try ShaderData.SetPool.create(self.allocator, &self.core_handles, desc.capacity, desc.bindless);
            errdefer pool.destroy(&self.core_handles);

            try self.reserveRetirement();
            try self.shader_data_set_pools.put(self.allocator, pool_handle, pool);
        }

        pub fn destroyShaderDataSetPool(self: *Self, pool_handle: Gpu.ShaderData.SetPoolHandle, retire: Retire) void {
            const pool = if (self.shader_data_set_pools.fetchRemove(pool_handle)) |kv| kv.value else {
                log.err("Trying to destroy non-existent shader data set pool: {f}", .{pool_handle});
                return;
            };

            // Its sets may be bound by a submitted frame (`VUID-vkDestroyDescriptorPool-descriptorPool-00303`).
            self.removeShaderDataSetsForPool(pool_handle);
            self.retired.push(.{ .shader_data_set_pool = pool }, retire);
        }

        pub fn allocateShaderDataSet(self: *Self, set_handle: Gpu.ShaderData.SetHandle, pool_handle: Gpu.ShaderData.SetPoolHandle, layout_handle: Gpu.ShaderData.LayoutHandle) (std.mem.Allocator.Error || vk.DeviceWrapper.AllocateDescriptorSetsError || error{ ShaderDataSetPoolFull, ShaderDataLayoutNotFound, ShaderDataSetPoolNotFound })!void {
            assert(!self.shader_data_sets.contains(set_handle), "a new shader data set handle is already in use", .{});
            const layout = self.getShaderDataLayout(layout_handle) orelse return error.ShaderDataLayoutNotFound;
            const pool = self.shader_data_set_pools.getPtr(pool_handle) orelse return error.ShaderDataSetPoolNotFound;
            const cost = ShaderData.computeLayoutCost(layout);

            const descriptor_set = try pool.allocate(&self.core_handles, layout, cost);
            errdefer pool.free(&self.core_handles, descriptor_set, cost);

            try self.reserveRetirement();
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

        /// Frame-independent: a write names textures, samplers and static buffers, never an offscreen
        /// target or a dynamic buffer. Each of those is one resource per frame slot, which a single
        /// descriptor cannot stand for; a shader reaches a target through its global table run
        /// (`offscreenTextureIndex`) and a dynamic buffer through its address (`gpuAddress`). A
        /// dynamic buffer named here is `error.DynamicBufferNeedsFrameScopedWrite`.
        pub fn writeShaderData(
            self: *Self,
            set_handle: Gpu.ShaderData.SetHandle,
            writes: []const Gpu.ShaderData.Write,
        ) (std.mem.Allocator.Error || vk.DeviceWrapper.DeviceWaitIdleError || error{ ShaderDataBindingNotFound, ShaderDataBindingKindMismatch, ShaderDataArrayElementOutOfBounds, DynamicBufferNeedsFrameScopedWrite, BufferNotFound, TextureNotFound, SamplerNotFound, ShaderDataLayoutNotFound, ShaderDataSetNotFound })!void {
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

            // A binding that is not bindless must not change while a submitted frame may bind the set.
            for (writes) |write| {
                const binding = layout.binding(write.binding) orelse continue; // `writeSet` refuses it.
                if (binding.bindless) continue;
                try self.core_handles.device.deviceWaitIdle();
                break;
            }
            try ShaderData.writeSet(self.allocator, &self.core_handles, set, layout, resolved.items);
        }

        /// The global table element naming `target`'s image for the frame recording in slot
        /// `frame_index`: the run's base plus the slot.
        ///
        /// The run was placed when the target was created; the backend adds the frame slot here.
        /// Doing that addition below the interface rather than handing the caller a slot number is
        /// what keeps the app from ever learning how many frames are in flight.
        pub fn offscreenTextureIndex(self: *Self, target_handle: Gpu.OffscreenTarget.Handle, frame_index: usize) error{ OffscreenTargetNotFound, OffscreenTargetNotSampled }!u32 {
            const target = self.getOffscreenTarget(target_handle) orelse return error.OffscreenTargetNotFound;
            const base = target.table_base orelse return error.OffscreenTargetNotSampled;
            return base + @as(u32, @intCast(frame_index));
        }

        /// The one place a sampled-image binding becomes a view.
        ///
        /// An offscreen target cannot be named here: it is one image per frame slot, and a descriptor
        /// write is not frame-scoped. Shaders reach one through its global table run instead
        /// (`offscreenTextureIndex`).
        fn resolveTextureSourceView(self: *Self, texture_handle: Gpu.Texture.Handle) !vk.ImageView {
            const texture = self.textures.getPtr(texture_handle) orelse return error.TextureNotFound;
            return texture.image.view;
        }

        fn resolveShaderDataValue(self: *Self, value: Gpu.ShaderData.Value) !ShaderData.ResolvedValue {
            return switch (value) {
                .uniform_buffer => |range| blk: {
                    // A *dynamic* buffer is one allocation per frame slot, so a descriptor naming one
                    // would have to name a slot, which a descriptor write does not. `getBuffer` with a
                    // null frame rejects it on purpose: a shader reaches one through its address.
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

        pub fn freeShaderDataSet(self: *Self, set_handle: Gpu.ShaderData.SetHandle, retire: Retire) void {
            const set = self.shader_data_sets.get(set_handle) orelse {
                log.err("Trying to destroy non-existent shader data set: {f}", .{set_handle});
                return;
            };
            _ = self.shader_data_sets.swapRemove(set_handle);

            // A submitted frame may still bind it (`VUID-vkFreeDescriptorSets-pDescriptorSets-00309`).
            self.retired.push(.{ .shader_data_set = set }, retire);
        }

        pub fn createOffscreenTarget(self: *Self, target_handle: Gpu.OffscreenTarget.Handle, desc: Gpu.OffscreenTarget.Desc) (std.mem.Allocator.Error || @import("offscreen_target.zig").CreateError || error{TextureTableFull})!void {
            assert(!self.offscreen_targets.contains(target_handle), "a new offscreen target handle is already in use", .{});

            var target = try Target.OffscreenTarget(frames).create(&self.core_handles, desc);
            errdefer target.destroy(&self.core_handles);

            // A sampled target goes into the global table now, as one run of `frames` elements — one
            // per frame slot, which is what lets `offscreenTextureIndex` add the slot to a base. At
            // creation rather than on first use, so a shader can sample it the first frame and no
            // caller has anything to call.
            try self.reserveRetirement();
            try self.offscreen_targets.ensureUnusedCapacity(self.allocator, 1);
            if (target.sampled) {
                const base = self.global_tables.textures.take(frames) catch return error.TextureTableFull;
                var views: [frames]vk.ImageView = undefined;
                for (&views, 0..) |*view, slot| view.* = target.imageForFrame(slot).view;
                self.global_tables.writeTextures(&self.core_handles, base, &views);
                target.table_base = base;
            }
            self.offscreen_targets.putAssumeCapacity(target_handle, target);
        }

        pub fn destroyOffscreenTarget(self: *Self, target_handle: Gpu.OffscreenTarget.Handle, retire: Retire) void {
            const target = if (self.offscreen_targets.fetchRemove(target_handle)) |kv| kv.value else {
                log.err("Trying to destroy non-existent offscreen target: {f}", .{target_handle});
                return;
            };

            // Its images may still be in flight.
            self.retired.push(.{ .offscreen_target = target }, retire);
        }

        pub fn getOffscreenTarget(self: *Self, target_handle: Gpu.OffscreenTarget.Handle) ?*Target.OffscreenTarget(frames) {
            return self.offscreen_targets.getPtr(target_handle);
        }

        /// The frame recording was submitted: every image a frame transitions — offscreen targets'
        /// and swapchains' — keeps the usage it recorded.
        pub fn commitFrameUsages(self: *Self) void {
            self.forEachFrameImage(Image.commitUsage);
        }

        /// The frame recording was cancelled: every image a frame transitions goes back to the usage
        /// the last submitted frame left it in.
        pub fn restoreFrameUsages(self: *Self) void {
            self.forEachFrameImage(Image.restoreUsage);
        }

        fn forEachFrameImage(self: *Self, comptime apply: fn (*Image) void) void {
            var targets = self.offscreen_targets.valueIterator();
            while (targets.next()) |target| for (&target.images) |*image| apply(image);
            var swapchains = self.swapchains.valueIterator();
            while (swapchains.next()) |swapchain| for (swapchain.attachments[0..swapchain.image_count]) |*image| apply(image);
        }

        /// Drop every set the pool owned.
        fn removeShaderDataSetsForPool(self: *Self, pool_handle: Gpu.ShaderData.SetPoolHandle) void {
            var index = self.shader_data_sets.count();
            while (index > 0) {
                index -= 1;
                if (!self.shader_data_sets.values()[index].pool_handle.eql(pool_handle)) continue;

                self.shader_data_sets.swapRemoveAt(index);
            }
        }

        pub fn createPipelineLayout(self: *Self, layout_handle: Gpu.PipelineLayout.Handle, desc: Gpu.PipelineLayout.Desc) (PipelineLayout.CreateError || error{ShaderDataLayoutNotFound})!void {
            assert(!self.pipeline_layouts.contains(layout_handle), "a new pipeline layout handle is already in use", .{});

            // The global tables are set 0 of every layout, and the caller's sets follow them.
            const shader_data_layouts = try self.allocator.alloc(vk.DescriptorSetLayout, 1 + desc.shader_data_layouts.len);
            defer self.allocator.free(shader_data_layouts);
            shader_data_layouts[0] = self.global_tables.layout;
            for (desc.shader_data_layouts, shader_data_layouts[1..]) |shader_data_layout_handle, *out_layout| {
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
            if (self.isPipelineLayoutInUse(layout_handle)) {
                log.err("cannot destroy pipeline layout {f} while pipelines still reference it; destroy them first", .{layout_handle});
                return;
            }

            const layout = if (self.pipeline_layouts.fetchRemove(layout_handle)) |kv| kv.value else {
                log.err("Trying to destroy non-existent pipeline layout: {f}", .{layout_handle});
                return;
            };

            layout.destroy(self.allocator, self.core_handles.device, self.core_handles.vk_allocator);
        }

        fn createBuffer(self: *Self, buffer_handle: BufferHandle, create_info: *const Buffer.CreateInfo, kind: std.meta.Tag(Buffer.Slots(frames))) !void {
            assert(!self.buffers.contains(buffer_handle), "a new buffer handle is already in use", .{});

            // Host-visible buffers come back from VMA already mapped, so there is nothing to map here.
            const slots = try Buffer.Slots(frames).create(&self.core_handles, create_info, kind);
            errdefer slots.destroy(&self.core_handles);

            try self.reserveRetirement();
            try self.buffers.put(self.allocator, buffer_handle, slots);
        }

        pub fn createSurface(self: *Self, surface_handle: Gpu.Surface.Handle, surface: vk.SurfaceKHR, size: math.Size2Du) (std.mem.Allocator.Error || swapchain_file.InitError || error{SurfaceAlreadyExists})!void {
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

        pub fn surfaceSize(self: *Self, surface_handle: Gpu.Surface.Handle) error{MissingSurface}!math.Size2Du {
            const swapchain = self.getSwapchain(surface_handle) orelse return error.MissingSurface;
            return swapchain.size;
        }

        pub fn surfaceFormat(self: *Self, surface_handle: Gpu.Surface.Handle) error{ UnsupportedFormat, MissingSurface }!Gpu.Format.Color {
            const swapchain = self.getSwapchain(surface_handle) orelse return error.MissingSurface;
            return try format.fromVulkanColor(swapchain.format);
        }

        pub fn resizeSurface(self: *Self, surface_handle: Gpu.Surface.Handle, size: math.Size2Du) error{MissingSurface}!void {
            const swapchain = self.getSwapchain(surface_handle) orelse return error.MissingSurface;
            swapchain.resize(size);
        }

        pub fn acquireSurfaceImage(self: *Self, surface_handle: Gpu.Surface.Handle) AcquireSurfaceImageError!?*Image {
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
        ) std.mem.Allocator.Error!void {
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

        pub fn presentSurfaces(self: *Self) (swapchain_file.PresentError || swapchain_file.InitError || vk.DeviceWrapper.QueueWaitIdleError)!void {
            // Only a presenting device presents, and it always has a present queue.
            const present_queue = self.core_handles.present_queue.?;
            var dirty_surfaces: std.ArrayList(Gpu.Surface.Handle) = .empty;
            defer dirty_surfaces.deinit(self.allocator);

            var first_error: ?swapchain_file.PresentError = null;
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

        pub fn createGraphicsPipeline(self: *Self, pipeline_handle: Gpu.Pipeline.Handle, desc: Gpu.Pipeline.GraphicsDesc) (Pipeline.CreateGraphicsError || error{PipelineLayoutNotFound})!void {
            assert(!self.pipelines.contains(pipeline_handle), "a new pipeline handle is already in use", .{});

            const layout = self.getPipelineLayout(desc.layout) orelse return error.PipelineLayoutNotFound;
            const pipeline = try Pipeline.createGraphics(self.allocator, self.core_handles.device, desc, layout.handle, self.core_handles.vk_allocator);
            errdefer pipeline.destroy(self.core_handles.device, self.core_handles.vk_allocator);

            try self.reserveRetirement();
            try self.pipelines.put(self.allocator, pipeline_handle, pipeline);
        }

        pub fn getPipeline(self: *const Self, pipeline_handle: Gpu.Pipeline.Handle) ?*const Pipeline {
            return self.pipelines.getPtr(pipeline_handle);
        }

        pub fn destroyPipeline(self: *Self, pipeline_handle: Gpu.Pipeline.Handle, retire: Retire) void {
            const pipeline = if (self.pipelines.fetchRemove(pipeline_handle)) |kv| kv.value else {
                log.err("Trying to destroy non-existent pipeline", .{});
                return;
            };

            // A submitted frame may still name it (`VUID-vkDestroyPipeline-pipeline-00765`); on MoltenVK
            // destroying one under a pending frame loses the device.
            self.retired.push(.{ .pipeline = pipeline }, retire);
        }

        fn isPipelineLayoutInUse(self: *const Self, layout_handle: Gpu.PipelineLayout.Handle) bool {
            var it = self.pipelines.iterator();
            while (it.next()) |kv| {
                if (kv.value_ptr.layout.eql(layout_handle)) return true;
            }
            return false;
        }

        /// A destroyed resource, waiting in `retired` for the submissions that may name it.
        const Retired = union(enum) {
            buffer: Buffer.Slots(frames),
            texture: Texture,
            sampler: Sampler,
            shader_data_set_pool: ShaderData.SetPool,
            shader_data_set: ShaderData.Set,
            offscreen_target: Target.OffscreenTarget(frames),
            pipeline: Pipeline,

            fn holdsTextureElements(self: *const Retired) bool {
                return switch (self.*) {
                    .texture => true,
                    .offscreen_target => |target| target.table_base != null,
                    else => false,
                };
            }

            fn holdsSamplerElement(self: *const Retired) bool {
                return self.* == .sampler;
            }

            fn isShaderDataSet(self: *const Retired) bool {
                return self.* == .shader_data_set;
            }
        };

        /// Room in `retired` for every resource alive and the one being made, so that no destroy
        /// allocates (`DestructionQueue.reserve`).
        fn reserveRetirement(self: *Self) std.mem.Allocator.Error!void {
            const live = self.buffers.count() + self.textures.count() + self.samplers.count() +
                self.shader_data_set_pools.count() + self.shader_data_sets.count() +
                self.offscreen_targets.count() + self.pipelines.count();
            try self.retired.reserve(self.allocator, live + 1);
        }

        /// Destroy what no submission can name any longer: everything `completed` has passed.
        pub fn releaseRetired(self: *Self, completed: Completed) void {
            const count = self.retired.countPassed(completed);
            for (self.retired.entries.items[0..count]) |entry| self.destroyRetired(entry.resource);
            self.retired.dropOldest(count);
        }

        /// The frame being recorded was submitted as `graphics`, or cancelled with `graphics` the
        /// last value submitted: what was destroyed while it recorded waits for that.
        pub fn resolveRetiredFrame(self: *Self, graphics: u64) void {
            self.retired.resolveFrame(graphics);
        }

        /// What to wait for to release every destroyed resource `holding` what a creation found no
        /// room for, among those whose frames were submitted; `null` when none is.
        pub fn findRetiredHolding(self: *const Self, holding: Holding) ?Retire {
            return self.retired.findNewestSubmitted(switch (holding) {
                .texture_elements => &Retired.holdsTextureElements,
                .sampler_elements => &Retired.holdsSamplerElement,
                .shader_data_sets => &Retired.isShaderDataSet,
            });
        }

        fn destroyRetired(self: *Self, retired: Retired) void {
            switch (retired) {
                .buffer => |buffer| buffer.destroy(&self.core_handles),
                .texture => |texture| {
                    // Handed back only now, so no frame can still sample the element when it is
                    // handed out again. The descriptor is left naming the destroyed view: harmless,
                    // since the binding is partially bound and nothing samples an element it was not
                    // given.
                    self.global_tables.textures.give(self.allocator, texture.table_index, 1) catch |err| {
                        log.err("texture table element {} not reclaimed: {}", .{ texture.table_index, err });
                    };
                    texture.destroy(&self.core_handles);
                },
                .sampler => |sampler| {
                    self.global_tables.samplers.give(self.allocator, sampler.table_index, 1) catch |err| {
                        log.err("sampler table element {} not reclaimed: {}", .{ sampler.table_index, err });
                    };
                    sampler.destroy(&self.core_handles);
                },
                .shader_data_set_pool => |pool| pool.destroy(&self.core_handles),
                .shader_data_set => |set| {
                    // A pool destroyed since freed the set with itself.
                    const pool = self.shader_data_set_pools.getPtr(set.pool_handle) orelse return;
                    pool.free(&self.core_handles, set.handle, set.cost);
                },
                .offscreen_target => |target| {
                    // Handed back as a texture's element is. A resized scene target recreates its
                    // images, so without this every resize would walk the run further up the table
                    // until it filled.
                    if (target.table_base) |base| {
                        self.global_tables.textures.give(self.allocator, base, frames) catch |err| {
                            log.err("offscreen table run at {} not reclaimed: {}", .{ base, err });
                        };
                    }
                    target.destroy(&self.core_handles);
                },
                .pipeline => |pipeline| pipeline.destroy(self.core_handles.device, self.core_handles.vk_allocator),
            }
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
                write: TransferContext.TextureWrite,
            },
        };

        /// The one generational container (`utils.SlotMap`), under the handle type `core` names for a
        /// write.
        const ActiveWriteStore = utils.SlotMap(.gpu_write, ActiveWrite);

        fn hasOpenBufferWrite(self: *const Self, buffer_handle: Gpu.Buffer.Handle) bool {
            var it = self.active_writes.constIterator();
            while (it.next()) |entry| switch (entry.value.*) {
                .mapped_buffer => |mapped| if (mapped.eql(buffer_handle)) return true,
                .staged_buffer => |write| if (write.buffer_handle.eql(buffer_handle)) return true,
                .staged_texture => {},
            };
            return false;
        }

        fn hasOpenTextureWrite(self: *const Self, texture_handle: Gpu.Texture.Handle) bool {
            var it = self.active_writes.constIterator();
            while (it.next()) |entry| switch (entry.value.*) {
                .mapped_buffer, .staged_buffer => {},
                .staged_texture => |write| if (write.texture_handle.eql(texture_handle)) return true,
            };
            return false;
        }
    };
}
