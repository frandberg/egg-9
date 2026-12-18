//! A canvas: a place an app draws, with a size, a pointer over it and the events about it, as whoever
//! runs the app provides it — a window and its surface when the runtime runs it, a panel of the
//! editor's UI when the editor plays it. An app declares its canvases and never creates one, so the
//! same app runs under any host; each host implements this interface for what it really gives.
//!
//! **Ask for `target` each frame; never keep it.** A host may replace what is behind it — a panel
//! makes a new offscreen target when it is resized — so a target held across frames may name a
//! destroyed image.

const math = @import("math");
const window = @import("window.zig");
const cursor = @import("cursor.zig");
const RenderTarget = @import("../rendering/render_target.zig").RenderTarget;
const boundary = @import("../boundary/boundary.zig");

const Canvas = @This();

/// What a canvas's calls can fail with: no target yet, or a window gone. One set, so an error crosses
/// a binary boundary by name (`core.boundary`).
pub const Error = error{ TargetMissing, WindowNotFound, OutOfMemory, Unexpected };

/// What this canvas's events name: an event whose `window` is this belongs to it. Unique per canvas
/// for as long as it lives — the runtime's window handle, or one its host minted.
id: window.Handle,
ctx: *anyopaque,
vtab: *const VTab,

/// What to render into this frame. `error.TargetMissing` while the host has none to give — the editor's
/// panel before it has had a size — so a host calls an app's `onRender` only when every canvas it
/// declared has one.
pub fn target(self: Canvas) Error!RenderTarget {
    return self.vtab.target(self.ctx) catch |err| return boundary.receive(Error, err);
}

/// The drawable area in **pixels** — what `target` is sized in, and what a camera fitting its view
/// to the canvas needs.
pub fn framebufferSize(self: Canvas) Error!math.Size2Du {
    return self.vtab.framebuffer_size(self.ctx) catch |err| return boundary.receive(Error, err);
}

/// The size in **screen coordinates** — the space cursor positions arrive in. Equal to
/// `framebufferSize` except on a high-DPI display.
pub fn windowSize(self: Canvas) Error!math.Size2Du {
    return self.vtab.window_size(self.ctx) catch |err| return boundary.receive(Error, err);
}

/// The pixel under `point`, a position in screen coordinates — a cursor's — scaled by
/// `framebufferSize / windowSize`, so a pick lands where the pointer is on a high-DPI display too.
/// Pixels count from the canvas's top-left, as its target is addressed (`Camera.pixelToWorld`).
pub fn pixelAt(self: Canvas, point: math.Vec2f) Error!math.Vec2f {
    return scaleToPixels(point, try self.windowSize(), try self.framebufferSize());
}

fn scaleToPixels(point: math.Vec2f, screen: math.Size2Du, pixels: math.Size2Du) math.Vec2f {
    if (screen.width == 0 or screen.height == 0) return point;
    return .{
        .x = point.x * @as(f32, @floatFromInt(pixels.width)) / @as(f32, @floatFromInt(screen.width)),
        .y = point.y * @as(f32, @floatFromInt(pixels.height)) / @as(f32, @floatFromInt(screen.height)),
    };
}

/// The display's scale: what text and UI measured in points multiply by. Not always
/// `framebufferSize / windowSize` — see `WindowSystem.Context.contentScale`.
pub fn contentScale(self: Canvas) Error!math.Vec2f {
    return self.vtab.content_scale(self.ctx) catch |err| return boundary.receive(Error, err);
}

/// Show, hide or capture the pointer over this canvas.
pub fn setCursorMode(self: Canvas, mode: cursor.CursorMode) Error!void {
    return self.vtab.set_cursor_mode(self.ctx, mode) catch |err| return boundary.receive(Error, err);
}

/// The pointer's shape while it is over this canvas.
pub fn setCursorShape(self: Canvas, shape: cursor.CursorShape) Error!void {
    return self.vtab.set_cursor_shape(self.ctx, shape) catch |err| return boundary.receive(Error, err);
}

/// Each entry takes only the context, which is the canvas and so knows its own window or panel; `id`
/// is for matching events, not for the implementation.
pub const VTab = struct {
    target: *const fn (*anyopaque) Error!RenderTarget,
    framebuffer_size: *const fn (*anyopaque) Error!math.Size2Du,
    window_size: *const fn (*anyopaque) Error!math.Size2Du,
    content_scale: *const fn (*anyopaque) Error!math.Vec2f,
    set_cursor_mode: *const fn (*anyopaque, cursor.CursorMode) Error!void,
    set_cursor_shape: *const fn (*anyopaque, cursor.CursorShape) Error!void,
};

test "a point in screen coordinates is the pixel it covers, twice as far on a 2x display" {
    const std = @import("std");
    try std.testing.expectEqual(math.Vec2f{ .x = 200, .y = 50 }, scaleToPixels(.{ .x = 100, .y = 25 }, .{ .width = 800, .height = 600 }, .{ .width = 1600, .height = 1200 }));
    try std.testing.expectEqual(math.Vec2f{ .x = 100, .y = 25 }, scaleToPixels(.{ .x = 100, .y = 25 }, .{ .width = 800, .height = 600 }, .{ .width = 800, .height = 600 }));
    // A canvas with no size yet: the point as it is, never a division by zero.
    try std.testing.expectEqual(math.Vec2f{ .x = 3, .y = 4 }, scaleToPixels(.{ .x = 3, .y = 4 }, .{ .width = 0, .height = 0 }, .{ .width = 0, .height = 0 }));
}
