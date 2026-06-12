const std = @import("std");
const core = @import("core");
const Layer = @import("Layer.zig");

const Event = @import("event").Event;

const Renderer = @import("Renderer");

active: ActiveLayers,
inactive: InactiveLayers,

const log = std.log.scoped(.layer_manager);

const Manager = @This();

pub fn init(allocator: std.mem.Allocator) !Manager {
    return .{
        .active = .{
            .allocator = allocator,
            .layers = .empty,
            .layer_count = 0,
        },
        .inactive = .{
            .allocator = allocator,
            .layers = .empty,
        },
    };
}

pub fn deinit(self: *Manager) void {
    self.active.deinit();
}

pub fn update(self: *Manager) void {
    self.active.update();
}

pub fn dipatchEvents(self: *const Manager, events: []const Event) void {
    self.active.dispatchEvents(events);
}

pub fn render(self: *Manager, frame_ctx: Renderer.Context.FrameContext) void {
    self.active.render(frame_ctx);
}

pub fn addLayer(self: *Manager, layer_id: Layer.LayerID, layer: Layer) void {
    self.inactive.addLayer(layer_id, layer);
}

pub fn removeLayer(self: *Manager, layer_id: Layer.LayerID) void {
    if (self.inactive.fetchRemoveLayer(layer_id)) |_| {
        return;
    }
    _ = self.active.detachLayer(layer_id);
}

pub fn attachLayer(self: *Manager, layer_id: Layer.LayerID) void {
    if (self.inactive.layers.len == 0) {
        log.warn("Cannot attach layer with id {}: no inactive layers available", .{layer_id});
        return;
    }

    if (self.inactive.fetchRemoveLayer(layer_id)) |layer| {
        self.active.attachLayer(layer_id, layer);
    } else {
        log.warn("Cannot attach layer with id {}: layer not found in inactive stack", .{layer_id});
    }
}

pub fn attachOverlay(self: *Manager, layer_id: Layer.LayerID) void {
    if (self.inactive.layers.len == 0) {
        log.warn("Cannot attach overlay with id {}: no inactive layers available", .{layer_id});
        return;
    }

    if (self.inactive.fetchRemoveLayer(layer_id)) |overlay| {
        self.active.attachOverlay(layer_id, overlay);
    } else {
        log.warn("Cannot attach overlay with id {}: layer not found in inactive stack", .{layer_id});
    }
}

pub fn detachLayer(self: *Manager, layer_id: Layer.LayerID) void {
    if (self.active.detachLayer(layer_id)) |layer| {
        self.inactive.addLayer(layer_id, layer);
    } else {
        log.warn("Cannot detach layer with id {}: layer not found in active stack", .{layer_id});
    }
}

pub fn detachOverlay(self: *Manager, layer_id: Layer.LayerID) void {
    if (self.active.detachOverlay(layer_id)) |overlay| {
        self.inactive.addLayer(layer_id, overlay);
    } else {
        log.warn("Cannot detach overlay with id {}: layer not found in active stack", .{layer_id});
    }
}

const Entry = struct {
    layer_id: Layer.LayerID,
    layer: Layer,
};

const ActiveLayers = struct {
    allocator: std.mem.Allocator,
    layers: std.MultiArrayList(Entry),
    layer_count: u32,

    fn deinit(self: *ActiveLayers) void {
        const all_layers = self.layers.items(.layer);
        for (0..all_layers.len) |i| {
            const layer = all_layers[all_layers.len - 1 - i];
            layer.onDetach(layer.ctx);
        }
        self.layers.deinit(self.allocator);
    }

    fn dispatchEvents(self: *ActiveLayers, event_queue: []const Event) void {
        const all_layers = self.layers.items(.layer);
        for (event_queue) |event| {
            for (0..all_layers.len) |i| {
                var layer = all_layers[all_layers.len - 1 - i];
                if (layer.onEvent(event)) {
                    break;
                }
            }
        }
    }

    fn update(self: *ActiveLayers, time_step_seconds: f32) void {
        const all_layers = self.layers.items(.layer);
        for (all_layers) |layer| {
            layer.onUpdate(layer.ctx, time_step_seconds);
        }
    }

    fn render(self: *ActiveLayers, frame_ctx: Renderer.Context.FrameContext) void {
        const all_layers = self.layers.items(.layer);
        for (all_layers) |layer| {
            layer.onRender(layer.ctx, frame_ctx);
        }
    }

    fn attachLayer(self: *ActiveLayers, layer_id: Layer.LayerID, layer: Layer) !void {
        try self.layers.insert(self.allocator, .{ .layer_id = layer_id, .layer = layer }, self.layer_count);
        self.layer_count += 1;
        layer.onAttach(layer.ctx);
    }

    fn detachLayer(self: *ActiveLayers, layer_id: Layer.LayerID) ?Layer {
        const layer_id_slice = self.layerIdSlice();
        const layer_slice = self.layerSlice();
        for (layer_id_slice, layer_slice, 0..) |id, layer, i| {
            if (id == layer_id) {
                layer.onDetach(layer.ctx);
                self.layers.orderedRemove(i);
                self.layer_count -= 1;
                return layer;
            }
        }
        return null;
    }

    fn attachOverlay(self: *ActiveLayers, layer_id: Layer.LayerID, overlay: Layer) void {
        try self.layers.append(self.allocator, .{ .layer_id = layer_id, .layer = overlay });
        overlay.onAttach(overlay.ctx);
    }

    fn detachOverlay(self: *ActiveLayers, layer_id: Layer.LayerID) ?Layer {
        const layer_id_slice = self.overlayIdSlice();
        const overlays = self.overlaySlice();
        for (layer_id_slice, overlays, 0..) |id, overlay, i| {
            if (id == layer_id) {
                overlay.onDetach(overlay.ctx);
                self.layers.orderedRemove(i);
                return overlay;
            }
        }
        return null;
    }

    fn layerSlice(self: *ActiveLayers) []Layer {
        self.layers.items(.layer)[0..self.layer_count];
    }

    fn overlaySlice(self: *ActiveLayers) []Layer {
        self.layers.items(.layer)[self.layer_count..];
    }

    fn layerIdSlice(self: *ActiveLayers) []Layer.LayerID {
        self.layers.items(.layer_id)[0..self.layer_count];
    }

    fn overlayIdSlice(self: *ActiveLayers) []Layer.LayerID {
        self.layers.items(.layer_id)[self.layer_count..];
    }
};

const InactiveLayers = struct {
    allocator: std.mem.Allocator,
    layers: std.MultiArrayList(Entry),

    fn deinit(self: *InactiveLayers) void {
        self.layers.deinit(self.allocator);
    }

    fn addLayer(self: *InactiveLayers, layer_id: Layer.LayerID, layer: Layer) void {
        self.layers.append(self.allocator, .{ .layer_id = layer_id, .layer = layer });
    }

    fn fetchRemoveLayer(self: *InactiveLayers, layer_id: Layer.LayerID) ?Layer {
        const layers = self.layers.items(.layer);
        const layer_id_slice = self.layers.items(.layer_id);
        for (layer_id_slice, layers, 0..) |id, layer, i| {
            if (id == layer_id) {
                swapRemove(layer_id_slice, i);
                return layer;
            }
        }
        return null;
    }
};

fn orderedRemove(slice: []Layer, index: usize) void {
    for (index..slice.len - 1) |i| {
        slice[i] = slice[i + 1];
    }
    slice[slice.len - 1] = undefined;
}

fn swapRemove(slice: []Layer, index: usize) void {
    slice[index] = slice[slice.len - 1];
    slice[slice.len - 1] = undefined;
}
