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
/// `null` for a format readback does not support. The list is the formats a render target in this
/// engine is actually created with plus their obvious siblings, not the whole `Format.Color` set —
/// an entry here is a promise the copy path has been thought through for that texel size, and a
/// compressed or packed format has not.
pub fn readbackSize(size: math.Size2Du, format: Format) ?usize {
    const texel: usize = switch (format) {
        .color => |color| switch (color) {
            .r8g8b8a8_unorm, .r8g8b8a8_srgb, .b8g8r8a8_unorm, .b8g8r8a8_srgb => 4,
            .r16g16b16a16_sfloat => 8,
            .r32g32b32a32_sfloat => 16,
            else => return null,
        },
        .depth, .stencil, .depth_stencil => return null,
    };
    return texel * size.width * size.height;
}
