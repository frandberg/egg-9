const std = @import("std");
const render_target = @import("render_target.zig");

pub const ApiId = @import("ApiId.zig");
pub const Context = @import("Context.zig");
pub const wsi = @import("window_system_integration.zig");
pub const RenderTargetHandle = render_target.Handle;
pub const RenderTarget = render_target.RenderTarget;

const Graphics = @This();

allocator: std.mem.Allocator,
ctx: Context,
render_targets: std.array_hash_map.Auto(RenderTargetHandle, RenderTarget) = .empty,

pub fn init(allocator: std.mem.Allocator, ctx: Context) Graphics {
    return .{
        .allocator = allocator,
        .ctx = ctx,
    };
}

pub fn deinit(self: *Graphics) void {
    self.render_targets.deinit(self.allocator);
}
pub fn addRenderTarget(self: *Graphics, target: RenderTarget) !RenderTargetHandle {
    const handle = RenderTargetHandle.next();
    try self.render_targets.put(self.allocator, handle, target);
    return handle;
}
