const math = @import("math");

const Gfx = @import("../graphics/Graphics.zig");
const Buffer = Gfx.Buffer;
const Pipeline = Gfx.Pipeline;
const render_target = @import("render_target.zig");

pub const RenderTarget = render_target.RenderTarget;

const RenderPass = @This();

pub const ClearValue = union(enum) {
    none,
    color: ColorClearValue,
    depth_stencil: DepthStencilClearValue,
};

pub const ColorAttachment = struct {
    target: RenderTarget,
    clear_value: ColorClearValue,
};

pub const DepthStencilAttachment = struct {
    target: RenderTarget,
};

pub const DepthStencilUsage = enum {
    depth,
    stencil,
    depth_stencil,
};

pub const ColorClearValue = union(enum) {
    float: [4]f32,
    uint: [4]u32,
    int: [4]i32,
};

pub const DepthStencilClearValue = struct {
    depth: f32,
    stencil: u32,
};

pub const Desc = struct {
    color_attachments: []const ColorAttachment,
    depth_stencil_attachment: ?DepthStencilAttachment,
    viewport: ?math.Viewport = null,
    size: math.Size2Du,
};
