//! The viewport window and the scene seen through it: the edit view drawn, outlined and gridded, the
//! camera, picking, box selection, the gizmo and the tile brush — every mapping through the image's
//! rectangle (`Viewport.zig`). While the applet plays it shows the applet instead.
//!
//! **An owner, not a namespace.** It holds how the scene is viewed — the camera, the gizmo's and the
//! grid's settings, the brush, the drawing and its tile cache — and takes the `Document` it views on
//! each call, so what it changes in the scene is visible at the call.

const std = @import("std");
const engine = @import("egg-9");
const imgui = @import("imgui_integration");
const components = @import("../components.zig");
const Document = @import("../document/Document.zig");
const payload_kinds = @import("../payload_kinds.zig");
const layout = @import("../layout.zig");
const Status = @import("../Status.zig");
const Catalog = @import("../Catalog.zig");
const TileEdits = @import("../document/TileEdits.zig");
const handles = @import("handles.zig");
const grid = @import("grid.zig");
const theme = @import("../theme.zig");
const framing = @import("framing.zig");

const ig = imgui.ig;
const Viewport = imgui.Viewport;
const math = engine.math;

const EntityUuid = components.EntityUuid;
pub const Drawing = @import("SceneDrawing.zig").SceneDrawing(components.Components);

const SceneView = @This();

/// Screen pixels per world unit before anything is framed — what an empty scene opens at — and what
/// the zoom range is relative to. A scene with something in it opens framed on it instead
/// (`frameScene`): the editor has no applet's word for a starting zoom, and needs none.
const default_scale: f32 = 64;

/// Degrees a turn snaps to, and the step a stretch snaps to, while snapping.
pub const rotate_snap = 15;
pub const scale_snap = 0.25;

allocator: std.mem.Allocator,
status: *Status,
/// Draws the edit view into the viewport's target.
renderer: engine.renderer2d.Renderer2D,
viewport: Viewport,
camera: engine.camera.Orthographic,
camera_control: engine.camera.PanZoom,
/// A middle- or right-button drag that began over the viewport, carrying the view until released.
panning: bool = false,
/// A left press in the viewport, until it is released: a click picks, a drag past ImGui's threshold
/// draws a selection box.
select_drag: ?struct { start: math.Vec2f, boxing: bool = false } = null,
show_colliders: bool = true,
show_grid: bool = true,
/// What the gizmo's handles do — W, E and R.
gizmo_operation: handles.Operation = .translate,
/// Move and turn along the entity's own axes rather than the world's. A stretch is always along its
/// own.
gizmo_local: bool = false,
/// Moves land on the grid, turns on `rotate_snap` degrees, stretches on `scale_snap`. Holding Ctrl or
/// Cmd during a drag does the opposite.
snap: bool = false,
/// The grid's step in world units: where its lines are, and what a move snaps to.
grid_step: f32 = 0.5,
/// The tile brush's settings; a stroke under way is the document's.
brush: TileEdits.Brush = .{},
/// The scene as it draws — quads in the applet's order, drawn rectangles, colliders, picking — with
/// each tilemap's quads cached (`SceneDrawing.zig`).
drawing: Drawing,
/// Whether the view has been framed on the scene, which waits for the viewport to have a size.
framed: bool = false,

/// `edits` are the maps the drawing's tile cache follows the revisions of; `format` is the UI's
/// output format, which the viewport's image is drawn into.
pub fn init(
    self: *SceneView,
    allocator: std.mem.Allocator,
    gpu: engine.Gpu.Context,
    format: engine.Gpu.Format.Color,
    edits: *const TileEdits,
    status: *Status,
) !void {
    // No filter to say: each quad carries its art's own, so the view samples as the applet does.
    var renderer = try engine.renderer2d.Renderer2D.init(allocator, gpu, .{});
    errdefer renderer.deinit();
    self.* = .{
        .allocator = allocator,
        .status = status,
        .renderer = renderer,
        .viewport = Viewport.init(gpu, format),
        // Room to zoom out over a large level and in on one sprite.
        .camera = .init(.{ .projection = .{ .fixed_scale = default_scale } }),
        .camera_control = .{ .pan_speed = 8, .zoom_range = .{ default_scale / 32, default_scale * 8 } },
        .drawing = .init(allocator, edits),
    };
}

pub fn deinit(self: *SceneView) void {
    self.viewport.deinit();
    self.drawing.deinit();
    self.renderer.deinit();
}

/// The viewport window: the scene's image, and — while editing — the scene's draws, its overlays, and
/// the camera and picking, all through the image's rectangle. `dt` is the last update's step, for the
/// camera's controls.
pub fn window(self: *SceneView, gui: *imgui.Gui, document: *Document, owned: *engine.AssetSet, catalog: *const Catalog, dt: f32, playing: bool) !void {
    ig.pushStyleVarImVec2(.window_padding, .{ .x = 0, .y = 0 });
    ig.setNextWindowSize(.{ .x = 800, .y = 500 }, .first_use_ever);
    const open = ig.begin(layout.viewport, null, Viewport.window_flags);
    ig.popStyleVar();
    defer ig.end();
    if (!open) return;
    self.viewport.show(gui);
    if (playing) return;
    // An asset dragged from the Assets panel becomes an entity where it is dropped.
    if (ig.beginDragDropTarget()) {
        defer ig.endDragDropTarget();
        if (imgui.payload.accept(engine.renderer2d.sprite.SpriteRef, payload_kinds.sprite)) |ref| try self.place(document, ref.name.text(), .{ .sprite = ref });
        if (imgui.payload.accept(engine.asset.TilemapHandle, payload_kinds.tilemap)) |map| {
            const entry = Catalog.find(Catalog.Tilemap, catalog.tilemaps, map);
            try self.place(document, if (entry) |found| found.name else "tilemap", .{ .tilemap = map });
        }
    }

    // The scene, redrawn from the authored data every frame. Recorded here, while the window is current,
    // so the overlays land on its draw list and are clipped to it: the grid, then outlines, then the
    // handles on top, then the selection box.
    const draw_list = ig.getWindowDrawList().?;
    if (self.show_grid) self.drawGrid(draw_list);
    document.seedTilemaps();
    try self.drawing.draw(&document.scene, owned, &self.renderer);
    // Once, as soon as there is a size to fit to, and after the draw has loaded what the bounds need.
    if (!self.framed and self.viewport.size.width != 0 and self.viewport.size.height != 0) {
        self.frameScene(document, owned);
        self.framed = true;
    }
    try self.drawOverlays(draw_list, document, owned);
    // After the outlines so the handles are on top, and before picking, which asks whether a click
    // was the gizmo's. While the brush is on, the left button is the brush's instead.
    const painting = try self.paintInput(draw_list, document);
    if (!painting) self.gizmoInput(draw_list, document);
    self.viewportInput(document, owned, dt, painting);
}

/// The edit view into the viewport's image, if it has one.
pub fn render(self: *SceneView, frame: engine.rendering.Frame) !void {
    const output = self.viewport.output() orelse return;
    try self.renderer.render(frame, self.camera, output);
}

/// A new entity under the cursor — snapped to the grid while snapping is on — drawing what was dropped,
/// named after it, and selected. Depth 0, the nearest a camera sees, so whatever is dropped is in front
/// of what is there and seen.
fn place(self: *SceneView, document: *Document, label: []const u8, what: union(enum) { sprite: engine.renderer2d.sprite.SpriteRef, tilemap: engine.asset.TilemapHandle }) !void {
    const mouse = ig.getIO().?.mouse_pos;
    var at = self.camera.screenToWorld(self.viewport.pixelAt(.{ .x = mouse.x, .y = mouse.y }), self.viewport.size);
    if (self.snapping()) at = .{ .x = grid.snapped(at.x, self.grid_step), .y = grid.snapped(at.y, self.grid_step) };
    var entity: components.Entity = .{};
    @field(entity, @tagName(components.transform)) = .{ .position = .{ .x = at.x, .y = at.y, .z = 0 } };
    switch (what) {
        .sprite => |ref| @field(entity, @tagName(components.sprite)) = .{ .ref = ref },
        .tilemap => |map| {
            const component = components.tilemap orelse {
                self.status.set("cannot place a tilemap: the applet's components have no engine.renderer2d.tilemap.Tilemap", .{});
                return;
            };
            @field(entity, @tagName(component)) = .{ .map = map };
            // And what it collides as, naming the same map, when the applet has the component: a map is
            // usually both, and taking the collider off scenery is one click.
            if (components.tilemap_collider) |collider| @field(entity, @tagName(collider)) = .{ .map = map };
        },
    }
    if (components.name) |component| @field(entity, @tagName(component)) = engine.scene.Name.fromText(label[0..@min(label.len, engine.scene.Name.capacity)]) catch null;
    try document.add(entity, label);
}

/// Whether a move or a drop snaps: the toolbar's toggle, inverted while Ctrl or Cmd is held.
fn snapping(self: *const SceneView) bool {
    const io = ig.getIO().?;
    return self.snap != (io.key_ctrl or io.key_super);
}

/// The handles on the primary selection. A drag moves, turns or stretches it, and the rest of the
/// selection with it about its position (`handles.carry`).
fn gizmoInput(self: *SceneView, draw_list: *ig.DrawList, document: *Document) void {
    const rect = self.viewport.rect;
    imgui.gizmo.setDrawList(draw_list);
    imgui.gizmo.setRect(.{ .x = rect.min.x, .y = rect.min.y }, .{ .x = rect.size.x, .y = rect.size.y });
    if (self.viewport.size.width == 0 or self.viewport.size.height == 0) return;
    const primary = document.selection.primary orelse return;
    const transform = document.scene.get(primary, components.transform) orelse return;

    const snap_on = self.snapping();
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
    for (document.selection.uuids()) |uuid| {
        if (uuid.eql(primary)) continue;
        const other = document.scene.get(uuid, components.transform) orelse continue;
        other.* = handles.carry(operation, before, transform.*, other.*);
    }
}

/// World-aligned lines on the grid's step, thinned as the view zooms out (`grid.spacing`), with the
/// lines through the origin in the axis colours.
fn drawGrid(self: *SceneView, draw_list: *ig.DrawList) void {
    if (self.viewport.size.width == 0 or self.viewport.size.height == 0) return;
    const bounds = self.camera.worldBounds(self.viewport.size);
    // How far apart one unit is on screen, measured rather than derived, so the camera's zoom, scale
    // and the image's stretch while a resize settles all count.
    const origin = self.toScreen(.{ .x = 0, .y = 0 });
    const unit = self.toScreen(.{ .x = 1, .y = 0 });
    const gap = grid.spacing(self.grid_step, std.math.hypot(unit.x - origin.x, unit.y - origin.y));
    const columns = grid.lines(bounds.min.x, bounds.max.x, gap);
    const rows = grid.lines(bounds.min.y, bounds.max.y, gap);
    var index = columns.first;
    while (index <= columns.last) : (index += 1) {
        const x = @as(f32, @floatFromInt(index)) * gap;
        draw_list.addLine(self.toScreen(.{ .x = x, .y = bounds.min.y }), self.toScreen(.{ .x = x, .y = bounds.max.y }), if (index == 0) theme.grid_y_axis else theme.grid);
    }
    index = rows.first;
    while (index <= rows.last) : (index += 1) {
        const y = @as(f32, @floatFromInt(index)) * gap;
        draw_list.addLine(self.toScreen(.{ .x = bounds.min.x, .y = y }), self.toScreen(.{ .x = bounds.max.x, .y = y }), if (index == 0) theme.grid_x_axis else theme.grid);
    }
}

/// The edit view's controls, over the viewport: the wheel zooms about the cursor, a middle- or
/// right-button drag carries the view with the cursor, the arrow keys pan while the window has the
/// keyboard, and a left click picks.
fn viewportInput(self: *SceneView, document: *Document, owned: *engine.AssetSet, dt: f32, painting: bool) void {
    const io = ig.getIO().?;
    const mouse = math.Vec2f{ .x = io.mouse_pos.x, .y = io.mouse_pos.y };
    // While painting the left button and the right are the brush's: no picking, and only the middle
    // button pans.
    if (!painting) self.selectInput(document, owned, mouse);
    if (self.viewport.hovered) {
        if (io.mouse_wheel != 0) self.camera_control.apply(&self.camera, .{
            .scroll = io.mouse_wheel,
            .anchor = .{ .pixel = self.viewport.pixelAt(mouse), .target_size = self.viewport.size },
        }, dt);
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
        self.camera_control.apply(&self.camera, intent, dt);
    }
}

/// Centre the view on the selection, and zoom out — within the zoom range — if it does not fit; never
/// in, which would lose the context around a single small sprite.
pub fn frameSelection(self: *SceneView, document: *Document, owned: *engine.AssetSet) void {
    var bounds = math.AABB2f.empty;
    for (document.selection.uuids()) |uuid| bounds = self.extendByDrawn(bounds, document, owned, uuid);
    framing.frame(&self.camera, self.viewport.size, bounds, .out_only, self.camera_control.zoom_range);
}

/// Centre the view on everything the scene draws, zoomed to fit it — how the editor opens. An empty
/// scene stays at `default_scale`.
fn frameScene(self: *SceneView, document: *Document, owned: *engine.AssetSet) void {
    var bounds = math.AABB2f.empty;
    var entities = Drawing.walk(&document.scene);
    while (entities.next()) |item| bounds = self.extendByDrawn(bounds, document, owned, item.uuid);
    framing.frame(&self.camera, self.viewport.size, bounds, .fit, self.camera_control.zoom_range);
}

fn extendByDrawn(self: *SceneView, bounds: math.AABB2f, document: *Document, owned: *engine.AssetSet, uuid: EntityUuid) math.AABB2f {
    const drawn = self.drawing.bounds(&document.scene, owned, uuid) orelse return bounds;
    var extended = bounds;
    for (drawn.corners()) |corner| extended = extended.extend(corner);
    return extended;
}

/// The selection's outlines and every collider, drawn by ImGui over the viewport's image — from the
/// drawing, so an outline is where the entity draws and a collider where the applet's body would be.
fn drawOverlays(self: *SceneView, draw_list: *ig.DrawList, document: *Document, owned: *engine.AssetSet) !void {
    var shapes: std.ArrayList(engine.physics.Placed) = .empty;
    defer shapes.deinit(self.allocator);
    var entities = Drawing.walk(&document.scene);
    while (entities.next()) |item| {
        const selected = document.selection.contains(item.uuid);
        if (selected) if (self.drawing.bounds(&document.scene, owned, item.uuid)) |drawn| {
            self.outline(draw_list, &drawn.corners(), theme.selection, outlineWidth(document, item.uuid));
        };
        if (!self.show_colliders) continue;
        shapes.clearRetainingCapacity();
        try self.drawing.colliders(&document.scene, owned, item.uuid, &shapes);
        const colour: u32 = if (selected) theme.collider_selected else theme.collider;
        // The shapes' own outlines (`Placed.outline`), so the editor traces what the narrow phase
        // tests, as an applet's debug view does — drawn here as hairlines at any zoom.
        var points: [max_outline_points]math.Vec2f = undefined;
        for (shapes.items) |shape| self.outline(draw_list, shape.outline(&points), colour, 1.5);
    }
}

/// The primary selection's outline is the heavier one: it is what the inspector shows.
fn outlineWidth(document: *const Document, uuid: EntityUuid) f32 {
    return if (document.selection.primary) |primary| (if (primary.eql(uuid)) 2.5 else 1.5) else 1.5;
}

/// How many points an outline may have: a circle's sides.
const max_outline_points = 32;

/// A closed outline through world-space points.
fn outline(self: *SceneView, draw_list: *ig.DrawList, points: []const math.Vec2f, colour: u32, thickness: f32) void {
    var screen: [max_outline_points]ig.Vec2 = undefined;
    const count = @min(points.len, screen.len);
    for (points[0..count], screen[0..count]) |point, *on_screen| on_screen.* = self.toScreen(point);
    draw_list.addPolyline(&screen[0], @intCast(count), colour, .{ .closed = true }, thickness);
}

/// World to ImGui's coordinates: through the camera to the target's pixels, then through the image.
fn toScreen(self: *SceneView, world: math.Vec2f) ig.Vec2 {
    const point = self.viewport.screenAt(self.camera.worldToScreen(world, self.viewport.size));
    return .{ .x = point.x, .y = point.y };
}

/// A left press in the viewport: released where it started, it picks — plain, Shift to add, Ctrl or
/// Cmd to toggle; dragged, it draws a box that selects everything whose centre it holds — Shift, Ctrl
/// or Cmd to add to what was selected.
fn selectInput(self: *SceneView, document: *Document, owned: *engine.AssetSet, mouse: math.Vec2f) void {
    const io = ig.getIO().?;
    const allocator = self.allocator;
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
        const boxed = self.inBox(document, owned, drag.start, mouse) catch return;
        defer allocator.free(boxed);
        document.selection.setMany(allocator, boxed, modified) catch {};
        return;
    }
    const hit = self.pick(document, owned, drag.start) orelse {
        if (!modified) document.selection.clear();
        return;
    };
    (if (io.key_ctrl or io.key_super)
        document.selection.toggle(allocator, hit)
    else if (io.key_shift)
        document.selection.add(allocator, hit)
    else
        document.selection.set(allocator, hit)) catch {};
}

/// Every entity whose centre — on screen, as drawn — lies in the box between two points of ImGui's
/// coordinates. Caller owns the slice.
fn inBox(self: *SceneView, document: *Document, owned: *engine.AssetSet, a: math.Vec2f, b: math.Vec2f) ![]EntityUuid {
    const min = math.Vec2f{ .x = @min(a.x, b.x), .y = @min(a.y, b.y) };
    const max = math.Vec2f{ .x = @max(a.x, b.x), .y = @max(a.y, b.y) };
    var found: std.ArrayList(EntityUuid) = .empty;
    errdefer found.deinit(self.allocator);
    var entities = Drawing.walk(&document.scene);
    while (entities.next()) |item| {
        const drawn = self.drawing.bounds(&document.scene, owned, item.uuid) orelse continue;
        if (insideBox(self.toScreen(.{ .x = drawn.translation.x, .y = drawn.translation.y }), min, max)) try found.append(self.allocator, item.uuid);
    }
    return found.toOwnedSlice(self.allocator);
}

fn insideBox(point: ig.Vec2, min: math.Vec2f, max: math.Vec2f) bool {
    return point.x >= min.x and point.x <= max.x and point.y >= min.y and point.y <= max.y;
}

/// The entity drawn on top under a point in ImGui's coordinates, or `null` over empty space
/// (`SceneDrawing.pick`: by drawn rectangle, nearest depth, and the later-drawn of two at one depth).
/// A tilemap is picked anywhere in the rectangle it covers, empty cells included: it is one entity,
/// and selecting it by its gaps would be a hunt for a tile.
fn pick(self: *SceneView, document: *Document, owned: *engine.AssetSet, cursor: math.Vec2f) ?EntityUuid {
    const world = self.camera.screenToWorld(self.viewport.pixelAt(cursor), self.viewport.size);
    return self.drawing.pick(&document.scene, owned, world);
}

/// The tile brush, on the primary selection's tilemap: the cell under the cursor outlined, a left drag
/// painting the brush's tile, a right drag or Shift erasing. A stroke — press to release — is one undo
/// step. Returns whether the brush has the mouse this frame.
fn paintInput(self: *SceneView, draw_list: *ig.DrawList, document: *Document) !bool {
    const target = self.paintTarget(document) orelse {
        try document.endStroke();
        return false;
    };
    const map = document.tile_edits.get(target.tilemap.map) orelse return false;
    const io = ig.getIO().?;
    const world = self.camera.screenToWorld(self.viewport.pixelAt(.{ .x = io.mouse_pos.x, .y = io.mouse_pos.y }), self.viewport.size);
    const cells = target.transform.grid(map.current().cell_size);
    const cell = cells.cellAt(world, map.current().width, map.current().height);
    const erasing = ig.isMouseDown(.right) or io.key_shift;

    if (self.viewport.hovered and (ig.isMouseClicked(.left) or ig.isMouseClicked(.right))) try document.beginStroke(target.tilemap.map);
    if (document.stroke != null and (ig.isMouseDown(.left) or ig.isMouseDown(.right))) {
        if (cell) |at| document.paint(at.x, at.y, if (erasing) 0 else self.brush.tile);
    } else try document.endStroke();

    if (cell) |at| {
        const x: f32 = @floatFromInt(at.x);
        const y: f32 = @floatFromInt(at.y);
        const corners = [4]math.Vec2f{
            cells.cellToWorld(x - 0.5, y - 0.5),
            cells.cellToWorld(x + 0.5, y - 0.5),
            cells.cellToWorld(x + 0.5, y + 0.5),
            cells.cellToWorld(x - 0.5, y + 0.5),
        };
        self.outline(draw_list, &corners, if (erasing) theme.collider else theme.selection, 2);
    }
    return true;
}

/// The tilemap the brush paints: the primary selection's, while painting is on and it can be painted.
fn paintTarget(self: *const SceneView, document: *Document) ?struct { tilemap: engine.renderer2d.tilemap.Tilemap, transform: engine.scene.Transform } {
    if (!self.brush.painting) return null;
    const component = components.tilemap orelse return null;
    const primary = document.selection.primary orelse return null;
    const tilemap = document.scene.get(primary, component) orelse return null;
    const transform = document.scene.get(primary, components.transform) orelse return null;
    if (document.tile_edits.get(tilemap.map) == null) return null;
    return .{ .tilemap = tilemap.*, .transform = transform.* };
}

/// An event as the applet in the viewport sees it: a cursor position from its view's top-left, in screen
/// coordinates (`Input`'s units), through the image wherever the window is.
pub fn appletEvent(self: *const SceneView, event: engine.WindowSystem.Event) engine.WindowSystem.Event {
    var mapped = event;
    switch (mapped) {
        .cursor_moved => |*moved| {
            const pixel = self.viewport.pixelAt(moved.position);
            const scale = ig.getIO().?.display_framebuffer_scale;
            moved.position = .{ .x = pixel.x / scale.x, .y = pixel.y / scale.y };
        },
        else => {},
    }
    return mapped;
}
