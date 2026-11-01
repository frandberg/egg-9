const std = @import("std");
const builtin = @import("builtin");

const os_tag = builtin.os.tag;
const is_windows = os_tag == .windows;
const posix = std.posix;
const have_posix_signal_handlers = !is_windows and posix.Sigaction != void;

var running_target = std.atomic.Value(usize).init(0);

pub const State = if (is_windows) struct {
    installed: bool = false,
} else if (have_posix_signal_handlers) struct {
    installed: bool = false,
    old_int: posix.Sigaction = undefined,
    old_term: posix.Sigaction = undefined,
} else struct {};

/// What `install` fails with.
pub const InstallError = error{
    /// Another `running` has the process's handler already: one program per process.
    SignalHandlerAlreadyInstalled,
    /// Windows refused the console handler. Only the platform causes it, so no test does.
    SignalHandlerInstallFailed,
};

pub fn install(running: *std.atomic.Value(bool)) InstallError!State {
    if (is_windows) return installWindows(running);
    if (have_posix_signal_handlers) return installPosix(running);
    return .{};
}

pub fn uninstall(state: *State, running: *std.atomic.Value(bool)) void {
    if (is_windows) {
        uninstallWindows(state, running);
        return;
    }
    if (have_posix_signal_handlers) {
        uninstallPosix(state, running);
    }
}

fn installTarget(running: *std.atomic.Value(bool)) InstallError!void {
    const target = @intFromPtr(running);
    const previous = running_target.swap(target, .monotonic);
    if (previous != 0 and previous != target) {
        running_target.store(previous, .monotonic);
        return error.SignalHandlerAlreadyInstalled;
    }
}

fn uninstallTarget(running: *std.atomic.Value(bool)) bool {
    const target = @intFromPtr(running);
    if (running_target.load(.monotonic) != target) return false;

    running_target.store(0, .monotonic);
    return true;
}

fn requestShutdown() void {
    const target = running_target.load(.monotonic);
    if (target == 0) return;

    const running: *std.atomic.Value(bool) = @ptrFromInt(target);
    running.store(false, .monotonic);
}

fn installPosix(running: *std.atomic.Value(bool)) InstallError!State {
    var state = State{};
    try installTarget(running);

    const action: posix.Sigaction = .{
        .handler = .{ .handler = handleSignal },
        .mask = posix.sigemptyset(),
        .flags = 0,
    };
    posix.sigaction(.INT, &action, &state.old_int);
    posix.sigaction(.TERM, &action, &state.old_term);
    state.installed = true;
    return state;
}

fn uninstallPosix(state: *State, running: *std.atomic.Value(bool)) void {
    if (!state.installed) return;

    if (uninstallTarget(running)) {
        posix.sigaction(.INT, &state.old_int, null);
        posix.sigaction(.TERM, &state.old_term, null);
    }
    state.installed = false;
}

fn handleSignal(_: posix.SIG) callconv(.c) void {
    requestShutdown();
}

const WindowsShutdown = if (is_windows) struct {
    const windows = std.os.windows;

    const CTRL_C_EVENT = 0;
    const CTRL_BREAK_EVENT = 1;
    const CTRL_CLOSE_EVENT = 2;
    const CTRL_LOGOFF_EVENT = 5;
    const CTRL_SHUTDOWN_EVENT = 6;

    const HandlerRoutine = *const fn (windows.DWORD) callconv(.winapi) windows.BOOL;

    extern "kernel32" fn SetConsoleCtrlHandler(
        handler_routine: ?HandlerRoutine,
        add: windows.BOOL,
    ) callconv(.winapi) windows.BOOL;
} else struct {};

fn installWindows(running: *std.atomic.Value(bool)) InstallError!State {
    var state = State{};
    try installTarget(running);

    if (!WindowsShutdown.SetConsoleCtrlHandler(handleConsoleCtrl, .TRUE).toBool()) {
        _ = uninstallTarget(running);
        return error.SignalHandlerInstallFailed;
    }

    state.installed = true;
    return state;
}

fn uninstallWindows(state: *State, running: *std.atomic.Value(bool)) void {
    if (!state.installed) return;

    if (uninstallTarget(running)) {
        _ = WindowsShutdown.SetConsoleCtrlHandler(handleConsoleCtrl, .FALSE);
    }
    state.installed = false;
}

fn handleConsoleCtrl(ctrl_type: WindowsShutdown.windows.DWORD) callconv(.winapi) WindowsShutdown.windows.BOOL {
    switch (ctrl_type) {
        WindowsShutdown.CTRL_C_EVENT,
        WindowsShutdown.CTRL_BREAK_EVENT,
        WindowsShutdown.CTRL_CLOSE_EVENT,
        WindowsShutdown.CTRL_LOGOFF_EVENT,
        WindowsShutdown.CTRL_SHUTDOWN_EVENT,
        => {
            requestShutdown();
            return .TRUE;
        },
        else => return .FALSE,
    }
}

test "a second program's handler is refused while one is installed, and the first keeps it" {
    if (!is_windows and !have_posix_signal_handlers) return error.SkipZigTest;
    var first: std.atomic.Value(bool) = .init(true);
    var second: std.atomic.Value(bool) = .init(true);
    var state = try install(&first);
    defer uninstall(&state, &first);
    try std.testing.expectError(error.SignalHandlerAlreadyInstalled, install(&second));
    try std.testing.expectEqual(@intFromPtr(&first), running_target.load(.monotonic));
}
