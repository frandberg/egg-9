//! One window: AppKit's, its view — which takes the window's input, text through the input method
//! included — and its delegate, which hears of its size, scale, focus and closing; and what the backend
//! keeps of it: the cursor's mode and shape over it, and the modifier keys held.

const std = @import("std");
const core = @import("core");
const math = @import("math");
const darwin = @import("darwin");
const keys = @import("keys.zig");
const Backend = @import("Backend.zig");

const objc = darwin.objc;
const appkit = darwin.appkit;
const foundation = darwin.foundation;
const coregraphics = darwin.coregraphics;
const WindowSystem = core.WindowSystem;
const Event = WindowSystem.Event;
const Key = core.Input.Key;

const Window = @This();

backend: *Backend,
handle: WindowSystem.WindowHandle,
ns_window: *appkit.Window,
view: *appkit.View,
delegate: *objc.Object,
tracking_area: *appkit.TrackingArea,
cursor_mode: WindowSystem.CursorMode = .normal,
cursor_shape: WindowSystem.CursorShape = .arrow,
/// Whether the pointer is over the view.
cursor_inside: bool = false,
/// Where a captured pointer is, moved by each event's motion: the pointer itself stays where it was
/// captured.
captured_position: math.Vec2f = .{ .x = 0, .y = 0 },
/// The modifier keys held, as their own presses and releases said: two keys set one flag.
modifier_keys: std.EnumSet(Key) = .empty,

/// A window as `spec` says, shown, its view taking its input: on the heap, since its view and delegate
/// point at it.
pub fn create(backend: *Backend, handle: WindowSystem.WindowHandle, spec: WindowSystem.WindowSpec) std.mem.Allocator.Error!*Window {
    const window = try backend.allocator.create(Window);
    errdefer backend.allocator.destroy(window);

    const ns_window = appkit.Window.initWithContentRectStyleMaskBackingDefer(
        .{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = @floatFromInt(spec.size.width), .height = @floatFromInt(spec.size.height) } },
        .{ .titled = true, .closable = true, .miniaturizable = true, .resizable = true },
        .buffered,
        false,
    );
    const view: *appkit.View = @ptrCast(objc.newInstance(viewClass(), window));
    const delegate = objc.newInstance(delegateClass(), window);
    const tracking_area = appkit.TrackingArea.initWithRect(.{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 0, .height = 0 } }, .{
        .mouse_entered_and_exited = true,
        .cursor_update = true,
        .active_in_key_window = true,
        .assume_inside = true,
        .in_visible_rect = true,
        .enabled_during_mouse_drag = true,
    }, view, null);
    view.addTrackingArea(tracking_area);
    window.* = .{
        .backend = backend,
        .handle = handle,
        .ns_window = ns_window,
        .view = view,
        .delegate = delegate,
        .tracking_area = tracking_area,
    };

    ns_window.setReleasedWhenClosed(false);
    ns_window.setRestorable(false);
    ns_window.setContentView(view);
    _ = ns_window.makeFirstResponder(view);
    ns_window.setDelegate(delegate);
    ns_window.setAcceptsMouseMovedEvents(true);
    ns_window.setTitle(@as([]const u8, spec.title));
    ns_window.center();
    ns_window.makeKeyAndOrderFront(null);
    return window;
}

/// Close the window and free it, giving the cursor back if it held it.
pub fn destroy(self: *Window) void {
    if (self.cursor_mode != .normal) {
        self.cursor_mode = .normal;
        self.applyCursorMode();
    }
    self.ns_window.setDelegate(null);
    self.view.removeTrackingArea(self.tracking_area);
    self.ns_window.orderOut(null);
    self.ns_window.close();
    self.tracking_area.release();
    objc.releaseObject(self.delegate);
    self.view.release();
    self.ns_window.release();
    self.backend.allocator.destroy(self);
}

/// The drawable area in pixels: the view's bounds in its backing store.
pub fn framebufferSize(self: *Window) math.Size2Du {
    return sizeOf(self.view.convertRectToBacking(self.view.bounds()).size);
}

/// The view's size in points: the space the pointer's positions are in.
pub fn windowSize(self: *Window) math.Size2Du {
    return sizeOf(self.view.bounds().size);
}

pub fn contentScale(self: *Window) math.Vec2f {
    const scale: f32 = @floatCast(self.ns_window.backingScaleFactor());
    return .{ .x = scale, .y = scale };
}

pub fn setCursorMode(self: *Window, mode: WindowSystem.CursorMode) void {
    if (mode == self.cursor_mode) return;
    if (mode == .captured) self.captured_position = self.cursorPosition();
    self.cursor_mode = mode;
    self.applyCursorMode();
}

pub fn setCursorShape(self: *Window, shape: WindowSystem.CursorShape) void {
    self.cursor_shape = shape;
    if (self.cursor_inside and self.cursor_mode == .normal) cursorFor(shape).set();
}

fn sizeOf(size: foundation.Size) math.Size2Du {
    return .{ .width = @intFromFloat(@max(size.width, 0)), .height = @intFromFloat(@max(size.height, 0)) };
}

/// The pointer from the view's top-left, in points.
fn cursorPosition(self: *Window) math.Vec2f {
    return self.fromView(self.view.convertPointFromView(self.ns_window.mouseLocationOutsideOfEventStream(), null));
}

/// A point in the view's own space, whose origin is its bottom-left, from its top-left instead.
fn fromView(self: *Window, point: foundation.Point) math.Vec2f {
    return .{ .x = @floatCast(point.x), .y = @floatCast(self.view.bounds().size.height - point.y) };
}

/// The cursor as its mode says: hidden over the view, or captured while the window is the key one —
/// hidden and held where it is, its motion read from events — and shown otherwise.
fn applyCursorMode(self: *Window) void {
    const captured = self.cursor_mode == .captured and self.ns_window.isKeyWindow();
    const hidden = captured or (self.cursor_mode == .hidden and self.cursor_inside);
    self.backend.setCursorHidden(hidden);
    _ = coregraphics.associateMouseAndMouseCursorPosition(@intFromBool(!captured));
    if (captured) {
        // Held at the view's center, in the global display space, whose origin is the top-left of the
        // first screen.
        const bounds = self.view.bounds();
        const center = self.view.convertPointToView(.{ .x = bounds.size.width / 2, .y = bounds.size.height / 2 }, null);
        const on_screen = self.ns_window.convertPointToScreen(center);
        const first_screen: *appkit.Screen = @ptrCast(appkit.Screen.screens().objectAtIndex(0));
        _ = coregraphics.warpMouseCursorPosition(.{ .x = on_screen.x, .y = first_screen.frame().size.height - on_screen.y });
    } else if (self.cursor_inside) {
        cursorFor(self.cursor_shape).set();
    }
}

fn cursorFor(shape: WindowSystem.CursorShape) *appkit.Cursor {
    return switch (shape) {
        .arrow => appkit.Cursor.arrowCursor(),
        .text => appkit.Cursor.iBeamCursor(),
        .crosshair => appkit.Cursor.crosshairCursor(),
        .hand => appkit.Cursor.pointingHandCursor(),
        .resize_ew => appkit.Cursor.resizeLeftRightCursor(),
        .resize_ns => appkit.Cursor.resizeUpDownCursor(),
        .resize_nesw => appkit.Cursor.frameResizeCursorFromPosition(.top_right, .all),
        .resize_nwse => appkit.Cursor.frameResizeCursorFromPosition(.top_left, .all),
        .resize_all => appkit.Cursor.closedHandCursor(),
        .not_allowed => appkit.Cursor.operationNotAllowedCursor(),
    };
}

fn push(self: *Window, event: Event) void {
    self.backend.push(event);
}

fn pushResized(self: *Window) void {
    self.push(.{ .window_resized = .{ .window = self.handle, .size = self.framebufferSize() } });
}

fn modifiersOf(event: *appkit.Event) core.Input.Modifiers {
    return keys.modifiersFromFlags(event.modifierFlags());
}

//############ The view: input ############################################################################

fn viewClass() *objc.Class {
    return objc.defineClass("Egg9View", appkit.View, &.{"NSTextInputClient"}, &.{
        objc.method("acceptsFirstResponder", acceptsFirstResponder),
        objc.method("acceptsFirstMouse:", acceptsFirstMouse),
        objc.method("keyDown:", keyDown),
        objc.method("keyUp:", keyUp),
        objc.method("flagsChanged:", flagsChanged),
        objc.method("mouseDown:", buttonDown),
        objc.method("mouseUp:", buttonUp),
        objc.method("rightMouseDown:", buttonDown),
        objc.method("rightMouseUp:", buttonUp),
        objc.method("otherMouseDown:", buttonDown),
        objc.method("otherMouseUp:", buttonUp),
        objc.method("mouseMoved:", cursorMoved),
        objc.method("mouseDragged:", cursorMoved),
        objc.method("rightMouseDragged:", cursorMoved),
        objc.method("otherMouseDragged:", cursorMoved),
        objc.method("mouseEntered:", cursorEntered),
        objc.method("mouseExited:", cursorExited),
        objc.method("cursorUpdate:", cursorUpdate),
        objc.method("scrollWheel:", scrolled),
        appkit.TextInputClient.implement(.insertText, insertText),
        appkit.TextInputClient.implement(.doCommandBySelector, doCommandBySelector),
        appkit.TextInputClient.implement(.setMarkedText, setMarkedText),
        appkit.TextInputClient.implement(.unmarkText, unmarkText),
        appkit.TextInputClient.implement(.selectedRange, noRange),
        appkit.TextInputClient.implement(.markedRange, noRange),
        appkit.TextInputClient.implement(.hasMarkedText, hasMarkedText),
        appkit.TextInputClient.implement(.attributedSubstringForProposedRange, attributedSubstringForProposedRange),
        appkit.TextInputClient.implement(.validAttributesForMarkedText, validAttributesForMarkedText),
        appkit.TextInputClient.implement(.firstRectForCharacterRange, firstRectForCharacterRange),
        appkit.TextInputClient.implement(.characterIndexForPoint, characterIndexForPoint),
    });
}

fn acceptsFirstResponder(_: *objc.Object) bool {
    return true;
}

/// A click that makes the window key reaches the view too, as it does under every other window system.
fn acceptsFirstMouse(_: *objc.Object, _: ?*appkit.Event) bool {
    return true;
}

fn keyDown(self: *Window, event: *appkit.Event) void {
    self.push(.{ .key = .{
        .window = self.handle,
        .key = keys.keyFromCode(event.keyCode()),
        .action = if (event.isARepeat()) .repeat else .press,
        .mods = modifiersOf(event),
    } });
    // The input method turns the key into text, dead keys and compositions included (`insertText`).
    self.view.interpretKeyEvents(foundation.Array.arrayWithObject(event));
}

fn keyUp(self: *Window, event: *appkit.Event) void {
    self.push(.{ .key = .{ .window = self.handle, .key = keys.keyFromCode(event.keyCode()), .action = .release, .mods = modifiersOf(event) } });
}

/// A modifier key went down or up: one event for both, told apart by the key's flag and whether the key
/// was held — a shift released while the other is held leaves the flag set.
fn flagsChanged(self: *Window, event: *appkit.Event) void {
    const key = keys.keyFromCode(event.keyCode());
    const flag_held = keys.isModifierHeld(key, event.modifierFlags()) orelse return;
    const pressed = flag_held and !self.modifier_keys.contains(key);
    self.modifier_keys.setPresent(key, pressed);
    self.push(.{ .key = .{ .window = self.handle, .key = key, .action = if (pressed) .press else .release, .mods = modifiersOf(event) } });
}

fn buttonDown(self: *Window, event: *appkit.Event) void {
    self.pushButton(event, .press);
}

fn buttonUp(self: *Window, event: *appkit.Event) void {
    self.pushButton(event, .release);
}

fn pushButton(self: *Window, event: *appkit.Event, action: core.Input.KeyAction) void {
    const button: core.Input.MouseButton = switch (event.buttonNumber()) {
        0 => .left,
        1 => .right,
        2 => .middle,
        3 => .four,
        4 => .five,
        5 => .six,
        6 => .seven,
        7 => .eight,
        else => return,
    };
    self.push(.{ .mouse_button = .{ .window = self.handle, .button = button, .action = action, .mods = modifiersOf(event) } });
}

/// A captured pointer moves by the event's motion, the pointer itself held; a free one is where the event
/// says.
fn cursorMoved(self: *Window, event: *appkit.Event) void {
    const position = if (self.cursor_mode == .captured) position: {
        self.captured_position.x += @floatCast(event.deltaX());
        self.captured_position.y += @floatCast(event.deltaY());
        break :position self.captured_position;
    } else self.fromView(self.view.convertPointFromView(event.locationInWindow(), null));
    self.push(.{ .cursor_moved = .{ .window = self.handle, .position = position } });
}

fn cursorEntered(self: *Window, _: *appkit.Event) void {
    self.cursor_inside = true;
    self.applyCursorMode();
}

fn cursorExited(self: *Window, _: *appkit.Event) void {
    self.cursor_inside = false;
    self.applyCursorMode();
}

fn cursorUpdate(self: *Window, _: *appkit.Event) void {
    if (self.cursor_mode == .normal) cursorFor(self.cursor_shape).set();
}

/// A trackpad's precise motion scaled to read as a wheel's notches.
fn scrolled(self: *Window, event: *appkit.Event) void {
    const scale: f64 = if (event.hasPreciseScrollingDeltas()) keys.precise_scroll_scale else 1;
    self.push(.{ .scrolled = .{ .window = self.handle, .delta = .{
        .x = @floatCast(event.scrollingDeltaX() * scale),
        .y = @floatCast(event.scrollingDeltaY() * scale),
    } } });
}

/// What the input method made of the keys: each character that is text, in order.
fn insertText(self: *Window, string: *objc.Object, _: foundation.Range) void {
    const text = if (objc.cast(foundation.AttributedString, string)) |attributed|
        attributed.string()
    else
        objc.cast(foundation.String, string) orelse return;
    const view = std.unicode.Utf8View.init(objc.stringSlice(text)) catch return;
    var codepoints = view.iterator();
    while (codepoints.nextCodepoint()) |codepoint| {
        if (keys.isText(codepoint)) self.push(.{ .char_input = .{ .window = self.handle, .codepoint = codepoint } });
    }
}

/// A key the input method makes a command of — Return, an arrow — is a key event already; nothing more
/// is done, which also keeps AppKit from beeping.
fn doCommandBySelector(_: *objc.Object, _: objc.SEL) void {}

// No text is marked: a composition in progress is the input method's own to show.
fn setMarkedText(_: *objc.Object, _: *objc.Object, _: foundation.Range, _: foundation.Range) void {}
fn unmarkText(_: *objc.Object) void {}
fn hasMarkedText(_: *objc.Object) bool {
    return false;
}
fn noRange(_: *objc.Object) foundation.Range {
    return .{ .location = @intCast(foundation.not_found), .length = 0 };
}
fn attributedSubstringForProposedRange(_: *objc.Object, _: foundation.Range, _: ?foundation.RangePointer) ?*foundation.AttributedString {
    return null;
}
fn validAttributesForMarkedText(_: *objc.Object) *foundation.Array {
    return foundation.Array.array();
}
fn firstRectForCharacterRange(_: *objc.Object, _: foundation.Range, _: ?foundation.RangePointer) foundation.Rect {
    return .{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 0, .height = 0 } };
}
fn characterIndexForPoint(_: *objc.Object, _: foundation.Point) usize {
    return @intCast(foundation.not_found);
}

//############ The delegate: the window ###################################################################

fn delegateClass() *objc.Class {
    return objc.defineClass("Egg9WindowDelegate", foundation.Object, &.{"NSWindowDelegate"}, &.{
        appkit.WindowDelegate.implement(.windowShouldClose, shouldClose),
        appkit.WindowDelegate.implement(.windowDidResize, didResize),
        appkit.WindowDelegate.implement(.windowDidBecomeKey, didBecomeKey),
        appkit.WindowDelegate.implement(.windowDidResignKey, didResignKey),
        appkit.WindowDelegate.implement(.windowDidChangeBackingProperties, didChangeBackingProperties),
    });
}

/// Closing is the program's to decide (`Declaration.on_close`): the window stays until it is destroyed.
fn shouldClose(self: *Window, _: *appkit.Window) bool {
    self.push(.window_quit);
    return false;
}

fn didResize(self: *Window, _: *foundation.Notification) void {
    self.pushResized();
}

/// The key window holds a captured cursor; another window does not.
fn didBecomeKey(self: *Window, _: *foundation.Notification) void {
    self.push(.{ .window_focus_changed = .{ .window = self.handle, .focused = true } });
    self.applyCursorMode();
}

fn didResignKey(self: *Window, _: *foundation.Notification) void {
    self.modifier_keys = .empty;
    self.push(.{ .window_focus_changed = .{ .window = self.handle, .focused = false } });
    self.applyCursorMode();
}

/// A display of another scale: the scale, and the framebuffer it changes the size of.
fn didChangeBackingProperties(self: *Window, _: *foundation.Notification) void {
    self.push(.{ .window_content_scale_changed = .{ .window = self.handle, .scale = self.contentScale() } });
    self.pushResized();
}
