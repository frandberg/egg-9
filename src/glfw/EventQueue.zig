const std = @import("std");
const core = @import("core");

const Event = core.WindowSystem.Event;

const EventQueue = @This();

allocator: std.mem.Allocator,
events: std.ArrayList(Event) = .empty,
/// An event could not be queued for want of memory: the next take fails with it (`takeEvents`).
events_lost: bool = false,

pub fn init(allocator: std.mem.Allocator) EventQueue {
    return .{
        .allocator = allocator,
    };
}

pub fn deinit(self: *EventQueue) void {
    self.events.deinit(self.allocator);
}

/// Queue `event` for the next take. GLFW's callbacks cannot fail, so an event there is no memory for
/// is lost, and the next take says so.
pub fn push(self: *EventQueue, event: Event) void {
    self.events.append(self.allocator, event) catch {
        self.events_lost = true;
    };
}

/// Every event queued since the last take, in a slice `allocator` owns. On failure the events stay
/// queued for the next take. `error.OutOfMemory` as well, once, when an event since the last take could
/// not be queued and was lost.
pub fn takeEvents(self: *EventQueue, allocator: std.mem.Allocator) std.mem.Allocator.Error![]const Event {
    if (self.events_lost) {
        self.events_lost = false;
        return error.OutOfMemory;
    }
    const events = try allocator.dupe(Event, self.events.items);
    self.events.clearRetainingCapacity();
    return events;
}

test "an event there is no memory for is lost, the next take failing with it and the one after taking the rest" {
    var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = 0 });
    var queue: EventQueue = .init(failing.allocator());
    defer queue.events.deinit(queue.allocator);
    queue.push(.{ .window_focus_changed = .{ .window = .next(), .focused = true } });
    // Memory again: the next event is queued.
    queue.allocator = std.testing.allocator;
    queue.push(.window_quit);
    try std.testing.expectError(error.OutOfMemory, queue.takeEvents(std.testing.allocator));
    const events = try queue.takeEvents(std.testing.allocator);
    defer std.testing.allocator.free(events);
    try std.testing.expectEqual(@as(usize, 1), events.len);
    try std.testing.expect(events[0] == .window_quit);
}
