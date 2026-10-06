const builtin = @import("builtin");

pub const GraphicsApi = enum { vulkan };
pub const WindowSystemApi = enum { glfw };

pub const VulkanConfig = struct {
    enable_rendering: bool,
    enable_presentation: bool,
    enable_validation_layers: bool = builtin.mode == .Debug or builtin.mode == .ReleaseSafe,
    /// How many frames the CPU may run ahead before waiting on the GPU. Every per-frame resource
    /// creates exactly this many slots, so this is a real resource multiplier and not a capacity
    /// hint: `n` command pools, `n` images per offscreen target, and `n` whole allocations for every
    /// dynamic buffer (see `vulkan/Resources/Buffer.zig`). Depths above 4 are also already
    /// pathological for input latency, which is why `Backend` rejects them at compile time.
    ///
    /// **Not a `comptime` field**, deliberately. The value is already comptime-*known* because
    /// `Backend` takes `comptime cfg: VulkanConfig`, which is what lets it be an array length.
    /// Marking the field `comptime` would pin it to this default and no app could pick 1, 2 or 4 —
    /// the opposite of the point.
    max_frames_in_flight: u32 = 3,
};

pub const GlfwConfig = struct {};

pub const GraphicsConfig = union(GraphicsApi) {
    vulkan: VulkanConfig,

    pub fn enableRendering(self: GraphicsConfig) bool {
        return switch (self) {
            .vulkan => |backend_config| backend_config.enable_rendering,
        };
    }

    pub fn enablePresentation(self: GraphicsConfig) bool {
        return switch (self) {
            .vulkan => |backend_config| backend_config.enable_presentation,
        };
    }
};

pub const WindowSystemConfig = union(WindowSystemApi) {
    glfw: GlfwConfig,
};

/// What the engine builds in. A field is optional here only when a *platform* may not provide it —
/// a headless build has no window system and no GPU. Subsystems with no such constraint (the asset
/// manager, for one) are always present; where they depend on an optional system, the individual
/// *operation* is gated instead. See `core.Assets`, whose `texture` is a compile error without
/// graphics while `shaderCode` is always available.
pub const Config = struct {
    window_system: ?WindowSystemConfig = null,
    graphics: ?GraphicsConfig = null,

    pub fn validate(comptime self: Config) void {
        if (self.graphics) |gfx| {
            if (comptime gfx.enablePresentation() and self.window_system == null) {
                @compileError("Presentation requires a window system to be configured.");
            }
        }
    }

    /// Named so call sites read as one condition rather than re-deriving `!= null` each time.
    pub fn hasGraphics(comptime self: Config) bool {
        return self.graphics != null;
    }

    pub fn hasWindowSystem(comptime self: Config) bool {
        return self.window_system != null;
    }

    pub fn enableRendering(comptime self: Config) bool {
        if (self.graphics) |gfx| {
            return gfx.enableRendering();
        }
        return false;
    }

    pub fn enablePresentation(comptime self: Config) bool {
        if (self.graphics) |gfx| {
            return gfx.enablePresentation();
        }
        return false;
    }
};
