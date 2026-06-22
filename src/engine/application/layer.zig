const std = @import("std");
const builint = @import("builtin");

const utils = @import("utils");
const Context = @import("Context.zig");
const Renderer = @import("../renderer/Renderer.zig").Renderer;
const WS = @import("../window_system/WindowSystem.zig");
const Event = WS.Event;

pub const Id = utils.DistinctInt(.layer, u32);

const use_debug_name = builint.mode == .Debug or builint.mode == .ReleaseSafe;

pub const Layer = struct {
    ctx: *anyopaque,
    vtab: VTab,
    id: Id,

    pub fn onAttach(self: Layer, app_ctx: *Context) void {
        self.vtab.onAttach(self.ctx, app_ctx);
    }

    pub fn onDetach(self: Layer, app_ctx: *Context) void {
        self.vtab.onDetach(self.ctx, app_ctx);
    }

    pub fn onUpdate(self: Layer, app_ctx: *Context, time_step: f32) void {
        self.vtab.onUpdate(self.ctx, app_ctx, time_step);
    }

    pub fn onRender(self: Layer, renderer: *Renderer) void {
        self.vtab.onRender(self.ctx, renderer);
    }

    pub fn onEvent(self: Layer, app_ctx: *Context, event: Event) bool {
        return self.vtab.onEvent(self.ctx, app_ctx, event);
    }

    pub const VTab = struct {
        onAttach: *const fn (*anyopaque, *Context) void,
        onDetach: *const fn (*anyopaque, *Context) void,
        onUpdate: *const fn (*anyopaque, *Context, f32) void,
        onRender: *const fn (*anyopaque, *Renderer) void,
        onEvent: *const fn (*anyopaque, *Context, Event) bool,
    };

    pub fn init(ptr: anytype) Layer {
        const ChildT: type = switch (@typeInfo(@TypeOf(ptr))) {
            .pointer => |info| info.child,
            else => @compileError("ptr needs to be a ptr type"),
        };

        return .{
            .ctx = ptr,
            .vtab = GenVtab(ChildT),
            .id = Id.next(),
        };
    }

    pub fn format(self: Layer, writer: *std.Io.Writer) !void {
        if (use_debug_name) {
            try writer.print("{s}", .{self.vtab.debug_name});
        }
    }
};

pub const Manager = struct {
    allocator: std.mem.Allocator,
    layers: std.array_hash_map.Auto(Id, Layer) = .empty,

    const log = std.log.scoped(.layer_manager);

    pub fn init(allocator: std.mem.Allocator) Manager {
        return .{
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *Manager, app_ctx: *Context) void {
        var iter = self.revIter();
        while (iter.next()) |layer| {
            layer.onDetach(app_ctx);
        }
        self.layers.deinit(self.allocator);
    }

    pub fn pushLayer(self: *Manager, layer: Layer, app_ctx: *Context) void {
        layer.onAttach(app_ctx);
        self.layers.put(self.allocator, layer.id, layer) catch unreachable;
    }

    pub fn popLayer(self: *Manager, layer: Layer, app_ctx: *Context) void {
        layer.onDetach(app_ctx);
        _ = self.layers.orderedRemove(layer.id);
    }

    pub fn update(self: *Manager, app_ctx: *Context, time_step: f32) void {
        for (self.layers.items) |layer| {
            layer.onUpdate(app_ctx, time_step);
        }
    }

    pub fn processEvents(self: *Manager, app_ctx: *Context) void {
        const events = app_ctx.ws.pollEvents(self.allocator);
        defer self.allocator.free(events);
        for (events) |event| {
            var iter = self.revIter();
            while (iter.next()) |layer| {
                if (layer.onEvent(app_ctx, event)) {
                    break;
                }
            }
        }
    }

    pub fn render(self: *Manager, renderer: *Renderer) void {
        const iter = self.revIter();

        while (iter.next()) |layer| {
            layer.onRender(renderer);
        }
    }

    fn revIter(self: *Manager) RevIterator {
        return .{
            .layers = self.layers.values(),
        };
    }

    const RevIterator = struct {
        index: usize = 0,

        layers: []Layer,

        pub fn next(self: *RevIterator) ?Layer {
            if (self.index + 1 > self.layers.len) {
                return null;
            }
            const layer = self.layers[self.layers.len - self.index - 1];
            self.index += 1;
            return layer;
        }
    };
};

fn GenVtab(comptime T: type) Layer.VTab {
    const gen = struct {
        fn onAttach(ctx: *anyopaque, app_ctx: *Context) void {
            if (@hasDecl(T, "onAttach")) {
                const c: *T = @ptrCast(@alignCast(ctx));
                c.onAttach(app_ctx);
            }
        }

        fn onDetach(ctx: *anyopaque, app_ctx: *Context) void {
            if (@hasDecl(T, "onDetach")) {
                const c: *T = @ptrCast(@alignCast(ctx));
                c.onDetach(app_ctx);
            }
        }

        fn onUpdate(ctx: *anyopaque, app_ctx: *Context, time_step: f32) void {
            if (@hasDecl(T, "onUpdate")) {
                const c: *T = @ptrCast(@alignCast(ctx));
                c.onUpdate(app_ctx, time_step);
            }
        }
        fn onRender(ctx: *anyopaque, renderer: *Renderer) void {
            if (@hasDecl(T, "onRender")) {
                const c: *T = @ptrCast(@alignCast(ctx));
                c.onRender(renderer);
            }
        }

        fn onEvent(ctx: *anyopaque, app_ctx: *Context, event: Event) bool {
            if (@hasDecl(T, "onEvent")) {
                const c: *T = @ptrCast(@alignCast(ctx));
                return c.onEvent(app_ctx, event);
            } else {
                return false;
            }
        }
    };

    return Layer.VTab{
        .onAttach = &gen.onAttach,
        .onDetach = &gen.onDetach,
        .onRender = &gen.onRender,
        .onUpdate = &gen.onUpdate,
        .onEvent = &gen.onEvent,
    };
}
