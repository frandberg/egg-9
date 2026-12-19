//! The gamepads Cocoa reports, through Apple's GameController framework: each pad with an extended
//! gamepad profile — the standard layout — connected and gone as the framework says, its state read
//! whole each time an element of it changes and reported as the events that changed it
//! (`core.Input.Gamepad.findChanges`), into the backend's queue in the order the framework delivers
//! them, between key and mouse events alike.
//!
//! The framework calls on the main queue, which AppKit's run loop drains: the thread the backend lives
//! on, so nothing is locked. It reports a pad only while the program is in front, as keys are.

const std = @import("std");
const core = @import("core");
const darwin = @import("darwin");
const Backend = @import("Backend.zig");

const objc = darwin.objc;
const foundation = darwin.foundation;
const gc = darwin.gamecontroller;
const Gamepad = core.Input.Gamepad;

const Gamepads = @This();

/// Observers of the framework's connections, from `start` until `stop`.
observers: [2]?*objc.Object = .{ null, null },
/// Every pad reported connected, gone ones kept until `stop`: a change the framework queued before
/// it said a pad went may still arrive, and finds its pad marked gone rather than freed.
pads: std.ArrayList(*Pad) = .empty,

const Pad = struct {
    backend: *Backend,
    controller: *gc.Controller,
    handle: Gamepad.Handle,
    state: Gamepad.State = .{},
    gone: bool = false,
};

/// Watch the framework's pads, reporting each already connected. `backend` must not move after: the
/// framework's calls carry it.
pub fn start(self: *Gamepads, backend: *Backend) void {
    const pool = objc.autoreleasePoolPush();
    defer objc.autoreleasePoolPop(pool);
    const center = foundation.NotificationCenter.defaultCenter();
    const queue = foundation.OperationQueue.mainQueue();
    // The center copies each block, so it may live on the stack.
    const on_connect = objc.Block(fn (?*foundation.Notification) void).init(backend, connected);
    const on_disconnect = objc.Block(fn (?*foundation.Notification) void).init(backend, disconnected);
    self.observers = .{
        center.addObserverForName(gc.controller_did_connect_notification, null, queue, &on_connect).retain(),
        center.addObserverForName(gc.controller_did_disconnect_notification, null, queue, &on_disconnect).retain(),
    };
    self.adoptWaiting(backend);
}

/// Stop watching, and free every pad. Reports nothing: the program is ending.
pub fn stop(self: *Gamepads, allocator: std.mem.Allocator) void {
    const center = foundation.NotificationCenter.defaultCenter();
    for (&self.observers) |*observer| if (observer.*) |watching| {
        center.removeObserver(watching);
        watching.release();
        observer.* = null;
    };
    for (self.pads.items) |pad| {
        if (!pad.gone) if (pad.controller.extendedGamepad()) |profile| profile.setValueChangedHandler(null);
        pad.controller.release();
        allocator.destroy(pad);
    }
    self.pads.deinit(allocator);
}

fn countConnected(self: *const Gamepads) usize {
    var count: usize = 0;
    for (self.pads.items) |pad| count += @intFromBool(!pad.gone);
    return count;
}

fn findPad(self: *const Gamepads, controller: *gc.Controller) ?*Pad {
    for (self.pads.items) |pad| if (!pad.gone and pad.controller == controller) return pad;
    return null;
}

/// Report every pad the framework has that is not reported yet, while there is room for one.
fn adoptWaiting(self: *Gamepads, backend: *Backend) void {
    const controllers = gc.Controller.controllers();
    for (0..controllers.count()) |index| {
        const controller = objc.cast(gc.Controller, controllers.objectAtIndex(index)) orelse continue;
        self.adopt(backend, controller);
    }
}

/// Report `controller` connected, unless it is already, has no standard layout, or there is no room.
fn adopt(self: *Gamepads, backend: *Backend, controller: *gc.Controller) void {
    if (self.findPad(controller) != null) return;
    const profile = controller.extendedGamepad() orelse return;
    if (self.countConnected() == Gamepad.max_connected) return;
    self.pads.ensureUnusedCapacity(backend.allocator, 1) catch {
        backend.events_lost = true;
        return;
    };
    const pad = backend.allocator.create(Pad) catch {
        backend.events_lost = true;
        return;
    };
    pad.* = .{ .backend = backend, .controller = controller.retain(), .handle = .next() };
    self.pads.appendAssumeCapacity(pad);
    backend.push(.{ .gamepad_connected = .{
        .gamepad = pad.handle,
        .info = .{ .family = findFamily(objc.stringSlice(controller.productCategory())) },
    } });
    // The framework copies the block.
    const on_change = objc.Block(fn (?*gc.ExtendedGamepad, ?*gc.ControllerElement) void).init(pad, changed);
    profile.setValueChangedHandler(&on_change);
    report(pad, profile);
}

fn connected(backend: *Backend, notification: ?*foundation.Notification) void {
    const pool = objc.autoreleasePoolPush();
    defer objc.autoreleasePoolPop(pool);
    const controller = objc.cast(gc.Controller, notification.?.object()) orelse return;
    backend.gamepads.adopt(backend, controller);
}

fn disconnected(backend: *Backend, notification: ?*foundation.Notification) void {
    const pool = objc.autoreleasePoolPush();
    defer objc.autoreleasePoolPop(pool);
    const controller = objc.cast(gc.Controller, notification.?.object()) orelse return;
    const pad = backend.gamepads.findPad(controller) orelse return;
    if (controller.extendedGamepad()) |profile| profile.setValueChangedHandler(null);
    pad.gone = true;
    backend.push(.{ .gamepad_disconnected = .{ .gamepad = pad.handle } });
    // Room for a pad that connected while every place was taken.
    backend.gamepads.adoptWaiting(backend);
}

fn changed(pad: *Pad, profile: ?*gc.ExtendedGamepad, _: ?*gc.ControllerElement) void {
    if (pad.gone) return;
    report(pad, profile orelse return);
}

/// Report what changed on `profile` since its pad's last state.
fn report(pad: *Pad, profile: *gc.ExtendedGamepad) void {
    const next = readState(profile);
    const changes = Gamepad.findChanges(pad.state, next);
    for (changes.constSlice()) |change| pad.backend.push(switch (change) {
        .button => |button| .{ .gamepad_button = .{ .gamepad = pad.handle, .button = button.button, .action = button.action } },
        .axis => |axis| .{ .gamepad_axis = .{ .gamepad = pad.handle, .axis = axis.axis, .value = axis.value } },
    });
    pad.state = next;
}

/// A pad's state as its profile has it. The framework names its buttons by place — A the lowest face
/// button on every family — with +y up on the sticks, as `Gamepad` does.
fn readState(profile: *gc.ExtendedGamepad) Gamepad.State {
    var state: Gamepad.State = .{};
    const buttons = [_]struct { Gamepad.Button, ?*gc.ControllerButtonInput }{
        .{ .south, profile.buttonA() },
        .{ .east, profile.buttonB() },
        .{ .west, profile.buttonX() },
        .{ .north, profile.buttonY() },
        .{ .left_shoulder, profile.leftShoulder() },
        .{ .right_shoulder, profile.rightShoulder() },
        .{ .left_trigger, profile.leftTrigger() },
        .{ .right_trigger, profile.rightTrigger() },
        .{ .left_stick, profile.leftThumbstickButton() },
        .{ .right_stick, profile.rightThumbstickButton() },
        .{ .back, profile.buttonOptions() },
        .{ .start, profile.buttonMenu() },
        .{ .guide, profile.buttonHome() },
        .{ .dpad_up, profile.dpad().up() },
        .{ .dpad_down, profile.dpad().down() },
        .{ .dpad_left, profile.dpad().left() },
        .{ .dpad_right, profile.dpad().right() },
    };
    for (buttons) |entry| {
        const input = entry[1] orelse continue;
        if (input.isPressed()) state.buttons.insert(entry[0]);
    }
    const left = profile.leftThumbstick();
    const right = profile.rightThumbstick();
    state.axes.set(.left_x, left.xAxis().value());
    state.axes.set(.left_y, left.yAxis().value());
    state.axes.set(.right_x, right.xAxis().value());
    state.axes.set(.right_y, right.yAxis().value());
    state.axes.set(.left_trigger, profile.leftTrigger().value());
    state.axes.set(.right_trigger, profile.rightTrigger().value());
    return state;
}

/// Whose labels a pad wears, from the framework's product category ("DualSense", "Xbox One",
/// "Switch Pro Controller").
fn findFamily(category: []const u8) Gamepad.Family {
    const contains = struct {
        fn of(haystack: []const u8, needle: []const u8) bool {
            return std.mem.indexOf(u8, haystack, needle) != null;
        }
    }.of;
    if (contains(category, "DualSense") or contains(category, "DualShock")) return .playstation;
    if (contains(category, "Xbox")) return .xbox;
    if (contains(category, "Switch") or contains(category, "Joy-Con")) return .nintendo;
    return .other;
}

test "a pad's family is read from the framework's product category" {
    try std.testing.expectEqual(Gamepad.Family.playstation, findFamily("DualSense"));
    try std.testing.expectEqual(Gamepad.Family.playstation, findFamily("DualShock 4"));
    try std.testing.expectEqual(Gamepad.Family.xbox, findFamily("Xbox One"));
    try std.testing.expectEqual(Gamepad.Family.nintendo, findFamily("Switch Pro Controller"));
    try std.testing.expectEqual(Gamepad.Family.nintendo, findFamily("Nintendo Switch Joy-Con (L/R)"));
    try std.testing.expectEqual(Gamepad.Family.other, findFamily("MFi"));
}
