//! A display link on a Metal layer: called on the main run loop, in every mode, as the display is ready
//! for the layer's next frame, with the drawable that frame draws into — at the rate asked for, as the
//! display allows. It stops while the layer is not on screen.

const std = @import("std");
const darwin = @import("darwin");

const objc = darwin.objc;
const foundation = darwin.foundation;
const quartzcore = darwin.quartzcore;

const DisplayLink = @This();

link: *quartzcore.MetalDisplayLink,
delegate: *objc.Object,

/// A drawable of the layer's: a texture to draw a frame into, and what presents it.
pub const Drawable = quartzcore.MetalDrawable;

/// What the link calls, with `context`, for each frame.
pub const Callback = struct {
    context: *anyopaque,
    /// The drawable the frame draws the layer into, which the callback keeps only by retaining it.
    ready: *const fn (*anyopaque, *Drawable) void,
};

/// A link on `layer`, asking for `rate_hz` frames a second, calling `callback` — which must stay where it
/// is until `deinit` — from the current run loop.
pub fn init(layer: *quartzcore.MetalLayer, rate_hz: f32, callback: *const Callback) DisplayLink {
    const Delegate = objc.defineClass("Egg9DisplayLinkDelegate", foundation.Object, &.{"CAMetalDisplayLinkDelegate"}, &.{
        quartzcore.MetalDisplayLinkDelegate.implement(.metalDisplayLink, needsUpdate),
    });
    const delegate = objc.newInstance(Delegate, @constCast(callback));
    const link = quartzcore.MetalDisplayLink.initWithMetalLayer(layer);
    link.setDelegate(delegate);
    link.setPreferredFrameRateRange(.{ .minimum = rate_hz, .maximum = rate_hz, .preferred = rate_hz });
    link.addToRunLoop(foundation.RunLoop.currentRunLoop(), foundation.run_loop_common_modes);
    return .{ .link = link, .delegate = delegate };
}

pub fn deinit(self: *DisplayLink) void {
    self.link.invalidate();
    self.link.release();
    objc.releaseObject(self.delegate);
}

fn needsUpdate(callback: *Callback, _: *quartzcore.MetalDisplayLink, update: *quartzcore.MetalDisplayLinkUpdate) void {
    callback.ready(callback.context, update.drawable());
}
