const std = @import("std");
const Gfx = @import("../graphics/Graphics.zig");
const math = @import("math");
const Attachment = @import("Attachment.zig");

pub fn beginFrame(allocator: std.mem.Allocator, gfx_ctx: Gfx.Context) Renderer {
    return .{
        .allocator = allocator,
        .gfx_ctx = gfx_ctx,
    };
}

pub fn endFrame(renderer: *Renderer) void {
    _ = renderer;
}

pub const Renderer = struct {
    allocator: std.mem.Allocator,
    gfx_ctx: Gfx.Context,

    pub const RenderPassDesc = struct {
        attachments: []const Attachment,
        viewport: ?math.Viewport = null,
    };

    pub fn beginRenderPass(self: *Renderer) void {
        _ = self;
    }

    pub const RenderPass = struct {
        renderer: *Renderer,
    };
};
