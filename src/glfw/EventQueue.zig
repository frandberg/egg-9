const std = @import("std");
const engine = @import("engine");

const Event = engine.WindowSystem.Event;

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
    self.events.append(self.allocator, event) catch unreachable;
}

pub fn getEvents(self: *EventQueue, allocator: std.mem.Allocator) []const Event {
    const events = self.events.toOwnedSlice(self.allocator) catch @panic("OOM");
    const duped_events = allocator.dupe(Event, events) catch @panic("OOM");
    self.allocator.free(events);
    return duped_events;
}
