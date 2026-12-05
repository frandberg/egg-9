//! A display link on a Metal layer: called on the main run loop, in every mode, as the display is ready
//! for the layer's next frame, with the drawable that frame draws into — at the display's own rate. It
//! stops while the layer is not on screen.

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
    /// The drawable the frame draws the layer into, which the callback keeps only by retaining it, and
    /// how long from the call until the display shows it.
    ready: *const fn (*anyopaque, *Drawable, shown_in: std.Io.Duration) void,
};

/// A link on `layer`, calling `callback` — which must stay where it is until `deinit` — from the current
/// run loop.
pub fn init(layer: *quartzcore.MetalLayer, callback: *const Callback) DisplayLink {
    const Delegate = objc.defineClass("Egg9DisplayLinkDelegate", foundation.Object, &.{"CAMetalDisplayLinkDelegate"}, &.{
        quartzcore.MetalDisplayLinkDelegate.implement(.metalDisplayLink, needsUpdate),
    });
    const delegate = objc.newInstance(Delegate, @constCast(callback));
    const link = quartzcore.MetalDisplayLink.initWithMetalLayer(layer);
    link.setDelegate(delegate);
    link.addToRunLoop(foundation.RunLoop.currentRunLoop(), foundation.run_loop_common_modes);
    return .{ .link = link, .delegate = delegate };
}

pub fn deinit(self: *DisplayLink) void {
    self.link.invalidate();
    self.link.release();
    objc.releaseObject(self.delegate);
}

fn needsUpdate(callback: *Callback, _: *quartzcore.MetalDisplayLink, update: *quartzcore.MetalDisplayLinkUpdate) void {
    // The update's time is on Core Animation's clock, which a caller's clock need not share: the time
    // left until it is passed on instead, measured on Core Animation's.
    const shown_in = update.targetPresentationTimestamp() - quartzcore.currentMediaTime();
    callback.ready(callback.context, update.drawable(), .fromNanoseconds(@intFromFloat(shown_in * std.time.ns_per_s)));
}
