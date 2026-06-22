const std = @import("std");
const Gfx = @import("../graphics/Graphics.zig");
const math = @import("math");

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

    pub const RenderTargetHandle = Gfx.RenderTargetHandle;

    pub const AttachmentUsage = enum {
        color,
        depth,
        stencil,
        depth_stencil,
    };

    pub const AttachmentRef = struct {
        target: Gfx.RenderTargetHandle,
        usage: AttachmentUsage,
    };

    pub const RenderPassDesc = struct {
        attachments: []const AttachmentRef,
        viewport: ?math.Viewport = null,
    };

    pub fn beginRenderPass(self: *Renderer) void {
        _ = self;
    }

    pub const RenderPass = struct {
        renderer: *Renderer,
        pub fn clear(self: *RenderPass, color: math.Color) void {
            _ = self;
            _ = color;
        }

        pub fn setViewport(self: *RenderPass, viewport: math.Viewport) void {
            _ = self;
            _ = viewport;
        }

        pub fn drawQuad(self: *RenderPass, quad: math.Quad2D, color: math.Color) void {
            _ = self;
            _ = quad;
            _ = color;
        }

        pub fn end(self: *RenderPass) void {
            _ = self;
        }
    };
};
