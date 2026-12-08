//! Every resource behind an engine handle, its global table elements, the residency set that keeps it
//! on the device, and the queue of what was destroyed while a submission may still name it.

const std = @import("std");
const darwin = @import("darwin");
const math = @import("math");
const core = @import("core");
const utils = @import("utils");
const gpu_parts = @import("gpu_parts");
const format = @import("format.zig");
const GlobalTables = @import("GlobalTables.zig");
const Pipeline = @import("Pipeline.zig");
const ComputePipeline = @import("ComputePipeline.zig");
const Queue = @import("../device/Queue.zig");
const TransferContext = @import("../transfer/TransferContext.zig");

const metal = darwin.metal;
const quartzcore = darwin.quartzcore;
const objc = darwin.objc;
const Gpu = core.Gpu;
const log = std.log.scoped(.metal);

/// What a frame-scoped write's handle refuses: one never issued, one spent, or one of another kind.
pub const WriteHandleError = error{ HandleInvalid, HandleStale, WriteKindInvalid };
/// The submissions a destroyed resource waits for, and what the queues have reached.
pub const Retire = gpu_parts.Retire;
pub const Completed = gpu_parts.Completed;
/// What a creation that found no room may wait for the destroyed resources holding.
pub const Holding = enum { texture_elements, sampler_elements };

/// A pipeline layout: its constants ranges, and how many bytes they reach.
pub const PipelineLayout = struct {
    shader_constants: []const Gpu.ShaderConstants.Range,
    /// The end of the furthest range: the bytes a push sends from 0, as the converter lays the
    /// constants out from their block's start.
    size: u32,
};

/// Where a buffer's bytes are and who may touch them.
pub const Host = enum {
    /// Private: written through staging on the transfer queue.
    none,
    /// Shared and written in place: dynamic buffers, a frame at a time.
    writable,
    /// Shared and read back: `copyOffscreenTargetToBuffer`'s destination.
    readable,
};

pub fn Buffer(comptime frames: u32) type {
    return struct {
        slots: union(enum) {
            static: *metal.Buffer,
            dynamic: [frames]*metal.Buffer,
        },
        binding: Gpu.Buffer.Binding,
        size: usize,
        host: Host,

        const Self = @This();

        /// The allocation for `frame_index`: a static buffer's one, whatever it is; a dynamic one's needs
        /// the frame (`error.DynamicBufferNeedsFrameScopedWrite`).
        pub fn forFrame(self: *const Self, frame_index: ?usize) error{DynamicBufferNeedsFrameScopedWrite}!*metal.Buffer {
            return switch (self.slots) {
                .static => |buffer| buffer,
                .dynamic => |*buffers| buffers[frame_index orelse return error.DynamicBufferNeedsFrameScopedWrite],
            };
        }

        fn release(self: *const Self) void {
            switch (self.slots) {
                .static => |buffer| buffer.release(),
                .dynamic => |*buffers| for (buffers) |buffer| buffer.release(),
            }
        }
    };
}

pub const Texture = struct {
    texture: *metal.Texture,
    format: Gpu.Format.Color,
    size: math.Size2Du,
    mip_levels: u32,
    table_index: u32 = undefined,
    /// A write ended: the texture is written once (`Gpu.Context.beginTextureWrite`).
    written: bool = false,
};

pub const Sampler = struct {
    state: *metal.SamplerState,
    table_index: u32 = undefined,
};

pub fn OffscreenTarget(comptime frames: u32) type {
    return struct {
        textures: [frames]*metal.Texture,
        format: Gpu.Format,
        size: math.Size2Du,
        sampled: bool,
        readable: bool,
        samples: Gpu.Samples,
        /// The first of `frames` consecutive elements of the texture table, one per slot, when sampled.
        table_base: ?u32 = null,
        /// Whether each slot's texture has been drawn into, by the frame recording and by those
        /// submitted: a canceled frame's passes never ran (`commitFrameUsages`).
        rendered: [frames]bool = @splat(false),
        submitted_rendered: [frames]bool = @splat(false),
    };
}

/// A set of pass times (`Gpu.PassTimes`): a sample buffer per frame slot, two samples a slot — where its
/// pass's first stage starts and its last ends — and what each frame slot's frame named.
pub fn PassTimes(comptime frames: u32) type {
    return struct {
        count: u32,
        samples: [frames]*metal.CounterSampleBuffer,
        /// Per frame slot, `count` each: which slots the frame recorded or submitted there named.
        named: []bool,
        /// Per frame slot: whether the frame recording names a slot.
        recording: [frames]bool = @splat(false),
        /// Per frame slot: the submitted frame that named a slot there, once it was submitted.
        submitted: [frames]?Submitted = @splat(null),
        /// The newest finished frame whose slot was recorded again before it was read: its number and
        /// each slot's time in the GPU's ticks, `null` for one it did not name — so a program running
        /// frames ahead of the GPU, whose slots are reused as soon as they finish, still reads one.
        kept_frame: ?u64 = null,
        kept: []?u64,

        pub const Submitted = struct {
            /// The graphics queue's value its submission signals.
            ticket: u64,
            /// The frame's number.
            frame: u64,
        };

        fn release(self: *const @This(), allocator: std.mem.Allocator) void {
            for (self.samples) |buffer| buffer.release();
            allocator.free(self.kept);
            allocator.free(self.named);
        }

        /// Each slot's time in `frame_index`'s samples, in the GPU's ticks: `null` for a slot its frame
        /// did not name or whose samples the device could not take.
        pub fn readTicks(self: *const @This(), frame_index: usize, out: []?u64) error{Unexpected}!void {
            const pool = objc.autoreleasePoolPush();
            defer objc.autoreleasePoolPop(pool);
            const data = self.samples[frame_index].resolveCounterRange(.{ .location = 0, .length = self.count * 2 }) orelse return error.Unexpected;
            if (data.length() < self.count * 2 * @sizeOf(metal.CounterResultTimestamp)) return error.Unexpected;
            const samples: [*]const metal.CounterResultTimestamp = @ptrCast(@alignCast(data.bytes()));
            for (out, self.namedIn(frame_index), 0..) |*ticks, named, slot| {
                const start = samples[slot * 2].timestamp;
                const end = samples[slot * 2 + 1].timestamp;
                const taken = named and start != counter_error_value and end != counter_error_value and end >= start;
                ticks.* = if (taken) end - start else null;
            }
        }

        /// The frame recording names a slot of the set on `frame_index` for the first time: what the
        /// frame before it there named is kept when it is the newest, and forgotten. That frame has
        /// finished: a frame begins on a slot only once the one before it there has.
        pub fn beginNaming(self: *@This(), frame_index: usize) void {
            if (self.submitted[frame_index]) |done| {
                if (self.kept_frame == null or done.frame > self.kept_frame.?) {
                    if (self.readTicks(frame_index, self.kept)) |_| {
                        self.kept_frame = done.frame;
                    } else |_| {}
                }
            }
            self.recording[frame_index] = true;
            self.submitted[frame_index] = null;
            @memset(self.namedIn(frame_index), false);
        }

        pub fn namedIn(self: *const @This(), frame_index: usize) []bool {
            return self.named[frame_index * self.count ..][0..self.count];
        }
    };
}

/// A set of counters (`Gpu.Counters`): a shared buffer per frame slot, zeroed when its frame first asks
/// for it, and which frame each slot's values are.
pub fn Counters(comptime frames: u32) type {
    return struct {
        count: u32,
        buffers: [frames]*metal.Buffer,
        /// Per frame slot: whether the frame recording asked for the set.
        recording: [frames]bool = @splat(false),
        /// Per frame slot: the submitted frame that asked for the set there, once it was submitted.
        submitted: [frames]?Submitted = @splat(null),
        /// The newest finished frame whose slot was asked for again before it was read, and its values,
        /// as `PassTimes.kept` is.
        kept_frame: ?u64 = null,
        kept: []u32,

        pub const Submitted = PassTimes(frames).Submitted;

        fn release(self: *const @This(), allocator: std.mem.Allocator) void {
            for (self.buffers) |buffer| buffer.release();
            allocator.free(self.kept);
        }

        /// `frame_index`'s slot's values, in place: shared memory the CPU reads and writes.
        pub fn values(self: *const @This(), frame_index: usize) []u32 {
            const contents: [*]u32 = @ptrCast(@alignCast(self.buffers[frame_index].contents()));
            return contents[0..self.count];
        }

        /// The frame recording asks for the set on `frame_index` for the first time: what the frame
        /// before it there counted is kept when it is the newest, and the slot zeroed. That frame has
        /// finished: a frame begins on a slot only once the one before it there has.
        pub fn beginCounting(self: *@This(), frame_index: usize) void {
            if (self.submitted[frame_index]) |done| {
                if (self.kept_frame == null or done.frame > self.kept_frame.?) {
                    @memcpy(self.kept, self.values(frame_index));
                    self.kept_frame = done.frame;
                }
            }
            @memset(self.values(frame_index), 0);
            self.recording[frame_index] = true;
            self.submitted[frame_index] = null;
        }
    };
}

/// What sampling a pass's time marks as not sampled (`MTLCounterDontSample`), and a sample the device
/// could not take reads as (`MTLCounterErrorValue`).
pub const counter_dont_sample: usize = std.math.maxInt(usize);
pub const counter_error_value: u64 = std.math.maxInt(u64);

/// A window's surface: the layer its drawables come from, and the one the next frame draws into,
/// handed over before it by a display link (`Backend.handDrawable`). A frame handed none draws nothing
/// on the surface, and the layer is never asked.
pub const Surface = struct {
    layer: *quartzcore.MetalLayer,
    size: math.Size2Du,
    format: Gpu.Format.Color,
    drawable: ?*quartzcore.MetalDrawable = null,
};

pub fn ResourceManager(comptime frames: u32) type {
    return struct {
        const Self = @This();

        allocator: std.mem.Allocator,
        device: *metal.Device,
        buffers: std.AutoHashMapUnmanaged(Gpu.Buffer.Handle, Buffer(frames)) = .empty,
        textures: std.AutoHashMapUnmanaged(Gpu.Texture.Handle, Texture) = .empty,
        samplers: std.AutoHashMapUnmanaged(Gpu.Sampler.Handle, Sampler) = .empty,
        pipeline_layouts: std.AutoHashMapUnmanaged(Gpu.PipelineLayout.Handle, PipelineLayout) = .empty,
        pipelines: std.AutoHashMapUnmanaged(Gpu.Pipeline.Handle, Pipeline) = .empty,
        /// Under the same handles as `pipelines`, which a handle names one of.
        compute_pipelines: std.AutoHashMapUnmanaged(Gpu.Pipeline.Handle, ComputePipeline) = .empty,
        offscreen_targets: std.AutoHashMapUnmanaged(Gpu.OffscreenTarget.Handle, OffscreenTarget(frames)) = .empty,
        surfaces: std.AutoHashMapUnmanaged(Gpu.Surface.Handle, Surface) = .empty,
        pass_times: std.AutoHashMapUnmanaged(Gpu.PassTimes.Handle, PassTimes(frames)) = .empty,
        counters: std.AutoHashMapUnmanaged(Gpu.Counters.Handle, Counters(frames)) = .empty,
        /// The writes begun and not yet ended or canceled, behind the handles a `WriteDesc` carries.
        active_writes: ActiveWriteStore,
        global_tables: GlobalTables,
        /// Every live buffer and texture, made resident for each command buffer the graphics queue runs:
        /// a shader reaches them through addresses and table elements, which Metal cannot see.
        residency: *metal.ResidencySet,
        /// Whether `residency` has changes not yet committed.
        residency_dirty: bool = false,
        /// What was destroyed while a submission may still name it, released once none can.
        retired: gpu_parts.DestructionQueue(Retired) = .{},

        pub const InitError = error{ OutOfDeviceMemory, Unexpected };

        pub fn init(allocator: std.mem.Allocator, device: *metal.Device, capacity: GlobalTables.Capacity) InitError!Self {
            var global_tables = try GlobalTables.init(device, capacity);
            errdefer global_tables.deinit(allocator);
            const descriptor = metal.ResidencySetDescriptor.new();
            defer descriptor.release();
            const residency = device.newResidencySetWithDescriptor(descriptor) catch return error.Unexpected;
            return .{
                .allocator = allocator,
                .device = device,
                .active_writes = .init(allocator),
                .global_tables = global_tables,
                .residency = residency,
            };
        }

        /// Destroys what is still queued as well: the device is idle by now, so nothing can name it.
        pub fn deinit(self: *Self) void {
            std.debug.assert(self.active_writes.count() == 0);
            for (self.retired.entries.items) |entry| self.destroyRetired(entry.resource);
            self.retired.deinit(self.allocator);

            var surfaces = self.surfaces.valueIterator();
            while (surfaces.next()) |surface| releaseSurface(surface);
            self.surfaces.deinit(self.allocator);
            var times = self.pass_times.valueIterator();
            while (times.next()) |set| set.release(self.allocator);
            self.pass_times.deinit(self.allocator);
            var counter_sets = self.counters.valueIterator();
            while (counter_sets.next()) |set| set.release(self.allocator);
            self.counters.deinit(self.allocator);
            var targets = self.offscreen_targets.valueIterator();
            while (targets.next()) |target| for (target.textures) |texture| texture.release();
            self.offscreen_targets.deinit(self.allocator);
            var pipelines = self.pipelines.valueIterator();
            while (pipelines.next()) |pipeline| pipeline.destroy();
            self.pipelines.deinit(self.allocator);
            var compute_pipelines = self.compute_pipelines.valueIterator();
            while (compute_pipelines.next()) |pipeline| pipeline.destroy();
            self.compute_pipelines.deinit(self.allocator);
            var layouts = self.pipeline_layouts.valueIterator();
            while (layouts.next()) |layout| self.allocator.free(layout.shader_constants);
            self.pipeline_layouts.deinit(self.allocator);
            var samplers = self.samplers.valueIterator();
            while (samplers.next()) |sampler| sampler.state.release();
            self.samplers.deinit(self.allocator);
            var textures = self.textures.valueIterator();
            while (textures.next()) |texture| texture.texture.release();
            self.textures.deinit(self.allocator);
            var buffers = self.buffers.valueIterator();
            while (buffers.next()) |buffer| buffer.release();
            self.buffers.deinit(self.allocator);
            self.active_writes.deinit();
            self.residency.release();
            self.global_tables.deinit(self.allocator);
        }

        /// Commit what changed in the residency set, before a command buffer that may need it is.
        pub fn commitResidency(self: *Self) void {
            if (!self.residency_dirty) return;
            self.residency.commit();
            self.residency_dirty = false;
        }

        fn makeResident(self: *Self, allocation: anytype) void {
            self.residency.addAllocation(allocation);
            self.residency_dirty = true;
        }

        fn evict(self: *Self, allocation: anytype) void {
            self.residency.removeAllocation(allocation);
            self.residency_dirty = true;
        }

        //############ Buffers ##################################################################

        pub const CreateBufferError = std.mem.Allocator.Error || error{OutOfDeviceMemory};

        /// One private allocation, written through the transfer queue and shared by every frame.
        pub fn createStaticBuffer(self: *Self, handle: Gpu.Buffer.Handle, binding: Gpu.Buffer.Binding, size: usize) CreateBufferError!void {
            const buffer = self.device.newBufferWithLengthOptions(size, .{ .storage_mode = .private }) orelse return error.OutOfDeviceMemory;
            errdefer buffer.release();
            try self.putBuffer(handle, .{ .slots = .{ .static = buffer }, .binding = binding, .size = size, .host = .none });
        }

        /// One shared allocation **per frame slot**: the CPU rewrites it every frame, so a single one would
        /// be overwritten while earlier frames still read it.
        pub fn createDynamicBuffer(self: *Self, handle: Gpu.Buffer.Handle, binding: Gpu.Buffer.Binding, size: usize) CreateBufferError!void {
            var buffers: [frames]*metal.Buffer = undefined;
            var made: usize = 0;
            errdefer for (buffers[0..made]) |buffer| buffer.release();
            for (&buffers) |*buffer| {
                buffer.* = self.device.newBufferWithLengthOptions(size, .{}) orelse return error.OutOfDeviceMemory;
                made += 1;
            }
            try self.putBuffer(handle, .{ .slots = .{ .dynamic = buffers }, .binding = binding, .size = size, .host = .writable });
        }

        /// One shared allocation the GPU copies into and the CPU reads: a readback is occasional and
        /// `readbackBytes` waits for the device, so no frame races a second copy.
        pub fn createReadbackBuffer(self: *Self, handle: Gpu.Buffer.Handle, size: usize) CreateBufferError!void {
            const buffer = self.device.newBufferWithLengthOptions(size, .{}) orelse return error.OutOfDeviceMemory;
            errdefer buffer.release();
            try self.putBuffer(handle, .{ .slots = .{ .static = buffer }, .binding = .storage, .size = size, .host = .readable });
        }

        fn putBuffer(self: *Self, handle: Gpu.Buffer.Handle, buffer: Buffer(frames)) std.mem.Allocator.Error!void {
            std.debug.assert(!self.buffers.contains(handle));
            try self.reserveRetirement();
            try self.buffers.put(self.allocator, handle, buffer);
            switch (buffer.slots) {
                .static => |allocation| self.makeResident(allocation),
                .dynamic => |*allocations| for (allocations) |allocation| self.makeResident(allocation),
            }
        }

        pub fn getBuffer(self: *const Self, handle: Gpu.Buffer.Handle) ?*Buffer(frames) {
            return self.buffers.getPtr(handle);
        }

        /// The address of `handle`'s allocation for a frame; `null` is outside one, which a dynamic
        /// buffer refuses. Only a storage buffer is addressable.
        pub fn gpuAddress(self: *const Self, handle: Gpu.Buffer.Handle, frame_index: ?usize) error{ DynamicBufferNeedsFrameScopedWrite, BufferNotFound, BufferNotAddressable }!u64 {
            const buffer = self.getBuffer(handle) orelse return error.BufferNotFound;
            const allocation = try buffer.forFrame(frame_index);
            if (buffer.binding != .storage) return error.BufferNotAddressable;
            return allocation.gpuAddress();
        }

        pub fn destroyBuffer(self: *Self, handle: Gpu.Buffer.Handle, retire: Retire) void {
            if (self.hasOpenBufferWrite(handle)) {
                log.err("cannot destroy buffer {f} while it has an open write; end or cancel the write first", .{handle});
                return;
            }
            const buffer = if (self.buffers.fetchRemove(handle)) |entry| entry.value else {
                log.err("Trying to remove non-existent buffer: {f}", .{handle});
                return;
            };
            self.retired.push(.{ .buffer = buffer }, retire);
        }

        /// A write into a static buffer: in place when it is shared, staged on the transfer queue when
        /// it is private. `frame_index` is `null`: a dynamic buffer is written in its frame.
        pub fn beginBufferWrite(self: *Self, transfer: *TransferContext, transfer_queue: *const Queue, handle: Gpu.Buffer.Handle, offset: u64, size: usize) (TransferContext.StagingError || error{ UploadEmpty, UploadOutOfBounds, DynamicBufferNeedsFrameScopedWrite, BufferNotFound })!Gpu.Buffer.WriteDesc {
            if (size == 0) return error.UploadEmpty;
            const buffer = self.getBuffer(handle) orelse return error.BufferNotFound;
            const allocation = try buffer.forFrame(null);
            const start: usize = @intCast(offset);
            if (start > buffer.size or size > buffer.size - start) return error.UploadOutOfBounds;

            if (buffer.host != .none) {
                const contents: [*]u8 = @ptrCast(allocation.contents());
                return .{ .handle = try self.active_writes.create(.{ .mapped_buffer = handle }), .bytes = contents[start..][0..size] };
            }

            const staging = try transfer.allocateStaging(transfer_queue, size);
            const write_handle = self.active_writes.create(.{ .staged_buffer = .{ .buffer_handle = handle, .offset = offset, .staging = staging } }) catch |err| {
                transfer.cancelWrite(staging);
                return err;
            };
            return .{ .handle = write_handle, .bytes = staging.bytes };
        }

        pub fn endBufferWrite(self: *Self, transfer: *TransferContext, transfer_queue: *Queue, write: Gpu.Buffer.WriteDesc) (TransferContext.EndWriteError || WriteHandleError || error{BufferNotFound})!void {
            switch ((try self.active_writes.validate(write.handle)).*) {
                .mapped_buffer => {},
                .staged_buffer => |staged| {
                    const buffer = self.getBuffer(staged.buffer_handle) orelse return error.BufferNotFound;
                    try transfer.endBufferWrite(transfer_queue, buffer.slots.static, staged.offset, staged.staging);
                },
                .staged_texture => return error.WriteKindInvalid,
            }
            _ = try self.active_writes.take(write.handle);
        }

        pub fn cancelBufferWrite(self: *Self, transfer: *TransferContext, write: Gpu.Buffer.WriteDesc) void {
            const active = self.active_writes.take(write.handle) catch |err| {
                log.err("invalid buffer write cancel {f}: {}", .{ write.handle, err });
                return;
            };
            switch (active) {
                .mapped_buffer => {},
                .staged_buffer => |staged| transfer.cancelWrite(staged.staging),
                .staged_texture => log.err("texture write {f} passed to cancelBufferWrite; staging not released", .{write.handle}),
            }
        }

        /// A write into the recording frame's slot of a shared buffer: its bytes in place.
        pub fn beginFrameBufferWrite(self: *Self, handle: Gpu.Buffer.Handle, offset: u64, size: usize, frame_index: usize) (std.mem.Allocator.Error || error{ UploadEmpty, UploadOutOfBounds, DynamicBufferNeedsFrameScopedWrite, BufferNotFound, BufferNotHostVisible })!Gpu.Buffer.WriteDesc {
            if (size == 0) return error.UploadEmpty;
            const buffer = self.getBuffer(handle) orelse return error.BufferNotFound;
            const allocation = try buffer.forFrame(frame_index);
            const start: usize = @intCast(offset);
            if (start > buffer.size or size > buffer.size - start) return error.UploadOutOfBounds;
            if (buffer.host == .none) return error.BufferNotHostVisible;
            const contents: [*]u8 = @ptrCast(allocation.contents());
            return .{ .handle = try self.active_writes.create(.{ .mapped_buffer = handle }), .bytes = contents[start..][0..size] };
        }

        pub fn endFrameBufferWrite(self: *Self, write: Gpu.Buffer.WriteDesc) WriteHandleError!void {
            switch ((try self.active_writes.validate(write.handle)).*) {
                .mapped_buffer => {},
                .staged_buffer, .staged_texture => return error.WriteKindInvalid,
            }
            _ = try self.active_writes.take(write.handle);
        }

        pub fn cancelFrameBufferWrite(self: *Self, write: Gpu.Buffer.WriteDesc) void {
            _ = self.active_writes.take(write.handle) catch |err| {
                log.err("invalid frame buffer write cancel {f}: {}", .{ write.handle, err });
            };
        }

        /// The bytes a readback buffer holds, valid until the next copy into it. The caller has waited
        /// for the device: a copy recorded in a submitted frame is then always here.
        pub fn readbackBytes(self: *Self, handle: Gpu.Buffer.Handle) error{ BufferNotFound, BufferNotReadable }![]const u8 {
            const buffer = self.getBuffer(handle) orelse return error.BufferNotFound;
            if (buffer.host != .readable) return error.BufferNotReadable;
            const contents: [*]const u8 = @ptrCast(buffer.slots.static.contents());
            return contents[0..buffer.size];
        }

        //############ Textures and samplers #####################################################

        pub const CreateTextureError = std.mem.Allocator.Error || error{ TextureSizeInvalid, MipLevelsInvalid, FormatNotSupported, OutOfDeviceMemory, TextureTableFull };

        pub fn createTexture(self: *Self, handle: Gpu.Texture.Handle, desc: Gpu.Texture.Desc) CreateTextureError!void {
            std.debug.assert(!self.textures.contains(handle));
            if (desc.size.width == 0 or desc.size.height == 0) return error.TextureSizeInvalid;
            if (desc.mip_levels == 0 or desc.mip_levels > Gpu.Texture.countLevels(desc.size)) return error.MipLevelsInvalid;
            const pixel_format = format.toMetalColor(desc.format) orelse return error.FormatNotSupported;

            const descriptor = metal.TextureDescriptor.new();
            defer descriptor.release();
            descriptor.setPixelFormat(pixel_format);
            descriptor.setWidth(desc.size.width);
            descriptor.setHeight(desc.size.height);
            descriptor.setMipmapLevelCount(desc.mip_levels);
            descriptor.setUsage(.{ .shader_read = true });
            descriptor.setStorageMode(.private);
            const texture = self.device.newTextureWithDescriptor(descriptor) orelse return error.OutOfDeviceMemory;
            errdefer texture.release();

            // Reserve, write, commit: nothing after the element is written can fail and leave it with no
            // owner.
            try self.reserveRetirement();
            try self.textures.ensureUnusedCapacity(self.allocator, 1);
            const index = self.global_tables.textures.take(1) catch return error.TextureTableFull;
            self.global_tables.writeTextures(index, &.{texture});
            self.textures.putAssumeCapacity(handle, .{ .texture = texture, .format = desc.format, .size = desc.size, .mip_levels = desc.mip_levels, .table_index = index });
            self.makeResident(texture);
        }

        pub fn textureIndex(self: *const Self, handle: Gpu.Texture.Handle) error{TextureNotFound}!u32 {
            const texture = self.textures.getPtr(handle) orelse return error.TextureNotFound;
            return texture.table_index;
        }

        pub fn destroyTexture(self: *Self, handle: Gpu.Texture.Handle, retire: Retire) void {
            if (self.hasOpenTextureWrite(handle)) {
                log.err("cannot destroy texture {f} while it has an open write; end or cancel the write first", .{handle});
                return;
            }
            const texture = if (self.textures.fetchRemove(handle)) |entry| entry.value else {
                log.err("Trying to destroy non-existent texture: {f}", .{handle});
                return;
            };
            self.retired.push(.{ .texture = texture }, retire);
        }

        pub fn beginTextureWrite(self: *Self, transfer: *TransferContext, transfer_queue: *const Queue, handle: Gpu.Texture.Handle, desc: Gpu.Texture.UploadDesc) (TransferContext.BeginTextureWriteError || error{ TextureNotFound, TextureAlreadyWritten })!Gpu.Texture.WriteDesc {
            const texture = self.textures.getPtr(handle) orelse return error.TextureNotFound;
            // Written once: a later copy on the transfer queue could not be ordered against the frames
            // sampling the texture by then.
            if (texture.written or self.hasOpenTextureWrite(handle)) return error.TextureAlreadyWritten;
            const transfer_write = try transfer.beginTextureWrite(transfer_queue, texture.size, texture.mip_levels, texture.format, desc);
            const write_handle = self.active_writes.create(.{ .staged_texture = .{ .texture_handle = handle, .write = transfer_write } }) catch |err| {
                transfer.cancelWrite(transfer_write.staging);
                return err;
            };
            var written: Gpu.Texture.WriteDesc = .{ .handle = write_handle, .levels = .{} };
            for (transfer_write.levels.constSlice()) |level| {
                written.levels.append(.{
                    .bytes = transfer_write.staging.bytes[level.offset..][0 .. level.row_pitch * level.size.height],
                    .bytes_per_row = level.row_pitch,
                    .size = level.size,
                }) catch unreachable;
            }
            return written;
        }

        pub fn endTextureWrite(self: *Self, transfer: *TransferContext, transfer_queue: *Queue, write: Gpu.Texture.WriteDesc) (TransferContext.EndWriteError || WriteHandleError || error{TextureNotFound})!void {
            switch ((try self.active_writes.validate(write.handle)).*) {
                .mapped_buffer, .staged_buffer => return error.WriteKindInvalid,
                .staged_texture => |staged| {
                    const texture = self.textures.getPtr(staged.texture_handle) orelse return error.TextureNotFound;
                    try transfer.endTextureWrite(transfer_queue, texture.texture, staged.write);
                    texture.written = true;
                },
            }
            _ = try self.active_writes.take(write.handle);
        }

        pub fn cancelTextureWrite(self: *Self, transfer: *TransferContext, write: Gpu.Texture.WriteDesc) void {
            const active = self.active_writes.take(write.handle) catch |err| {
                log.err("invalid texture write cancel {f}: {}", .{ write.handle, err });
                return;
            };
            switch (active) {
                .mapped_buffer, .staged_buffer => log.err("buffer write {f} passed to cancelTextureWrite; staging not released", .{write.handle}),
                .staged_texture => |staged| transfer.cancelWrite(staged.write.staging),
            }
        }

        pub fn createSampler(self: *Self, handle: Gpu.Sampler.Handle, desc: Gpu.Sampler.Desc, max_anisotropy: f32) (std.mem.Allocator.Error || error{ OutOfDeviceMemory, SamplerTableFull })!void {
            std.debug.assert(!self.samplers.contains(handle));
            const descriptor = metal.SamplerDescriptor.new();
            defer descriptor.release();
            descriptor.setMinFilter(toMetalFilter(desc.min_filter));
            descriptor.setMagFilter(toMetalFilter(desc.mag_filter));
            descriptor.setMipFilter(switch (desc.mipmap_filter) {
                .nearest => .nearest,
                .linear => .linear,
            });
            descriptor.setSAddressMode(toMetalAddressMode(desc.address_u));
            descriptor.setTAddressMode(toMetalAddressMode(desc.address_v));
            descriptor.setRAddressMode(toMetalAddressMode(desc.address_w));
            // Held to what the device allows, as the interface promises.
            descriptor.setMaxAnisotropy(@intFromFloat(std.math.clamp(desc.max_anisotropy, 1, max_anisotropy)));
            // What lets its resource id go in the table.
            descriptor.setSupportArgumentBuffers(true);
            const state = self.device.newSamplerStateWithDescriptor(descriptor) orelse return error.OutOfDeviceMemory;
            errdefer state.release();

            try self.reserveRetirement();
            try self.samplers.ensureUnusedCapacity(self.allocator, 1);
            const index = self.global_tables.samplers.take(1) catch return error.SamplerTableFull;
            self.global_tables.writeSampler(index, state);
            self.samplers.putAssumeCapacity(handle, .{ .state = state, .table_index = index });
        }

        pub fn samplerIndex(self: *const Self, handle: Gpu.Sampler.Handle) error{SamplerNotFound}!u32 {
            const sampler = self.samplers.getPtr(handle) orelse return error.SamplerNotFound;
            return sampler.table_index;
        }

        pub fn destroySampler(self: *Self, handle: Gpu.Sampler.Handle, retire: Retire) void {
            const sampler = if (self.samplers.fetchRemove(handle)) |entry| entry.value else {
                log.err("Trying to destroy non-existent sampler: {f}", .{handle});
                return;
            };
            self.retired.push(.{ .sampler = sampler }, retire);
        }

        //############ Offscreen targets ##########################################################

        pub const CreateTargetError = std.mem.Allocator.Error || error{ OffscreenTargetSizeInvalid, StencilUnsupported, ReadbackFormatUnsupported, MultisampledReadUnsupported, FormatNotSupported, OutOfDeviceMemory, TextureTableFull };

        pub fn createOffscreenTarget(self: *Self, handle: Gpu.OffscreenTarget.Handle, desc: Gpu.OffscreenTarget.Desc) CreateTargetError!void {
            std.debug.assert(!self.offscreen_targets.contains(handle));
            if (desc.size.width == 0 or desc.size.height == 0) return error.OffscreenTargetSizeInvalid;
            switch (desc.format) {
                .color, .depth => {},
                // No pipeline declares a stencil format or stencil state, so nothing could draw into it.
                .stencil, .depth_stencil => return error.StencilUnsupported,
            }
            if (desc.readable and Gpu.OffscreenTarget.computeReadbackSize(desc.size, desc.format) == null) return error.ReadbackFormatUnsupported;
            // No table element can name a multisampled texture, and a copy reads one sample.
            if (desc.samples != .one and (desc.sampled or desc.readable)) return error.MultisampledReadUnsupported;
            const pixel_format = format.toMetalAttachment(desc.format) orelse return error.FormatNotSupported;

            const descriptor = metal.TextureDescriptor.new();
            defer descriptor.release();
            descriptor.setPixelFormat(pixel_format);
            descriptor.setWidth(desc.size.width);
            descriptor.setHeight(desc.size.height);
            if (desc.samples != .one) {
                descriptor.setTextureType(.type_2d_multisample);
                descriptor.setSampleCount(desc.samples.count());
            }
            descriptor.setUsage(.{ .render_target = true, .shader_read = desc.sampled });
            descriptor.setStorageMode(.private);
            var textures: [frames]*metal.Texture = undefined;
            var made: usize = 0;
            errdefer for (textures[0..made]) |texture| texture.release();
            for (&textures) |*texture| {
                texture.* = self.device.newTextureWithDescriptor(descriptor) orelse return error.OutOfDeviceMemory;
                made += 1;
            }

            // A sampled target goes into the table now, one run of `frames` elements — one per slot, so
            // `offscreenTextureIndex` adds the slot to a base.
            try self.reserveRetirement();
            try self.offscreen_targets.ensureUnusedCapacity(self.allocator, 1);
            var target: OffscreenTarget(frames) = .{ .textures = textures, .format = desc.format, .size = desc.size, .sampled = desc.sampled, .readable = desc.readable, .samples = desc.samples };
            if (desc.sampled) {
                const base = self.global_tables.textures.take(frames) catch return error.TextureTableFull;
                self.global_tables.writeTextures(base, &textures);
                target.table_base = base;
            }
            self.offscreen_targets.putAssumeCapacity(handle, target);
            for (textures) |texture| self.makeResident(texture);
        }

        pub fn getOffscreenTarget(self: *Self, handle: Gpu.OffscreenTarget.Handle) ?*OffscreenTarget(frames) {
            return self.offscreen_targets.getPtr(handle);
        }

        /// The table element naming `handle`'s texture for the frame recording in slot `frame_index`.
        pub fn offscreenTextureIndex(self: *Self, handle: Gpu.OffscreenTarget.Handle, frame_index: usize) error{ OffscreenTargetNotFound, OffscreenTargetNotSampled }!u32 {
            const target = self.getOffscreenTarget(handle) orelse return error.OffscreenTargetNotFound;
            const base = target.table_base orelse return error.OffscreenTargetNotSampled;
            return base + @as(u32, @intCast(frame_index));
        }

        pub fn destroyOffscreenTarget(self: *Self, handle: Gpu.OffscreenTarget.Handle, retire: Retire) void {
            const target = if (self.offscreen_targets.fetchRemove(handle)) |entry| entry.value else {
                log.err("Trying to destroy non-existent offscreen target: {f}", .{handle});
                return;
            };
            self.retired.push(.{ .offscreen_target = target }, retire);
        }

        /// The frame recording was submitted, signaling `ticket` as frame number `frame`: what its passes
        /// drew into stays drawn, and the times its passes named and the counters it asked for are that
        /// frame's.
        pub fn commitFrameUsages(self: *Self, ticket: u64, frame: u64) void {
            var targets = self.offscreen_targets.valueIterator();
            while (targets.next()) |target| target.submitted_rendered = target.rendered;
            var times = self.pass_times.valueIterator();
            while (times.next()) |set| for (&set.recording, &set.submitted) |*recording, *submitted| {
                if (!recording.*) continue;
                submitted.* = .{ .ticket = ticket, .frame = frame };
                recording.* = false;
            };
            var counter_sets = self.counters.valueIterator();
            while (counter_sets.next()) |set| for (&set.recording, &set.submitted) |*recording, *submitted| {
                if (!recording.*) continue;
                submitted.* = .{ .ticket = ticket, .frame = frame };
                recording.* = false;
            };
        }

        /// The frame recording was canceled: its passes never ran, and timed and counted nothing.
        pub fn restoreFrameUsages(self: *Self) void {
            var targets = self.offscreen_targets.valueIterator();
            while (targets.next()) |target| target.rendered = target.submitted_rendered;
            var times = self.pass_times.valueIterator();
            while (times.next()) |set| set.recording = @splat(false);
            var counter_sets = self.counters.valueIterator();
            while (counter_sets.next()) |set| set.recording = @splat(false);
        }

        //############ Pass times #################################################################

        /// A set of `desc.count` slots, sampled from `counters`, the device's timestamps.
        pub fn createPassTimes(self: *Self, handle: Gpu.PassTimes.Handle, desc: Gpu.PassTimes.Desc, counters: *metal.CounterSet) (std.mem.Allocator.Error || error{ PassTimesCountInvalid, Unexpected })!void {
            std.debug.assert(!self.pass_times.contains(handle));
            if (desc.count == 0) return error.PassTimesCountInvalid;
            const named = try self.allocator.alloc(bool, desc.count * frames);
            errdefer self.allocator.free(named);
            @memset(named, false);
            const kept = try self.allocator.alloc(?u64, desc.count);
            errdefer self.allocator.free(kept);

            const descriptor = metal.CounterSampleBufferDescriptor.new();
            defer descriptor.release();
            descriptor.setCounterSet(counters);
            descriptor.setStorageMode(.shared);
            descriptor.setSampleCount(desc.count * 2);
            var samples: [frames]*metal.CounterSampleBuffer = undefined;
            var made: usize = 0;
            errdefer for (samples[0..made]) |buffer| buffer.release();
            for (&samples) |*buffer| {
                buffer.* = self.device.newCounterSampleBufferWithDescriptor(descriptor) catch {
                    log.warn("a counter sample buffer of {} samples was not made", .{desc.count * 2});
                    return error.Unexpected;
                };
                made += 1;
            }
            try self.reserveRetirement();
            try self.pass_times.put(self.allocator, handle, .{ .count = desc.count, .samples = samples, .named = named, .kept = kept });
        }

        pub fn getPassTimes(self: *const Self, handle: Gpu.PassTimes.Handle) ?*PassTimes(frames) {
            return self.pass_times.getPtr(handle);
        }

        pub fn destroyPassTimes(self: *Self, handle: Gpu.PassTimes.Handle, retire: Retire) void {
            const set = if (self.pass_times.fetchRemove(handle)) |entry| entry.value else {
                log.err("Trying to destroy non-existent pass times: {f}", .{handle});
                return;
            };
            self.retired.push(.{ .pass_times = set }, retire);
        }

        //############ Counters ###################################################################

        /// A set of `desc.count` counters: a shared buffer per frame slot, each resident.
        pub fn createCounters(self: *Self, handle: Gpu.Counters.Handle, desc: Gpu.Counters.Desc) (CreateBufferError || error{CountersCountInvalid})!void {
            std.debug.assert(!self.counters.contains(handle));
            if (desc.count == 0) return error.CountersCountInvalid;
            const kept = try self.allocator.alloc(u32, desc.count);
            errdefer self.allocator.free(kept);
            var buffers: [frames]*metal.Buffer = undefined;
            var made: usize = 0;
            errdefer for (buffers[0..made]) |buffer| buffer.release();
            for (&buffers) |*buffer| {
                buffer.* = self.device.newBufferWithLengthOptions(desc.count * @sizeOf(u32), .{}) orelse return error.OutOfDeviceMemory;
                made += 1;
            }
            try self.reserveRetirement();
            try self.counters.put(self.allocator, handle, .{ .count = desc.count, .buffers = buffers, .kept = kept });
            for (buffers) |buffer| self.makeResident(buffer);
        }

        pub fn getCounters(self: *const Self, handle: Gpu.Counters.Handle) ?*Counters(frames) {
            return self.counters.getPtr(handle);
        }

        pub fn destroyCounters(self: *Self, handle: Gpu.Counters.Handle, retire: Retire) void {
            const set = if (self.counters.fetchRemove(handle)) |entry| entry.value else {
                log.err("Trying to destroy non-existent counters: {f}", .{handle});
                return;
            };
            self.retired.push(.{ .counters = set }, retire);
        }

        //############ Pipelines ##################################################################

        pub fn createPipelineLayout(self: *Self, handle: Gpu.PipelineLayout.Handle, desc: Gpu.PipelineLayout.Desc) (std.mem.Allocator.Error || gpu_parts.shader_constants.CheckError)!void {
            std.debug.assert(!self.pipeline_layouts.contains(handle));
            try gpu_parts.shader_constants.checkRanges(desc.shader_constants);
            var size: u32 = 0;
            for (desc.shader_constants) |range| size = @max(size, range.offset + range.size);
            const ranges = try self.allocator.dupe(Gpu.ShaderConstants.Range, desc.shader_constants);
            errdefer self.allocator.free(ranges);
            try self.pipeline_layouts.put(self.allocator, handle, .{ .shader_constants = ranges, .size = size });
        }

        pub fn getPipelineLayout(self: *const Self, handle: Gpu.PipelineLayout.Handle) ?*const PipelineLayout {
            return self.pipeline_layouts.getPtr(handle);
        }

        pub fn destroyPipelineLayout(self: *Self, handle: Gpu.PipelineLayout.Handle) void {
            var pipelines = self.pipelines.valueIterator();
            while (pipelines.next()) |pipeline| if (pipeline.layout.eql(handle)) {
                log.err("cannot destroy pipeline layout {f} while pipelines still reference it; destroy them first", .{handle});
                return;
            };
            var compute_pipelines = self.compute_pipelines.valueIterator();
            while (compute_pipelines.next()) |pipeline| if (pipeline.layout.eql(handle)) {
                log.err("cannot destroy pipeline layout {f} while pipelines still reference it; destroy them first", .{handle});
                return;
            };
            const layout = if (self.pipeline_layouts.fetchRemove(handle)) |entry| entry.value else {
                log.err("Trying to destroy non-existent pipeline layout: {f}", .{handle});
                return;
            };
            self.allocator.free(layout.shader_constants);
        }

        pub fn createGraphicsPipeline(self: *Self, handle: Gpu.Pipeline.Handle, desc: Gpu.Pipeline.GraphicsDesc) (std.mem.Allocator.Error || Pipeline.CreateError || error{PipelineLayoutNotFound})!void {
            std.debug.assert(!self.pipelines.contains(handle));
            if (self.getPipelineLayout(desc.layout) == null) return error.PipelineLayoutNotFound;
            const pipeline = try Pipeline.create(self.device, desc);
            errdefer pipeline.destroy();
            try self.reserveRetirement();
            try self.pipelines.put(self.allocator, handle, pipeline);
        }

        pub fn createComputePipeline(self: *Self, handle: Gpu.Pipeline.Handle, desc: Gpu.Pipeline.ComputeDesc) (std.mem.Allocator.Error || ComputePipeline.CreateError || error{PipelineLayoutNotFound})!void {
            std.debug.assert(!self.compute_pipelines.contains(handle));
            if (self.getPipelineLayout(desc.layout) == null) return error.PipelineLayoutNotFound;
            const pipeline = try ComputePipeline.create(self.device, desc);
            errdefer pipeline.destroy();
            try self.reserveRetirement();
            try self.compute_pipelines.put(self.allocator, handle, pipeline);
        }

        pub fn getPipeline(self: *const Self, handle: Gpu.Pipeline.Handle) ?*const Pipeline {
            return self.pipelines.getPtr(handle);
        }

        pub fn getComputePipeline(self: *const Self, handle: Gpu.Pipeline.Handle) ?*const ComputePipeline {
            return self.compute_pipelines.getPtr(handle);
        }

        pub fn destroyPipeline(self: *Self, handle: Gpu.Pipeline.Handle, retire: Retire) void {
            if (self.pipelines.fetchRemove(handle)) |entry| return self.retired.push(.{ .pipeline = entry.value }, retire);
            if (self.compute_pipelines.fetchRemove(handle)) |entry| return self.retired.push(.{ .compute_pipeline = entry.value }, retire);
            log.err("Trying to destroy non-existent pipeline", .{});
        }

        //############ Surfaces ###################################################################

        /// Take `layer` as `handle`'s surface, `size` pixels large: set to draw with this device, its
        /// drawables in the format the backend draws a surface in.
        pub fn createSurface(self: *Self, handle: Gpu.Surface.Handle, layer: *quartzcore.MetalLayer, size: math.Size2Du) (std.mem.Allocator.Error || error{SurfaceAlreadyExists})!void {
            if (self.surfaces.contains(handle)) return error.SurfaceAlreadyExists;
            layer.setDevice(self.device);
            // An sRGB format, so the hardware encodes on write, as the Vulkan backend's swapchain prefers.
            layer.setPixelFormat(.bgra8_unorm_srgb);
            layer.setDrawableSize(.{ .width = @floatFromInt(size.width), .height = @floatFromInt(size.height) });
            try self.surfaces.put(self.allocator, handle, .{ .layer = objc.retainObject(layer), .size = size, .format = .b8g8r8a8_srgb });
        }

        /// Nothing waits: a drawable is the layer's, and the layer is released with the surface.
        pub fn destroySurface(self: *Self, handle: Gpu.Surface.Handle) void {
            var surface = if (self.surfaces.fetchRemove(handle)) |entry| entry.value else {
                log.err("Trying to destroy non-existent surface: {f}", .{handle});
                return;
            };
            releaseSurface(&surface);
        }

        fn releaseSurface(surface: *Surface) void {
            if (surface.drawable) |drawable| drawable.release();
            surface.layer.release();
        }

        pub fn getSurface(self: *Self, handle: Gpu.Surface.Handle) ?*Surface {
            return self.surfaces.getPtr(handle);
        }

        pub fn resizeSurface(self: *Self, handle: Gpu.Surface.Handle, size: math.Size2Du) error{SurfaceMissing}!void {
            const surface = self.getSurface(handle) orelse return error.SurfaceMissing;
            surface.size = size;
            surface.layer.setDrawableSize(.{ .width = @floatFromInt(size.width), .height = @floatFromInt(size.height) });
        }

        /// The texture of `handle`'s drawable for the frame recording: the one handed over. `null` when
        /// none was — a window hidden, or minimized — or the surface has no pixels.
        pub fn acquireSurfaceTexture(self: *Self, handle: Gpu.Surface.Handle) error{SurfaceMissing}!?*metal.Texture {
            const surface = self.getSurface(handle) orelse return error.SurfaceMissing;
            if (surface.size.width == 0 or surface.size.height == 0) return null;
            const drawable = surface.drawable orelse return null;
            return drawable.texture();
        }

        /// Take `drawable` as what the next frame draws `handle` into, in place of one handed before and
        /// not yet drawn.
        pub fn handDrawable(self: *Self, handle: Gpu.Surface.Handle, drawable: *quartzcore.MetalDrawable) error{SurfaceMissing}!void {
            const surface = self.getSurface(handle) orelse return error.SurfaceMissing;
            if (surface.drawable) |previous| previous.release();
            surface.drawable = objc.retainObject(drawable);
        }

        /// Have `command_buffer` present every drawable the frame drew into, and forget them. Whether
        /// there was one.
        pub fn presentDrawables(self: *Self, command_buffer: *metal.CommandBuffer) bool {
            var presented = false;
            var surfaces = self.surfaces.valueIterator();
            while (surfaces.next()) |surface| if (surface.drawable) |drawable| {
                command_buffer.presentDrawable(drawable);
                drawable.release();
                surface.drawable = null;
                presented = true;
            };
            return presented;
        }

        /// Forget the drawables a canceled frame was to draw into, or that were handed over and not
        /// drawn, unpresented.
        pub fn dropDrawables(self: *Self) void {
            var surfaces = self.surfaces.valueIterator();
            while (surfaces.next()) |surface| if (surface.drawable) |drawable| {
                drawable.release();
                surface.drawable = null;
            };
        }

        //############ Destruction ################################################################

        const Retired = union(enum) {
            buffer: Buffer(frames),
            texture: Texture,
            sampler: Sampler,
            offscreen_target: OffscreenTarget(frames),
            pipeline: Pipeline,
            compute_pipeline: ComputePipeline,
            pass_times: PassTimes(frames),
            counters: Counters(frames),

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
        };

        /// Room in `retired` for every resource alive and the one being made, so no destroy allocates.
        fn reserveRetirement(self: *Self) std.mem.Allocator.Error!void {
            const live = self.buffers.count() + self.textures.count() + self.samplers.count() +
                self.offscreen_targets.count() + self.pipelines.count() + self.compute_pipelines.count() + self.pass_times.count() + self.counters.count();
            try self.retired.reserve(self.allocator, live + 1);
        }

        /// Destroy what no submission can name any longer.
        pub fn releaseRetired(self: *Self, completed: Completed) void {
            const count = self.retired.countPassed(completed);
            for (self.retired.entries.items[0..count]) |entry| self.destroyRetired(entry.resource);
            self.retired.dropOldest(count);
        }

        pub fn resolveRetiredFrame(self: *Self, graphics: u64) void {
            self.retired.resolveFrame(graphics);
        }

        pub fn findRetiredHolding(self: *const Self, holding: Holding) ?Retire {
            return self.retired.findNewestSubmitted(switch (holding) {
                .texture_elements => &Retired.holdsTextureElements,
                .sampler_elements => &Retired.holdsSamplerElement,
            });
        }

        fn destroyRetired(self: *Self, retired: Retired) void {
            switch (retired) {
                .buffer => |buffer| {
                    switch (buffer.slots) {
                        .static => |allocation| self.evict(allocation),
                        .dynamic => |*allocations| for (allocations) |allocation| self.evict(allocation),
                    }
                    buffer.release();
                },
                .texture => |texture| {
                    // Handed back only now, so no frame still samples the element when it is handed out
                    // again. The element is left naming the released texture, which nothing reads.
                    self.global_tables.textures.give(self.allocator, texture.table_index, 1) catch |err| {
                        log.err("texture table element {} not reclaimed: {}", .{ texture.table_index, err });
                    };
                    self.evict(texture.texture);
                    texture.texture.release();
                },
                .sampler => |sampler| {
                    self.global_tables.samplers.give(self.allocator, sampler.table_index, 1) catch |err| {
                        log.err("sampler table element {} not reclaimed: {}", .{ sampler.table_index, err });
                    };
                    sampler.state.release();
                },
                .offscreen_target => |target| {
                    if (target.table_base) |base| {
                        self.global_tables.textures.give(self.allocator, base, frames) catch |err| {
                            log.err("offscreen table run at {} not reclaimed: {}", .{ base, err });
                        };
                    }
                    for (target.textures) |texture| {
                        self.evict(texture);
                        texture.release();
                    }
                },
                .pipeline => |pipeline| pipeline.destroy(),
                .compute_pipeline => |pipeline| pipeline.destroy(),
                .pass_times => |set| set.release(self.allocator),
                .counters => |set| {
                    for (set.buffers) |buffer| self.evict(buffer);
                    set.release(self.allocator);
                },
            }
        }

        //############ Writes #####################################################################

        const ActiveWrite = union(enum) {
            mapped_buffer: Gpu.Buffer.Handle,
            staged_buffer: struct {
                buffer_handle: Gpu.Buffer.Handle,
                offset: u64,
                staging: TransferContext.Staging,
            },
            staged_texture: struct {
                texture_handle: Gpu.Texture.Handle,
                write: TransferContext.TextureWrite,
            },
        };

        const ActiveWriteStore = utils.SlotMap(.gpu_write, ActiveWrite);

        fn hasOpenBufferWrite(self: *const Self, handle: Gpu.Buffer.Handle) bool {
            var it = self.active_writes.constIterator();
            while (it.next()) |entry| switch (entry.value.*) {
                .mapped_buffer => |mapped| if (mapped.eql(handle)) return true,
                .staged_buffer => |write| if (write.buffer_handle.eql(handle)) return true,
                .staged_texture => {},
            };
            return false;
        }

        fn hasOpenTextureWrite(self: *const Self, handle: Gpu.Texture.Handle) bool {
            var it = self.active_writes.constIterator();
            while (it.next()) |entry| switch (entry.value.*) {
                .mapped_buffer, .staged_buffer => {},
                .staged_texture => |write| if (write.texture_handle.eql(handle)) return true,
            };
            return false;
        }
    };
}

fn toMetalFilter(filter: Gpu.Sampler.Filter) metal.SamplerMinMagFilter {
    return switch (filter) {
        .nearest => .nearest,
        .linear => .linear,
    };
}

fn toMetalAddressMode(mode: Gpu.Sampler.AddressMode) metal.SamplerAddressMode {
    return switch (mode) {
        .repeat => .repeat,
        .mirrored_repeat => .mirror_repeat,
        .clamp_to_edge => .clamp_to_edge,
        .clamp_to_border => .clamp_to_border_color,
    };
}
