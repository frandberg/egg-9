const std = @import("std");
const layer = @import("layer.zig");

const LayerId = layer.Id;

pub fn CommandQueue(comptime caps: layer.PlatformCapabilities) type {
    return struct {
        allocator: std.mem.Allocator,
        commands: std.ArrayList(Command(caps)),

        const Self = @This();
        const Cmd = Command(caps);

        pub fn initLayer(self: *Self, layer_desc: layer.LayerDesc(caps)) LayerId {
            const layer_id = LayerId.next();
            self.commands.append(self.allocator, Cmd{ .init_layer = .{ .id = layer_id, .desc = layer_desc } }) catch @panic("OOM");
            return layer_id;
        }

        pub fn deinitLayer(self: *Self, layer_id: LayerId) void {
            self.commands.append(self.allocator, Cmd{ .deinit_layer = layer_id }) catch @panic("OOM");
        }

        pub fn attachLayer(self: *Self, layer_id: LayerId) void {
            self.commands.append(self.allocator, Cmd{ .attach_layer = layer_id }) catch @panic("OOM");
        }

        pub fn detachLayer(self: *Self, layer_id: LayerId) void {
            self.commands.append(self.allocator, Cmd{ .detach_layer = layer_id }) catch @panic("OOM");
        }

        pub fn quit(self: *Self) void {
            self.commands.append(self.allocator, Cmd{ .quit = {} }) catch @panic("OOM");
        }

    };
}

pub fn Command(comptime caps: layer.PlatformCapabilities) type {
    return union(enum) {
        pub const InitLayer = struct {
            id: LayerId,
            desc: layer.LayerDesc(caps),
        };

        init_layer: InitLayer,
        deinit_layer: LayerId,
        attach_layer: LayerId,
        detach_layer: LayerId,
        quit: void,
    };
}
