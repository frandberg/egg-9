//! The Cocoa window system: windows, their events, the gamepads, the cursor and the clipboard behind
//! `core.WindowSystem.Context`, on AppKit through darwin-zig's bindings. AppKit is the main thread's,
//! and so is this: a program holds one, made once its application has launched (`application.run`).

const std = @import("std");
const core = @import("core");
const math = @import("math");
const darwin = @import("darwin");
const Window = @import("Window.zig");
const Gamepads = @import("Gamepads.zig");

const objc = darwin.objc;
const appkit = darwin.appkit;
const foundation = darwin.foundation;
const WindowSystem = core.WindowSystem;
const Event = WindowSystem.Event;
const WindowHandle = WindowSystem.WindowHandle;
const WindowSpec = WindowSystem.WindowSpec;

const Backend = @This();

const log = std.log.scoped(.cocoa);

allocator: std.mem.Allocator,
/// Each window made, by its handle.
windows: std.AutoArrayHashMapUnmanaged(WindowHandle, *Window) = .empty,
/// What happened since the last poll, in order.
events: std.ArrayList(Event) = .empty,
/// An event could not be queued for want of memory: the next poll fails with it (`pollEvents`).
events_lost: bool = false,
/// The clipboard's text as last read, which `clipboardText` hands out.
clipboard: std.ArrayList(u8) = .empty,
/// Hands each key's release with Command held to the key window: AppKit sends the view none.
key_up_monitor: ?*objc.Object,
/// Whether this backend hid the cursor: `[NSCursor hide]` counts, so each hide is undone once.
cursor_hidden: bool = false,
/// The gamepads, watched from the first window made: from there the backend does not move, which the
/// framework's calls rely on.
pads: Gamepads = .{},
pads_watched: bool = false,

/// What `init` fails with: nothing.
pub const InitError = error{};

pub fn init(allocator: std.mem.Allocator) InitError!Backend {
    // AppKit copies the block, so it may live on the stack.
    const forward = objc.Block(fn (?*appkit.Event) ?*appkit.Event).init(null, forwardCommandKeyUp);
    return .{
        .allocator = allocator,
        .key_up_monitor = appkit.Event.addLocalMonitorForEventsMatchingMask(.{ .key_up = true }, &forward),
    };
}

pub fn deinit(self: *Backend) void {
    for (self.windows.values()) |window| window.destroy();
    self.windows.deinit(self.allocator);
    if (self.key_up_monitor) |monitor| appkit.Event.removeMonitor(monitor);
    if (self.pads_watched) self.pads.stop(self.allocator);
    self.setCursorHidden(false);
    self.events.deinit(self.allocator);
    self.clipboard.deinit(self.allocator);
}

fn forwardCommandKeyUp(event: ?*appkit.Event) ?*appkit.Event {
    const key_up = event orelse return null;
    if (key_up.modifierFlags().command) {
        if (appkit.Application.sharedApplication().keyWindow()) |window| window.sendEvent(key_up);
    }
    return key_up;
}

pub fn windowSystemContext(self: *Backend) WindowSystem.Context {
    return .{ .ctx = self, .vtab = &vtab };
}

const vtab = core.boundary.implement(WindowSystem.Context.VTab, .{
    .create_window = &createWindow,
    .destroy_window = &destroyWindow,
    .set_cursor_mode = &setCursorMode,
    .framebuffer_size = &framebufferSize,
    .window_size = &windowSize,
    .content_scale = &contentScale,
    .set_cursor_shape = &setCursorShape,
    .clipboard_text = &clipboardText,
    .set_clipboard_text = &setClipboardText,
});

/// Every event since the last poll, in the order AppKit reported them, in a slice `allocator` owns.
/// When that allocation fails the events are kept for the next poll. AppKit's own run loop delivers
/// them, so polling takes what it has already delivered. `error.OutOfMemory` as well, once, when an
/// event since the last poll could not be queued and was lost; what was queued is kept for the next.
pub fn pollEvents(self: *Backend, allocator: std.mem.Allocator) std.mem.Allocator.Error![]const Event {
    if (self.events_lost) {
        self.events_lost = false;
        return error.OutOfMemory;
    }
    const events = try allocator.dupe(Event, self.events.items);
    self.events.clearRetainingCapacity();
    return events;
}

/// The gamepads' motors, as an app is handed them (`core.WindowSystem.Gamepads`).
pub fn gamepads(self: *Backend) WindowSystem.Gamepads {
    return self.pads.motors();
}

/// AppKit's window behind a handle, for what must call AppKit itself — a layer for its view.
/// `error.WindowNotFound` for a handle no window of this backend has.
pub fn nativeWindow(self: *const Backend, handle: WindowHandle) error{WindowNotFound}!*appkit.Window {
    const window = self.windows.get(handle) orelse return error.WindowNotFound;
    return window.ns_window;
}

/// Queue `event` for the next poll. AppKit's callbacks cannot fail, so an event there is no memory for
/// is lost, and the next poll says so.
pub fn push(self: *Backend, event: Event) void {
    self.events.append(self.allocator, event) catch {
        self.events_lost = true;
    };
}

test "an event there is no memory for is lost, the next poll failing with it and the one after taking the rest" {
    var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = 0 });
    var backend: Backend = .{ .allocator = failing.allocator(), .key_up_monitor = null };
    defer backend.events.deinit(backend.allocator);
    backend.push(.{ .window_focus_changed = .{ .window = .next(), .focused = true } });
    // Memory again: the next event is queued.
    backend.allocator = std.testing.allocator;
    backend.push(.window_quit);
    try std.testing.expectError(error.OutOfMemory, backend.pollEvents(std.testing.allocator));
    const events = try backend.pollEvents(std.testing.allocator);
    defer std.testing.allocator.free(events);
    try std.testing.expectEqual(@as(usize, 1), events.len);
    try std.testing.expect(events[0] == .window_quit);
}

/// Hide or show the cursor, once whatever the count of AppKit's.
pub fn setCursorHidden(self: *Backend, hidden: bool) void {
    if (hidden == self.cursor_hidden) return;
    if (hidden) appkit.Cursor.hide() else appkit.Cursor.unhide();
    self.cursor_hidden = hidden;
}

fn from(ctx: *anyopaque) *Backend {
    return @ptrCast(@alignCast(ctx));
}

fn findWindow(self: *Backend, handle: WindowHandle) !*Window {
    return self.windows.get(handle) orelse error.WindowNotFound;
}

fn createWindow(ctx: *anyopaque, spec: WindowSpec) !WindowHandle {
    const self = from(ctx);
    const handle = WindowHandle.next();
    try self.windows.ensureUnusedCapacity(self.allocator, 1);
    const pool = objc.autoreleasePoolPush();
    defer objc.autoreleasePoolPop(pool);
    self.windows.putAssumeCapacity(handle, try Window.create(self, handle, spec));
    if (!self.pads_watched) {
        self.pads.start(self);
        self.pads_watched = true;
    }
    return handle;
}

fn destroyWindow(ctx: *anyopaque, handle: WindowHandle) void {
    const self = from(ctx);
    const window = self.windows.fetchSwapRemove(handle) orelse {
        log.warn("Attempted to destroy non-existent window: {f}", .{handle});
        return;
    };
    const pool = objc.autoreleasePoolPush();
    defer objc.autoreleasePoolPop(pool);
    window.value.destroy();
}

fn setCursorMode(ctx: *anyopaque, handle: WindowHandle, mode: WindowSystem.CursorMode) !void {
    (try from(ctx).findWindow(handle)).setCursorMode(mode);
}

fn framebufferSize(ctx: *anyopaque, handle: WindowHandle) !math.Size2Du {
    return (try from(ctx).findWindow(handle)).framebufferSize();
}

fn windowSize(ctx: *anyopaque, handle: WindowHandle) !math.Size2Du {
    return (try from(ctx).findWindow(handle)).windowSize();
}

fn contentScale(ctx: *anyopaque, handle: WindowHandle) !math.Vec2f {
    return (try from(ctx).findWindow(handle)).contentScale();
}

fn setCursorShape(ctx: *anyopaque, handle: WindowHandle, shape: WindowSystem.CursorShape) !void {
    (try from(ctx).findWindow(handle)).setCursorShape(shape);
}

/// The general pasteboard's text, copied: what AppKit returns lives only as long as its pool.
fn clipboardText(ctx: *anyopaque, _: WindowHandle) ?[:0]const u8 {
    const self = from(ctx);
    const pool = objc.autoreleasePoolPush();
    defer objc.autoreleasePoolPop(pool);
    const text = appkit.Pasteboard.generalPasteboard().stringForType(appkit.pasteboard_type_string) orelse return null;
    const bytes = objc.stringSlice(text);
    self.clipboard.clearRetainingCapacity();
    self.clipboard.ensureTotalCapacity(self.allocator, bytes.len + 1) catch return null;
    self.clipboard.appendSliceAssumeCapacity(bytes);
    self.clipboard.appendAssumeCapacity(0);
    return self.clipboard.items[0..bytes.len :0];
}

fn setClipboardText(_: *anyopaque, _: WindowHandle, text: [:0]const u8) void {
    const pool = objc.autoreleasePoolPush();
    defer objc.autoreleasePoolPop(pool);
    const pasteboard = appkit.Pasteboard.generalPasteboard();
    _ = pasteboard.clearContents();
    if (!pasteboard.setString(@as([]const u8, text), appkit.pasteboard_type_string)) log.warn("the clipboard refused the text", .{});
}
