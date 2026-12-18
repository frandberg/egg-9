//! What a render pass's description may ask, checked before a backend records anything of the pass.

const std = @import("std");
const core = @import("core");

const Gpu = core.Gpu;
const RenderPass = core.rendering.RenderPass;
const RenderTarget = core.rendering.RenderTarget;

/// The samples a pass's attachments have: every one those of the first.
pub const Samples = struct {
    first: ?Gpu.Samples = null,

    /// An attachment of `samples`: refused when the attachments before it have others
    /// (`error.RenderPassSamplesInvalid`).
    pub fn check(self: *Samples, samples: Gpu.Samples) error{RenderPassSamplesInvalid}!void {
        if (self.first) |first| {
            if (first != samples) return error.RenderPassSamplesInvalid;
        } else self.first = samples;
    }
};

/// Refused when a target `desc` samples is also one it draws or resolves into
/// (`error.TargetIsBothAttachmentAndSampled`): a target is read or written by a pass, never both.
pub fn checkSampledTargets(desc: RenderPass.Desc) error{TargetIsBothAttachmentAndSampled}!void {
    for (desc.sampled_targets) |handle| {
        for (desc.color_attachments) |attachment| {
            if (names(attachment.target, handle) or names(attachment.resolve, handle)) return error.TargetIsBothAttachmentAndSampled;
        }
        if (desc.depth_stencil_attachment) |attachment| {
            if (names(attachment.target, handle) or names(attachment.resolve, handle)) return error.TargetIsBothAttachmentAndSampled;
        }
    }
}

fn names(target: ?RenderTarget, handle: Gpu.OffscreenTarget.Handle) bool {
    const named = target orelse return false;
    return named == .offscreen and named.offscreen.eql(handle);
}

test "a pass's attachments are refused samples other than the first's" {
    var samples: Samples = .{};
    try samples.check(.four);
    try samples.check(.four);
    try std.testing.expectError(error.RenderPassSamplesInvalid, samples.check(.one));
}

test "a target sampled is refused as an attachment or a resolve of the same pass, and allowed beside them" {
    const sampled = Gpu.OffscreenTarget.Handle.next();
    const drawn = Gpu.OffscreenTarget.Handle.next();
    const base: RenderPass.Desc = .{ .color_attachments = &.{}, .depth_stencil_attachment = null, .sampled_targets = &.{sampled}, .size = .{ .width = 1, .height = 1 } };

    var as_color = base;
    as_color.color_attachments = &.{.{ .target = .{ .offscreen = sampled }, .clear_value = null }};
    try std.testing.expectError(error.TargetIsBothAttachmentAndSampled, checkSampledTargets(as_color));

    var as_resolve = base;
    as_resolve.color_attachments = &.{.{ .target = .{ .offscreen = drawn }, .clear_value = null, .resolve = .{ .offscreen = sampled } }};
    try std.testing.expectError(error.TargetIsBothAttachmentAndSampled, checkSampledTargets(as_resolve));

    var as_depth_resolve = base;
    as_depth_resolve.depth_stencil_attachment = .{ .target = .{ .offscreen = drawn }, .resolve = .{ .offscreen = sampled } };
    try std.testing.expectError(error.TargetIsBothAttachmentAndSampled, checkSampledTargets(as_depth_resolve));

    var beside = base;
    beside.color_attachments = &.{.{ .target = .{ .offscreen = drawn }, .clear_value = null }};
    try checkSampledTargets(beside);
}
