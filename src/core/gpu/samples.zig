/// How many samples each pixel of a target holds, and so how many a pipeline drawing into it rasterizes.
///
/// One or four: every device supports both for depth and for every color format a target can be,
/// so neither needs asking. A target of four is drawn into and resolved, never read
/// (`OffscreenTarget.Desc.samples`, `RenderPass.ColorAttachment.resolve`).
pub const Samples = enum {
    one,
    four,

    /// The number of samples.
    pub fn count(self: Samples) u32 {
        return switch (self) {
            .one => 1,
            .four => 4,
        };
    }
};
