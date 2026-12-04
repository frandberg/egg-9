//! A layer for Metal to draw a Cocoa window with.

const darwin = @import("darwin");

const appkit = darwin.appkit;
const quartzcore = darwin.quartzcore;
const objc = darwin.objc;

/// What `attachLayer` and `layerOf` fail with: a window with no view, or a view with no Metal layer.
pub const Error = error{WindowViewMissing};

/// A `CAMetalLayer` made the layer of `window`'s view, at the window's backing scale, for
/// `Backend.adoptSurface` to take. The caller owns one reference; the view holds its own for as long
/// as the window lives.
pub fn attachLayer(window: *appkit.Window) Error!*quartzcore.MetalLayer {
    const view = window.contentView() orelse return error.WindowViewMissing;
    const layer = quartzcore.MetalLayer.new();
    // The layer first, then `wantsLayer`: a view handed its layer hosts it, rather than making one.
    view.setLayer(layer);
    view.setWantsLayer(true);
    layer.setContentsScale(window.backingScaleFactor());
    return layer;
}

/// The Metal layer `attachLayer` gave `window`'s view.
pub fn layerOf(window: *appkit.Window) Error!*quartzcore.MetalLayer {
    const view = window.contentView() orelse return error.WindowViewMissing;
    return objc.cast(quartzcore.MetalLayer, view.layer()) orelse error.WindowViewMissing;
}
