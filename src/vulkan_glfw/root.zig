//! Vulkan presenting through GLFW: the one place the two concrete backends meet.
//!
//! Neither `vulkan_api` nor `glfw_api` imports the other. The Vulkan backend takes what presenting
//! needs as a `vulkan.Wsi` and adopts surfaces it is handed; this module builds both from GLFW, and
//! the runtime, which holds one of each backend, calls it. See `CLAUDE.md` beside this file.

const presentation = @import("presentation.zig");

pub const initLoader = presentation.initLoader;
pub const wsi = presentation.wsi;
pub const createSurface = presentation.createSurface;

test {
    _ = @import("presentation.zig");
}
