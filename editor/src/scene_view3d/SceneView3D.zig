//! The viewport for a 3D scene: the scene drawn through a `Renderer3D` into the editor's one viewport,
//! lit as its game lights it, with the grid, its lights, its cameras and the selection drawn over it on
//! the UI's draw list; and the view moved through it — flown while the right button is held (W, A, S, D,
//! Q, E), orbited with Alt and the left button, slid with the middle one, dollied with the wheel, and
//! framed on what is chosen (F) — and what is in it picked by a click or boxed by a drag (`picking`).
//! While the game plays it shows the game instead.

const std = @import("std");
const engine = @import("egg-9");
const imgui = @import("imgui_integration");
const RegistryIndex = @import("../assets/RegistryIndex.zig");
const panels = @import("../ui/panels.zig");
const theme = @import("../ui/theme.zig");
const ViewOptions = @import("../ui/ViewOptions.zig");
const payload_kinds = @import("../ui/payload_kinds.zig");
const Document = @import("../document/document.zig").Document(.scene3d);
const SceneDrawing3D = @import("SceneDrawing3D.zig");
const overlays = @import("overlays.zig");
const framing = @import("framing.zig");
const picking = @import("picking.zig");
const gizmo = @import("gizmo.zig");
const MeshTriangles = @import("MeshTriangles.zig");

const ig = imgui.ig;
const math = engine.math;
const Viewport = imgui.Viewport;
const Renderer3D = engine.renderer3d.Renderer3D;
const EntityUuid = engine.asset.EntityUuid;

const SceneView3D = @This();

/// How wide a light's or a source's handle is on screen, in pixels.
const handle_pixels: f32 = 14;

allocator: std.mem.Allocator,
/// Draws the edit view into the viewport's target.
renderer: Renderer3D,
/// How the edit view looks — the scene's environment, or a white ambient while lighting is off, and its
/// clear color — set every frame. Everything else is drawn for the frame alone.
look: Renderer3D.Group,
/// The editor's one viewport, shared with the 2D view and a game playing: the application's.
viewport: *Viewport,
/// The toolbar's choices, shared with the 2D view: the application's.
options: *const ViewOptions,
/// The editor's own view, perspective.
camera: engine.camera.Camera,
fly: engine.camera.Fly3D = .{ .move_speed = 8 },
/// What the view orbits, slides and dollies about: the center of what was last framed, kept ahead of
/// the view.
orbit: engine.camera.Orbit3D = .{},
/// The gesture moving the view, from the press that began it over the viewport until it is released.
navigating: ?Navigation = null,
/// The scene as it draws: each mesh and light for the frame, a mesh that cannot be drawn refused once.
drawing: SceneDrawing3D,
/// Each mesh's triangles, read the first time a click is tested against it.
triangles: MeshTriangles,
/// A left press in the viewport, until it is released: a click picks, a drag past ImGui's threshold
/// draws a selection box.
select_drag: ?struct { start: math.Vec2f, boxing: bool = false } = null,
/// Whether the view has been framed on the scene, which waits for the viewport to have a size and the
/// scene's meshes to have loaded.
framed: bool = false,

const Navigation = enum { fly, orbit, slide };

/// `viewport` and `options` are the application's, shared with the 2D view, and outlive the view.
pub fn init(self: *SceneView3D, allocator: std.mem.Allocator, gpu: engine.Gpu.Context, viewport: *Viewport, options: *const ViewOptions) Renderer3D.InitError!void {
    var renderer = try Renderer3D.init(allocator, gpu, .{});
    errdefer renderer.deinit();
    const look = try renderer.createGroup();
    self.* = .{
        .allocator = allocator,
        .renderer = renderer,
        .look = look,
        .viewport = viewport,
        .options = options,
        // Up and back from the origin, looking down at it, until a scene is framed.
        .camera = .{ .perspective = .init(.{
            .projection = .{ .fov_y = std.math.pi / 3.0, .near = 0.05, .far = 2000 },
            .transform = .{ .position = .{ .x = 0, .y = 4, .z = -8 }, .rotation = math.Quat.fromEuler(.{ .x = 0.45, .y = 0, .z = 0 }) },
        }) },
        .drawing = .init(allocator),
        .triangles = .init(allocator),
    };
}

pub fn deinit(self: *SceneView3D) void {
    self.triangles.deinit();
    self.drawing.deinit();
    self.renderer.deinit();
}

/// The viewport window: the scene's image, and — while editing — the scene's draws, its overlays, the
/// view's navigation and picking, all through the image's rectangle, picking by the triangles of meshes
/// loaded through `owned`'s assets; `dt` is the last
/// update's step.
pub fn showWindow(self: *SceneView3D, gui: *imgui.Gui, document: *Document, owned: *engine.AssetSet, registry_index: *const RegistryIndex, dt: f32, playing: bool) engine.scene.storage.PutError!void {
    ig.pushStyleVarImVec2(.window_padding, .{ .x = 0, .y = 0 });
    ig.setNextWindowSize(.{ .x = 800, .y = 500 }, .first_use_ever);
    const open = ig.begin(panels.title(.viewport), null, Viewport.window_flags);
    ig.popStyleVar();
    defer ig.end();
    if (!open) return;
    self.viewport.show(gui);
    if (playing) return;
    // A mesh dragged from the Assets panel becomes an entity where it lands.
    if (ig.beginDragDropTarget()) {
        defer ig.endDragDropTarget();
        if (payload_kinds.acceptAsset(.scene3d)) |dropped| try self.place(document, &dropped, payload_kinds.findLabel(.scene3d, &dropped, registry_index), owned.assets);
    }

    // Lit as the game will light it, unless the toolbar says not: then a white ambient, the rest of the
    // environment kept, and no light.
    const settings = &document.scene.settings;
    var environment = settings.environment;
    if (!self.options.show_lighting) environment.ambient = .white;
    self.renderer.setEnvironment(self.look, environment);
    self.renderer.setClearColor(self.look, settings.clear_color);
    try self.drawing.draw(self.drawnOf(document), owned, &self.renderer, self.options.show_lighting);
    // Hairlines, as the overlays are: a point and a half of the window, in the target's pixels.
    if (self.options.show_colliders and self.viewport.rect.size.x > 0) try self.drawing.drawColliders(self.drawnOf(document), owned, &self.renderer, document.selection.uuids(), .{
        .color = theme.toLinear(theme.collider),
        .selected = theme.toLinear(theme.collider_selected),
        .width = 1.5 * @as(f32, @floatFromInt(self.viewport.size.width)) / self.viewport.rect.size.x,
    });
    // Once: at the scene's starting camera at once, else framed on everything as soon as there is a
    // size to fit to and the meshes the draw started have loaded — or failed, which leaves an entity
    // framed by its place.
    if (!self.framed) {
        const loading = if (owned.status()) |status| status == .loading else |_| false;
        if (self.startAtCamera(document)) {
            self.framed = true;
        } else if (!loading and self.viewport.size.width != 0 and self.viewport.size.height != 0) {
            self.frameScene(document, owned);
            self.framed = true;
        }
    }
    const draw_list = ig.getWindowDrawList().?;
    self.drawOverlays(draw_list, document, owned);
    // After the outlines so the handles are on top, and before picking, which asks whether a click
    // was the gizmo's.
    self.gizmoInput(draw_list, document);
    try self.selectInput(draw_list, document, owned);
    self.viewportInput(dt);
}

/// The primary selection's handles — ImGuizmo's, moving, turning or stretching along the world's axes
/// or, with Local, the entity's own — its drag carrying the rest of the selection and written back
/// relative to each one's parent. A move snaps to the grid while snapping is on (`gizmo.snap`); a turn
/// and a stretch through ImGuizmo's own snapping. Not while the view is being moved: Alt and the left
/// button orbit.
fn gizmoInput(self: *SceneView3D, draw_list: *ig.DrawList, document: *Document) void {
    const rect = self.viewport.rect;
    imgui.gizmo.setDrawList(draw_list);
    imgui.gizmo.setRect(.{ .x = rect.min.x, .y = rect.min.y }, .{ .x = rect.size.x, .y = rect.size.y });
    if (self.viewport.size.width == 0 or self.viewport.size.height == 0) return;
    if (self.navigating != null or ig.getIO().?.key_alt) return;
    const primary = document.selection.primary orelse return;
    if (!document.scene.has(primary, .transform)) return;
    const world_before = document.hierarchy.world(primary);

    const snapping = self.isSnapping();
    const tool = self.options.tool;
    // A move is snapped to the grid by `gizmo.snap`, not by ImGuizmo, which counts steps from where the
    // drag began.
    const step: f32 = switch (tool) {
        .translate => 0,
        .rotate => ViewOptions.rotate_snap,
        .scale => ViewOptions.scale_snap,
    };
    const snap = [3]f32{ step, step, step };
    const view = imgui.gizmo.matrices(self.camera, self.viewport.size);
    const handed = imgui.gizmo.compose3D(world_before);
    var matrix = handed;
    const changed = imgui.gizmo.manipulate(
        &view,
        gizmo.findHandles(tool),
        if (self.options.local or tool == .scale) .local else .world,
        &matrix,
        if (snapping and tool != .translate) &snap else null,
    );
    if (!changed) return;
    const dragged = imgui.gizmo.apply3D(gizmo.findHandles(tool), world_before, handed, matrix);
    const world_after = if (snapping and tool == .translate) gizmo.snap(world_before, dragged, self.options.grid_step) else dragged;
    // Each selected entity moves once: one whose ancestor is selected too moves with that ancestor.
    for (document.selection.uuids()) |uuid| {
        if (document.selection.containsAncestorOf(Document.Scene, &document.hierarchy, uuid)) continue;
        const own = document.scene.get(uuid, .transform) orelse continue;
        const before = document.hierarchy.world(uuid);
        const after = if (uuid.eql(primary)) world_after else gizmo.carry(tool, world_before, world_after, before);
        const parent = if (document.hierarchy.parent(uuid)) |above| document.hierarchy.world(above) else null;
        own.* = gizmo.localize(own.*, before, after, parent);
    }
}

/// Whether a move or a drop snaps: the toolbar's toggle, inverted while Ctrl or Cmd is held.
fn isSnapping(self: *const SceneView3D) bool {
    const io = ig.getIO().?;
    return self.options.snap != (io.key_ctrl or io.key_super);
}

/// A new entity where the ray under the cursor lands (`picking.findDropPoint`) — on what it meets, else
/// on the ground — its x and z on the grid while snapping is on, drawing what was dropped, named after
/// it and selected.
fn place(self: *SceneView3D, document: *Document, asset: *const Document.Asset, label: []const u8, assets: engine.Assets) engine.scene.storage.PutError!void {
    const mouse = ig.getIO().?.mouse_pos;
    const ray = self.camera.pixelToRay(self.viewport.pixelAt(.{ .x = mouse.x, .y = mouse.y }), self.viewport.size);
    var at = try picking.findDropPoint(self.drawnOf(document), &self.triangles, assets, ray);
    if (self.isSnapping()) {
        const step = self.options.grid_step;
        at.x = @round(at.x / step) * step;
        at.z = @round(at.z / step) * step;
    }
    try document.addAsset(asset.*, label, .{ .position = at }, null);
}

/// What was built from the assets forgotten — refused meshes, triangles read — when they reload or
/// another project opens.
pub fn forgetBuilt(self: *SceneView3D) void {
    self.drawing.forgetBuilt();
    self.triangles.forgetAll();
}

/// A left press in the viewport — without Alt, which orbits, and not on the gizmo's handles: released
/// where it started, it picks — plain, Shift to add, Ctrl or Cmd to toggle, empty space to clear —
/// and dragged past ImGui's threshold, it boxes every entity whose center is inside.
fn selectInput(self: *SceneView3D, draw_list: *ig.DrawList, document: *Document, owned: *const engine.AssetSet) std.mem.Allocator.Error!void {
    const io = ig.getIO().?;
    const allocator = self.allocator;
    const mouse = math.Vec2f{ .x = io.mouse_pos.x, .y = io.mouse_pos.y };
    if (self.viewport.hovered and ig.isMouseClicked(.left) and !io.key_alt and self.navigating == null and !imgui.gizmo.isOver() and !imgui.gizmo.isUsing()) self.select_drag = .{ .start = mouse };
    const drag = if (self.select_drag) |*drag| drag else return;
    if (ig.isMouseDragging(.left, -1)) drag.boxing = true;
    if (drag.boxing) {
        const min = ig.Vec2{ .x = @min(drag.start.x, mouse.x), .y = @min(drag.start.y, mouse.y) };
        const max = ig.Vec2{ .x = @max(drag.start.x, mouse.x), .y = @max(drag.start.y, mouse.y) };
        draw_list.addRectFilled(min, max, theme.selection & 0x30FFFFFF);
        draw_list.addRect(min, max, theme.selection);
    }
    if (!ig.isMouseReleased(.left)) return;
    defer self.select_drag = null;
    const modified = io.key_ctrl or io.key_super or io.key_shift;
    const size = self.viewport.size;
    if (drag.boxing) {
        const boxed = try picking.findInBox(allocator, self.drawnOf(document), owned, self.camera, size, self.viewport.pixelAt(drag.start), self.viewport.pixelAt(mouse));
        defer allocator.free(boxed);
        try document.selection.setMany(allocator, boxed, modified);
        return;
    }
    // A handle's radius in the target's pixels, which the image may show at another scale.
    const pixels_per_point = if (self.viewport.rect.size.x > 0) @as(f32, @floatFromInt(size.width)) / self.viewport.rect.size.x else 1;
    const picked = try picking.pick(self.drawnOf(document), &self.triangles, owned.assets, self.camera, size, self.viewport.pixelAt(drag.start), handle_pixels / 2 * pixels_per_point) orelse {
        if (!modified) document.selection.clear();
        return;
    };
    // What was picked is ahead of the view: an orbit goes round it.
    self.orbit.pivot = document.hierarchy.world(picked).position;
    try (if (io.key_ctrl or io.key_super)
        document.selection.toggle(allocator, picked)
    else if (io.key_shift)
        document.selection.add(allocator, picked)
    else
        document.selection.set(allocator, picked));
}

/// The edit view into the viewport's image, if it has one.
pub fn render(self: *SceneView3D, frame: engine.rendering.Frame) Renderer3D.RenderError!void {
    const output = self.viewport.renderTarget() orelse return;
    try self.renderer.render(frame, self.look, self.camera, output);
}

/// The scene as the view draws it.
pub fn drawnOf(self: *const SceneView3D, document: *const Document) SceneDrawing3D.Drawn {
    _ = self;
    return .{ .scene = &document.scene, .hierarchy = &document.hierarchy };
}

/// Whether the view is being flown: its keys — W, A, S, D, Q, E — are the view's, not the commands'.
pub fn isFlying(self: *const SceneView3D) bool {
    return self.navigating == .fly;
}

/// Where a new entity is placed, so it is seen: a few units ahead of the eye.
pub fn findNewEntityPlace(self: *const SceneView3D) math.Transform3D {
    const eye = self.camera.transform();
    return .{ .position = math.Vector.add(eye.position, math.Vector.mulScalar(eye.forward(), 5)) };
}

/// The view backed off along its forward until the selection fills it, and orbiting about it.
pub fn frameSelection(self: *SceneView3D, document: *Document, owned: *const engine.AssetSet) void {
    var corners: std.ArrayList(math.Vec3f) = .empty;
    defer corners.deinit(self.allocator);
    for (document.selection.uuids()) |uuid| {
        corners.appendSlice(self.allocator, &SceneDrawing3D.measureCorners(self.drawnOf(document), owned, uuid)) catch return;
    }
    if (corners.items.len == 0) return;
    self.orbit.pivot = framing.frame(&self.camera.perspective, self.viewport.size, SceneDrawing3D.boxAround(corners.items));
}

/// The view where the scene's game starts — its starting camera's eye and turn, the view's own
/// projection kept — orbiting about the point ahead as deep as the middle of what the scene places.
/// False, the view as it was, for a scene with no starting camera.
fn startAtCamera(self: *SceneView3D, document: *const Document) bool {
    const camera = document.scene.settings.camera orelse return false;
    if (document.scene.constGet(camera, .camera) == null) return false;
    const eye = document.hierarchy.world(camera);
    self.camera.setTransform(.{ .position = eye.position, .rotation = eye.rotation });
    var placed = math.AABB3f.empty;
    for (document.scene.uuids()) |uuid| placed = placed.extend(document.hierarchy.world(uuid).position);
    const middle: math.Vec3f = .{
        .x = (placed.min.x + placed.max.x) / 2,
        .y = (placed.min.y + placed.max.y) / 2,
        .z = (placed.min.z + placed.max.z) / 2,
    };
    const forward = eye.forward();
    const depth = @max(math.Vector.dot(math.Vector.sub(middle, eye.position), forward), self.orbit.min_distance);
    self.orbit.pivot = math.Vector.add(eye.position, math.Vector.mulScalar(forward, depth));
    return true;
}

/// The view backed off until everything the scene has fills it — how a scene with no starting camera
/// opens. An empty scene keeps the view as it is.
fn frameScene(self: *SceneView3D, document: *Document, owned: *const engine.AssetSet) void {
    var corners: std.ArrayList(math.Vec3f) = .empty;
    defer corners.deinit(self.allocator);
    for (document.scene.uuids()) |uuid| {
        corners.appendSlice(self.allocator, &SceneDrawing3D.measureCorners(self.drawnOf(document), owned, uuid)) catch return;
    }
    if (corners.items.len == 0) return;
    self.orbit.pivot = framing.frame(&self.camera.perspective, self.viewport.size, SceneDrawing3D.boxAround(corners.items));
}

/// The grid on the ground, each camera's view, each light's handle — and a sun's way — each source's
/// handle and reach, and each selected entity's box, the primary's heavier.
fn drawOverlays(self: *SceneView3D, draw_list: *ig.DrawList, document: *const Document, owned: *const engine.AssetSet) void {
    const size = self.viewport.size;
    if (size.width == 0 or size.height == 0) return;
    const view_projection = self.camera.viewProjectionMatrix(size);
    if (self.options.show_grid) self.drawGrid(draw_list, view_projection);
    const of = self.drawnOf(document);

    var cameras = document.scene.constQuery(&.{.camera});
    while (cameras.next()) |entry| {
        const seen = entry.camera.placeAt(of.hierarchy.world(entry.uuid));
        // What it shows from its eye out to a little way ahead, at the viewport's shape.
        const corners = seen.frustumCorners(size, 0.05, 1.5);
        const selected = document.selection.contains(entry.uuid);
        const active = if (document.scene.settings.camera) |uuid| uuid.eql(entry.uuid) else false;
        const color: u32 = if (selected) theme.selection else if (active) theme.camera else theme.camera_other;
        for (overlays.box_edges) |edge| self.drawLine(draw_list, view_projection, corners[edge[0]], corners[edge[1]], color, if (selected) 2 else 1);
    }

    var lights = document.scene.constQuery(&.{.light});
    while (lights.next()) |entry| {
        const placed = of.hierarchy.world(entry.uuid);
        const selected = document.selection.contains(entry.uuid);
        // A sun's way: a short line along its forward, which is what it lights along.
        if (entry.light.kind == .directional) {
            const tip = math.Vector.add(placed.position, math.Vector.mulScalar(placed.forward(), 1.5));
            self.drawLine(draw_list, view_projection, placed.position, tip, if (selected) theme.selection else theme.light_handle, 2);
        }
        const pixel = self.camera.projectToPixel(placed.position, size) orelse continue;
        const center = self.viewport.screenAt(pixel);
        const shown = entry.light.color.encodeSrgb();
        const fill = ig.colorConvertFloat4ToU32(.{ .x = shown.r, .y = shown.g, .z = shown.b, .w = 1 });
        draw_list.addCircleFilled(.{ .x = center.x, .y = center.y }, handle_pixels / 2, fill, 0);
        draw_list.addCircleEx(.{ .x = center.x, .y = center.y }, handle_pixels / 2, if (selected) theme.selection else theme.light_handle, 0, 1.5, .{});
    }

    // A source's reach: each distance's ring, faint, and its whole spheres while it is selected.
    var sources = document.scene.constQuery(&.{.source});
    while (sources.next()) |entry| {
        const reach = SceneDrawing3D.findSourceReach(of, entry.uuid).?;
        const selected = document.selection.contains(entry.uuid);
        var circles: [SceneDrawing3D.SourceReach.max_circles][overlays.circle_sides]math.Vec3f = undefined;
        for (reach.traceCircles(selected, &circles)) |circle| for (circle, 0..) |point, index| {
            const next = circle[(index + 1) % circle.len];
            self.drawLine(draw_list, view_projection, point, next, if (selected) theme.selection else theme.source, 1);
        };
        const pixel = self.camera.projectToPixel(reach.center, size) orelse continue;
        const center = self.viewport.screenAt(pixel);
        draw_list.addCircleFilled(.{ .x = center.x, .y = center.y }, handle_pixels / 2, theme.source_handle, 0);
        draw_list.addCircleEx(.{ .x = center.x, .y = center.y }, handle_pixels / 2, if (selected) theme.selection else theme.source_rim, 0, 1.5, .{});
    }

    for (document.selection.uuids()) |uuid| {
        if (!document.scene.contains(uuid)) continue;
        const corners = SceneDrawing3D.measureCorners(of, owned, uuid);
        const primary = if (document.selection.primary) |p| p.eql(uuid) else false;
        for (overlays.box_edges) |edge| self.drawLine(draw_list, view_projection, corners[edge[0]], corners[edge[1]], theme.selection, if (primary) 2.5 else 1.5);
    }
}

/// The ground grid, on y = 0 round the point below the view, its lines `overlays.findGridGap` apart, the
/// lines through the origin in the axis colors: x red, z blue.
fn drawGrid(self: *SceneView3D, draw_list: *ig.DrawList, view_projection: math.Mat4f) void {
    const eye = self.camera.transform().position;
    const gap = overlays.findGridGap(self.options.grid_step, eye.y);
    const lines = 40;
    const reach = gap * lines;
    const center_x = @round(eye.x / gap) * gap;
    const center_z = @round(eye.z / gap) * gap;
    var index: i32 = -lines;
    while (index <= lines) : (index += 1) {
        const offset = @as(f32, @floatFromInt(index)) * gap;
        const x = center_x + offset;
        const z = center_z + offset;
        // A line along z at this x, and one along x at this z; through the origin, in its axis's color.
        const along_z_color: u32 = if (x == 0) theme.grid_z_axis else theme.grid;
        const along_x_color: u32 = if (z == 0) theme.grid_x_axis else theme.grid;
        self.drawLine(draw_list, view_projection, .{ .x = x, .y = 0, .z = center_z - reach }, .{ .x = x, .y = 0, .z = center_z + reach }, along_z_color, 1);
        self.drawLine(draw_list, view_projection, .{ .x = center_x - reach, .y = 0, .z = z }, .{ .x = center_x + reach, .y = 0, .z = z }, along_x_color, 1);
    }
}

/// A world segment as a hairline over the viewport, cut at the camera's near plane.
fn drawLine(self: *SceneView3D, draw_list: *ig.DrawList, view_projection: math.Mat4f, a: math.Vec3f, b: math.Vec3f, color: u32, thickness: f32) void {
    const ends = overlays.projectSegment(view_projection, self.viewport.size, a, b) orelse return;
    const from = self.viewport.screenAt(ends[0]);
    const to = self.viewport.screenAt(ends[1]);
    draw_list.addLineEx(.{ .x = from.x, .y = from.y }, .{ .x = to.x, .y = to.y }, color, thickness, .{});
}

/// The view moved: a press over the viewport begins a gesture — the right button flies, Alt and the
/// left orbit, the middle slides — which lasts until its button is released; the wheel dollies.
fn viewportInput(self: *SceneView3D, dt: f32) void {
    const io = ig.getIO().?;
    const delta = io.mouse_delta;
    if (self.viewport.hovered and self.navigating == null) {
        if (ig.isMouseClicked(.right)) {
            self.navigating = .fly;
        } else if (ig.isMouseClicked(.middle)) {
            self.navigating = .slide;
        } else if (ig.isMouseClicked(.left) and io.key_alt) {
            self.navigating = .orbit;
        }
        if (io.mouse_wheel != 0) self.orbit.apply(&self.camera, .{ .dolly = io.mouse_wheel });
    }
    const navigation = self.navigating orelse return;
    switch (navigation) {
        .fly => {
            if (!ig.isMouseDown(.right)) return self.stopNavigating();
            var intent: engine.camera.Fly3D.Intent = .{ .look = .{ .x = delta.x * self.fly.look_speed, .y = -delta.y * self.fly.look_speed } };
            if (ig.isKeyDown(.d)) intent.move.x += 1;
            if (ig.isKeyDown(.a)) intent.move.x -= 1;
            if (ig.isKeyDown(.e)) intent.move.y += 1;
            if (ig.isKeyDown(.q)) intent.move.y -= 1;
            if (ig.isKeyDown(.w)) intent.move.z += 1;
            if (ig.isKeyDown(.s)) intent.move.z -= 1;
            self.fly.apply(&self.camera, intent, dt);
        },
        .orbit => {
            if (!ig.isMouseDown(.left)) return self.stopNavigating();
            self.orbit.apply(&self.camera, .{ .orbit = .{ .x = delta.x * self.orbit.orbit_speed, .y = -delta.y * self.orbit.orbit_speed } });
        },
        .slide => {
            if (!ig.isMouseDown(.middle)) return self.stopNavigating();
            // The view follows the cursor: dragging right slides what is seen right.
            self.orbit.apply(&self.camera, .{ .pan = .{ .x = -delta.x * self.orbit.pan_speed, .y = delta.y * self.orbit.pan_speed } });
        },
    }
}

fn stopNavigating(self: *SceneView3D) void {
    self.navigating = null;
}
