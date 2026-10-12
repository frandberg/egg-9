//! The viewport window while editing: the scene drawn and outlined, the grid, the gizmo, and the camera,
//! picking and box selection — every mapping through the image's rectangle (`Viewport.zig`).

const std = @import("std");
const builtin = @import("builtin");
const engine = @import("egg-9");
const imgui = @import("imgui_integration");
const game = @import("game");
const options = @import("editor_options");
const Application = @import("Application.zig");
const Viewport = @import("Viewport.zig");
const theme = @import("theme.zig");
const layout = @import("layout.zig");
const program_log = @import("log.zig");
const clipboard = @import("clipboard.zig");
const Catalog = @import("Catalog.zig");
const Widgets = @import("widgets.zig").Widgets;
const handles = @import("handles.zig");
const payload = @import("payload.zig");
const TileEdits = @import("TileEdits.zig");
const grid = @import("grid.zig");
const playing = @import("play.zig");
const scene_view = @import("scene_view.zig");
const tiles = @import("tiles.zig");
const menus = @import("menus.zig");
const document = @import("document.zig");
const hierarchy_panel = @import("panels/hierarchy.zig");
const inspector_panel = @import("panels/inspector.zig");
const log_panel = @import("panels/log.zig");

const ig = imgui.ig;
const math = engine.math;
const log = std.log.scoped(.editor);

const Game = Application.Game;
const Hosted = Application.Hosted;
const Components = Application.Components;
const Scene = Application.Scene;
const Entity = Application.Entity;
const EntityUuid = Application.EntityUuid;
const Drawing = Application.Drawing;
const transform_component = Application.transform_component;
const sprite_component = Application.sprite_component;
const body_component = Application.body_component;
const name_component = Application.name_component;
const tilemap_component = Application.tilemap_component;
const rotate_snap = Application.rotate_snap;
const scale_snap = Application.scale_snap;

/// The viewport window: the scene's image, and — while editing — the scene's draws, its overlays, and
/// the camera and picking, all through the image's rectangle.
pub fn viewportWindow(self: *Application) !void {
    ig.pushStyleVarImVec2(.window_padding, .{ .x = 0, .y = 0 });
    ig.setNextWindowSize(.{ .x = 800, .y = 500 }, .first_use_ever);
    const open = ig.begin(Viewport.window_name, null, Viewport.window_flags);
    ig.popStyleVar();
    defer ig.end();
    if (!open) return;
    self.viewport.show(self.gui);
    if (self.play != null) return;
    // An asset dragged from the Assets panel becomes an entity where it is dropped.
    if (ig.beginDragDropTarget()) {
        defer ig.endDragDropTarget();
        if (payload.accept(engine.SpriteRef, payload.sprite)) |ref| try place(self, ref.name.text(), .{ .sprite = ref });
        if (payload.accept(engine.asset.TilemapHandle, payload.tilemap)) |map| {
            const entry = Catalog.find(Catalog.Tilemap, self.catalog.tilemaps, map);
            try place(self, if (entry) |found| found.name else "tilemap", .{ .tilemap = map });
        }
    }

    // The scene, redrawn from the authored data every frame. Recorded here, while the window is current,
    // so the overlays land on its draw list and are clipped to it: the grid, then outlines, then the
    // handles on top, then the selection box.
    const draw_list = ig.getWindowDrawList().?;
    if (self.show_grid) drawGrid(self, draw_list);
    tiles.seedTilemaps(self);
    try self.drawing.draw(&self.scene, &self.owned, &self.renderer);
    try drawOverlays(self, draw_list);
    // After the outlines so the handles are on top, and before picking, which asks whether a click
    // was the gizmo's. While the brush is on, the left button is the brush's instead.
    const painting = try tiles.paintInput(self, draw_list);
    if (!painting) gizmoInput(self, draw_list);
    viewportInput(self, painting);
}

/// A new entity under the cursor — snapped to the grid while snapping is on — drawing what was dropped,
/// named after it, and selected. Depth 0: in front of everything the sandbox draws behind its play
/// layer, where a dropped thing is seen.
pub fn place(self: *Application, name: []const u8, what: union(enum) { sprite: engine.SpriteRef, tilemap: engine.asset.TilemapHandle }) !void {
    const mouse = ig.getIO().?.mouse_pos;
    var at = self.camera.screenToWorld(self.viewport.pixelAt(.{ .x = mouse.x, .y = mouse.y }), self.viewport.size);
    if (snapping(self)) at = .{ .x = grid.snapped(at.x, self.grid_step), .y = grid.snapped(at.y, self.grid_step) };
    var entity: Entity = .{};
    @field(entity, @tagName(transform_component)) = .{ .position = .{ .x = at.x, .y = at.y, .z = 0 } };
    switch (what) {
        .sprite => |ref| @field(entity, @tagName(sprite_component)) = .{ .ref = ref },
        .tilemap => |map| {
            const component = tilemap_component orelse {
                self.setStatus("cannot place a tilemap: the game's components have no engine.Tilemap", .{});
                return;
            };
            @field(entity, @tagName(component)) = .{ .map = map };
        },
    }
    if (name_component) |component| @field(entity, @tagName(component)) = engine.scene.Name.fromText(name[0..@min(name.len, engine.scene.Name.capacity)]) catch null;
    const uuid = try self.scene.create(self.prng.random(), entity);
    try self.selection.set(self.runtime_ctx.allocator, uuid);
    self.setStatus("placed {s}", .{name});
}

/// Whether a move or a drop snaps: the toolbar's toggle, inverted while Ctrl or Cmd is held.
pub fn snapping(self: *const Application) bool {
    const io = ig.getIO().?;
    return self.snap != (io.key_ctrl or io.key_super);
}

/// The handles on the primary selection. A drag moves, turns or stretches it, and the rest of the
/// selection with it about its position (`handles.carry`).
pub fn gizmoInput(self: *Application, draw_list: *ig.DrawList) void {
    const rect = self.viewport.rect;
    imgui.gizmo.setDrawList(draw_list);
    imgui.gizmo.setRect(.{ .x = rect.min.x, .y = rect.min.y }, .{ .x = rect.size.x, .y = rect.size.y });
    if (self.viewport.size.width == 0 or self.viewport.size.height == 0) return;
    const primary = self.selection.primary orelse return;
    const transform = self.scene.get(primary, transform_component) orelse return;

    const snap_on = snapping(self);
    const operation = self.gizmo_operation;
    // A move is snapped to the grid by `handles.snap`, not by ImGuizmo, which counts steps from where
    // the drag began.
    const step: f32 = switch (operation) {
        .translate => 0,
        .rotate => rotate_snap,
        .scale => scale_snap,
    };
    const snap = [3]f32{ step, step, step };
    const view = imgui.gizmo.matrices(self.camera, self.viewport.size);
    const handed = imgui.gizmo.compose(transform.*);
    var matrix = handed;
    const changed = imgui.gizmo.manipulate(
        &view,
        operation.handles(),
        if (self.gizmo_local or operation == .scale) .local else .world,
        &matrix,
        if (snap_on and operation != .translate) &snap else null,
    );
    if (!changed) return;
    const before = transform.*;
    const after = imgui.gizmo.apply(operation.handles(), before, handed, matrix);
    transform.* = if (snap_on and operation == .translate) handles.snap(before, after, self.grid_step) else after;
    for (self.selection.uuids()) |uuid| {
        if (uuid.eql(primary)) continue;
        const other = self.scene.get(uuid, transform_component) orelse continue;
        other.* = handles.carry(operation, before, transform.*, other.*);
    }
}

/// World-aligned lines on the grid's step, thinned as the view zooms out (`grid.spacing`), with the
/// lines through the origin in the axis colours.
pub fn drawGrid(self: *Application, draw_list: *ig.DrawList) void {
    if (self.viewport.size.width == 0 or self.viewport.size.height == 0) return;
    const bounds = self.camera.worldBounds(self.viewport.size);
    // How far apart one unit is on screen, measured rather than derived, so the camera's zoom, scale
    // and the image's stretch while a resize settles all count.
    const origin = toScreen(self, .{ .x = 0, .y = 0 });
    const unit = toScreen(self, .{ .x = 1, .y = 0 });
    const gap = grid.spacing(self.grid_step, std.math.hypot(unit.x - origin.x, unit.y - origin.y));
    const columns = grid.lines(bounds.min.x, bounds.max.x, gap);
    const rows = grid.lines(bounds.min.y, bounds.max.y, gap);
    var index = columns.first;
    while (index <= columns.last) : (index += 1) {
        const x = @as(f32, @floatFromInt(index)) * gap;
        draw_list.addLine(toScreen(self, .{ .x = x, .y = bounds.min.y }), toScreen(self, .{ .x = x, .y = bounds.max.y }), if (index == 0) theme.grid_y_axis else theme.grid);
    }
    index = rows.first;
    while (index <= rows.last) : (index += 1) {
        const y = @as(f32, @floatFromInt(index)) * gap;
        draw_list.addLine(toScreen(self, .{ .x = bounds.min.x, .y = y }), toScreen(self, .{ .x = bounds.max.x, .y = y }), if (index == 0) theme.grid_x_axis else theme.grid);
    }
}

/// The edit view's controls, over the viewport: the wheel zooms about the cursor, a middle- or
/// right-button drag carries the view with the cursor, the arrow keys pan while the window has the
/// keyboard, and a left click picks.
pub fn viewportInput(self: *Application, painting: bool) void {
    const io = ig.getIO().?;
    const mouse = math.Vec2f{ .x = io.mouse_pos.x, .y = io.mouse_pos.y };
    // While painting the left button and the right are the brush's: no picking, and only the middle
    // button pans.
    if (!painting) selectInput(self, mouse);
    if (self.viewport.hovered) {
        if (io.mouse_wheel != 0) self.camera_control.apply(&self.camera, .{
            .scroll = io.mouse_wheel,
            .anchor = .{ .pixel = self.viewport.pixelAt(mouse), .target_size = self.viewport.size },
        }, self.dt);
        if (ig.isMouseClicked(.middle) or (!painting and ig.isMouseClicked(.right))) self.panning = true;
    }
    if (self.panning) {
        if (!ig.isMouseDown(.middle) and !ig.isMouseDown(.right)) {
            self.panning = false;
        } else {
            const from = math.Vec2f{ .x = mouse.x - io.mouse_delta.x, .y = mouse.y - io.mouse_delta.y };
            engine.camera.PanZoom.drag(&self.camera, self.viewport.pixelAt(from), self.viewport.pixelAt(mouse), self.viewport.size);
        }
    }
    if (self.viewport.focused) {
        var intent: engine.camera.PanZoom.Intent = .{};
        // Not WASD: W, E and R choose the gizmo's handles, as in every editor that has them.
        if (ig.isKeyDown(.left_arrow)) intent.pan.x -= 1;
        if (ig.isKeyDown(.right_arrow)) intent.pan.x += 1;
        if (ig.isKeyDown(.down_arrow)) intent.pan.y -= 1;
        if (ig.isKeyDown(.up_arrow)) intent.pan.y += 1;
        self.camera_control.apply(&self.camera, intent, self.dt);
    }
}

/// Centre the view on the selection, and zoom out — within the zoom range — if it does not fit.
pub fn frameSelection(self: *Application) void {
    var bounds = math.AABB2f.empty;
    for (self.selection.uuids()) |uuid| {
        const drawn = self.drawing.bounds(&self.scene, &self.owned, uuid) orelse continue;
        for (drawn.corners()) |corner| bounds = bounds.extend(corner);
    }
    if (bounds.isEmpty()) return;
    var transform = self.camera.transform();
    transform.translation.x = (bounds.min.x + bounds.max.x) / 2;
    transform.translation.y = (bounds.min.y + bounds.max.y) / 2;
    self.camera.setTransform(transform);
    // Zoom out until the bounds fit with a margin; never in, which would lose the context around a
    // single small sprite.
    const extent = self.camera.visibleExtent(self.viewport.size);
    const needed = @max((bounds.max.x - bounds.min.x) / extent.width, (bounds.max.y - bounds.min.y) / extent.height) * 1.25;
    if (needed > 1) self.camera.zoomBy(1 / needed);
    if (self.camera_control.zoom_range) |range| self.camera.clampZoom(range[0], range[1]);
}

/// The selection's outlines and every collider, drawn by ImGui over the viewport's image — from
/// `SceneDrawing`, so an outline is where the entity draws and a collider where the game's body would
/// be.
pub fn drawOverlays(self: *Application, draw_list: *ig.DrawList) !void {
    var shapes: std.ArrayList(engine.physics.Placed) = .empty;
    defer shapes.deinit(self.runtime_ctx.allocator);
    var entities = Drawing.walk(&self.scene);
    while (entities.next()) |item| {
        const selected = self.selection.contains(item.uuid);
        if (selected) if (self.drawing.bounds(&self.scene, &self.owned, item.uuid)) |drawn| {
            outline(self, draw_list, drawn.corners(), theme.selection, outlineWidth(self, item.uuid));
        };
        if (!self.show_colliders) continue;
        shapes.clearRetainingCapacity();
        try self.drawing.colliders(&self.scene, &self.owned, item.uuid, &shapes);
        const colour: u32 = if (selected) theme.collider_selected else theme.collider;
        for (shapes.items) |shape| switch (shape) {
            .circle => |circle| {
                const centre = toScreen(self, circle.center);
                const edge = toScreen(self, .{ .x = circle.center.x + circle.radius, .y = circle.center.y });
                draw_list.addCircleEx(centre, @abs(edge.x - centre.x), colour, 0, 1.5);
            },
            .box => |box| outline(self, draw_list, box.corners(), colour, 1.5),
        };
    }
}

/// The primary selection's outline is the heavier one: it is what the inspector shows.
pub fn outlineWidth(self: *const Application, uuid: EntityUuid) f32 {
    return if (self.selection.primary) |primary| (if (primary.eql(uuid)) 2.5 else 1.5) else 1.5;
}

/// A closed outline through four world-space corners.
pub fn outline(self: *Application, draw_list: *ig.DrawList, corners: [4]math.Vec2f, colour: u32, thickness: f32) void {
    draw_list.addQuadEx(toScreen(self, corners[0]), toScreen(self, corners[1]), toScreen(self, corners[2]), toScreen(self, corners[3]), colour, thickness);
}

/// World to ImGui's coordinates: through the camera to the target's pixels, then through the image.
pub fn toScreen(self: *Application, world: math.Vec2f) ig.Vec2 {
    const point = self.viewport.screenAt(self.camera.worldToScreen(world, self.viewport.size));
    return .{ .x = point.x, .y = point.y };
}

/// A left press in the viewport: released where it started, it picks — plain, Shift to add, Ctrl or
/// Cmd to toggle; dragged, it draws a box that selects everything whose centre it holds — Shift, Ctrl
/// or Cmd to add to what was selected.
pub fn selectInput(self: *Application, mouse: math.Vec2f) void {
    const io = ig.getIO().?;
    const allocator = self.runtime_ctx.allocator;
    // A click on a handle is the gizmo's.
    if (self.viewport.hovered and ig.isMouseClicked(.left) and !imgui.gizmo.isOver() and !imgui.gizmo.isUsing()) self.select_drag = .{ .start = mouse };
    const drag = if (self.select_drag) |*drag| drag else return;
    if (ig.isMouseDragging(.left, -1)) drag.boxing = true;
    if (drag.boxing) {
        const draw_list = ig.getWindowDrawList().?;
        const min = ig.Vec2{ .x = @min(drag.start.x, mouse.x), .y = @min(drag.start.y, mouse.y) };
        const max = ig.Vec2{ .x = @max(drag.start.x, mouse.x), .y = @max(drag.start.y, mouse.y) };
        draw_list.addRectFilled(min, max, theme.selection & 0x30FFFFFF);
        draw_list.addRect(min, max, theme.selection);
    }
    if (!ig.isMouseReleased(.left)) return;
    defer self.select_drag = null;
    const modified = io.key_ctrl or io.key_super or io.key_shift;
    if (drag.boxing) {
        const boxed = inBox(self, drag.start, mouse) catch return;
        defer allocator.free(boxed);
        self.selection.setMany(allocator, boxed, modified) catch {};
        return;
    }
    const hit = pick(self, drag.start) orelse {
        if (!modified) self.selection.clear();
        return;
    };
    (if (io.key_ctrl or io.key_super)
        self.selection.toggle(allocator, hit)
    else if (io.key_shift)
        self.selection.add(allocator, hit)
    else
        self.selection.set(allocator, hit)) catch {};
}

/// Every entity whose centre — on screen, as drawn — lies in the box between two points of ImGui's
/// coordinates. Caller owns the slice.
pub fn inBox(self: *Application, a: math.Vec2f, b: math.Vec2f) ![]EntityUuid {
    const min = math.Vec2f{ .x = @min(a.x, b.x), .y = @min(a.y, b.y) };
    const max = math.Vec2f{ .x = @max(a.x, b.x), .y = @max(a.y, b.y) };
    var found: std.ArrayList(EntityUuid) = .empty;
    errdefer found.deinit(self.runtime_ctx.allocator);
    var entities = Drawing.walk(&self.scene);
    while (entities.next()) |item| {
        const drawn = self.drawing.bounds(&self.scene, &self.owned, item.uuid) orelse continue;
        if (insideBox(toScreen(self, .{ .x = drawn.translation.x, .y = drawn.translation.y }), min, max)) try found.append(self.runtime_ctx.allocator, item.uuid);
    }
    return found.toOwnedSlice(self.runtime_ctx.allocator);
}

pub fn insideBox(point: ig.Vec2, min: math.Vec2f, max: math.Vec2f) bool {
    return point.x >= min.x and point.x <= max.x and point.y >= min.y and point.y <= max.y;
}

/// The entity drawn on top under a point in ImGui's coordinates, or `null` over empty space
/// (`SceneDrawing.pick`: by drawn rectangle, nearest depth, and the later-drawn of two at one depth).
/// A tilemap is picked anywhere in the rectangle it covers, empty cells included: it is one entity,
/// and selecting it by its gaps would be a game of finding a tile.
pub fn pick(self: *Application, cursor: math.Vec2f) ?EntityUuid {
    const world = self.camera.screenToWorld(self.viewport.pixelAt(cursor), self.viewport.size);
    return self.drawing.pick(&self.scene, &self.owned, world);
}
