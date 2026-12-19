//! The viewport window and the scene seen through it: the edit view drawn, outlined and gridded, the
//! camera, picking, box selection, the gizmo and the tile brush — every mapping through the image's
//! rectangle (`Viewport.zig`). While the game plays it shows the game instead.
//!
//! **An owner, not a namespace.** It holds how the scene is viewed — the camera, the gizmo's and the
//! grid's settings, the brush, the drawing and its tile cache — and takes the `Document` it views on
//! each call, so what it changes in the scene is visible at the call.

const std = @import("std");
const engine = @import("egg-9");
const imgui = @import("imgui_integration");
const Document = @import("../document/document.zig").Document(.scene2d);
const instances = @import("../document/instances.zig");
const payload_kinds = @import("../ui/payload_kinds.zig");
const panels = @import("../ui/panels.zig");
const RegistryIndex = @import("../assets/RegistryIndex.zig");
const gizmo = @import("gizmo.zig");
const grid = @import("grid.zig");
const theme = @import("../ui/theme.zig");
const framing = @import("framing.zig");
const Brush = @import("Brush.zig");

const ig = imgui.ig;
const Viewport = imgui.Viewport;
const math = engine.math;

const EntityUuid = engine.asset.EntityUuid;
const SceneDrawing2D = @import("SceneDrawing2D.zig");
const ViewOptions = @import("../ui/ViewOptions.zig");

const SceneView2D = @This();

/// Screen pixels per world unit before anything is framed — what an empty scene opens at — and what
/// the zoom range is relative to. A scene with something in it opens framed on it instead
/// (`frameScene`): the editor has no game's word for a starting zoom, and needs none.
const default_scale: f32 = 64;

/// How wide a light's or a source's handle is on screen, in pixels: what picks it, whatever the zoom.
const handle_pixels: f32 = 14;

allocator: std.mem.Allocator,
/// Draws the edit view into the viewport's target.
renderer: engine.renderer2d.Renderer2D,
/// How the edit view looks — the scene's environment, unless lighting is off, and its clear color —
/// set on it every frame. Everything else the view draws is drawn for that frame alone.
look: engine.renderer2d.Renderer2D.Group,
/// The editor's one viewport, shared with the 3D view and a game playing: the application's, set at
/// init.
viewport: *Viewport,
/// The toolbar's choices, shared with the 3D view: the application's, set at init.
options: *const ViewOptions,
/// The editor's own view, orthographic by its choice: every use goes through `Camera`'s methods.
camera: engine.camera.Camera,
camera_control: engine.camera.PanZoom2D,
/// A middle- or right-button drag that began over the viewport, carrying the view until released.
panning: bool = false,
/// A left press in the viewport, until it is released: a click picks, a drag past ImGui's threshold
/// draws a selection box.
select_drag: ?struct { start: math.Vec2f, boxing: bool = false } = null,
/// The tile brush's settings; a stroke under way is the document's.
brush: Brush = .{},
/// The scene as it draws — quads in the game's order, drawn rectangles, colliders, picking — with
/// each tilemap's quads cached (`SceneDrawing2D.zig`).
drawing: SceneDrawing2D,
/// Whether the view has been framed on the scene, which waits for the viewport to have a size.
framed: bool = false,

/// `viewport` and `options` are the application's, shared with the 3D view, and outlive the view.
pub fn init(
    self: *SceneView2D,
    allocator: std.mem.Allocator,
    gpu: engine.Gpu.Context,
    viewport: *Viewport,
    options: *const ViewOptions,
) engine.renderer2d.Renderer2D.InitError!void {
    // No filter to say: each quad carries its art's own, so the view samples as the game does.
    var renderer = try engine.renderer2d.Renderer2D.init(allocator, gpu, .{});
    errdefer renderer.deinit();
    // Before the renderer is copied into place: made after, it would land in the copy left behind.
    const look = try renderer.createGroup();
    self.* = .{
        .allocator = allocator,
        .renderer = renderer,
        .look = look,
        .viewport = viewport,
        .options = options,
        // Room to zoom out over a large level and in on one sprite.
        .camera = .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = default_scale } }) },
        .camera_control = .{ .pan_speed = 8, .zoom_range = .{ default_scale / 32, default_scale * 8 } },
        .drawing = .init(allocator),
    };
}

pub fn deinit(self: *SceneView2D) void {
    self.drawing.deinit();
    self.renderer.deinit();
}

/// What was built from the assets forgotten — map and text quads, map bodies, refused sprites — when
/// they reload or another project opens.
pub fn forgetBuilt(self: *SceneView2D) void {
    self.drawing.forgetBuilt();
}

/// The viewport window: the scene's image, and — while editing — the scene's draws, its overlays, and
/// the camera and picking, all through the image's rectangle. `dt` is the last update's step, for the
/// camera's controls.
pub fn showWindow(self: *SceneView2D, gui: *imgui.Gui, document: *Document, owned: *engine.AssetSet, registry_index: *const RegistryIndex, dt: f32, playing: bool) engine.scene.storage.PutError!void {
    ig.pushStyleVarImVec2(.window_padding, .{ .x = 0, .y = 0 });
    ig.setNextWindowSize(.{ .x = 800, .y = 500 }, .first_use_ever);
    const open = ig.begin(panels.title(.viewport), null, Viewport.window_flags);
    ig.popStyleVar();
    defer ig.end();
    if (!open) return;
    self.viewport.show(gui);
    if (playing) return;
    // An asset dragged from the Assets panel becomes an entity where it is dropped.
    if (ig.beginDragDropTarget()) {
        defer ig.endDragDropTarget();
        if (payload_kinds.acceptAsset(.scene2d)) |dropped| try self.place(document, &dropped, payload_kinds.findLabel(.scene2d, &dropped, registry_index));
    }

    // The scene, redrawn from the authored data every frame. Recorded here, while the window is current,
    // so the overlays land on its draw list and are clipped to it: the grid, then outlines, then the
    // handles on top, then the selection box.
    const draw_list = ig.getWindowDrawList().?;
    self.drawing.clock += dt;
    if (self.options.show_grid) self.drawGrid(draw_list);
    // Lit as the game will light it (the scene's settings), unless the toolbar says not; behind it, the
    // scene's clear color and backdrops, as the game draws them.
    const settings = &document.parts.resolved.settings;
    self.renderer.setEnvironment(self.look, if (self.options.show_lighting) settings.environment else .{});
    self.renderer.setClearColor(self.look, settings.clear_color);
    for (settings.backdrops.constSlice()) |backdrop| {
        // A texture not built yet, or that cannot be read, draws nothing, the Scene panel saying why.
        const layer = self.drawing.resolveBackdrop(owned, backdrop) catch |err| switch (err) {
            error.OutOfMemory => |e| return e,
            else => continue,
        };
        try self.renderer.drawBackground(layer);
    }
    // Every instance made whole from its prefab, as the game will load it (`Parts2D.resolved`): what is
    // drawn, picked and outlined. Edits go to `document.scene`, as authored.
    try self.drawing.draw(self.drawnOf(document), owned, &self.renderer);
    // Once, as soon as there is a size to fit to, and after the draw has loaded what the bounds need.
    if (!self.framed and self.viewport.size.width != 0 and self.viewport.size.height != 0) {
        try self.frameScene(document, owned);
        self.framed = true;
    }
    try self.drawOverlays(draw_list, document, owned);
    // After the outlines so the handles are on top, and before picking, which asks whether a click
    // was the gizmo's. While the brush is on, the left button is the brush's instead.
    const painting = try self.paintInput(draw_list, document);
    if (!painting) try self.gizmoInput(draw_list, document);
    try self.viewportInput(document, owned, dt, painting);
}

/// The edit view into the viewport's image, if it has one.
pub fn render(self: *SceneView2D, frame: engine.rendering.Frame) engine.renderer2d.Renderer2D.RenderError!void {
    const output = self.viewport.renderTarget() orelse return;
    // Everything is drawn for the frame alone, the screen layer already in pixels: no content scale.
    try self.renderer.render(frame, self.look, self.camera, output, 1);
}

/// A new entity under the cursor — snapped to the grid while snapping is on — drawing what was dropped,
/// named after it (`Document.add` numbers the name if it is taken), and selected. Depth 0, the nearest
/// a camera sees, so whatever is dropped is in front of what is there and seen.
fn place(self: *SceneView2D, document: *Document, asset: *const Document.Asset, label: []const u8) !void {
    const mouse = ig.getIO().?.mouse_pos;
    var at = self.camera.pixelToWorld(self.viewport.pixelAt(.{ .x = mouse.x, .y = mouse.y }), self.viewport.size);
    if (self.isSnapping()) at = .{ .x = grid.snap(at.x, self.options.grid_step), .y = grid.snap(at.y, self.options.grid_step) };
    try document.addAsset(asset.*, label, .{ .position = .{ .x = at.x, .y = at.y, .z = 0 } }, null);
}

/// Whether a move or a drop snaps: the toolbar's toggle, inverted while Ctrl or Cmd is held.
fn isSnapping(self: *const SceneView2D) bool {
    const io = ig.getIO().?;
    return self.options.snap != (io.key_ctrl or io.key_super);
}

/// The handles on the primary selection. A drag moves, turns or stretches it, and the rest of the
/// selection with it about its position (`gizmo.carry`).
fn gizmoInput(self: *SceneView2D, draw_list: *ig.DrawList, document: *Document) !void {
    const rect = self.viewport.rect;
    imgui.gizmo.setDrawList(draw_list);
    imgui.gizmo.setRect(.{ .x = rect.min.x, .y = rect.min.y }, .{ .x = rect.size.x, .y = rect.size.y });
    if (self.viewport.size.width == 0 or self.viewport.size.height == 0) return;
    const primary = document.selection.primary orelse return;
    // An entity with a transform of its own, or an instance's entity, whose override of it a drag makes.
    if (!document.scene.has(primary, .transform) and !document.isInstanceEntity(primary)) return;
    // The handles are where the entity shows: in the world, its parent's placement and its own; on
    // the screen layer, its pixels as the camera shows them, written back in points.
    const drawn = self.drawnOf(document);
    const world_before = SceneDrawing2D.findPlacement(drawn, primary) orelse return;

    // The grid is the world's: what is on the screen moves freely.
    const snap_on = self.isSnapping() and !SceneDrawing2D.isOnScreen(drawn, primary);
    const operation = self.options.tool;
    // A move is snapped to the grid by `gizmo.snap`, not by ImGuizmo, which counts steps from where
    // the drag began.
    const step: f32 = switch (operation) {
        .translate => 0,
        .rotate => ViewOptions.rotate_snap,
        .scale => ViewOptions.scale_snap,
    };
    const snap = [3]f32{ step, step, step };
    const view = imgui.gizmo.matrices(self.camera, self.viewport.size);
    const handed = imgui.gizmo.compose2D(world_before);
    var matrix = handed;
    const changed = imgui.gizmo.manipulate(
        &view,
        gizmo.findHandles(operation),
        if (self.options.local or operation == .scale) .local else .world,
        &matrix,
        if (snap_on and operation != .translate) &snap else null,
    );
    if (!changed) return;
    const dragged = imgui.gizmo.apply2D(gizmo.findHandles(operation), world_before, handed, matrix);
    const world_after = if (snap_on and operation == .translate) gizmo.snap(world_before, dragged, self.options.grid_step) else dragged;
    // Each selected entity moves once: one whose ancestor is selected too moves with that ancestor,
    // so it is left alone here — the primary included, whose drag then carries the ancestor. Every
    // transform the drag writes is made the entity's own first, so running out of memory moves none.
    for (document.selection.uuids()) |uuid| {
        if (document.selection.containsAncestorOf(engine.scene2d.Scene2D, &document.hierarchy, uuid)) continue;
        _ = document.ensureOwnTransform(uuid) catch |err| switch (err) {
            error.OutOfMemory => |e| return e,
            else => {},
        };
    }
    for (document.selection.uuids()) |uuid| {
        if (document.selection.containsAncestorOf(engine.scene2d.Scene2D, &document.hierarchy, uuid)) continue;
        const own = (document.ensureOwnTransform(uuid) catch continue) orelse continue;
        const before = SceneDrawing2D.findPlacement(drawn, uuid) orelse continue;
        const after = if (uuid.eql(primary)) world_after else gizmo.carry(operation, world_before, world_after, before);
        const parent = if (document.hierarchy.parent(uuid)) |above| document.hierarchy.world(above) else null;
        own.* = gizmo.localize(own.*, document.hierarchy.world(uuid), SceneDrawing2D.findOwnPlacement(drawn, uuid, after), parent);
    }
}

/// World-aligned lines on the grid's step, thinned as the view zooms out (`grid.findLineGap`), with the
/// lines through the origin in the axis colors.
fn drawGrid(self: *SceneView2D, draw_list: *ig.DrawList) void {
    if (self.viewport.size.width == 0 or self.viewport.size.height == 0) return;
    const bounds = self.camera.worldBounds(self.viewport.size);
    const gap = grid.findLineGap(self.options.grid_step, self.measurePixelsPerUnit());
    const columns = grid.findLines(bounds.min.x, bounds.max.x, gap);
    const rows = grid.findLines(bounds.min.y, bounds.max.y, gap);
    // The edit camera only pans and zooms, so the lines are the screen's verticals and horizontals:
    // drawn as such, a hairline is a pixel wide, where a line between two points is spread over two.
    const top_left = self.toScreen(.{ .x = bounds.min.x, .y = bounds.max.y });
    const bottom_right = self.toScreen(.{ .x = bounds.max.x, .y = bounds.min.y });
    var index = columns.first;
    while (index <= columns.last) : (index += 1) {
        const x = self.toScreen(.{ .x = @as(f32, @floatFromInt(index)) * gap, .y = 0 }).x;
        draw_list.addLineV(x, top_left.y, bottom_right.y, if (index == 0) theme.grid_y_axis else theme.grid);
    }
    index = rows.first;
    while (index <= rows.last) : (index += 1) {
        const y = self.toScreen(.{ .x = 0, .y = @as(f32, @floatFromInt(index)) * gap }).y;
        draw_list.addLineH(top_left.x, bottom_right.x, y, if (index == 0) theme.grid_x_axis else theme.grid);
    }
}

/// How far apart one world unit is on screen, in ImGui's pixels — measured rather than derived, so the
/// camera's zoom, scale and the image's stretch while a resize settles all count.
fn measurePixelsPerUnit(self: *SceneView2D) f32 {
    const origin = self.toScreen(.{ .x = 0, .y = 0 });
    const unit = self.toScreen(.{ .x = 1, .y = 0 });
    return std.math.hypot(unit.x - origin.x, unit.y - origin.y);
}

/// The edit view's controls, over the viewport: the wheel zooms about the cursor, a middle- or
/// right-button drag carries the view with the cursor, the arrow keys pan while the window has the
/// keyboard, and a left click picks.
fn viewportInput(self: *SceneView2D, document: *Document, owned: *engine.AssetSet, dt: f32, painting: bool) std.mem.Allocator.Error!void {
    const io = ig.getIO().?;
    const mouse = math.Vec2f{ .x = io.mouse_pos.x, .y = io.mouse_pos.y };
    // While painting the left button and the right are the brush's: no picking, and only the middle
    // button pans.
    if (!painting) try self.selectInput(document, owned, mouse);
    if (self.viewport.hovered) {
        if (io.mouse_wheel != 0) self.camera_control.apply(&self.camera, .{
            .scroll = io.mouse_wheel,
            .pivot = .{ .pixel = self.viewport.pixelAt(mouse), .target_size = self.viewport.size },
        }, dt);
        if (ig.isMouseClicked(.middle) or (!painting and ig.isMouseClicked(.right))) self.panning = true;
    }
    if (self.panning) {
        if (!ig.isMouseDown(.middle) and !ig.isMouseDown(.right)) {
            self.panning = false;
        } else {
            const from = math.Vec2f{ .x = mouse.x - io.mouse_delta.x, .y = mouse.y - io.mouse_delta.y };
            engine.camera.PanZoom2D.drag(&self.camera, self.viewport.pixelAt(from), self.viewport.pixelAt(mouse), self.viewport.size);
        }
    }
    if (self.viewport.focused) {
        var intent: engine.camera.PanZoom2D.Intent = .{};
        // Not WASD: W, E and R choose the gizmo's handles, as in every editor that has them.
        if (ig.isKeyDown(.left_arrow)) intent.pan.x -= 1;
        if (ig.isKeyDown(.right_arrow)) intent.pan.x += 1;
        if (ig.isKeyDown(.down_arrow)) intent.pan.y -= 1;
        if (ig.isKeyDown(.up_arrow)) intent.pan.y += 1;
        self.camera_control.apply(&self.camera, intent, dt);
    }
}

/// The scene as the view draws it: every instance made whole, each entity where its hierarchy places
/// it in the world, and its screen layer on the viewport, as the game playing here would draw it, seen
/// through the view's camera.
pub fn drawnOf(self: *const SceneView2D, document: *const Document) SceneDrawing2D.Drawn {
    return .{
        .scene = &document.parts.resolved,
        .hierarchy = &document.hierarchy,
        .edits = &document.parts.tile_edits,
        .animator_edits = &document.parts.animator_edits,
        .shown = .{ .view = .{ .size = self.viewport.size, .content_scale = self.viewport.content_scale.y }, .camera = self.camera },
    };
}

/// Where a new entity is placed, so it is seen: the center of the view, at depth 0.
pub fn findNewEntityPlace(self: *const SceneView2D) math.Transform2D {
    const center = self.camera.transform().position;
    return .{ .position = .{ .x = center.x, .y = center.y, .z = 0 } };
}

/// Center the view on the selection, and zoom out — within the zoom range — if it does not fit; never
/// in, which would lose the context around a single small sprite.
pub fn frameSelection(self: *SceneView2D, document: *Document, owned: *engine.AssetSet) void {
    var bounds = math.AABB2f.empty;
    for (document.selection.uuids()) |uuid| bounds = self.extendByDrawn(bounds, document, owned, uuid);
    framing.frame(&self.camera, self.viewport.size, bounds, .out_only, self.camera_control.zoom_range);
}

/// Center the view on everything the scene draws (`engine.scene2d.measureDrawnBounds`, over the scene as
/// drawn), zoomed to fit it — how the editor opens. An empty scene stays at `default_scale`.
fn frameScene(self: *SceneView2D, document: *Document, owned: *engine.AssetSet) !void {
    const bounds = try engine.scene2d.measureDrawnBounds(&document.parts.resolved, &document.hierarchy, owned);
    framing.frame(&self.camera, self.viewport.size, bounds, .fit, self.camera_control.zoom_range);
}

fn extendByDrawn(self: *SceneView2D, bounds: math.AABB2f, document: *Document, owned: *engine.AssetSet, uuid: EntityUuid) math.AABB2f {
    const drawn = self.drawing.measureBounds(self.drawnOf(document), owned, uuid) orelse return bounds;
    var extended = bounds;
    for (drawn.corners()) |corner| extended = extended.extend(corner);
    return extended;
}

/// The selection's outlines and every collider, drawn by ImGui over the viewport's image — from the
/// drawing, so an outline is where the entity draws and a collider where the game's body would be.
fn drawOverlays(self: *SceneView2D, draw_list: *ig.DrawList, document: *Document, owned: *engine.AssetSet) !void {
    self.drawCameraOverlays(draw_list, document);
    var shapes: std.ArrayList(engine.physics2d.Placed) = .empty;
    defer shapes.deinit(self.allocator);
    var entities = SceneDrawing2D.walk(self.drawnOf(document));
    while (entities.next()) |item| {
        const selected = document.selection.contains(item.uuid);
        switch (item.kind) {
            .light => {
                self.drawLightOverlay(draw_list, document, item.uuid, selected);
                continue;
            },
            .source => {
                self.drawSourceOverlay(draw_list, document, item.uuid, selected);
                continue;
            },
            else => {},
        }
        if (selected) if (self.drawing.measureBounds(self.drawnOf(document), owned, item.uuid)) |drawn| {
            self.outline(draw_list, &drawn.corners(), theme.selection, outlineWidth(document, item.uuid));
        };
        if (!self.options.show_colliders) continue;
        shapes.clearRetainingCapacity();
        try self.drawing.appendColliders(self.drawnOf(document), owned, item.uuid, &shapes);
        const color: u32 = if (selected) theme.collider_selected else theme.collider;
        // The shapes' own outlines (`Placed.outline`), so the editor traces what the narrow phase
        // tests, as a game's debug view does — drawn here as hairlines at any zoom.
        var points: [max_outline_points]math.Vec2f = undefined;
        for (shapes.items) |shape| self.outline(draw_list, shape.outline(&points), color, 1.5);
    }
}

/// A light's reach as a circle — in the selection's color while selected — and its handle, a disc of
/// its own color at its center, which is what picks it (`SceneDrawing2D.pickHandle`).
fn drawLightOverlay(self: *SceneView2D, draw_list: *ig.DrawList, document: *const Document, uuid: EntityUuid, selected: bool) void {
    const light = SceneDrawing2D.placeLight(self.drawnOf(document), uuid) orelse return;
    var points: [max_outline_points]math.Vec2f = undefined;
    self.outline(draw_list, math.outlineCircle(light.position, light.radius, &points), if (selected) theme.selection else theme.light, if (selected) outlineWidth(document, uuid) else 1);
    const center = self.toScreen(light.position);
    const shown = light.color.encodeSrgb();
    const fill = ig.colorConvertFloat4ToU32(.{ .x = shown.r, .y = shown.g, .z = shown.b, .w = 1 });
    draw_list.addCircleFilled(center, handle_pixels / 2, fill, 0);
    draw_list.addCircleEx(center, handle_pixels / 2, if (selected) theme.selection else theme.light_handle, 0, 1.5, .{});
}

/// A source's reach as two circles — where it is heard whole and where it is quietest, in the selection's
/// color while selected — and its handle at its center, which is what picks it
/// (`SceneDrawing2D.pickHandle`). On the screen layer, heard the same everywhere, its handle alone.
fn drawSourceOverlay(self: *SceneView2D, draw_list: *ig.DrawList, document: *const Document, uuid: EntityUuid, selected: bool) void {
    const of = self.drawnOf(document);
    const shows = SceneDrawing2D.findPlacement(of, uuid) orelse return;
    if (SceneDrawing2D.findSourceReach(of, uuid)) |reach| {
        var points: [max_outline_points]math.Vec2f = undefined;
        const color: u32 = if (selected) theme.selection else theme.source;
        const width: f32 = if (selected) outlineWidth(document, uuid) else 1;
        self.outline(draw_list, math.outlineCircle(reach.center, reach.min_distance, &points), color, width);
        self.outline(draw_list, math.outlineCircle(reach.center, reach.max_distance, &points), color, width);
    }
    const center = self.toScreen(shows.xy());
    draw_list.addCircleFilled(center, handle_pixels / 2, theme.source_handle, 0);
    draw_list.addCircleEx(center, handle_pixels / 2, if (selected) theme.selection else theme.source_rim, 0, 1.5, .{});
}

/// Each camera's view as a frame: what it shows at the viewport's size, which is what the game shows
/// when played here — the scene's starting camera stronger, a selected one in the selection's color.
fn drawCameraOverlays(self: *SceneView2D, draw_list: *ig.DrawList, document: *const Document) void {
    if (self.viewport.size.width == 0 or self.viewport.size.height == 0) return;
    var cameras = document.parts.resolved.constQuery(&.{.camera});
    while (cameras.next()) |entry| {
        // Its frame is the rectangle it shows at its depth.
        const placed = document.hierarchy.world(entry.uuid);
        const extent = entry.camera.placeAt(.fromTransform2D(placed)).visibleExtent(self.viewport.size);
        const frame: math.Transform2D = .{
            .position = placed.position,
            .rotation = placed.rotation,
            .scale = .{ .x = extent.width * placed.scale.x, .y = extent.height * placed.scale.y },
        };
        const selected = document.selection.contains(entry.uuid);
        const active = if (document.parts.resolved.settings.camera) |uuid| uuid.eql(entry.uuid) else false;
        const color: u32 = if (selected) theme.selection else if (active) theme.camera else theme.camera_other;
        self.outline(draw_list, &frame.corners(), color, if (selected) outlineWidth(document, entry.uuid) else 1.5);
    }
}

/// The primary selection's outline is the heavier one: it is what the inspector shows.
fn outlineWidth(document: *const Document, uuid: EntityUuid) f32 {
    return if (document.selection.primary) |primary| (if (primary.eql(uuid)) 2.5 else 1.5) else 1.5;
}

/// How many points an outline may have: a circle's sides.
const max_outline_points = 32;

/// A closed outline through world-space points.
fn outline(self: *SceneView2D, draw_list: *ig.DrawList, points: []const math.Vec2f, color: u32, thickness: f32) void {
    var screen: [max_outline_points]ig.Vec2 = undefined;
    const count = @min(points.len, screen.len);
    for (points[0..count], screen[0..count]) |point, *on_screen| on_screen.* = self.toScreen(point);
    draw_list.addPolyline(&screen[0], @intCast(count), color, thickness, .{ .closed = true });
}

/// World to ImGui's coordinates: through the camera to the target's pixels, then through the image.
fn toScreen(self: *SceneView2D, world: math.Vec2f) ig.Vec2 {
    const point = self.viewport.screenAt(self.camera.worldToPixel(world, self.viewport.size));
    return .{ .x = point.x, .y = point.y };
}

/// A left press in the viewport: released where it started, it picks — plain, Shift to add, Ctrl or
/// Cmd to toggle; dragged, it draws a box that selects everything whose center it holds — Shift, Ctrl
/// or Cmd to add to what was selected.
fn selectInput(self: *SceneView2D, document: *Document, owned: *engine.AssetSet, mouse: math.Vec2f) std.mem.Allocator.Error!void {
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
        const boxed = try self.findInBox(document, owned, drag.start, mouse);
        defer allocator.free(boxed);
        try document.selection.setMany(allocator, boxed, modified);
        return;
    }
    const picked = self.pick(document, owned, drag.start) orelse {
        if (!modified) document.selection.clear();
        return;
    };
    const hit = document.findPicked(picked);
    try (if (io.key_ctrl or io.key_super)
        document.selection.toggle(allocator, hit)
    else if (io.key_shift)
        document.selection.add(allocator, hit)
    else
        document.selection.set(allocator, hit));
}

/// Every entity whose center — on screen, as drawn — lies in the box between two points of ImGui's
/// coordinates. Caller owns the slice.
fn findInBox(self: *SceneView2D, document: *Document, owned: *engine.AssetSet, a: math.Vec2f, b: math.Vec2f) ![]EntityUuid {
    const box = math.AABB2f.empty.extend(a).extend(b);
    var found: std.ArrayList(EntityUuid) = .empty;
    errdefer found.deinit(self.allocator);
    var entities = SceneDrawing2D.walk(self.drawnOf(document));
    while (entities.next()) |item| {
        const drawn = self.drawing.measureBounds(self.drawnOf(document), owned, item.uuid) orelse continue;
        const center = self.toScreen(.{ .x = drawn.position.x, .y = drawn.position.y });
        if (!box.contains(.{ .x = center.x, .y = center.y })) continue;
        // An instance's entity is boxed as its instance, once.
        const whole = if (document.parts.resolution.origins.get(item.uuid)) |origin| origin.instance else item.uuid;
        for (found.items) |already| {
            if (already.eql(whole)) break;
        } else try found.append(self.allocator, whole);
    }
    return found.toOwnedSlice(self.allocator);
}

/// The entity drawn on top under a point in ImGui's coordinates, or `null` over empty space
/// (`SceneDrawing2D.pick`: by drawn rectangle, nearest depth, and the later-drawn of two at one depth).
/// A tilemap is picked anywhere in the rectangle it covers, empty cells included: it is one entity,
/// and selecting it by its gaps would be a game of finding a tile.
fn pick(self: *SceneView2D, document: *Document, owned: *engine.AssetSet, cursor: math.Vec2f) ?EntityUuid {
    const world = self.camera.pixelToWorld(self.viewport.pixelAt(cursor), self.viewport.size);
    return self.drawing.pick(self.drawnOf(document), owned, world, handle_pixels / self.measurePixelsPerUnit());
}

/// The tile brush, on the primary selection's tilemap: the cell under the cursor outlined, a left drag
/// painting the brush's tile, a right drag or Shift erasing. A stroke — press to release — is one undo
/// step. Returns whether the brush has the mouse this frame.
fn paintInput(self: *SceneView2D, draw_list: *ig.DrawList, document: *Document) !bool {
    const target = self.findPaintTarget(document) orelse {
        try document.endStroke();
        return false;
    };
    const map = document.parts.tile_edits.get(target.tilemap.map) orelse return false;
    const io = ig.getIO().?;
    const world = self.camera.pixelToWorld(self.viewport.pixelAt(.{ .x = io.mouse_pos.x, .y = io.mouse_pos.y }), self.viewport.size);
    const cells: math.Grid = .{ .placement = target.world, .pitch = map.current().cell_size };
    const cell = cells.cellAt(world, map.current().width, map.current().height);
    const erasing = ig.isMouseDown(.right) or io.key_shift;

    if (self.viewport.hovered and (ig.isMouseClicked(.left) or ig.isMouseClicked(.right))) try document.parts.beginStroke(target.tilemap.map);
    if (document.parts.stroke != null and (ig.isMouseDown(.left) or ig.isMouseDown(.right))) {
        if (cell) |at| document.parts.paint(at.x, at.y, if (erasing) 0 else self.brush.tile);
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
fn findPaintTarget(self: *const SceneView2D, document: *Document) ?struct { tilemap: engine.renderer2d.tilemap.Tilemap, world: math.Transform2D } {
    if (!self.brush.painting) return null;
    const primary = document.selection.primary orelse return null;
    // The map as drawn — an instance's may be its prefab's — where it is drawn in the world.
    const tilemap = document.parts.resolved.get(primary, .tilemap) orelse return null;
    if (!document.scene.has(primary, .transform)) return null;
    if (document.parts.tile_edits.get(tilemap.map) == null) return null;
    return .{ .tilemap = tilemap.*, .world = document.hierarchy.world(primary) };
}
