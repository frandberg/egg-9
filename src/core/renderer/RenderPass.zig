const math = @import("math");

const Gfx = @import("../graphics/Graphics.zig");
const Buffer = Gfx.Buffer;
const Pipeline = Gfx.Pipeline;
const render_target = @import("render_target.zig");

pub const RenderTarget = render_target.RenderTarget;

const RenderPass = @This();

pub const ColorAttachment = struct {
    target: RenderTarget,
    /// `null` loads what is already there instead of clearing. No default: a pass that does not say
    /// is more likely to have forgotten than to have meant either one.
    clear_value: ?ColorClearValue,
};

pub const DepthStencilAttachment = struct {
    target: RenderTarget,
    /// `null` loads the existing depth, for a second pass adding to what a first one wrote.
    clear_value: ?DepthStencilClearValue = .{ .depth = 1.0, .stencil = 0 },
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
    /// Offscreen targets this pass reads as shader data. They are transitioned to `shader_read`
    /// *before* rendering starts, which is the only legal point — dynamic rendering forbids layout
    /// transitions between begin and end. A target listed here must not also be an attachment.
    sampled_targets: []const Gfx.OffscreenTarget.Handle = &.{},
    viewport: ?math.Viewport = null,
    size: math.Size2Du,
};
