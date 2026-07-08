const math = @import("math");

const render_target = @import("render_target.zig");

pub const RenderTarget = render_target.RenderTarget;

pub const ClearValue = union(enum) {
    none,
    color: [4]f32,
    depth_stencil: struct {
        depth: f32,
        stencil: u32,
    },
};

pub const Usage = enum {
    color,
    depth,
    stencil,
    depth_stencil,
};

pub const RenderPassAttachment = struct {
    target: RenderTarget,
    usage: Usage,
    clear_value: ClearValue = .none,
};

pub const Desc = struct {
    attachments: []const RenderPassAttachment,
    viewport: ?math.Viewport = null,
    size: math.Size2Du,
};

pub const RenderPass = struct {
    ctx: *anyopaque,
    vtab: *const VTab,

    pub fn setViewport(self: RenderPass, viewport: math.Viewport) void {
        self.vtab.setViewport(self.ctx, viewport);
    }

    pub fn setScissor(self: RenderPass, scissor: math.Recti) void {
        self.vtab.setScissor(self.ctx, scissor);
    }

    pub fn draw(self: RenderPass, vertex_count: u32, instance_count: u32, first_vertex: u32, first_instance: u32) void {
        self.vtab.draw(self.ctx, vertex_count, instance_count, first_vertex, first_instance);
    }

    pub fn end(self: RenderPass) void {
        self.vtab.end(self.ctx);
    }

    pub const VTab = struct {
        setViewport: *const fn (*anyopaque, math.Viewport) void,
        setScissor: *const fn (*anyopaque, math.Recti) void,
        draw: *const fn (*anyopaque, u32, u32, u32, u32) void,
        end: *const fn (*anyopaque) void,
    };
};
