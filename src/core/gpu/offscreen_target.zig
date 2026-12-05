const math = @import("math");
const utils = @import("utils");
const fmt = @import("format.zig");
const Format = fmt.Format;
const Samples = @import("samples.zig").Samples;

pub const Handle = utils.DistinctInt(.offscreen_target, u32);

/// A render target the engine owns, as opposed to a swapchain image it acquires.
///
/// Covers both depth buffers and render-to-texture color: neither is ever presented, which is what
/// "offscreen" means here. `format` picks which — a `.depth` format gets a depth attachment, a
/// `.color` format a color attachment.
///
/// **Stencil is not supported.** No pipeline declares a stencil format or stencil state
/// (`Pipeline.GraphicsDesc.depth_format` is depth only), so a `.stencil` or `.depth_stencil` format is
/// `error.StencilUnsupported` at creation rather than a target nothing could draw into.
///
/// One handle stands for one image *per frame in flight*; the backend picks the right one for the
/// frame recording into it. So no descriptor can name one: a target created `sampled` holds one
/// element of the global texture table per frame slot, and `CommandBuffer.offscreenTextureIndex` says
/// which the recording frame reads.
pub const Desc = struct {
    size: math.Size2Du,
    format: Format,
    /// Adds `sampled` usage so a later pass can read the target. A pass that samples it must list it
    /// in `RenderPass.Desc.sampled_targets` so the layout transition happens before rendering starts.
    sampled: bool = false,
    /// Adds `transfer_src` usage so `CommandBuffer.copyOffscreenTargetToBuffer` can copy it to the
    /// CPU — a screenshot, or a golden-image test. Color formats only, and only those
    /// `computeReadbackSize` knows.
    readable: bool = false,
    /// Samples a pixel holds. A target of four is an attachment alone, resolved into a target of one
    /// at the end of the pass that draws it (`RenderPass.ColorAttachment.resolve`): it cannot be
    /// `sampled` or `readable` (`error.MultisampledReadUnsupported`).
    samples: Samples = .one,
};

/// Bytes `CommandBuffer.copyOffscreenTargetToBuffer` writes for a target of this size and format:
/// rows tightly packed, top row first, channels in the format's own order and encoding (an `_srgb`
/// target reads back encoded bytes, a `b8g8r8a8` one in BGRA order).
///
/// `null` for a format readback does not support: depth and stencil, and any color format without a
/// whole number of bytes per texel (`Format.Color.texelSize`), such as a compressed one.
pub fn computeReadbackSize(size: math.Size2Du, format: Format) ?usize {
    const texel = switch (format) {
        .color => |color| color.texelSize() orelse return null,
        .depth, .stencil, .depth_stencil => return null,
    };
    return texel * size.width * size.height;
}
