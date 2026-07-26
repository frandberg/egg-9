const utils = @import("utils");
const GraphicsContext = @import("Context.zig");

pub const SurfaceHandle = utils.DistinctInt(.surface, u32);

pub const SurfaceProvider = struct {
    ctx: *anyopaque,
    vtab: *const VTab,

    pub fn createSurface(self: SurfaceProvider) !void {
        try self.vtab.create_surface(self.ctx);
    }

    pub const VTab = struct {
        create_surface: *const fn (ctx: *anyopaque) anyerror!void,
    };
};
