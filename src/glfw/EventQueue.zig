const std = @import("std");
const core = @import("core");

const Event = core.WindowSystem.Event;

const EventQueue = @This();

allocator: std.mem.Allocator,
events: std.ArrayList(Event) = .empty,

pub fn init(allocator: std.mem.Allocator) EventQueue {
    return .{
        .allocator = allocator,
    };
}

pub fn deinit(self: *EventQueue) void {
    self.events.deinit(self.allocator);
}

pub fn push(self: *EventQueue, event: Event) void {
    self.events.append(self.allocator, event) catch @panic("OOM queueing a window system event");
}

/// Every event queued since the last take, in a slice `allocator` owns. On failure the events stay
/// queued for the next take.
pub fn takeEvents(self: *EventQueue, allocator: std.mem.Allocator) std.mem.Allocator.Error![]const Event {
    const events = try allocator.dupe(Event, self.events.items);
    self.events.clearRetainingCapacity();
    return events;
}
