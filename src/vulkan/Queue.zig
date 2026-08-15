const std = @import("std");
const vk = @import("vulkan");

const wsi = @import("window_system_integration.zig");

handle: vk.QueueProxy,
family_index: u32,
timeline: Timeline,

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

pub const SubmissionTicket = struct {
    semaphore: vk.Semaphore,
    value: u64,

    pub fn completedValue(self: SubmissionTicket, device: Device) !u64 {
        return try device.getSemaphoreCounterValue(self.semaphore);
    }

    pub fn state(self: SubmissionTicket, device: Device) !SubmissionState {
        if (self.semaphore == .null_handle) return .completed;
        return if (try self.completedValue(device) >= self.value) .completed else .in_flight;
    }

    pub fn isComplete(self: SubmissionTicket, device: Device) !bool {
        return try self.state(device) == .completed;
    }

    pub fn isBlocking(self: SubmissionTicket, device: Device) !bool {
        return try self.state(device) == .in_flight;
    }

    pub fn wait(self: SubmissionTicket, device: Device, timeout_ns: u64) !void {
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
            else => return error.TimelineWaitFailed,
        }
    }
};

pub const SubmissionState = enum {
    in_flight,
    completed,
};

pub const SubmissionTracker = struct {
    state: State = .idle,
    ticket: ?SubmissionTicket = null,
    post_submit: ?PostSubmit = null,

    pub const PostSubmit = struct {
        ctx: *anyopaque,
        callback: *const fn (ctx: *anyopaque) anyerror!void,
    };

    pub const State = enum {
        idle,
        recording,
        queued,
        submitted,
        cancelled,
    };

    pub fn beginRecording(self: *SubmissionTracker) !void {
        switch (self.state) {
            .idle, .cancelled => {
                self.ticket = null;
                self.state = .recording;
            },
            .submitted => return error.SubmissionTrackerStillSubmitted,
            .recording => return error.SubmissionTrackerAlreadyRecording,
            .queued => return error.SubmissionTrackerQueued,
        }
    }

    pub fn queueAssumeRecording(self: *SubmissionTracker) void {
        std.debug.assert(self.state == .recording);
        self.state = .queued;
    }

    fn submit(self: *SubmissionTracker, ticket: SubmissionTicket) !void {
        if (self.state != .queued) return error.SubmissionTrackerNotQueued;
        self.ticket = ticket;
        self.state = .submitted;
        if (self.post_submit) |post_submit| {
            try post_submit.callback(post_submit.ctx);
        }
    }

    pub fn cancel(self: *SubmissionTracker) void {
        switch (self.state) {
            .recording, .queued => {
                self.ticket = null;
                self.state = .cancelled;
            },
            else => {},
        }
    }

    pub fn resetIdle(self: *SubmissionTracker) void {
        self.ticket = null;
        self.state = .idle;
    }

    pub fn isIdle(self: *const SubmissionTracker) bool {
        return self.state == .idle;
    }

    pub fn waitAndReset(self: *SubmissionTracker, device: Device, timeout_ns: u64) !void {
        switch (self.state) {
            .idle => {},
            .cancelled => self.resetIdle(),
            .submitted => {
                const ticket = self.ticket orelse return error.SubmittedTrackerMissingTicket;
                try ticket.wait(device, timeout_ns);
                self.resetIdle();
            },
            .recording, .queued => return error.SubmissionTrackerPending,
        }
    }

    pub fn retireIfComplete(self: *SubmissionTracker, device: Device) !bool {
        switch (self.state) {
            .idle => return true,
            .cancelled => {
                self.resetIdle();
                return true;
            },
            .submitted => {
                const ticket = self.ticket orelse return error.SubmittedTrackerMissingTicket;
                if (try ticket.isBlocking(device)) return false;
                self.resetIdle();
                return true;
            },
            .recording, .queued => return error.SubmissionTrackerPending,
        }
    }
};

pub const BinaryWait = struct {
    semaphore: vk.Semaphore,
    stage: vk.PipelineStageFlags2,
};

pub const TimelineWait = struct {
    ticket: SubmissionTicket,
    stage: vk.PipelineStageFlags2 = .{ .all_commands_bit = true },
};

pub const Ref = struct {
    handle: vk.QueueProxy,
    family_index: u32,
};

const SubmitDesc = struct {
    command_buffers: []const vk.CommandBuffer,
    wait_binary: []const BinaryWait = &.{},
    wait_timeline: []const TimelineWait = &.{},
    signal_binary: []const vk.Semaphore = &.{},
};

pub const SubmissionBuilder = struct {
    allocator: std.mem.Allocator,
    trackers: std.ArrayList(*SubmissionTracker) = .empty,
    command_buffers: std.ArrayList(vk.CommandBuffer) = .empty,
    wait_binary: std.ArrayList(BinaryWait) = .empty,
    wait_timeline: std.ArrayList(TimelineWait) = .empty,
    signal_binary: std.ArrayList(vk.Semaphore) = .empty,
    submitted: bool = false,

    pub fn init(allocator: std.mem.Allocator) SubmissionBuilder {
        return .{
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *SubmissionBuilder) void {
        if (!self.submitted) self.cancelQueuedTrackers();
        self.trackers.deinit(self.allocator);
        self.command_buffers.deinit(self.allocator);
        self.wait_binary.deinit(self.allocator);
        self.wait_timeline.deinit(self.allocator);
        self.signal_binary.deinit(self.allocator);
    }

    pub fn trackSubmission(self: *SubmissionBuilder, tracker: *SubmissionTracker) !void {
        if (self.hasTracker(tracker)) {
            if (tracker.state != .queued) return error.SubmissionTrackerStateMismatch;
            return;
        }

        if (tracker.state != .recording) return error.SubmissionTrackerNotRecording;

        try self.trackers.append(self.allocator, tracker);
        tracker.queueAssumeRecording();
    }

    pub fn addCommandBuffer(self: *SubmissionBuilder, command_buffer: vk.CommandBuffer) !void {
        try self.command_buffers.append(self.allocator, command_buffer);
    }

    pub fn addBinaryWait(self: *SubmissionBuilder, wait: BinaryWait) !void {
        try self.wait_binary.append(self.allocator, wait);
    }

    pub fn addTimelineWait(self: *SubmissionBuilder, wait: TimelineWait) !void {
        try self.wait_timeline.append(self.allocator, wait);
    }

    pub fn addBinarySignal(self: *SubmissionBuilder, semaphore: vk.Semaphore) !void {
        try self.signal_binary.append(self.allocator, semaphore);
    }

    fn hasTracker(self: *const SubmissionBuilder, tracker: *const SubmissionTracker) bool {
        for (self.trackers.items) |tracked| {
            if (tracked == tracker) return true;
        }
        return false;
    }

    fn cancelQueuedTrackers(self: *SubmissionBuilder) void {
        for (self.trackers.items) |tracker| {
            tracker.cancel();
        }
    }
};

pub const Config = struct {
    graphics: bool,
    present: bool,
};

pub fn Queues(comptime config: Config) type {
    const max_queue_count = @as(usize, @intFromBool(config.graphics)) + @as(usize, @intFromBool(config.present));

    return struct {
        count: usize = 0,
        queues: [max_queue_count]Queue = undefined,

        graphics_index: if (config.graphics) u1 else void = if (config.graphics) 0 else {},
        present_index: if (config.present) u1 else void = if (config.present) 0 else {},

        const Self = @This();

        pub fn graphics(self: *Self) *Queue {
            if (!config.graphics) @compileError("graphics queue role is not enabled");
            return &self.queues[self.graphics_index];
        }

        pub fn graphicsRef(self: *const Self) Ref {
            if (!config.graphics) @compileError("graphics queue role is not enabled");
            return self.queues[self.graphics_index].ref();
        }

        pub fn present(self: *Self) *Queue {
            if (!config.present) @compileError("present queue role is not enabled");
            return &self.queues[self.present_index];
        }

        pub fn presentRef(self: *const Self) Ref {
            if (!config.present) @compileError("present queue role is not enabled");
            return self.queues[self.present_index].ref();
        }

        pub fn deinit(self: *Self, device: Device, vk_allocator: ?*const vk.AllocationCallbacks) void {
            for (self.queues[0..self.count]) |queue| {
                queue.deinit(device, vk_allocator);
            }
            self.count = 0;
        }

        fn addGraphics(self: *Self, device: Device, vk_allocator: ?*const vk.AllocationCallbacks, family_index: u32) !void {
            if (!config.graphics) @compileError("graphics queue role is not enabled");
            self.graphics_index = try self.queueIndex(device, vk_allocator, family_index);
        }

        fn addPresent(self: *Self, device: Device, vk_allocator: ?*const vk.AllocationCallbacks, family_index: u32) !void {
            if (!config.present) @compileError("present queue role is not enabled");
            self.present_index = try self.queueIndex(device, vk_allocator, family_index);
        }

        fn queueIndex(self: *Self, device: Device, vk_allocator: ?*const vk.AllocationCallbacks, family_index: u32) !u1 {
            if (self.findFamily(family_index)) |index| return index;

            if (self.count >= max_queue_count) return error.TooManyQueues;

            const index: u1 = @intCast(self.count);
            self.queues[index] = try Queue.init(device, vk_allocator, family_index);
            self.count += 1;
            return index;
        }

        fn findFamily(self: *const Self, family_index: u32) ?u1 {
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
    };
}

const Instance = vk.InstanceProxy;
const Device = vk.DeviceProxy;
const Queue = @This();

pub fn familyIsComplete(indices: FamilyIndices, required: Roles) bool {
    inline for (comptime std.meta.fieldNames(Roles)) |field| {
        if (@field(required, field) and @field(indices, field) == null) {
            return false;
        }
    }
    return true;
}

pub fn uniqueFamilyIndices(indices: FamilyIndices, required: Roles, allocator: std.mem.Allocator) ![]const u32 {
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

pub fn getQueueHandles(
    comptime config: Config,
    device: Device,
    vk_allocator: ?*const vk.AllocationCallbacks,
    family_indices: FamilyIndices,
    queue_roles: Roles,
) !Queues(config) {
    var queues: Queues(config) = .{};
    errdefer queues.deinit(device, vk_allocator);

    if (config.graphics and queue_roles.graphics) {
        try queues.addGraphics(device, vk_allocator, family_indices.graphics.?);
    }

    if (config.present and queue_roles.present) {
        try queues.addPresent(device, vk_allocator, family_indices.present.?);
    }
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

pub fn submit(self: *Queue, builder: *SubmissionBuilder) !void {
    if (builder.submitted) return error.SubmissionAlreadySubmitted;

    for (builder.trackers.items) |tracker| {
        if (tracker.state != .queued) return error.SubmissionTrackerNotQueued;
    }

    const signal_value = self.timeline.next_signal_value;
    try self.submitRecorded(builder.allocator, SubmitDesc{
        .command_buffers = builder.command_buffers.items,
        .wait_binary = builder.wait_binary.items,
        .wait_timeline = builder.wait_timeline.items,
        .signal_binary = builder.signal_binary.items,
    }, signal_value);
    self.timeline.next_signal_value += 1;

    const submission_ticket = SubmissionTicket{
        .semaphore = self.timeline.semaphore,
        .value = signal_value,
    };
    for (builder.trackers.items) |tracker| {
        try tracker.submit(submission_ticket);
    }
    builder.submitted = true;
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
            .stage_mask = .{ .all_commands_bit = true },
            .device_index = 0,
        };
        signal_index += 1;
    }

    signal_infos[signal_index] = .{
        .semaphore = self.timeline.semaphore,
        .value = signal_value,
        .stage_mask = .{ .all_commands_bit = true },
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
    wsi_support: wsi.Support,
) !FamilyIndices {
    const family_queue_roles = try getQueueFamilyRoles(
        allocator,
        instance,
        physical_device,
        wsi_support,
    );
    defer allocator.free(family_queue_roles);

    var best_indices: FamilyIndices = .{
        .graphics = null,
        .present = null,
    };
    var best_score: FamilyScore = .{
        .graphics = 0,
        .present = 0,
    };

    for (family_queue_roles, 0..) |queue_roles, i| {
        const score = calculateQueueFamilyScore(queue_roles);
        const index: u32 = @intCast(i);
        if (score.graphics > best_score.graphics) {
            best_score.graphics = score.graphics;
            best_indices.graphics = index;
        }
        if (score.present > best_score.present) {
            best_score.present = score.present;
            best_indices.present = index;
        }
    }
    return best_indices;
}

fn getQueueFamilyRoles(
    allocator: std.mem.Allocator,
    instance: Instance,
    physical_device: vk.PhysicalDevice,
    wsi_support: wsi.Support,
) ![]const Roles {
    var family_roles: std.ArrayList(Roles) = .empty;

    const queue_family_properties =
        try instance.getPhysicalDeviceQueueFamilyPropertiesAlloc(physical_device, allocator);
    defer allocator.free(queue_family_properties);

    for (queue_family_properties, 0..) |properties, index| {
        var roles: Roles = .{
            .graphics = false,
            .present = false,
        };
        if (properties.queue_flags.graphics_bit) {
            roles.graphics = true;
        }
        if (wsi_support.checkPhysicalDeviceSurfaceSupport(instance.handle, physical_device, @intCast(index))) {
            roles.present = true;
        }
        try family_roles.append(allocator, roles);
    }
    return family_roles.toOwnedSlice(allocator);
}

fn calculateQueueFamilyScore(capabilities: Roles) FamilyScore {
    var score = FamilyScore{
        .graphics = 0,
        .present = 0,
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
    return score;
}
