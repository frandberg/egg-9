const std = @import("std");
const vulkan = @import("vulkan_api");
const glfw = @import("glfw_api");

const engine = @import("engine");
const Context = engine.PlatformContext;
const Event = engine.WindowSystem.Event;

const Platform = @This();

gfx: GraphicsBackend,
ws: WindowSystemBackend,

pub const GraphicsBackendTag = enum {
    vulkan,
};

pub const WindowSystemBackendTag = enum {
    glfw,
};

pub fn init(allocator: std.mem.Allocator, gfx_tag: GraphicsBackendTag, ws_tag: WindowSystemBackendTag) !Platform {
    const ws_backend: WindowSystemBackend = switch (ws_tag) {
        .glfw => .{ .glfw = try glfw.Backend.init(allocator) },
    };

    const gfx_backend = switch (gfx_tag) {
        .vulkan => vulkan_init: {
            const wsi_support: vulkan.wsi.Support = switch (ws_backend) {
                .glfw => |glfw_backend| glfw_backend.vulkanWsiSupport(),
            };
            break :vulkan_init GraphicsBackend{ .vulkan = try vulkan.Backend.init(allocator, .{}, wsi_support) };
        },
    };

    return .{
        .ws = ws_backend,
        .gfx = gfx_backend,
    };
}
pub fn deinit(self: *Platform) void {
    switch (self.gfx) {
        .vulkan => |*vulkan_backend| vulkan_backend.deinit(),
    }

    switch (self.ws) {
        .glfw => |*glfw_backend| glfw_backend.deinit(),
    }
}

pub fn context(self: *Platform) Context {
    const gfx_ctx: engine.Graphics.Context = switch (self.gfx) {
        .vulkan => |*vulkan_backend| vulkan_backend.graphicsContext(),
    };
    const ws_ctx: engine.WindowSystem.Context = switch (self.ws) {
        .glfw => |*glfw_backend| glfw_backend.windowSystemContext(),
    };

    return .{
        .ctx = self,
        .gfx = gfx_ctx,
        .ws = ws_ctx,
        .vtab = &ctx_vtab,
    };
}

pub const GraphicsBackend = union(GraphicsBackendTag) {
    vulkan: vulkan.Backend,

    pub fn beginRendering(self: *GraphicsBackend) !engine.Renderer {
        return switch (self.*) {
            .vulkan => |*vulkan_backend| vulkan_backend.beginRendering(),
        };
    }

    pub fn endRendering(self: *GraphicsBackend) void {
        switch (self.*) {
            .vulkan => |*vulkan_backend| vulkan_backend.endRendering() catch @panic("Failed to end rendering"),
        }
    }

    pub fn submit(self: *GraphicsBackend, frame_index: usize) !void {
        switch (self.*) {
            .vulkan => |*vulkan_backend| try vulkan_backend.submit(frame_index),
        }
    }

    pub fn waitDeviceIdle(self: *GraphicsBackend) void {
        switch (self.*) {
            .vulkan => |*vulkan_backend| vulkan_backend.waitDeviceIdle(),
        }
    }
};

pub const WindowSystemBackend = union(WindowSystemBackendTag) {
    glfw: glfw.Backend,

    pub fn pollEvents(self: *WindowSystemBackend, frame_allocator: std.mem.Allocator) []const Event {
        return switch (self.*) {
            .glfw => |*glfw_backend| glfw_backend.pollEvents(frame_allocator),
        };
    }
};

const ctx_vtab = Context.VTab{
    .create_window_surface = &createWindowSurface,
};

fn createWindowSurface(ctx: *anyopaque, window_handle: engine.WindowSystem.WindowHandle, surface_handle: engine.Graphics.SurfaceHandle) !void {
    const self: *Platform = @ptrCast(@alignCast(ctx));
    switch (self.gfx) {
        .vulkan => |*vulkan_backend| {
            const surface_provider = switch (self.ws) {
                .glfw => |glfw_backend| try glfw_backend.vulkanSurfaceProvider(window_handle),
            };
            try vulkan_backend.createSurface(surface_provider, surface_handle);
        },
    }
}
