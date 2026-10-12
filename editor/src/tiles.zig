//! Tilemaps as the editor edits them: each map read from its source (`TileEdits.zig`), handed to the
//! asset manager, and painted with the brush in the viewport.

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

/// The tile brush, on the primary selection's tilemap: the cell under the cursor outlined, a left drag
/// painting the brush's tile, a right drag or Shift erasing. A stroke — press to release — is one undo
/// step. Returns whether the brush has the mouse this frame.
pub fn paintInput(self: *Application, draw_list: *ig.DrawList) !bool {
    const target = paintTarget(self) orelse {
        try endStroke(self);
        return false;
    };
    const map = self.tile_edits.get(target.tilemap.map) orelse return false;
    const io = ig.getIO().?;
    const world = self.camera.screenToWorld(self.viewport.pixelAt(.{ .x = io.mouse_pos.x, .y = io.mouse_pos.y }), self.viewport.size);
    const current = map.current();
    const cell = engine.tilemap.cellAt(&current, target.transform, target.tilemap.cell_size, world);
    const erasing = ig.isMouseDown(.right) or io.key_shift;

    if (self.viewport.hovered and (ig.isMouseClicked(.left) or ig.isMouseClicked(.right)) and self.brush.stroke == null) {
        self.brush.stroke = .{ .map = target.tilemap.map, .before = try self.runtime_ctx.allocator.dupe(u16, map.cells) };
    }
    if (self.brush.stroke != null and (ig.isMouseDown(.left) or ig.isMouseDown(.right))) {
        if (cell) |at| _ = self.tile_edits.paint(target.tilemap.map, at.x, at.y, if (erasing) 0 else self.brush.tile);
        syncTiles(self);
    } else try endStroke(self);

    if (cell) |at| {
        const x: f32 = @floatFromInt(at.x);
        const y: f32 = @floatFromInt(at.y);
        const size = target.tilemap.cell_size;
        const corners = [4]math.Vec2f{
            engine.tilemap.cellToWorld(target.transform, size, x - 0.5, y - 0.5),
            engine.tilemap.cellToWorld(target.transform, size, x + 0.5, y - 0.5),
            engine.tilemap.cellToWorld(target.transform, size, x + 0.5, y + 0.5),
            engine.tilemap.cellToWorld(target.transform, size, x - 0.5, y + 0.5),
        };
        scene_view.outline(self, draw_list, corners, if (erasing) theme.collider else theme.selection, 2);
    }
    return true;
}

/// The tilemap the brush paints: the primary selection's, while painting is on and it can be painted.
pub fn paintTarget(self: *Application) ?struct { tilemap: engine.Tilemap, transform: engine.scene.Transform } {
    if (!self.brush.painting) return null;
    const component = tilemap_component orelse return null;
    const primary = self.selection.primary orelse return null;
    const tilemap = self.scene.get(primary, component) orelse return null;
    const transform = self.scene.get(primary, transform_component) orelse return null;
    if (self.tile_edits.get(tilemap.map) == null) return null;
    return .{ .tilemap = tilemap.*, .transform = transform.* };
}

/// The stroke under way is over: what it painted joins the open session as one change.
pub fn endStroke(self: *Application) !void {
    const stroke = self.brush.stroke orelse return;
    self.brush.stroke = null;
    defer self.runtime_ctx.allocator.free(stroke.before);
    const map = self.tile_edits.get(stroke.map) orelse return;
    if (std.mem.eql(u16, stroke.before, map.cells)) return;
    try self.history.recordTiles(stroke.map, stroke.before, map.cells);
}

/// Read each tilemap's source the first time the scene names it: its source replaces the loaded
/// artifact, so what is shown, painted and saved is the committed file, whatever the last build made
/// of it.
pub fn seedTilemaps(self: *Application) void {
    const component = tilemap_component orelse return;
    var seeded = false;
    var maps = self.scene.constQuery(&.{component});
    while (maps.next()) |item| {
        const map = @field(item, @tagName(component)).map;
        if (self.tile_edits.known(map)) continue;
        // Loaded first: the source replaces what the asset manager holds, which needs it held.
        _ = self.owned.loadTilemap(map) catch |err| {
            log.err("tilemap {f}: {t}", .{ map, err });
            self.tile_edits.markUnreadable(map) catch {};
            continue;
        };
        seedTiles(self, map);
        seeded = true;
    }
    if (seeded) syncTiles(self);
}

/// Read `handle`'s source into `tile_edits`. A map whose source cannot be read is drawn from its
/// artifact and cannot be painted, with a warning saying why.
pub fn seedTiles(self: *Application, handle: engine.asset.TilemapHandle) void {
    readTiles(self, handle) catch |err| {
        log.warn("tilemap {f}: cannot read its source ({t}); it is drawn as built and cannot be painted", .{ handle, err });
        self.tile_edits.markUnreadable(handle) catch {};
    };
}

pub fn readTiles(self: *Application, handle: engine.asset.TilemapHandle) !void {
    const allocator = self.runtime_ctx.allocator;
    const entry = Catalog.find(Catalog.Tilemap, self.catalog.tilemaps, handle) orelse return error.NotInRegistry;
    const path = try std.fs.path.join(allocator, &.{ std.fs.path.dirname(options.registry_path) orelse ".", entry.source_path });
    defer allocator.free(path);
    const bytes = try std.Io.Dir.cwd().readFileAlloc(self.runtime_ctx.io, path, allocator, .limited(16 << 20));
    defer allocator.free(bytes);
    try self.tile_edits.seed(handle, path, bytes);
}

/// Hand every map changed since — painted, undone, re-read — to the asset manager, so the viewport,
/// the outlines and a playing game all see it.
pub fn syncTiles(self: *Application) void {
    var it = self.tile_edits.maps.iterator();
    while (it.next()) |entry| {
        const map = entry.value_ptr.* orelse continue;
        if (!map.stale) continue;
        const current = map.current();
        self.runtime_ctx.assetEdits().replaceTilemap(entry.key_ptr.*, &current) catch |err| {
            log.err("tilemap {f}: {t}", .{ entry.key_ptr.*, err });
            continue;
        };
        map.stale = false;
        self.drawing.invalidate(entry.key_ptr.*);
    }
}
