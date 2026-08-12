const std = @import("std");
const application = @import("application.zig");

pub fn CommandQueue(comptime caps: application.PlatformCapabilities) type {
    return struct {
        allocator: std.mem.Allocator,
        commands: std.ArrayList(Command(caps)),

        const Self = @This();
        const Cmd = Command(caps);

        pub fn quit(self: *Self) void {
            self.commands.append(self.allocator, Cmd{ .quit = {} }) catch @panic("OOM");
        }

    };
}

pub fn Command(comptime caps: application.PlatformCapabilities) type {
    _ = caps;
    return union(enum) {
        quit: void,
    };
}
