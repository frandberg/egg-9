const std = @import("std");
pub const wsi = @import("window_system_integration.zig");

pub const ApiId = @import("ApiId.zig");
pub const Context = @import("Context.zig");
pub const SurfaceHandle = wsi.SurfaceHandle;
pub const Format = @import("format.zig").Format;

const Graphics = @This();

allocator: std.mem.Allocator,
ctx: Context,

pub fn init(allocator: std.mem.Allocator, ctx: Context) Graphics {
    return .{
        .allocator = allocator,
        .ctx = ctx,
    };
}

pub fn deinit(_: *Graphics) void {}
