const std = @import("std");
const utils = @import("utils");

const layer = @import("layer.zig");
const LayerId = layer.Id;
const Renderer = @import("../renderer/Renderer.zig");
const WindowSystem = @import("../window_system/WindowSystem.zig");
const Graphics = @import("../graphics/Graphics.zig");
const PlatformContext = @import("PlatformContext.zig");

const commands = @import("commands.zig");

pub const Application = @This();

pub const CommandBuffer = commands.CommandBuffer;
pub const Command = commands.Command;

on_attach: *const fn (LayerId, []u8, *CommandBuffer, PlatformContext) anyerror!void,
on_detach: *const fn (LayerId, []u8, *CommandBuffer) void,

on_update: *const fn (LayerId, []u8, *CommandBuffer, std.Io.Duration) anyerror!void,
on_render: *const fn (LayerId, []u8, Renderer) anyerror!void,
on_event: *const fn (LayerId, []u8, *CommandBuffer, WindowSystem.Event) anyerror!bool,
