//! Metal presenting through GLFW: a `CAMetalLayer` on a GLFW window's view, which the Metal backend
//! adopts as the window's surface (`src/metal_glfw/CLAUDE.md`).

const presentation = @import("presentation.zig");

pub const Error = presentation.Error;
pub const attachLayer = presentation.attachLayer;

test {
    _ = @import("presentation.zig");
}
