//! Metal presenting through Cocoa: a `CAMetalLayer` on a window's view, which the Metal backend adopts
//! as the window's surface, and the display link that hands each frame its drawable
//! (`src/metal_cocoa/CLAUDE.md`).

const presentation = @import("presentation.zig");

pub const Error = presentation.Error;
pub const attachLayer = presentation.attachLayer;
pub const layerOf = presentation.layerOf;
pub const DisplayLink = @import("DisplayLink.zig");

test {
    _ = @import("presentation.zig");
    _ = @import("DisplayLink.zig");
}
