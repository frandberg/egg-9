//! The scene as a document: the clipboard, delete, undo and redo, and reading and saving the scene and
//! the registry it names assets from.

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

/// Where a pasted or duplicated entity lands relative to its original: off to one side, so the copy
/// is seen rather than hidden exactly on top.
pub const copy_offset = math.Vec2f{ .x = 0.5, .y = -0.5 };

pub fn copySelection(self: *Application) !void {
    if (self.selection.count() == 0) return;
    const text = try clipboard.fragment(Scene, self.runtime_ctx.allocator, &self.scene, self.selection.uuids());
    defer self.runtime_ctx.allocator.free(text);
    self.runtime_ctx.windowSystem().setClipboardText(self.window, text);
    self.setStatus("copied {d} entities", .{self.selection.count()});
}

pub fn cutSelection(self: *Application) !void {
    try copySelection(self);
    deleteSelection(self);
}

pub fn pasteClipboard(self: *Application) !void {
    // Valid until the next clipboard call, so used before anything else touches it.
    const text = self.runtime_ctx.windowSystem().clipboardText(self.window) orelse return;
    try insertFragment(self, text, "pasted");
}

/// Copies of the selection beside it, without going through — or disturbing — the system clipboard.
pub fn duplicateSelection(self: *Application) !void {
    if (self.selection.count() == 0) return;
    const text = try clipboard.fragment(Scene, self.runtime_ctx.allocator, &self.scene, self.selection.uuids());
    defer self.runtime_ctx.allocator.free(text);
    try insertFragment(self, text, "duplicated");
}

/// Add a fragment's entities as copies, offset beside their originals, and select them.
pub fn insertFragment(self: *Application, text: []const u8, comptime verb: []const u8) !void {
    var diagnostics: engine.scene.Diagnostics = .{};
    const copies = clipboard.paste(Scene, &self.scene, self.prng.random(), text, &diagnostics) catch |err| {
        self.setStatus("cannot paste: {t} {f}", .{ err, diagnostics });
        return;
    };
    defer self.runtime_ctx.allocator.free(copies);
    for (copies) |uuid| if (self.scene.get(uuid, transform_component)) |transform| {
        transform.position.x += copy_offset.x;
        transform.position.y += copy_offset.y;
    };
    try self.selection.setMany(self.runtime_ctx.allocator, copies, false);
    self.setStatus(verb ++ " {d} entities", .{copies.len});
}

pub fn selectAll(self: *Application) !void {
    try self.selection.setMany(self.runtime_ctx.allocator, self.scene.uuids(), false);
}

pub fn deleteSelection(self: *Application) void {
    for (self.selection.uuids()) |uuid| _ = self.scene.destroy(uuid);
    self.selection.clear();
}

pub fn undo(self: *Application) !void {
    try tiles.endStroke(self);
    try self.history.undo(&self.scene, &self.tile_edits);
    self.selection.prune(&self.scene);
    tiles.syncTiles(self);
}

pub fn redo(self: *Application) !void {
    try tiles.endStroke(self);
    try self.history.redo(&self.scene, &self.tile_edits);
    self.selection.prune(&self.scene);
    tiles.syncTiles(self);
}

pub fn save(self: *Application) !void {
    // An edit still in progress is part of what is saved, and of the save point.
    try self.history.commit(&self.scene);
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
    // Every painted map to its source, which the next build turns into the artifact the game ships.
    var maps_saved: usize = 0;
    for (self.tile_edits.maps.values()) |held| {
        const map = held orelse continue;
        if (!map.modified()) continue;
        var map_out: std.Io.Writer.Allocating = .init(self.runtime_ctx.allocator);
        defer map_out.deinit();
        try map.current().write(&map_out.writer);
        std.Io.Dir.cwd().writeFile(self.runtime_ctx.io, .{ .sub_path = map.source_path, .data = map_out.written() }) catch |err| {
            self.setStatus("save failed: {s}: {t}", .{ map.source_path, err });
            return;
        };
        map.markSaved();
        maps_saved += 1;
    }
    self.history.markSaved();
    self.setStatus("saved {d} entities and {d} tilemaps", .{ self.scene.count(), maps_saved });
}

pub fn revert(self: *Application) !void {
    const reloaded = readScene(self.runtime_ctx.allocator, self.runtime_ctx.io) catch |err| {
        self.setStatus("revert failed: {t}", .{err});
        return;
    };
    self.scene.deinit();
    self.scene = reloaded;
    self.selection.prune(&self.scene);
    // The painted maps back to their sources, too: a revert is of everything unsaved.
    try tiles.endStroke(self);
    for (self.tile_edits.maps.keys()) |handle| tiles.seedTiles(self, handle);
    tiles.syncTiles(self);
    // A scene reloaded from disk starts a history of its own: undoing into the discarded edits would
    // apply them to a scene they were not made against.
    self.history.reset();
    self.setStatus("reverted to {s}", .{options.scene_path});
}

/// The scene *source* file, not its built artifact: the editor edits what is committed, and the next
/// `zig build` turns it into the artifact the game loads.
/// The game's registry as a catalog, or an empty one — with a warning, since the editor still edits
/// without names, showing uuids where they would be.
pub fn readCatalog(allocator: std.mem.Allocator, io: std.Io) Catalog {
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, options.registry_path, allocator, .limited(4 << 20)) catch |err| {
        log.warn("{s}: {t}; assets are shown by uuid", .{ options.registry_path, err });
        return .empty(allocator);
    };
    defer allocator.free(bytes);
    return Catalog.parse(allocator, bytes) catch |err| {
        log.warn("{s}: {t}; assets are shown by uuid", .{ options.registry_path, err });
        return .empty(allocator);
    };
}

pub fn readScene(allocator: std.mem.Allocator, io: std.Io) !Scene {
    const bytes = try std.Io.Dir.cwd().readFileAlloc(io, options.scene_path, allocator, .limited(16 << 20));
    defer allocator.free(bytes);
    var diagnostics: engine.scene.Diagnostics = .{};
    return Scene.parse(allocator, bytes, &diagnostics) catch |err| {
        log.err("{s}: {t} {f}", .{ options.scene_path, err, diagnostics });
        return err;
    };
}
