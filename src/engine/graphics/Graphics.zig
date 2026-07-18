const std = @import("std");
const math = @import("math");
pub const wsi = @import("window_system_integration.zig");

pub const ApiId = @import("ApiId.zig");
pub const Context = @import("Context.zig");
pub const SurfaceHandle = wsi.SurfaceHandle;
pub const Format = @import("format.zig").Format;
pub const RenderTarget = @import("render_target.zig").RenderTarget;
pub const RenderPass = @import("RenderPass.zig");
pub const Buffer = @import("Buffer.zig");
pub const Pipeline = @import("Pipeline.zig");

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

pub fn beginRenderPass(self: *Graphics, desc: RenderPass.Desc) anyerror!?RenderPass {
    return self.ctx.beginRenderPass(desc);
}

pub fn createStaticBuffer(self: *Graphics, usage: Buffer.Binding, size: usize, reader: *std.Io.Reader) !Buffer.Handle {
    return try self.ctx.createStaticBuffer(usage, size, reader);
}

pub fn createDynamicBuffer(self: *Graphics, size: usize, usage: Buffer.Binding) !Buffer.Handle {
    return try self.ctx.createDynamicBuffer(size, usage);
}

pub fn uploadBuffer(self: *Graphics, buffer_handle: Buffer.Handle, offset: u64, size: usize, reader: *std.Io.Reader) !void {
    try self.ctx.uploadBuffer(buffer_handle, offset, size, reader);
}

pub fn destroyBuffer(self: *Graphics, buffer_handle: Buffer.Handle) void {
    self.ctx.destroyBuffer(buffer_handle);
}
