const math = @import("math");

const Gpu = @import("../gpu/gpu.zig");
const render_target = @import("render_target.zig");

const RenderTarget = render_target.RenderTarget;

pub const ColorAttachment = struct {
    target: RenderTarget,
    /// `null` loads what is already there instead of clearing. No default: a pass that does not say
    /// is more likely to have forgotten than to have meant either one.
    clear_value: ?ColorClearValue,
    /// A target of one sample, of the same format and size, that a multisampled `target` is resolved
    /// into at the end of the pass, each pixel its samples' average. The samples themselves are not
    /// kept: a later pass loading `target` reads what is undefined. `null` keeps them, unresolved.
    /// Refused unless `target` has four samples and this one (`error.ResolveTargetInvalid`).
    resolve: ?RenderTarget = null,
};

pub const DepthStencilAttachment = struct {
    target: RenderTarget,
    /// `null` loads the existing depth, for a second pass adding to what a first one wrote.
    clear_value: ?DepthStencilClearValue = .{ .depth = 1.0, .stencil = 0 },
    /// A target of one sample, of the same format and size, that a multisampled `target` is resolved
    /// into at the end of the pass, each pixel its first sample's depth — the one resolve every device
    /// has. As for color, the samples are not kept, and a resolve is refused unless `target` has four
    /// samples and this one (`error.ResolveTargetInvalid`).
    resolve: ?RenderTarget = null,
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

/// A render pass: what it draws into and what it reads. Every attachment has the same number of
/// samples (`error.RenderPassSamplesInvalid`), the number the pass's pipelines are built for.
pub const Desc = struct {
    color_attachments: []const ColorAttachment,
    depth_stencil_attachment: ?DepthStencilAttachment,
    /// Offscreen targets this pass reads as shader data. They are transitioned to `shader_read`
    /// *before* rendering starts, which is the only legal point — dynamic rendering forbids layout
    /// transitions between begin and end. A target listed here must not also be an attachment
    /// (`error.TargetIsBothAttachmentAndSampled`).
    sampled_targets: []const Gpu.OffscreenTarget.Handle = &.{},
    /// Buffers this pass's shaders read by address that a pass before it in the frame writes — a compute
    /// pass's lists — so the pass is ordered after it, as a compute pass's reads are
    /// (`ComputePass.Desc.reads`). A buffer an indirect draw reads its arguments from need not be named.
    read_buffers: []const Gpu.Buffer.Handle = &.{},
    viewport: ?math.Viewport = null,
    size: math.Size2Du,
    /// The slot this pass's time on the GPU is recorded into (`Gpu.Context.createPassTimes`), read
    /// back with `readPassTimes`. A slot past its set's count is `error.PassTimesSlotOutOfRange`, one
    /// a pass of the same frame already named `error.PassTimesSlotRepeated`.
    timed: ?Gpu.PassTimes.Slot = null,
};
