const utils = @import("utils");
const GraphicsContext = @import("Context.zig");

pub const SurfaceHandle = utils.DistinctHandle(.surface, u32);

pub const SurfaceProvider = struct {
    ctx: *anyopaque,
    vtab: *const VTab,

    pub fn createSurface(self: SurfaceProvider, graphics_context: GraphicsContext, surface_handle: SurfaceHandle) !void {
        try self.vtab.create_surface(self.ctx, graphics_context, surface_handle);
    }

    pub const VTab = struct {
        create_surface: *const fn (ctx: *anyopaque, graphics_context: GraphicsContext, surface_handle: SurfaceHandle) anyerror!void,
    };
};
