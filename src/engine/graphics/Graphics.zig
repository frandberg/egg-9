const std = @import("std");
const math = @import("math");
pub const wsi = @import("window_system_integration.zig");
const render_pass = @import("render_pass.zig");

pub const ApiId = @import("ApiId.zig");
pub const Context = @import("Context.zig");
pub const SurfaceHandle = wsi.SurfaceHandle;
pub const Format = @import("format.zig").Format;
pub const RenderTarget = @import("render_target.zig").RenderTarget;
pub const RenderPass = render_pass.RenderPass;
pub const RenderPassDesc = render_pass.Desc;
pub const RenderPassAttachment = render_pass.RenderPassAttachment;
pub const RenderPassClearValue = render_pass.ClearValue;

const Graphics = @This();

allocator: std.mem.Allocator,
ctx: Context,

pub fn init(allocator: std.mem.Allocator, ctx: Context) Graphics {
    return .{
        .allocator = allocator,
        .ctx = ctx,
    };
}

pub fn deinit(self: *Graphics) void {
    _ = self;
}

pub fn surfaceSize(self: *Graphics, surface_handle: SurfaceHandle) !math.Size2Du {
    return try self.ctx.surfaceSize(surface_handle);
}

pub fn beginRenderPass(self: *Graphics, desc: RenderPassDesc) anyerror!?RenderPass {
    return self.ctx.beginRenderPass(desc);
}
