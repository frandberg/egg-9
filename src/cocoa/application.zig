//! The application: AppKit's `NSApplication` made a regular app with a menu, run on the main thread
//! until it is stopped, calling the program back once it has launched, on a timer, and when it is asked
//! to quit. AppKit's run loop is what calls a Cocoa program (`src/cocoa/CLAUDE.md`).

const std = @import("std");
const darwin = @import("darwin");

const objc = darwin.objc;
const appkit = darwin.appkit;
const foundation = darwin.foundation;

/// What the application calls, each with `context`, all on the main thread.
pub const Callbacks = struct {
    context: *anyopaque,
    /// Once the application has launched: where a program starts.
    launched: *const fn (*anyopaque) void,
    /// Every `tick_interval`, in every run loop mode — through a window resized, a menu tracked, a modal
    /// panel up.
    tick: *const fn (*anyopaque) void,
    /// The application was asked to quit — the menu's Quit, Command-Q, logging out. It goes on running:
    /// quitting is the program's to decide, and it calls `stop`.
    quit_requested: *const fn (*anyopaque) void,
};

/// Run the application on this thread, which must be the main one, until `stop`. `callbacks` must stay
/// where it is until this returns.
pub fn run(callbacks: *const Callbacks, tick_interval_seconds: f64) void {
    const pool = objc.autoreleasePoolPush();
    defer objc.autoreleasePoolPop(pool);

    const app = appkit.Application.sharedApplication();
    _ = app.setActivationPolicy(.regular);
    const menu = makeMenu();
    defer menu.release();
    app.setMainMenu(menu);

    const Delegate = objc.defineClass("Egg9ApplicationDelegate", foundation.Object, &.{"NSApplicationDelegate"}, &.{
        appkit.ApplicationDelegate.implement(.applicationDidFinishLaunching, didFinishLaunching),
        appkit.ApplicationDelegate.implement(.applicationShouldTerminate, shouldTerminate),
        objc.method("tick:", tick),
    });
    const delegate = objc.newInstance(Delegate, @constCast(callbacks));
    defer objc.releaseObject(delegate);
    app.setDelegate(delegate);
    defer app.setDelegate(null);

    // In the common modes, so the program runs through the loops AppKit runs of its own.
    const timer = foundation.Timer.timerWithTimeIntervalTargetSelectorUserInfoRepeats(tick_interval_seconds, delegate, objc.sel("tick:"), null, true);
    foundation.RunLoop.currentRunLoop().addTimer(timer, foundation.run_loop_common_modes);
    defer timer.invalidate();

    app.run();
}

/// End `run` once the callback calling this returns.
pub fn stop() void {
    const app = appkit.Application.sharedApplication();
    app.stop(null);
    // `stop:` ends the run loop once it handles an event; one is posted so that is at once.
    const event = appkit.Event.otherEventWithType(.application_defined, .{ .x = 0, .y = 0 }, .{}, 0, 0, null, 0, 0, 0) orelse return;
    app.postEvent(event, true);
}

fn didFinishLaunching(callbacks: *Callbacks, _: *foundation.Notification) void {
    appkit.Application.sharedApplication().activate();
    callbacks.launched(callbacks.context);
}

fn tick(callbacks: *Callbacks, _: *foundation.Timer) void {
    callbacks.tick(callbacks.context);
}

fn shouldTerminate(callbacks: *Callbacks, _: *appkit.Application) appkit.ApplicationTerminateReply {
    callbacks.quit_requested(callbacks.context);
    return .cancel;
}

/// The menu bar a Mac app has: the application's menu — hide it, the others or none, and quit — and the
/// Window menu.
fn makeMenu() *appkit.Menu {
    const bar = appkit.Menu.init();
    const name = objc.stringSlice(foundation.ProcessInfo.processInfo().processName());

    const app_menu = appkit.Menu.initWithTitle(name);
    defer app_menu.release();
    addItem(app_menu, "Hide", "hide:", "h", .{ .command = true });
    addItem(app_menu, "Hide Others", "hideOtherApplications:", "h", .{ .command = true, .option = true });
    addItem(app_menu, "Show All", "unhideAllApplications:", "", .{});
    app_menu.addItem(appkit.MenuItem.separatorItem());
    var quit: [128]u8 = undefined;
    addItem(app_menu, std.fmt.bufPrint(&quit, "Quit {s}", .{name}) catch "Quit", "terminate:", "q", .{ .command = true });
    addSubmenu(bar, app_menu);

    const window_menu = appkit.Menu.initWithTitle("Window");
    defer window_menu.release();
    addItem(window_menu, "Minimize", "performMiniaturize:", "m", .{ .command = true });
    addItem(window_menu, "Zoom", "performZoom:", "", .{});
    addSubmenu(bar, window_menu);
    appkit.Application.sharedApplication().setWindowsMenu(window_menu);
    return bar;
}

fn addItem(menu: *appkit.Menu, title: []const u8, comptime action: [:0]const u8, key: []const u8, modifiers: appkit.EventModifierFlags) void {
    const item = appkit.MenuItem.initWithTitle(title, objc.sel(action), key);
    defer item.release();
    item.setKeyEquivalentModifierMask(modifiers);
    menu.addItem(item);
}

fn addSubmenu(bar: *appkit.Menu, submenu: *appkit.Menu) void {
    const item = appkit.MenuItem.init();
    defer item.release();
    item.setSubmenu(submenu);
    bar.addItem(item);
}
