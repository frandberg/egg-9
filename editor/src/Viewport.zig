//! The editor's view of the scene: an offscreen target the size of a dockable window, which the edit
//! view or the playing game renders into and the window shows with `ig.image`.
//!
//! **The scene lives in a window of the UI, not behind it.** It used to be drawn to the whole surface
//! behind a passthrough dockspace, which is why the viewport could not be docked, tabbed or sized, and
//! why the editor's mapping from the cursor to the world was "the window's pixels". Now the window is a
//! rectangle anywhere in the layout, and every mapping goes through it (`Rect`, `toPixel`, `toScreen`).

const std = @import("std");
const engine = @import("egg-9");
const imgui = @import("imgui_integration");

const ig = imgui.ig;
const math = engine.math;
const Gpu = engine.Gpu;
const WindowSystem = engine.WindowSystem;

const Viewport = @This();

/// The window's name — and ImGui's id for it, which the layout docks and play focuses by.
pub const window_name = "Viewport";

gpu: Gpu.Context,
/// The target's colour format: the UI's own (`Gui.outputFormat`), so an sRGB surface shows an sRGB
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

pub fn init(gpu: Gpu.Context, format: Gpu.Format.Color) Viewport {
    return .{ .gpu = gpu, .format = format };
}

pub fn deinit(self: *Viewport) void {
    if (self.target) |target| self.gpu.destroyOffscreenTarget(target);
}

/// Where the scene renders this frame, or `null` before the window has had a size.
pub fn output(self: *const Viewport) ?engine.rendering.RenderTarget {
    return .{ .offscreen = self.target orelse return null };
}

/// Make the target the size the window asked for, once it has held that size long enough (`Resize`).
///
/// **Between frames only — `onUpdate`.** Destroying a target waits for the device, but only for work
/// already submitted; recreating it while a frame records into the old one would leave that frame
/// naming a destroyed image.
pub fn applyResize(self: *Viewport) !void {
    // The first size is taken at once; there is nothing to show until it is.
    const wanted = if (self.target == null) self.resize.wanted else self.resize.settled() orelse return;
    if (wanted.width == 0 or wanted.height == 0) return;
    if (self.target != null and wanted.width == self.size.width and wanted.height == self.size.height) return;
    // The replacement before the old one goes, so a failure leaves the view at its old size.
    const replacement = try self.gpu.createOffscreenTarget(.{ .size = wanted, .format = .{ .color = self.format }, .sampled = true });
    if (self.target) |old| self.gpu.destroyOffscreenTarget(old);
    self.target = replacement;
    self.size = wanted;
}

/// Inside the viewport window: measure it, draw the image over all of it, and note where the image is
/// and whether it has the cursor and the keyboard.
pub fn show(self: *Viewport, gui: *imgui.Gui) void {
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

/// Which window events a game playing in the viewport gets. **Not `Gui.captures`**: with the scene in a
/// window of the UI, ImGui wants the keyboard whenever that window is focused, so asking ImGui would keep
/// every key from the game. Instead: key presses and text while the viewport window is focused, button
/// presses and the wheel while the image is under the cursor; releases, cursor moves and focus changes
/// always, so nothing the game holds is left down.
pub fn routeToGame(event: WindowSystem.Event, viewport_focused: bool, image_hovered: bool) bool {
    return switch (event) {
        .key => |key| key.action == .release or viewport_focused,
        .char_input => viewport_focused,
        .mouse_button => |button| button.action == .release or image_hovered,
        .scrolled => image_hovered,
        .cursor_moved, .window_focus_changed => true,
        .window_quit, .window_resized, .window_content_scale_changed => false,
    };
}

/// Waits for the window's size to settle before the target follows it.
///
/// **Every recreate stalls the device three times** — the target, and the renderer's own colour and
/// depth images — so following a splitter drag frame by frame would hitch the whole editor. The image
/// stretches meanwhile; `frames_to_settle` frames of one size is "done dragging".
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
    // At 2x: the image's top-left is pixel 0, its centre pixel (400, 300).
    const retina = math.Size2Du{ .width = 800, .height = 600 };
    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 0 }, toPixel(rect, retina, .{ .x = 100, .y = 50 }));
    try std.testing.expectEqual(math.Vec2f{ .x = 400, .y = 300 }, toPixel(rect, retina, .{ .x = 300, .y = 200 }));
    // A target still at its old size, stretched over the new rectangle: the centre is still its centre.
    const stale = math.Size2Du{ .width = 600, .height = 300 };
    try std.testing.expectEqual(math.Vec2f{ .x = 300, .y = 150 }, toPixel(rect, stale, .{ .x = 300, .y = 200 }));
    try std.testing.expectEqual(math.Vec2f{ .x = 300, .y = 200 }, toScreen(rect, stale, .{ .x = 300, .y = 150 }));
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

test "a game in the viewport gets keys while it is focused, clicks while it is hovered, and every release" {
    const window: WindowSystem.WindowHandle = .{ .value = 1 };
    const press = WindowSystem.Event{ .key = .{ .window = window, .key = .space, .action = .press, .mods = .{} } };
    const release = WindowSystem.Event{ .key = .{ .window = window, .key = .space, .action = .release, .mods = .{} } };
    const click = WindowSystem.Event{ .mouse_button = .{ .window = window, .button = .left, .action = .press, .mods = .{} } };
    const wheel = WindowSystem.Event{ .scrolled = .{ .window = window, .delta = .{ .x = 0, .y = 1 } } };
    const moved = WindowSystem.Event{ .cursor_moved = .{ .window = window, .position = .{ .x = 1, .y = 2 } } };

    try std.testing.expect(routeToGame(press, true, false));
    try std.testing.expect(!routeToGame(press, false, true));
    try std.testing.expect(routeToGame(click, false, true));
    try std.testing.expect(!routeToGame(click, true, false));
    try std.testing.expect(!routeToGame(wheel, true, false));
    for ([_]WindowSystem.Event{ release, moved }) |event| try std.testing.expect(routeToGame(event, false, false));
}
