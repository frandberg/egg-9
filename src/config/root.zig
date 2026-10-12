const builtin = @import("builtin");

pub const GpuApi = enum { vulkan };
pub const WindowSystemApi = enum { glfw };

pub const VulkanConfig = struct {
    enable_rendering: bool,
    enable_presentation: bool,
    enable_validation_layers: bool = builtin.mode == .debug or builtin.mode == .safe,
    /// How many frames the CPU may run ahead before waiting on the GPU. Every per-frame resource
    /// creates exactly this many slots, so this is a real resource multiplier and not a capacity
    /// hint: `n` command pools, `n` images per offscreen target, and `n` whole allocations for every
    /// dynamic buffer (see `vulkan/Resources/Buffer.zig`). Depths above 4 are also already
    /// pathological for input latency; `Backend` rejects depths outside 1..8 at compile time.
    ///
    /// **Not a `comptime` field**, deliberately. The value is already comptime-*known* because
    /// `Backend` takes `comptime cfg: VulkanConfig`, which is what lets it be an array length.
    /// Marking the field `comptime` would pin it to this default and no app could pick 1, 2 or 4 —
    /// the opposite of the point.
    max_frames_in_flight: u32 = 3,
    /// Elements in the device's global texture table: every texture takes one, every sampled
    /// offscreen target one per frame in flight. About 16 bytes of descriptor each, and unwritten
    /// elements cost nothing at draw time, so this is sized generously rather than tuned. Exhausting
    /// it is `error.TextureTableFull` at creation, never a silent cap. Checked against the device's
    /// update-after-bind limit when the backend starts.
    max_textures: u32 = 16384,
    /// Elements in the global sampler table. A renderer needs a handful (linear and nearest, clamped
    /// and repeating); this leaves room for systems that want their own.
    max_samplers: u32 = 64,
};

pub const GlfwConfig = struct {};

pub const GpuConfig = union(GpuApi) {
    vulkan: VulkanConfig,

    pub fn enableRendering(self: GpuConfig) bool {
        return switch (self) {
            .vulkan => |backend_config| backend_config.enable_rendering,
        };
    }

    pub fn enablePresentation(self: GpuConfig) bool {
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
/// a GPU while `shaderCode` is always available.
pub const Config = struct {
    window_system: ?WindowSystemConfig = null,
    gpu: ?GpuConfig = null,

    pub fn validate(comptime self: Config) void {
        if (self.gpu) |gfx| {
            if (comptime gfx.enablePresentation() and self.window_system == null) {
                @compileError("Presentation requires a window system to be configured.");
            }
        }
    }

    /// Named so call sites read as one condition rather than re-deriving `!= null` each time.
    pub fn hasGpu(comptime self: Config) bool {
        return self.gpu != null;
    }

    pub fn hasWindowSystem(comptime self: Config) bool {
        return self.window_system != null;
    }

    pub fn enableRendering(comptime self: Config) bool {
        if (self.gpu) |gfx| {
            return gfx.enableRendering();
        }
        return false;
    }

    pub fn enablePresentation(comptime self: Config) bool {
        if (self.gpu) |gfx| {
            return gfx.enablePresentation();
        }
        return false;
    }
};
