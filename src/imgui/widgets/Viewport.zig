//! A scene in a window of the UI: an offscreen target the size of a dockable window, which a renderer
//! draws into and the window shows with `ig.image` — and every mapping between the window and the
//! target's pixels (`Rect`, `toPixel`, `toScreen`), so input over the image reaches the scene. The
//! scene is a window like any other, docked, tabbed and sized with the rest of the UI.
//!
//! Each frame: `applyResize` between frames, `show` inside the window (begun with `window_flags`),
//! then render the scene into `renderTarget()` before `Gui.render`.
//!
//! **It is also a canvas another app can be handed** (`asCanvas`): an app hosting another — a game
//! played inside a tool — shows it here, and the hosted app draws into the target, reads the
//! viewport's sizes and asks for its cursor as it would of a window. `mapEvent` turns the host
//! window's events into the hosted app's.
//!
//! Coordinates: "ImGui's coordinates" are the host canvas's screen coordinates — points, not pixels
//! — in which ImGui places everything; "pixels" are the target's.

const std = @import("std");
const engine = @import("egg-9");
const core = @import("core");
const Gui = @import("../Gui.zig");
const Platform = @import("../gui/Platform.zig");

const ig = @import("dear_imgui");
const math = engine.math;
const Gpu = engine.Gpu;
const WindowSystem = engine.WindowSystem;

const Viewport = @This();

gpu: Gpu.Context,
/// What this viewport's events name, as a canvas: minted here, since it is not a window of its own.
id: WindowSystem.WindowHandle,
/// The target's color format: the UI's own (`Gui.canvasFormat`), so an sRGB surface shows an sRGB
/// target and nothing is encoded twice.
format: Gpu.Format.Color,
target: ?Gpu.OffscreenTarget.Handle = null,
/// The target's size in pixels — what the scene is rendered at and what the camera's conversions take.
size: math.Size2Du = .{ .width = 0, .height = 0 },
resize: Resize = .{},
/// Where the image was drawn, in ImGui's coordinates. Updated each frame by `show`.
rect: Rect = .{ .min = .{ .x = 0, .y = 0 }, .size = .{ .x = 0, .y = 0 } },
/// The image under the cursor, and the window holding the keyboard — as of the last `show`, since
/// events arrive before the next frame's UI is built.
hovered: bool = false,
focused: bool = false,
/// The ratio of the target's pixels to ImGui's coordinates, and the display's scale — as of the last
/// `show`, for an app reading this as its canvas.
framebuffer_scale: math.Vec2f = .{ .x = 1, .y = 1 },
content_scale: math.Vec2f = .{ .x = 1, .y = 1 },
/// What an app shown here asked the pointer to be, applied while it is over the image; `null` and
/// `false` while nothing has asked (`releaseCursor`).
cursor_shape: ?WindowSystem.CursorShape = null,
cursor_hidden: bool = false,

/// No target until the first `show` has measured the window and `applyResize` has made one. `format`
/// should be `Gui.canvasFormat`: a target in another encoding shows washed out or too dark.
pub fn init(gpu: Gpu.Context, format: Gpu.Format.Color) Viewport {
    return .{ .gpu = gpu, .format = format, .id = .next() };
}

pub fn deinit(self: *Viewport) void {
    if (self.target) |target| self.gpu.destroyOffscreenTarget(target);
}

/// Where the scene renders this frame, or `null` before the window has had a size.
pub fn renderTarget(self: *const Viewport) ?engine.rendering.RenderTarget {
    return .{ .offscreen = self.target orelse return null };
}

/// Make the target the size the window asked for, once it has held that size long enough (`Resize`).
///
/// **Between frames only — `onUpdate`.** A frame takes the target once (`renderTarget`) and draws into
/// it; replaced in its middle, the frame's later draws would name a handle that no longer exists.
pub fn applyResize(self: *Viewport) Gpu.Context.Error!void {
    // The first size is taken at once; there is nothing to show until it is.
    const wanted = if (self.target == null) self.resize.wanted else self.resize.settled() orelse return;
    if (wanted.width == 0 or wanted.height == 0) return;
    if (self.target != null and wanted.width == self.size.width and wanted.height == self.size.height) return;
    // The replacement before the old one goes, so a failure leaves the view at its old size.
    // Readable, so a host can copy out what an app hosted here drew — a capture it asked for.
    const replacement = try self.gpu.createOffscreenTarget(.{ .size = wanted, .format = .{ .color = self.format }, .sampled = true, .readable = true });
    if (self.target) |old| self.gpu.destroyOffscreenTarget(old);
    self.target = replacement;
    self.size = wanted;
}

/// Inside the viewport window: measure it, draw the image over all of it, and note where the image is
/// and whether it has the cursor and the keyboard.
pub fn show(self: *Viewport, gui: *Gui) void {
    const avail = ig.getContentRegionAvail();
    const scale = ig.getIO().?.display_framebuffer_scale;
    self.resize.want(.{
        .width = @intFromFloat(@max(avail.x * scale.x, 0)),
        .height = @intFromFloat(@max(avail.y * scale.y, 0)),
    });
    const min = ig.getCursorScreenPos();
    self.rect = .{ .min = .{ .x = min.x, .y = min.y }, .size = .{ .x = avail.x, .y = avail.y } };
    // While a new size settles, the old image is shown stretched to the new rectangle — mappings use
    // the rectangle and the target's own size, so input stays right meanwhile.
    if (self.target) |target| ig.image(gui.imageRef(target), avail) else ig.dummy(avail);
    self.hovered = ig.isWindowHovered(.{});
    self.focused = ig.isWindowFocused(.{});
    self.framebuffer_scale = .{ .x = scale.x, .y = scale.y };
    self.content_scale = gui.content_scale;
    if (self.hovered) {
        if (self.cursor_hidden) {
            ig.setMouseCursor(.none);
        } else if (self.cursor_shape) |shape| ig.setMouseCursor(Platform.imguiCursor(shape));
    }
}

/// This viewport as a canvas an app is handed. The app draws into the target and reads the target's
/// size as its framebuffer's; `windowSize` is that size in ImGui's coordinates, the space `mapEvent`
/// puts the cursor in. Its cursor requests hold while the pointer is over the image — a captured
/// pointer is hidden, not locked, since the UI around it still needs the pointer. The canvas's
/// `target` is `error.TargetMissing` until `applyResize` has made one, and is asked for each frame, since a
/// resize replaces it. The viewport must outlive the canvas; call `releaseCursor` when the app goes.
pub fn asCanvas(self: *Viewport) WindowSystem.Canvas {
    return .{ .id = self.id, .ctx = self, .vtab = &canvas_vtab };
}

/// Forget what an app shown here asked of the pointer — it has gone.
pub fn releaseCursor(self: *Viewport) void {
    self.cursor_shape = null;
    self.cursor_hidden = false;
}

/// An event from the host's window as the app shown here sees it: about this canvas, with a cursor
/// position from the image's top-left in screen coordinates (`Input`'s units), wherever the window is.
pub fn mapEvent(self: *const Viewport, event: WindowSystem.Event) WindowSystem.Event {
    var mapped = event.retarget(self.id);
    switch (mapped) {
        .cursor_moved => |*moved| {
            const pixel = self.pixelAt(moved.position);
            moved.position = .{ .x = pixel.x / self.framebuffer_scale.x, .y = pixel.y / self.framebuffer_scale.y };
        },
        else => {},
    }
    return mapped;
}

const canvas_vtab = core.boundary.implement(WindowSystem.Canvas.VTab, .{
    .target = &canvasTarget,
    .framebuffer_size = &canvasFramebufferSize,
    .window_size = &canvasWindowSize,
    .content_scale = &canvasContentScale,
    .set_cursor_mode = &canvasSetCursorMode,
    .set_cursor_shape = &canvasSetCursorShape,
});

fn viewportOf(ctx: *anyopaque) *Viewport {
    return @ptrCast(@alignCast(ctx));
}

fn canvasTarget(ctx: *anyopaque) !engine.rendering.RenderTarget {
    return viewportOf(ctx).renderTarget() orelse error.TargetMissing;
}

fn canvasFramebufferSize(ctx: *anyopaque) !math.Size2Du {
    return viewportOf(ctx).size;
}

fn canvasWindowSize(ctx: *anyopaque) !math.Size2Du {
    const self = viewportOf(ctx);
    return .{
        .width = @intFromFloat(@as(f32, @floatFromInt(self.size.width)) / self.framebuffer_scale.x),
        .height = @intFromFloat(@as(f32, @floatFromInt(self.size.height)) / self.framebuffer_scale.y),
    };
}

fn canvasContentScale(ctx: *anyopaque) !math.Vec2f {
    return viewportOf(ctx).content_scale;
}

fn canvasSetCursorMode(ctx: *anyopaque, mode: WindowSystem.CursorMode) !void {
    viewportOf(ctx).cursor_hidden = mode != .normal;
}

fn canvasSetCursorShape(ctx: *anyopaque, shape: WindowSystem.CursorShape) !void {
    viewportOf(ctx).cursor_shape = shape;
}

/// The window's flags: no scrolling or keyboard navigation of its own, so the wheel and the keys are
/// the scene's.
pub const window_flags: ig.WindowFlags = .{ .no_scrollbar = true, .no_scroll_with_mouse = true, .no_nav_inputs = true };

/// A point in ImGui's coordinates, as a pixel of the target.
pub fn pixelAt(self: *const Viewport, point: math.Vec2f) math.Vec2f {
    return toPixel(self.rect, self.size, point);
}

/// A pixel of the target, as a point in ImGui's coordinates — where to draw an overlay.
pub fn screenAt(self: *const Viewport, pixel: math.Vec2f) math.Vec2f {
    return toScreen(self.rect, self.size, pixel);
}

/// Where a rectangle of ImGui's coordinates is: the image.
pub const Rect = struct { min: math.Vec2f, size: math.Vec2f };

/// A point in ImGui's coordinates to a pixel of a target of `target` pixels shown stretched over
/// `rect`. Through the rectangle *and* the target's size, not the framebuffer scale alone: while a
/// resize settles, the image is the old target stretched, and only this keeps a click on what it hits.
pub fn toPixel(rect: Rect, target: math.Size2Du, point: math.Vec2f) math.Vec2f {
    if (rect.size.x <= 0 or rect.size.y <= 0) return .{ .x = 0, .y = 0 };
    return .{
        .x = (point.x - rect.min.x) / rect.size.x * @as(f32, @floatFromInt(target.width)),
        .y = (point.y - rect.min.y) / rect.size.y * @as(f32, @floatFromInt(target.height)),
    };
}

/// `toPixel` inverted.
pub fn toScreen(rect: Rect, target: math.Size2Du, pixel: math.Vec2f) math.Vec2f {
    if (target.width == 0 or target.height == 0) return rect.min;
    return .{
        .x = rect.min.x + pixel.x / @as(f32, @floatFromInt(target.width)) * rect.size.x,
        .y = rect.min.y + pixel.y / @as(f32, @floatFromInt(target.height)) * rect.size.y,
    };
}

/// Waits for the window's size to settle before the target follows it.
///
/// **Every recreate allocates a full set of images** — the target, and each scene image a renderer
/// sizes from it — while the old ones stay alive until the frames using them finish, so following a
/// splitter drag frame by frame would allocate and free them all every frame. The image stretches
/// meanwhile; `frames_to_settle` frames of one size is "done dragging".
pub const Resize = struct {
    wanted: math.Size2Du = .{ .width = 0, .height = 0 },
    /// Frames `wanted` has been asked for running, after the first.
    held: u32 = 0,

    pub const frames_to_settle = 6;

    pub fn want(self: *Resize, size: math.Size2Du) void {
        if (size.width == self.wanted.width and size.height == self.wanted.height) {
            self.held +|= 1;
        } else {
            self.wanted = size;
            self.held = 0;
        }
    }

    /// The size to recreate at, once it has held long enough.
    pub fn settled(self: Resize) ?math.Size2Du {
        return if (self.held >= frames_to_settle) self.wanted else null;
    }
};

test "a point maps to the target's pixel through the image, stretched or not, and back" {
    const rect = Rect{ .min = .{ .x = 100, .y = 50 }, .size = .{ .x = 400, .y = 300 } };
    // At 2x: the image's top-left is pixel 0, its center pixel (400, 300).
    const retina = math.Size2Du{ .width = 800, .height = 600 };
    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 0 }, toPixel(rect, retina, .{ .x = 100, .y = 50 }));
    try std.testing.expectEqual(math.Vec2f{ .x = 400, .y = 300 }, toPixel(rect, retina, .{ .x = 300, .y = 200 }));
    // A target still at its old size, stretched over the new rectangle: the center is still its center.
    const stale = math.Size2Du{ .width = 600, .height = 300 };
    try std.testing.expectEqual(math.Vec2f{ .x = 300, .y = 150 }, toPixel(rect, stale, .{ .x = 300, .y = 200 }));
    try std.testing.expectEqual(math.Vec2f{ .x = 300, .y = 200 }, toScreen(rect, stale, .{ .x = 300, .y = 150 }));
}

test "an event from the host's window reaches the app shown here about its canvas, the cursor in its view" {
    var viewport: Viewport = .{ .gpu = undefined, .format = .r8g8b8a8_srgb, .id = .{ .value = 77 } };
    viewport.rect = .{ .min = .{ .x = 100, .y = 50 }, .size = .{ .x = 400, .y = 300 } };
    viewport.size = .{ .width = 800, .height = 600 };
    viewport.framebuffer_scale = .{ .x = 2, .y = 2 };
    const host: WindowSystem.WindowHandle = .{ .value = 1 };
    // The image's center, at 2x: pixel (400, 300), which is (200, 150) in the view's screen units.
    const moved = viewport.mapEvent(.{ .cursor_moved = .{ .window = host, .position = .{ .x = 300, .y = 200 } } });
    try std.testing.expectEqual(viewport.id, moved.cursor_moved.window);
    try std.testing.expectEqual(math.Vec2f{ .x = 200, .y = 150 }, moved.cursor_moved.position);
    const key = viewport.mapEvent(.{ .key = .{ .window = host, .key = .a, .action = .press, .mods = .{} } });
    try std.testing.expectEqual(viewport.id, key.window().?);
}

test "a size the window holds is taken once it settles, and one still changing is not" {
    var resize: Resize = .{};
    for (0..10) |frame| {
        resize.want(.{ .width = 100 + @as(u32, @intCast(frame)), .height = 100 });
        try std.testing.expectEqual(@as(?math.Size2Du, null), resize.settled());
    }
    for (0..Resize.frames_to_settle) |_| resize.want(.{ .width = 300, .height = 200 });
    try std.testing.expectEqual(@as(?math.Size2Du, null), resize.settled());
    resize.want(.{ .width = 300, .height = 200 });
    try std.testing.expectEqual(math.Size2Du{ .width = 300, .height = 200 }, resize.settled().?);
}

test "a viewport is a canvas with no target until a resize has made one" {
    var viewport: Viewport = .{ .gpu = undefined, .format = .r8g8b8a8_srgb, .id = .{ .value = 77 } };
    try std.testing.expectError(error.TargetMissing, viewport.asCanvas().target());
}
