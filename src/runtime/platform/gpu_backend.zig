//! The GPU backend the program is built on: one, its target's (`install_options.gpu`, `build/app/App.zig`),
//! each backend's runtime part a file of its own in `gpu/` — the library it opens first, its start, and
//! where it meets the window system. Every file has the same declarations, which the runtime uses.

const install_options = @import("install_options");

const chosen = switch (install_options.gpu) {
    .vulkan => @import("gpu/vulkan.zig"),
    .metal => @import("gpu/metal.zig"),
};

/// What the backend opens before the window system starts, held until after the backend stops.
pub const Bootstrap = chosen.Bootstrap;
pub const OpenError = chosen.OpenError;
pub const open = chosen.open;
pub const default_log_scope_levels = chosen.default_log_scope_levels;
pub const Backend = chosen.Backend;
pub const StartError = chosen.StartError;
pub const start = chosen.start;
pub const connectWindowSystem = chosen.connectWindowSystem;
pub const CreateSurfaceError = chosen.CreateSurfaceError;
pub const createSurface = chosen.createSurface;
