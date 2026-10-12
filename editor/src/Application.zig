const std = @import("std");
const engine = @import("egg-9");
const imgui = @import("imgui_integration");
const game = @import("game_scene");
const options = @import("editor_options");

const ig = imgui.ig;
const math = engine.math;

const Application = @This();

pub const config = engine.application.Config{
    .window_system = .{ .glfw = .{} },
    .gpu = .{ .vulkan = .{ .enable_rendering = true, .enable_presentation = true } },
};

const RuntimeContext = engine.application.RuntimeContext(config);
const Entity = game.Entity;
const Scene = engine.scene.Scene(Entity);
const EntityUuid = engine.scene.EntityUuid;

runtime_ctx: RuntimeContext,
/// The window, its surface and the renderer presenting into it, all owned here. ImGui draws to the
/// same surface after the renderer.
window: engine.WindowSystem.WindowHandle,
surface: engine.Gpu.SurfaceHandle,
renderer: engine.Renderer2D,
gui: *imgui.Gui,
camera: engine.camera.Orthographic,
camera_control: engine.camera.PanZoom,
atlases: engine.AtlasSet(config),
/// The scene being edited — the single source of truth. Every frame redraws from it, so an edit in
/// the inspector is on screen the same frame with nothing to keep in step.
scene: Scene,
selected: ?EntityUuid = null,
/// Edited since the last save or load.
dirty: bool = false,
prng: std.Random.DefaultPrng,
/// The last update's step, for ImGui's frame timing.
dt: f32 = 1.0 / 60.0,
status: engine.BoundedString(160) = .{},
show_colliders: bool = true,
show_demo: bool = false,

const log = std.log.scoped(.editor);

pub fn onInit(ctx: *RuntimeContext) !Application {
    const window = try ctx.windowSystem().createWindow(.{ .size = .{ .width = 1280, .height = 800 }, .title = "egg-9 editor" });
    errdefer ctx.windowSystem().destroyWindow(window);
    const surface = try ctx.present().createSurfaceForWindow(window);
    errdefer ctx.present().destroySurface(surface);
    // The game's filter, so the viewport shows its art as the game does.
    var renderer = try engine.Renderer2D.init(ctx.allocator, ctx.gpu(), .{ .filter = game.filter });
    errdefer renderer.deinit();

    // Drawn over the scene on the same surface: `renderer.render` first, then this.
    const gui = try imgui.Gui.create(ctx.allocator, .{
        .window_system = ctx.windowSystem(),
        .window = window,
        .gpu = ctx.gpu(),
        .output = .{ .surface = surface },
    });
    errdefer gui.destroy();

    var atlases: engine.AtlasSet(config) = .init(ctx.allocator, ctx.assets());
    errdefer atlases.deinit();

    var scene = try readScene(ctx.allocator, ctx.io);
    errdefer scene.deinit();

    var seed: [8]u8 = undefined;
    ctx.io.random(&seed);

    var app = Application{
        .runtime_ctx = ctx.*,
        .window = window,
        .surface = surface,
        .renderer = renderer,
        .gui = gui,
        // The game's starting scale, with room to zoom out over a whole level and in on one sprite.
        .camera = .init(.{ .projection = .{ .fixed_scale = game.pixels_per_unit } }),
        .camera_control = .{ .pan_speed = 8, .zoom_range = .{ game.pixels_per_unit / 8, game.pixels_per_unit * 8 } },
        .atlases = atlases,
        .scene = scene,
        .prng = .init(std.mem.readInt(u64, &seed, .little)),
    };
    app.setStatus("opened {s}", .{options.scene_path});
    return app;
}

pub fn onDeinit(self: *Application) void {
    self.scene.deinit();
    self.atlases.deinit();
    self.gui.destroy();
    self.renderer.deinit();
    self.runtime_ctx.present().destroySurface(self.surface);
    self.runtime_ctx.windowSystem().destroyWindow(self.window);
}

pub fn onUpdate(self: *Application, time_step: std.Io.Duration) !void {
    self.dt = engine.time.seconds(time_step);
    // The camera keys and wheel belong to ImGui while it is using them — typing "w" into a field must
    // not pan the view.
    if (!self.gui.wantsKeyboard() and !self.gui.wantsMouse()) {
        self.camera_control.update(&self.camera, self.runtime_ctx.input(), self.dt);
    }
}

pub fn onEvent(self: *Application, event: engine.WindowSystem.Event) !bool {
    self.gui.handleEvent(event);
    switch (event) {
        // The surface's half of a resize; the renderer follows its output by itself.
        .window_resized => |resized| if (resized.window.eql(self.window)) try self.runtime_ctx.gpu().resizeSurface(self.surface, resized.size),
        .window_quit => self.runtime_ctx.quit(),
        .mouse_button => |button| {
            if (button.button == .left and button.action == .press and !self.gui.wantsMouse()) {
                self.pick(self.runtime_ctx.input().cursorPosition());
            }
        },
        else => {},
    }
    return true;
}

/// The window's size in pixels: what the scene is rendered at, and what the camera's screen and world
/// conversions take. A window that cannot report it reads as empty, so nothing is picked.
fn framebufferSize(self: *Application) math.Size2Du {
    return self.runtime_ctx.windowSystem().framebufferSize(self.window) catch .{ .width = 0, .height = 0 };
}

pub fn onRender(self: *Application, frame: engine.Frame) !void {
    try self.gui.newFrame(self.dt);
    // Passthrough, so the central area shows the scene behind the docked panels.
    _ = ig.dockSpaceOverViewportEx(0, ig.getMainViewport(), .{ .passthru_central_node = true }, null);

    try self.menuBar();
    try self.entityPanel();
    self.inspectorPanel();
    self.statusPanel();
    if (self.show_demo) ig.showDemoWindow(&self.show_demo);

    // The scene, redrawn from the authored data every frame.
    for (self.scene.uuids(), self.scene.entities()) |uuid, entity| {
        const quad = self.resolve(entity) catch continue;
        try self.renderer.draw(quad);
        self.drawOverlay(uuid, entity, quad);
    }

    try self.renderer.render(frame, self.camera, .{ .surface = self.surface });
    try self.gui.render(frame);
}

fn menuBar(self: *Application) !void {
    if (ig.shortcut(@intFromEnum(ig.Key.mod_ctrl) | @intFromEnum(ig.Key.s), .{})) try self.save();
    if (!ig.beginMainMenuBar()) return;
    defer ig.endMainMenuBar();
    if (ig.beginMenu("File")) {
        defer ig.endMenu();
        if (ig.menuItemEx("Save", "Ctrl+S", false, true)) try self.save();
        if (ig.menuItemEx("Revert", null, false, self.dirty)) try self.revert();
    }
    if (ig.beginMenu("View")) {
        defer ig.endMenu();
        _ = ig.menuItemBoolPtr("Colliders", null, &self.show_colliders, true);
        _ = ig.menuItemBoolPtr("ImGui demo", null, &self.show_demo, true);
    }
}

fn entityPanel(self: *Application) !void {
    defer ig.end();
    if (!ig.begin("Entities", null, .{})) return;

    // New entities start as a copy of the selection — the only way to get a valid `SpriteRef` without
    // an asset browser — or of the first entity when nothing is selected.
    const template: ?Entity = if (self.selected) |uuid| (if (self.scene.get(uuid)) |e| e.* else null) else if (self.scene.count() > 0) self.scene.entities()[0] else null;
    ig.beginDisabled(template == null);
    if (ig.button("Duplicate")) {
        var copy = template.?;
        // Offset so the copy is visible rather than exactly on top of its source.
        copy.position.x += 0.1;
        copy.position.y -= 0.1;
        self.selected = try self.scene.create(self.prng.random(), copy);
        self.markDirty();
    }
    ig.endDisabled();
    ig.sameLine();
    ig.beginDisabled(self.selected == null);
    if (ig.button("Delete")) {
        _ = self.scene.remove(self.selected.?);
        self.selected = null;
        self.markDirty();
    }
    ig.endDisabled();
    ig.separator();

    for (self.scene.uuids(), self.scene.entities()) |uuid, entity| {
        var label: [96]u8 = undefined;
        // The sprite name reads; the uuid after `##` keeps each row's ImGui id unique and stable.
        const text = std.fmt.bufPrintSentinel(&label, "{s}##{f}", .{ entity.sprite.name.text(), uuid }, 0) catch continue;
        const is_selected = if (self.selected) |s| s.eql(uuid) else false;
        if (ig.selectableEx(text, is_selected, .{}, .{ .x = 0, .y = 0 })) self.selected = uuid;
    }
}

fn inspectorPanel(self: *Application) void {
    defer ig.end();
    if (!ig.begin("Inspector", null, .{})) return;
    const uuid = self.selected orelse {
        ig.textDisabled("Nothing selected. Click a sprite, or pick one under Entities.");
        return;
    };
    const entity = self.scene.get(uuid) orelse return;
    var text: [40]u8 = undefined;
    ig.textDisabled("%s", (std.fmt.bufPrintSentinel(&text, "{f}", .{uuid}, 0) catch unreachable).ptr);
    if (imgui.inspector.editFields(Entity, entity)) self.markDirty();

    // A typo in a sprite name is the likely edit mistake, and the viewport alone would only show the
    // sprite vanishing.
    if (self.resolve(entity.*)) |_| {} else |err| {
        ig.textColored(.{ .x = 1, .y = 0.4, .z = 0.4, .w = 1 }, "cannot draw: %s", @errorName(err).ptr);
    }
}

fn statusPanel(self: *Application) void {
    defer ig.end();
    if (!ig.begin("Status", null, .{})) return;
    const modified: [*:0]const u8 = if (self.dirty) " (modified)" else "";
    ig.text("%s%s", options.scene_path.ptr, modified);
    var text: [161]u8 = undefined;
    @memcpy(text[0..self.status.text().len], self.status.text());
    text[self.status.text().len] = 0;
    ig.textDisabled("%s", &text);
}

/// The selection outline and collider shapes, drawn by ImGui in screen space over the scene.
fn drawOverlay(self: *Application, uuid: EntityUuid, entity: Entity, quad: engine.Renderer2D.Quad) void {
    const draw_list = ig.getBackgroundDrawListEx(ig.getMainViewport()).?;
    const selected = if (self.selected) |s| s.eql(uuid) else false;
    if (selected) {
        const corners = self.quadCorners(quad.transform);
        draw_list.addQuadEx(corners[0], corners[1], corners[2], corners[3], 0xFF00D0FF, 2);
    }
    if (!self.show_colliders) return;
    const collider = game.editorView(entity).collider orelse return;
    const placed = engine.physics.Placed.place(collider, .{ .x = quad.transform.translation.x, .y = quad.transform.translation.y }, quad.transform.rotation);
    const colour: u32 = if (selected) 0xFF60FF60 else 0x9060FF60;
    switch (placed) {
        .circle => |circle| {
            const centre = self.toScreen(circle.center);
            const edge = self.toScreen(.{ .x = circle.center.x + circle.radius, .y = circle.center.y });
            draw_list.addCircleEx(centre, @abs(edge.x - centre.x), colour, 0, 1.5);
        },
        .box => |box| {
            var corners: [4]ig.Vec2 = undefined;
            const signs = [4][2]f32{ .{ -1, -1 }, .{ 1, -1 }, .{ 1, 1 }, .{ -1, 1 } };
            for (&corners, signs) |*corner, sign| {
                corner.* = self.toScreen(.{
                    .x = box.center.x + box.axes[0].x * box.half_extents.x * sign[0] + box.axes[1].x * box.half_extents.y * sign[1],
                    .y = box.center.y + box.axes[0].y * box.half_extents.x * sign[0] + box.axes[1].y * box.half_extents.y * sign[1],
                });
            }
            draw_list.addQuadEx(corners[0], corners[1], corners[2], corners[3], colour, 1.5);
        },
    }
}

/// The unit quad's corners under `transform`, on screen.
fn quadCorners(self: *Application, transform: math.Transform2D) [4]ig.Vec2 {
    const signs = [4][2]f32{ .{ -0.5, -0.5 }, .{ 0.5, -0.5 }, .{ 0.5, 0.5 }, .{ -0.5, 0.5 } };
    const cos = @cos(transform.rotation);
    const sin = @sin(transform.rotation);
    var corners: [4]ig.Vec2 = undefined;
    for (&corners, signs) |*corner, sign| {
        const x = sign[0] * transform.scale.x;
        const y = sign[1] * transform.scale.y;
        corner.* = self.toScreen(.{
            .x = transform.translation.x + x * cos - y * sin,
            .y = transform.translation.y + x * sin + y * cos,
        });
    }
    return corners;
}

/// World to ImGui's coordinates, which are screen coordinates: through the camera to pixels, then
/// back down by the framebuffer scale.
fn toScreen(self: *Application, world: math.Vec2f) ig.Vec2 {
    const pixel = self.camera.worldToScreen(world, self.framebufferSize());
    const scale = ig.getIO().?.display_framebuffer_scale;
    return .{ .x = pixel.x / scale.x, .y = pixel.y / scale.y };
}

/// Select the nearest sprite under the cursor, or clear the selection over empty space.
///
/// Nearest is smallest `z`: the renderer draws farthest first, so the smallest `z` is what is on top
/// where the click landed. Tested against the sprite's drawn rectangle, not its collider — every
/// entity is drawn, not every one collides.
fn pick(self: *Application, cursor: math.Vec2f) void {
    const scale = ig.getIO().?.display_framebuffer_scale;
    const pixel = math.Vec2f{ .x = cursor.x * scale.x, .y = cursor.y * scale.y };
    const world = self.camera.screenToWorld(pixel, self.framebufferSize());

    var best: ?EntityUuid = null;
    var best_z = std.math.inf(f32);
    for (self.scene.uuids(), self.scene.entities()) |uuid, entity| {
        const quad = self.resolve(entity) catch continue;
        const t = quad.transform;
        const bounds: engine.physics.Collider = .{ .shape = .{ .box = .{ .half_extents = .{ .x = @abs(t.scale.x) * 0.5, .y = @abs(t.scale.y) * 0.5 } } } };
        if (!engine.physics.Placed.place(bounds, .{ .x = t.translation.x, .y = t.translation.y }, t.rotation).containsPoint(world)) continue;
        if (t.translation.z < best_z) {
            best_z = t.translation.z;
            best = uuid;
        }
    }
    self.selected = best;
}

fn resolve(self: *Application, entity: Entity) !engine.Renderer2D.Quad {
    const view = game.editorView(entity);
    return self.atlases.resolve(view.sprite, view.placement);
}

fn markDirty(self: *Application) void {
    self.dirty = true;
}

fn save(self: *Application) !void {
    var out: std.Io.Writer.Allocating = .init(self.runtime_ctx.allocator);
    defer out.deinit();
    var diagnostics: engine.scene.Diagnostics = .{};
    self.scene.save(&out.writer, &diagnostics) catch |err| {
        self.setStatus("save failed: {t} {f}", .{ err, diagnostics });
        return;
    };
    std.Io.Dir.cwd().writeFile(self.runtime_ctx.io, .{ .sub_path = options.scene_path, .data = out.written() }) catch |err| {
        self.setStatus("save failed: {t}", .{err});
        return;
    };
    self.dirty = false;
    self.setStatus("saved {d} entities", .{self.scene.count()});
}

fn revert(self: *Application) !void {
    const reloaded = readScene(self.runtime_ctx.allocator, self.runtime_ctx.io) catch |err| {
        self.setStatus("revert failed: {t}", .{err});
        return;
    };
    self.scene.deinit();
    self.scene = reloaded;
    if (self.selected) |uuid| if (self.scene.get(uuid) == null) {
        self.selected = null;
    };
    self.dirty = false;
    self.setStatus("reverted to {s}", .{options.scene_path});
}

/// The scene *source* file, not its built artifact: the editor edits what is committed, and the next
/// `zig build` turns it into the artifact the game loads.
fn readScene(allocator: std.mem.Allocator, io: std.Io) !Scene {
    const bytes = try std.Io.Dir.cwd().readFileAlloc(io, options.scene_path, allocator, .limited(16 << 20));
    defer allocator.free(bytes);
    var diagnostics: engine.scene.Diagnostics = .{};
    return Scene.parse(allocator, bytes, &diagnostics) catch |err| {
        log.err("{s}: {t} {f}", .{ options.scene_path, err, diagnostics });
        return err;
    };
}

fn setStatus(self: *Application, comptime format: []const u8, args: anytype) void {
    var buffer: [160]u8 = undefined;
    const text = std.fmt.bufPrint(&buffer, format, args) catch buffer[0..];
    self.status.set(text) catch {};
}
