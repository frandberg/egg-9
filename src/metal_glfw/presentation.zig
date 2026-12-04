//! A layer for Metal to draw a GLFW window with.

const glfw = @import("glfw");
const darwin = @import("darwin");

const objc = darwin.objc;
const appkit = darwin.appkit;
const quartzcore = darwin.quartzcore;

/// What `attachLayer` fails with: a window GLFW has no Cocoa window or view for.
pub const Error = error{WindowViewMissing};

/// A `CAMetalLayer` made the layer of `window`'s view, at the window's backing scale, for
/// `Backend.adoptSurface` to take. The caller owns one reference; the view holds its own for as long
/// as the window lives.
pub fn attachLayer(window: *glfw.Window) Error!*quartzcore.MetalLayer {
    const ns_window = objc.cast(appkit.Window, glfw.getCocoaWindow(window)) orelse return error.WindowViewMissing;
    const view = ns_window.contentView() orelse return error.WindowViewMissing;
    const layer = quartzcore.MetalLayer.new();
    // The layer first, then `wantsLayer`: a view handed its layer hosts it, rather than making one.
    view.setLayer(layer);
    view.setWantsLayer(true);
    layer.setContentsScale(ns_window.backingScaleFactor());
    return layer;
}
