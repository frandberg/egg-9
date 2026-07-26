const std = @import("std");
const layer = @import("layer.zig");

const LayerId = layer.Id;
const LayerInfo = layer.Info;

pub const CommandBuffer = struct {
    allocator: std.mem.Allocator,
    commands: std.ArrayList(Command),

    pub fn initLayer(self: *CommandBuffer, layer_info: LayerInfo) void {
        self.commands.append(self.allocator, Command{ .init_layer = layer_info }) catch @panic("OOM");
    }

    pub fn deinitLayer(self: *CommandBuffer, layer_id: LayerId) void {
        self.commands.append(self.allocator, Command{ .deinit_layer = layer_id });
    }
    pub fn attachLayer(self: *CommandBuffer, layer_id: LayerId) void {
        self.commands.append(self.allocator, Command{ .attach_layer = layer_id }) catch @panic("OOM");
    }

    pub fn detachLayer(self: *CommandBuffer, layer_id: LayerId) void {
        self.commands.append(self.allocator, Command{ .detach_layer = layer_id }) catch @panic("OOM");
    }

    pub fn quit(self: *CommandBuffer) void {
        self.commands.append(self.allocator, Command{ .quit = {} }) catch @panic("OOM");
    }
};

pub const Command = union(enum) {
    init_layer: LayerInfo,
    deinit_layer: LayerId,
    attach_layer: LayerId,
    detach_layer: LayerId,
    quit: void,

    pub const InitLayer = struct {
        id: LayerId,
        info: LayerInfo,
    };
};
