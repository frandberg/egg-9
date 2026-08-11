const Gfx = @import("../graphics/Graphics.zig");
const math = @import("math");

pub const RenderTarget = union(enum) {
    surface: Gfx.SurfaceHandle,

    pub fn getSize(self: RenderTarget, graphics: Gfx.Context) !math.Size2Du {
        return switch (self) {
            .surface => |surface| {
                const size = try graphics.surfaceSize(surface);
                return size;
            },
        };
    }

    pub fn getFormat(self: RenderTarget, graphics: Gfx.Context) !Gfx.Format.Attachment {
        return switch (self) {
            .surface => |surface| {
                const format = try graphics.surfaceFormat(surface);
                return Gfx.Format.Attachment{ .color = format };
            },
        };
    }
};
