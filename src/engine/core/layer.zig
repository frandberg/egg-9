const std = @import("std");
const utils = @import("utils");

const commands = @import("commands.zig");
const CommandBuffer = commands.CommandBuffer;
const PlatformContext = @import("PlatformContext.zig");
const Renderer = @import("../renderer/Renderer.zig");
const WindowSystem = @import("../window_system/WindowSystem.zig");

pub const Id = utils.DistinctInt(.layer, u32);

pub const Info = struct {
    size: usize,
    alignment: std.mem.Alignment,
    callbacks: Callbacks,
};

pub const InitContext = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    cmd_buffer: *CommandBuffer,
    platform: PlatformContext,
};

pub const Callbacks = struct {
    on_init: *const fn (*anyopaque, Id, *InitContext) anyerror!void,
    on_deinit: *const fn (*anyopaque, *CommandBuffer) void,

    on_attach: *const fn (*anyopaque, *CommandBuffer) anyerror!void,
    on_detach: *const fn (*anyopaque, *CommandBuffer) void,

    on_update: *const fn (*anyopaque, *CommandBuffer, std.Io.Duration) anyerror!void,
    on_render: *const fn (*anyopaque, Renderer) anyerror!void,
    on_event: *const fn (*anyopaque, *CommandBuffer, WindowSystem.Event) anyerror!bool,
};
