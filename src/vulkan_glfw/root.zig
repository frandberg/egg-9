//! Vulkan presenting through GLFW: the one place the two concrete backends meet.
//!
//! The Vulkan backend takes what presenting needs as a `vulkan.Wsi` and adopts surfaces it is
//! handed; this module builds both from GLFW. Call `initLoader` before `glfw.init`, then `wsi` before
//! the Vulkan backend starts, then `createSurface` per window (`src/vulkan_glfw/CLAUDE.md`).

const presentation = @import("presentation.zig");

pub const Error = presentation.Error;
pub const initLoader = presentation.initLoader;
pub const wsi = presentation.wsi;
pub const createSurface = presentation.createSurface;

test {
    _ = @import("presentation.zig");
}
