const std = @import("std");
const vk = @import("vulkan");

const Wsi = @import("Wsi.zig");

handle: vk.QueueProxy,
family_index: u32,
timeline: Timeline,

pub const TransferQueuePreference = enum { dedicated, graphics };

const env_transfer_queue = "EGG9_TRANSFER_QUEUE";

/// Which queue family uploads are submitted on.
///
/// `dedicated` (the default) prefers a family that transfers but does not render — separate DMA
/// hardware, so copies overlap rendering instead of making the graphics queue stop and wait.
/// Capability is not what this decides: every graphics and compute family supports transfer too.
///
/// `graphics` forces uploads onto the graphics family. That is what happens anyway where no
/// dedicated family exists, so forcing it *on hardware that has one* is how the shared-family path
/// gets exercised somewhere other than a machine with no choice.
///
/// Read from `EGG9_TRANSFER_QUEUE`, `dedicated` when it is unset; any other value is
/// `error.TransferQueuePreferenceInvalid`.
pub fn readTransferQueuePreference(environ: *std.process.Environ.Map) error{TransferQueuePreferenceInvalid}!TransferQueuePreference {
    const raw = environ.get(env_transfer_queue) orelse return .dedicated;
    const trimmed = std.mem.trim(u8, raw, " \t");

    return std.meta.stringToEnum(TransferQueuePreference, trimmed) orelse
        error.TransferQueuePreferenceInvalid;
}

pub const Timeline = struct {
    semaphore: vk.Semaphore,
    next_signal_value: u64 = 1,

    fn init(device: Device, vk_allocator: ?*const vk.AllocationCallbacks) !Timeline {
        const timeline_info = vk.SemaphoreTypeCreateInfo{
            .semaphore_type = .timeline,
            .initial_value = 0,
        };

        const create_info = vk.SemaphoreCreateInfo{
            .p_next = &timeline_info,
        };

        return .{
            .semaphore = try device.createSemaphore(&create_info, vk_allocator),
            .next_signal_value = 1,
        };
    }

    fn deinit(self: Timeline, device: Device, vk_allocator: ?*const vk.AllocationCallbacks) void {
        device.destroySemaphore(self.semaphore, vk_allocator);
    }
};

pub const SubmissionState = enum { in_flight, completed };

/// What waiting on a timeline fails with: Vulkan's wait and counter query, and a wait that timed out
/// (`error.TimelineWaitTimeout` — a device that stopped making progress, which only the driver causes).
pub const WaitError = vk.DeviceWrapper.WaitSemaphoresError || vk.DeviceWrapper.GetSemaphoreCounterValueError || error{TimelineWaitTimeout};

pub const SubmissionTicket = struct {
    semaphore: vk.Semaphore,
    value: u64,

    pub fn queryCompletedValue(self: SubmissionTicket, device: Device) vk.DeviceWrapper.GetSemaphoreCounterValueError!u64 {
        return try device.getSemaphoreCounterValue(self.semaphore);
    }

    pub fn queryState(self: SubmissionTicket, device: Device) vk.DeviceWrapper.GetSemaphoreCounterValueError!SubmissionState {
        if (self.semaphore == .null_handle) return .completed;
        return if (try self.queryCompletedValue(device) >= self.value) .completed else .in_flight;
    }

    pub fn isBlocking(self: SubmissionTicket, device: Device) vk.DeviceWrapper.GetSemaphoreCounterValueError!bool {
        return try self.queryState(device) == .in_flight;
    }

    pub fn wait(self: SubmissionTicket, device: Device, timeout_ns: u64) WaitError!void {
        if (self.semaphore == .null_handle) return;

        const semaphore = self.semaphore;
        const value = self.value;
        const wait_info = vk.SemaphoreWaitInfo{
            .semaphore_count = 1,
            .p_semaphores = @ptrCast(&semaphore),
            .p_values = @ptrCast(&value),
        };

        const result = try device.waitSemaphores(&wait_info, timeout_ns);
        switch (result) {
            .success => {},
            .timeout => return error.TimelineWaitTimeout,
            else => unreachable, // The binding returns no other success code.
        }
    }
};

pub const BinaryWait = struct {
    semaphore: vk.Semaphore,
    stage: vk.PipelineStageFlags2,
};

pub const TimelineWait = struct {
    ticket: SubmissionTicket,
    stage: vk.PipelineStageFlags2 = .{ .all_commands = true },
};

pub const Ref = struct {
    handle: vk.QueueProxy,
    family_index: u32,
};

/// One submission, composed by whichever system owns the work.
///
/// A plain description, not a builder: the systems that submit — render frames, upload batches —
/// each compose their own and get a ticket back (`src/vulkan/CLAUDE.md`).
pub const SubmitDesc = struct {
    command_buffers: []const vk.CommandBuffer,
    wait_binary: []const BinaryWait = &.{},
    wait_timeline: []const TimelineWait = &.{},
    signal_binary: []const vk.Semaphore = &.{},
};

/// One queue per family the roles `cfg` names land on.
pub fn Queues(comptime cfg: Roles) type {
    const max_queue_count = @as(usize, @intFromBool(cfg.graphics)) +
        @as(usize, @intFromBool(cfg.present)) +
        @as(usize, @intFromBool(cfg.transfer));

    // Roles that land on the same family share one `Queue`, so this indexes the deduplicated set.
    const Index = std.math.IntFittingRange(0, if (max_queue_count == 0) 0 else max_queue_count - 1);

    return struct {
        count: usize = 0,
        queues: [max_queue_count]Queue = undefined,

        graphics_index: if (cfg.graphics) Index else void = if (cfg.graphics) 0 else {},
        present_index: if (cfg.present) Index else void = if (cfg.present) 0 else {},
        transfer_index: if (cfg.transfer) Index else void = if (cfg.transfer) 0 else {},

        const Self = @This();

        pub fn graphics(self: *Self) *Queue {
            if (!cfg.graphics) @compileError("graphics queue role is not enabled");
            return &self.queues[self.graphics_index];
        }

        pub fn graphicsRef(self: *const Self) Ref {
            if (!cfg.graphics) @compileError("graphics queue role is not enabled");
            return self.queues[self.graphics_index].ref();
        }

        pub fn presentRef(self: *const Self) Ref {
            if (!cfg.present) @compileError("present queue role is not enabled");
            return self.queues[self.present_index].ref();
        }

        pub fn transfer(self: *Self) *Queue {
            if (!cfg.transfer) @compileError("transfer queue role is not enabled");
            return &self.queues[self.transfer_index];
        }

        pub fn transferRef(self: *const Self) Ref {
            if (!cfg.transfer) @compileError("transfer queue role is not enabled");
            return self.queues[self.transfer_index].ref();
        }

        /// Whether transfers land on a different family than graphics. Decides whether staged
        /// resources need concurrent sharing, and whether a cross-queue dependency is real.
        pub fn isTransferDedicated(self: *const Self) bool {
            if (!cfg.transfer or !cfg.graphics) return false;
            return self.queues[self.transfer_index].family_index != self.queues[self.graphics_index].family_index;
        }

        pub fn deinit(self: *Self, device: Device, vk_allocator: ?*const vk.AllocationCallbacks) void {
            for (self.queues[0..self.count]) |queue| {
                queue.deinit(device, vk_allocator);
            }
            self.count = 0;
        }

        fn addGraphics(self: *Self, device: Device, vk_allocator: ?*const vk.AllocationCallbacks, family_index: u32) !void {
            if (!cfg.graphics) @compileError("graphics queue role is not enabled");
            self.graphics_index = try self.queueIndex(device, vk_allocator, family_index);
        }

        fn addPresent(self: *Self, device: Device, vk_allocator: ?*const vk.AllocationCallbacks, family_index: u32) !void {
            if (!cfg.present) @compileError("present queue role is not enabled");
            self.present_index = try self.queueIndex(device, vk_allocator, family_index);
        }

        fn addTransfer(self: *Self, device: Device, vk_allocator: ?*const vk.AllocationCallbacks, family_index: u32) !void {
            if (!cfg.transfer) @compileError("transfer queue role is not enabled");
            self.transfer_index = try self.queueIndex(device, vk_allocator, family_index);
        }

        fn queueIndex(self: *Self, device: Device, vk_allocator: ?*const vk.AllocationCallbacks, family_index: u32) !Index {
            if (self.findFamily(family_index)) |index| return index;

            // One queue per role at most, and each role is added once.
            std.debug.assert(self.count < max_queue_count);

            const index: Index = @intCast(self.count);
            self.queues[index] = try Queue.init(device, vk_allocator, family_index);
            self.count += 1;
            return index;
        }

        fn findFamily(self: *const Self, family_index: u32) ?Index {
            for (self.queues[0..self.count], 0..) |queue, index| {
                if (queue.family_index == family_index) return @intCast(index);
            }
            return null;
        }
    };
}
pub const FamilyIndices = RoleStruct(?u32);
pub const FamilyScore = RoleStruct(u32);
pub const Roles = RoleStruct(bool);

fn RoleStruct(comptime T: type) type {
    return struct {
        graphics: T,
        present: T,
        transfer: T,
    };
}

const Instance = vk.InstanceProxy;
const Device = vk.DeviceProxy;
const Queue = @This();

pub fn hasEveryRole(indices: FamilyIndices, required: Roles) bool {
    inline for (comptime std.meta.fieldNames(Roles)) |field| {
        if (@field(required, field) and @field(indices, field) == null) {
            return false;
        }
    }
    return true;
}

pub fn collectUniqueFamilyIndices(indices: FamilyIndices, required: Roles, allocator: std.mem.Allocator) std.mem.Allocator.Error![]const u32 {
    var set: std.array_hash_map.Auto(u32, void) = .empty;
    defer set.deinit(allocator);

    inline for (comptime std.meta.fieldNames(Roles)) |field| {
        if (@field(required, field)) {
            if (@field(indices, field)) |index| {
                try set.put(allocator, index, {});
            }
        }
    }
    const indices_slice = try allocator.alloc(u32, set.keys().len);
    @memcpy(indices_slice, set.keys());
    return indices_slice;
}

pub fn collectQueueHandles(
    comptime roles: Roles,
    device: Device,
    vk_allocator: ?*const vk.AllocationCallbacks,
    family_indices: FamilyIndices,
) vk.DeviceWrapper.CreateSemaphoreError!Queues(roles) {
    var queues: Queues(roles) = .{};
    errdefer queues.deinit(device, vk_allocator);

    if (roles.graphics) try queues.addGraphics(device, vk_allocator, family_indices.graphics.?);
    if (roles.present) try queues.addPresent(device, vk_allocator, family_indices.present.?);
    if (roles.transfer) try queues.addTransfer(device, vk_allocator, family_indices.transfer.?);
    return queues;
}

fn init(device: Device, vk_allocator: ?*const vk.AllocationCallbacks, family_index: u32) !Queue {
    const queue = device.getDeviceQueue(family_index, 0);
    return .{
        .handle = .init(queue, device.wrapper),
        .family_index = family_index,
        .timeline = try Timeline.init(device, vk_allocator),
    };
}

pub fn deinit(self: Queue, device: Device, vk_allocator: ?*const vk.AllocationCallbacks) void {
    self.timeline.deinit(device, vk_allocator);
}

pub fn ref(self: *const Queue) Ref {
    return .{
        .handle = self.handle,
        .family_index = self.family_index,
    };
}

pub fn submit(self: *Queue, allocator: std.mem.Allocator, desc: SubmitDesc) (std.mem.Allocator.Error || vk.DeviceWrapper.QueueSubmit2Error)!SubmissionTicket {
    const signal_value = self.timeline.next_signal_value;
    try self.submitRecorded(allocator, desc, signal_value);
    self.timeline.next_signal_value += 1;

    return .{ .semaphore = self.timeline.semaphore, .value = signal_value };
}

/// The value this queue's timeline has reached. Everything submitted with a value at or below this
/// has finished on the GPU.
pub fn queryCompletedValue(self: *const Queue, device: Device) vk.DeviceWrapper.GetSemaphoreCounterValueError!u64 {
    return try device.getSemaphoreCounterValue(self.timeline.semaphore);
}

/// The value the *next* submission on this queue will signal. Work recorded now is covered by it,
/// which is how a caller can name an upload before it has been submitted.
pub fn pendingValue(self: *const Queue) u64 {
    return self.timeline.next_signal_value;
}

pub fn timelineSemaphore(self: *const Queue) vk.Semaphore {
    return self.timeline.semaphore;
}

fn submitRecorded(self: *Queue, allocator: std.mem.Allocator, desc: SubmitDesc, signal_value: u64) !void {
    const command_infos = try allocator.alloc(vk.CommandBufferSubmitInfo, desc.command_buffers.len);
    defer allocator.free(command_infos);

    for (desc.command_buffers, command_infos) |cmd_buffer, *cmd_info| {
        cmd_info.* = .{
            .command_buffer = cmd_buffer,
            .device_mask = 0,
        };
    }

    const wait_count = desc.wait_binary.len + desc.wait_timeline.len;
    const wait_infos = try allocator.alloc(vk.SemaphoreSubmitInfo, wait_count);
    defer allocator.free(wait_infos);

    var wait_index: usize = 0;
    for (desc.wait_binary) |wait_binary| {
        wait_infos[wait_index] = .{
            .semaphore = wait_binary.semaphore,
            .value = 0,
            .stage_mask = wait_binary.stage,
            .device_index = 0,
        };
        wait_index += 1;
    }
    for (desc.wait_timeline) |wait_timeline| {
        wait_infos[wait_index] = .{
            .semaphore = wait_timeline.ticket.semaphore,
            .value = wait_timeline.ticket.value,
            .stage_mask = wait_timeline.stage,
            .device_index = 0,
        };
        wait_index += 1;
    }

    const signal_count = desc.signal_binary.len + 1;
    const signal_infos = try allocator.alloc(vk.SemaphoreSubmitInfo, signal_count);
    defer allocator.free(signal_infos);

    var signal_index: usize = 0;
    for (desc.signal_binary) |semaphore| {
        signal_infos[signal_index] = .{
            .semaphore = semaphore,
            .value = 0,
            .stage_mask = .{ .all_commands = true },
            .device_index = 0,
        };
        signal_index += 1;
    }

    signal_infos[signal_index] = .{
        .semaphore = self.timeline.semaphore,
        .value = signal_value,
        .stage_mask = .{ .all_commands = true },
        .device_index = 0,
    };

    const submit_info = vk.SubmitInfo2{
        .wait_semaphore_info_count = @intCast(wait_infos.len),
        .p_wait_semaphore_infos = if (wait_infos.len == 0) null else wait_infos.ptr,
        .command_buffer_info_count = @intCast(command_infos.len),
        .p_command_buffer_infos = if (command_infos.len == 0) null else command_infos.ptr,
        .signal_semaphore_info_count = @intCast(signal_infos.len),
        .p_signal_semaphore_infos = signal_infos.ptr,
    };

    try self.handle.submit2(&.{submit_info}, .null_handle);
}

pub fn findFamilyIndices(
    allocator: std.mem.Allocator,
    instance: Instance,
    physical_device: vk.PhysicalDevice,
    wsi: ?Wsi,
    transfer_preference: TransferQueuePreference,
) std.mem.Allocator.Error!FamilyIndices {
    const family_capabilities = try findFamilyCapabilities(
        allocator,
        instance,
        physical_device,
        wsi,
    );
    defer allocator.free(family_capabilities);

    var best_indices: FamilyIndices = .{
        .graphics = null,
        .present = null,
        .transfer = null,
    };
    var best_score: FamilyScore = .{
        .graphics = 0,
        .present = 0,
        .transfer = 0,
    };

    for (family_capabilities, 0..) |capabilities, i| {
        const score = scoreFamily(capabilities, transfer_preference);
        const index: u32 = @intCast(i);
        if (score.graphics > best_score.graphics) {
            best_score.graphics = score.graphics;
            best_indices.graphics = index;
        }
        if (score.present > best_score.present) {
            best_score.present = score.present;
            best_indices.present = index;
        }
        if (score.transfer > best_score.transfer) {
            best_score.transfer = score.transfer;
            best_indices.transfer = index;
        }
    }
    return best_indices;
}

/// What a queue family can do, as the scoring reads it.
const FamilyCapabilities = struct {
    graphics: bool,
    compute: bool,
    /// The transfer bit, or graphics or compute, which imply it.
    transfer: bool,
    present: bool,
};

fn findFamilyCapabilities(
    allocator: std.mem.Allocator,
    instance: Instance,
    physical_device: vk.PhysicalDevice,
    wsi: ?Wsi,
) ![]const FamilyCapabilities {
    const queue_family_properties =
        try instance.getPhysicalDeviceQueueFamilyPropertiesAlloc(physical_device, allocator);
    defer allocator.free(queue_family_properties);

    const capabilities = try allocator.alloc(FamilyCapabilities, queue_family_properties.len);
    for (queue_family_properties, capabilities, 0..) |properties, *out, index| {
        const flags = properties.queue_flags;
        out.* = .{
            .graphics = flags.graphics,
            .compute = flags.compute,
            // Graphics and compute families implicitly support transfer even without the bit set.
            .transfer = flags.transfer or flags.graphics or flags.compute,
            .present = if (wsi) |window_system|
                window_system.supportsPresentation(instance.handle, physical_device, @intCast(index))
            else
                false,
        };
    }
    return capabilities;
}

/// How well a family suits each role; the highest-scoring family takes it.
///
/// For uploads under `.dedicated`, a family that transfers and neither renders nor computes is the
/// DMA engine, copying in parallel with rendering, and ranks first; a compute family ranks next, apart
/// from rendering though it shares the shader cores; the graphics family last. Under `.graphics` the
/// graphics family ranks first. Where no family but graphics transfers (MoltenVK, many integrated
/// GPUs) both settings land on it.
fn scoreFamily(capabilities: FamilyCapabilities, transfer_preference: TransferQueuePreference) FamilyScore {
    var score = FamilyScore{
        .graphics = 0,
        .present = 0,
        .transfer = 0,
    };
    if (capabilities.graphics) {
        score.graphics += 1;
        if (capabilities.present) {
            score.graphics += 1;
            score.present += 1;
        }
    }
    if (capabilities.present) {
        score.present += 1;
    }
    if (capabilities.transfer) {
        score.transfer += 1;
        switch (transfer_preference) {
            .dedicated => if (!capabilities.graphics) {
                score.transfer += if (capabilities.compute) 1 else 2;
            },
            .graphics => if (capabilities.graphics) {
                score.transfer += 2;
            },
        }
    }
    return score;
}

test "uploads prefer a transfer-only family, then a compute one, then graphics — or graphics when asked" {
    const graphics: FamilyCapabilities = .{ .graphics = true, .compute = true, .transfer = true, .present = true };
    const compute: FamilyCapabilities = .{ .graphics = false, .compute = true, .transfer = true, .present = false };
    const transfer_only: FamilyCapabilities = .{ .graphics = false, .compute = false, .transfer = true, .present = false };

    const dedicated_dma = scoreFamily(transfer_only, .dedicated).transfer;
    const dedicated_compute = scoreFamily(compute, .dedicated).transfer;
    const dedicated_graphics = scoreFamily(graphics, .dedicated).transfer;
    try std.testing.expect(dedicated_dma > dedicated_compute);
    try std.testing.expect(dedicated_compute > dedicated_graphics);

    // Listed in any order, `.graphics` must still land on the graphics family.
    try std.testing.expect(scoreFamily(graphics, .graphics).transfer > scoreFamily(compute, .graphics).transfer);
    try std.testing.expect(scoreFamily(graphics, .graphics).transfer > scoreFamily(transfer_only, .graphics).transfer);
}

test "a transfer queue preference is read from the environment, dedicated when unset, and refused when unknown" {
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    try std.testing.expectEqual(.dedicated, try readTransferQueuePreference(&environ));
    try environ.put(env_transfer_queue, " graphics\t");
    try std.testing.expectEqual(.graphics, try readTransferQueuePreference(&environ));
    try environ.put(env_transfer_queue, "compute");
    try std.testing.expectError(error.TransferQueuePreferenceInvalid, readTransferQueuePreference(&environ));
}
