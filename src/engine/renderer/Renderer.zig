const std = @import("std");
const Gfx = @import("../graphics/Graphics.zig");

pub const FrameState = struct {
    // Per-frame render state will grow here.
};

pub const Renderer = struct {
    allocator: std.mem.Allocator,
    gfx: *Gfx,
    frame_state: FrameState = .{},

    pub const RenderPassDesc = Gfx.RenderPassDesc;
    pub const RenderPass = Gfx.RenderPass;
    pub const RenderPassAttachment = Gfx.RenderPassAttachment;
    pub const RenderPassClearValue = Gfx.RenderPassClearValue;

    pub fn init(allocator: std.mem.Allocator, gfx: *Gfx) Renderer {
        return .{
            .allocator = allocator,
            .gfx = gfx,
        };
    }

    pub fn deinit(self: *Renderer) void {
        _ = self;
    }

    pub fn graphics(self: *Renderer) *Gfx {
        return self.gfx;
    }

    pub fn beginRenderPass(self: *Renderer, desc: RenderPassDesc) anyerror!?RenderPass {
        return try self.gfx.beginRenderPass(desc);
    }
};
