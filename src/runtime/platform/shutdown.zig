const std = @import("std");

const posix = std.posix;

var running_target = std.atomic.Value(usize).init(0);

pub const State = struct {
    installed: bool = false,
    old_int: posix.Sigaction = undefined,
    old_term: posix.Sigaction = undefined,
};

/// What `install` fails with.
pub const InstallError = error{
    /// Another `running` has the process's handler already: one program per process.
    SignalHandlerAlreadyInstalled,
};

pub fn install(running: *std.atomic.Value(bool)) InstallError!State {
    return installPosix(running);
}

pub fn uninstall(state: *State, running: *std.atomic.Value(bool)) void {
    uninstallPosix(state, running);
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

test "a second program's handler is refused while one is installed, and the first keeps it" {
    var first: std.atomic.Value(bool) = .init(true);
    var second: std.atomic.Value(bool) = .init(true);
    var state = try install(&first);
    defer uninstall(&state, &first);
    try std.testing.expectError(error.SignalHandlerAlreadyInstalled, install(&second));
    try std.testing.expectEqual(@intFromPtr(&first), running_target.load(.monotonic));
}
