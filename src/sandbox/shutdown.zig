const std = @import("std");

const posix = std.posix;

var shutdown_requested: std.atomic.Value(bool) = .init(false);

pub fn installSignalHandlers() void {
    const act: posix.Sigaction = .{
        .handler = .{ .sigaction = handleSignal },
        .mask = posix.sigemptyset(),
        .flags = posix.SA.SIGINFO | posix.SA.RESTART,
    };

    posix.sigaction(.INT, &act, null);
    posix.sigaction(.TERM, &act, null);
}

pub fn consumeShutdownRequest() bool {
    return shutdown_requested.swap(false, .acquire);
}

fn handleSignal(_: posix.SIG, _: *const posix.siginfo_t, _: ?*anyopaque) callconv(.c) void {
    shutdown_requested.store(true, .release);
}
