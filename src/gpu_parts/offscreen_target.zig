//! What an offscreen target's description may ask of any backend.

const std = @import("std");
const core = @import("core");

const Gpu = core.Gpu;

pub const CheckError = error{ OffscreenTargetSizeInvalid, StencilUnsupported, MultisampledReadUnsupported, ReadbackFormatUnsupported };

/// Refused: a side of nothing (`error.OffscreenTargetSizeInvalid`); a stencil format
/// (`error.StencilUnsupported`), since no pipeline declares stencil state, so nothing could draw into
/// one; four samples sampled or read back (`error.MultisampledReadUnsupported`), since no table element
/// names a multisampled image and a copy reads one sample; and a target read back in a format no copy
/// writes whole texels of (`error.ReadbackFormatUnsupported`) — at its creation, since a target that
/// can never be read back should not be creatable as one.
pub fn checkDesc(desc: Gpu.OffscreenTarget.Desc) CheckError!void {
    if (desc.size.width == 0 or desc.size.height == 0) return error.OffscreenTargetSizeInvalid;
    switch (desc.format) {
        .color, .depth => {},
        .stencil, .depth_stencil => return error.StencilUnsupported,
    }
    if (desc.samples != .one and (desc.sampled or desc.readable)) return error.MultisampledReadUnsupported;
    if (desc.readable and Gpu.OffscreenTarget.computeReadbackSize(desc.size, desc.format) == null) return error.ReadbackFormatUnsupported;
}
