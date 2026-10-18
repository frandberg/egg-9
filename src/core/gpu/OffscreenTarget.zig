const math = @import("math");
const utils = @import("utils");
const fmt = @import("format.zig");
const Format = fmt.Format;

pub const Handle = utils.DistinctInt(.offscreen_target, u32);

/// A render target the engine owns, as opposed to a swapchain image it acquires.
///
/// Covers both depth buffers and render-to-texture colour: neither is ever presented, which is what
/// "offscreen" means here. `format` picks which — a `.depth`/`.stencil`/`.depth_stencil` format gets
/// a depth-stencil attachment, a `.color` format gets a colour attachment.
///
/// One handle stands for one image *per frame in flight*; the backend picks the right one for the
/// frame recording into it. That is why one cannot be named by a single descriptor: sampling one
/// means putting *every* frame's image into a bindless table with `Context.writeOffscreenTarget`,
/// then asking `CommandBuffer.offscreenTextureIndex` which element the recording frame should read.
/// A plain descriptor would pin one frame's image forever, which is what `writeShaderData` rejects
/// the `.offscreen` variant to prevent.
pub const Desc = struct {
    size: math.Size2Du,
    format: Format,
    /// Adds `sampled` usage so a later pass can read the target. A pass that samples it must list it
    /// in `RenderPass.Desc.sampled_targets` so the layout transition happens before rendering starts.
    sampled: bool = false,
    /// Adds `transfer_src` usage so `CommandBuffer.copyOffscreenTargetToBuffer` can copy it to the
    /// CPU — a screenshot, or a golden-image test. Colour formats only, and only those
    /// `readbackSize` knows.
    readable: bool = false,
};

/// Bytes `CommandBuffer.copyOffscreenTargetToBuffer` writes for a target of this size and format:
/// rows tightly packed, top row first, channels in the format's own order and encoding (an `_srgb`
/// target reads back encoded bytes, a `b8g8r8a8` one in BGRA order).
///
/// `null` for a format readback does not support: depth and stencil, and any colour format without a
/// whole number of bytes per texel (`Format.Color.texelSize`) — a compressed one. It kept a short list
/// of its own once, beside the backend's upload table.
pub fn readbackSize(size: math.Size2Du, format: Format) ?usize {
    const texel = switch (format) {
        .color => |color| color.texelSize() orelse return null,
        .depth, .stencil, .depth_stencil => return null,
    };
    return texel * size.width * size.height;
}
