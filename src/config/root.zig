const builtin = @import("builtin");

pub const GraphicsApi = enum { vulkan };
pub const WindowSystemApi = enum { glfw };

pub const VulkanConfig = struct {
    enable_rendering: bool,
    enable_presentation: bool,
    enable_validation_layers: bool = builtin.mode == .Debug or builtin.mode == .ReleaseSafe,
};

pub const GlfwConfig = struct {};

pub const GraphicsConfig = union(GraphicsApi) {
    vulkan: VulkanConfig,

    pub fn enableRenderer(self: GraphicsConfig) bool {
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

pub const Config = struct {
    window_system: ?WindowSystemConfig = null,
    graphics: ?GraphicsConfig = null,
    /// Enables the runtime asset manager and `RuntimeContext.assets()`.
    assets: bool = false,

    pub fn validate(comptime self: Config) void {
        if (self.graphics) |gfx| {
            if (comptime gfx.enablePresentation() and self.window_system == null) {
                @compileError("Presentation requires a window system to be configured.");
            }
        }
        if (self.assets and self.graphics == null) {
            @compileError("Assets require graphics to be configured; the asset manager uploads textures.");
        }
    }

    pub fn enableRenderer(comptime self: Config) bool {
        if (self.graphics) |gfx| {
            return gfx.enableRenderer();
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
