//! The Assets panel: the game's scenes, to open with a double-click, its atlases, textures,
//! tilemaps, prefabs, fonts and meshes, to drag into the scene, and the rest of what it has — animators,
//! collision meshes, sounds, rigs and rig clips — to drag onto the fields that name them. A sound is heard from its row
//! (`SoundPreview`).
//!
//! **Dragged, not clicked into place.** A sprite, a texture, a tilemap, a prefab or a font dragged onto
//! the viewport becomes an entity where it is dropped — a texture, a sprite of the whole texture; a
//! font, text written in it; dropped on a field of its kind in the inspector, it sets that field. The drag carries a value (`imgui.payload`), so the
//! panel keeps no state a drop depends on.
//!
//! What is listed comes from the registry (`RegistryIndex`); an atlas's sprites are read from the atlas
//! itself, and a texture shown from the texture, each loaded the first time it is opened, through the
//! editor's own `AssetSet` — so the editor holds a reference to every atlas and texture it has shown,
//! as it does for every one it draws.
//!
//! **Unregistered** lists the files under the registry's directory no entry names
//! (`assets/unregistered.zig`), and one chosen is registered from a form of its kind's metadata
//! (`MetaDataForm`) — what `zig build asset-reg -- add` does, through the same write path. Scanned when
//! the panel opens, on request, and after a registration, never each frame.

const std = @import("std");
const engine = @import("egg-9");
const imgui = @import("imgui_integration");
const asset = @import("asset");
const RegistryIndex = @import("../assets/RegistryIndex.zig");
const unregistered = @import("../assets/unregistered.zig");
const MetaDataForm = @import("MetaDataForm.zig");
const SoundPreview = @import("SoundPreview.zig");
const panels = @import("../ui/panels.zig");
const icons = @import("../ui/icons.zig");
const Commands = @import("../ui/Commands.zig");

const ig = imgui.ig;

/// What a drag from this panel carries, by kind: shared with the drop targets. See `payload_kinds.zig`.
const payload_kinds = @import("../ui/payload_kinds.zig");

const AssetBrowser = @This();

/// What the right of the panel shows: an atlas's sprites or a texture, as an index into the registry
/// index's atlases or textures.
shown: Shown = .{ .atlas = 0 },
/// The texture shown that could not be loaded — not built yet, or not decodable — with why and the
/// assets' revision it failed at: tried again only once the assets reload, rather than read from
/// disk every frame.
refused_texture: ?Refused = null,
filter: [32:0]u8 = @splat(0),
/// A sprite tile's side, in points.
tile_size: f32 = 56,
/// The files no entry names, as last scanned; `null` until the first scan.
found: ?unregistered.Found = null,
/// Scan before the next draw.
scan_due: bool = true,
/// The unregistered file being registered, an index into `found`, and its form.
registering: ?usize = null,
form: MetaDataForm = .{},
/// The sound heard from its row, on a bus of the editor's mixer of its own.
preview: SoundPreview = .{},
/// The sound the last press of its Play or Stop could not play or stop, and why: shown under its row
/// until a press succeeds.
refused_sound: ?RefusedSound = null,

pub const Shown = union(enum) {
    atlas: usize,
    texture: usize,
};

pub const Refused = struct {
    texture: engine.asset.TextureHandle,
    failure: engine.Assets.Error,
    revision: u64,
};

pub const RefusedSound = struct {
    sound: engine.asset.SoundHandle,
    failure: SoundPreview.PlayError,
};

/// What the panel asks of the application: a scene opened, a file registered — each the
/// application's to do, since opening asks about unsaved edits and registering rereads the registry.
pub const Request = union(enum) {
    open_scene: RegistryIndex.Scene,
    /// Opened over the scene, to be edited and saved for every instance.
    edit_prefab: RegistryIndex.Prefab,
    /// Opened in the Rig tab, to be edited and saved.
    edit_rig: RegistryIndex.Rig,
    /// The metadata's strings point into the panel's form, valid until the next draw.
    register: struct { source_path: []const u8, name: ?[]const u8, metadata: asset.MetaData },
};

pub fn deinit(self: *AssetBrowser) void {
    self.preview.deinit();
    if (self.found) |*found| found.deinit();
}

/// Scan again before the next draw, and drop the form: what it was for may be registered now.
pub fn rescan(self: *AssetBrowser) void {
    self.scan_due = true;
    self.registering = null;
}

/// The panel, and what it asks of the application this frame, if anything: a scene double-clicked to
/// open, a prefab to edit, or a file to register. A sound is previewed through `audio`, the editor's
/// mixer, loaded through `owned`.
pub fn show(self: *AssetBrowser, allocator: std.mem.Allocator, io: std.Io, registry_path: []const u8, registry_index: *const RegistryIndex, commands: *Commands, owned: *engine.AssetSet, audio: engine.Audio, gui: *imgui.Gui, open: *bool) unregistered.FindError!?Request {
    defer ig.end();
    if (!ig.begin(panels.title(.assets), open, .{})) return null;
    if (self.scan_due) {
        self.scan_due = false;
        if (self.found) |*found| found.deinit();
        self.found = null;
        self.found = unregistered.find(allocator, io, registry_path) catch |err| switch (err) {
            error.OutOfMemory => {
                self.scan_due = true;
                return err;
            },
            else => null,
        };
    }
    var request: ?Request = null;

    // What there is, on the left; the chosen atlas's sprites fill the rest.
    if (ig.beginChild("##kinds", .{ .x = 10 * ig.getFontSize(), .y = 0 }, .{ .resize_x = true }, .{})) {
        // Each section under an ID of its own, so the rows' indices cannot collide across them.
        ig.separatorText("Scenes");
        ig.pushID("scenes");
        for (registry_index.scenes, 0..) |entry, index| {
            ig.pushIDInt(@intCast(index));
            defer ig.popID();
            var label: [80]u8 = undefined;
            const text = std.fmt.bufPrintSentinel(&label, icons.scene ++ "  {s}", .{entry.name}, 0) catch entry.name;
            if (ig.selectableEx(text, false, .{ .allow_double_click = true }, .{ .x = 0, .y = 0 }) and ig.isMouseDoubleClicked(.left)) request = .{ .open_scene = entry };
            ig.setItemTooltip("Double-click to open %s", entry.source_path.ptr);
        }
        ig.popID();
        ig.separatorText("Atlases");
        ig.pushID("atlases");
        for (registry_index.atlases, 0..) |entry, index| {
            ig.pushIDInt(@intCast(index));
            defer ig.popID();
            const chosen = switch (self.shown) {
                .atlas => |at| at == index,
                .texture => false,
            };
            if (ig.selectableEx(entry.name, chosen, .{}, .{ .x = 0, .y = 0 })) self.shown = .{ .atlas = index };
        }
        ig.popID();
        self.listTextures(registry_index.textures);
        _ = listDraggable(RegistryIndex.Tilemap, "Tilemaps", registry_index.tilemaps, payload_kinds.tilemap, null, "Drag into a 2D scene's Viewport to place it, or onto a tilemap's Map");
        if (listDraggable(RegistryIndex.Prefab, "Prefabs", registry_index.prefabs, payload_kinds.prefab, "Edit prefab", "Drag into a 2D scene's Viewport to place an instance of it; double-click to edit it")) |prefab| request = .{ .edit_prefab = prefab };
        _ = listDraggable(RegistryIndex.Font, "Fonts", registry_index.fonts, payload_kinds.font, null, "Drag into a 2D scene's Viewport to write text in it, or onto a text's Font");
        _ = listDraggable(RegistryIndex.Animator, "Animators", registry_index.animators, payload_kinds.animator, null, "Drag onto an Animation's Animator; the Inspector of an entity it animates edits it");
        _ = listDraggable(RegistryIndex.Mesh, "Meshes", registry_index.meshes, payload_kinds.mesh, null, "Drag into a 3D scene's Viewport to place it where it lands, or onto a mesh's Mesh");
        _ = listDraggable(RegistryIndex.CollisionMesh, "Collision meshes", registry_index.collision_meshes, payload_kinds.collision_mesh, null, "Drag onto a static body's mesh shape: the triangles it collides as");
        try self.listSounds(registry_index.sounds, audio, owned);
        if (listDraggable(RegistryIndex.Rig, "Rigs", registry_index.rigs, payload_kinds.rig, "Edit rig", "Double-click to edit it in the Rig tab, or drag onto a rig field")) |rig| request = .{ .edit_rig = rig };
        _ = listDraggable(RegistryIndex.RigClip, "Rig clips", registry_index.rig_clips, payload_kinds.rig_clip, null, "Drag onto a rig clip field");
        self.listUnregistered();
        if (ig.beginPopupContextWindowEx("##make", .{ .mouse_button_right = true, .no_open_over_items = true })) {
            defer ig.endPopup();
            inline for (.{ .new_scene_2d, .new_scene_3d, .new_prefab, .new_animator, .new_rig }) |id| commands.menuItem(id);
        }
    }
    ig.endChild();
    ig.sameLine();
    if (ig.beginChild("##sprites", .{ .x = 0, .y = 0 }, .{}, .{})) {
        if (self.registering) |index| {
            if (self.showRegistrationForm(index)) |asked| request = asked;
        } else switch (self.shown) {
            .atlas => |index| if (index < registry_index.atlases.len) self.showSprites(registry_index.atlases[index], owned, gui),
            .texture => |index| if (index < registry_index.textures.len) self.showTexture(registry_index.textures[index], owned, gui),
        }
    }
    ig.endChild();
    return request;
}

/// A section of `entries` under `title`, each a drag source offering its handle as `kind`. With an
/// `edit` label, an entry is also opened to edit, by a double-click or its context menu: the one
/// returned.
fn listDraggable(comptime Entry: type, comptime title: [:0]const u8, entries: []const Entry, comptime kind: [:0]const u8, comptime edit: ?[:0]const u8, comptime tooltip: [:0]const u8) ?Entry {
    ig.separatorText(title);
    // Under an ID of its own, so the rows' indices cannot collide with another section's.
    ig.pushID(title);
    defer ig.popID();
    var chosen: ?Entry = null;
    for (entries, 0..) |entry, index| {
        ig.pushIDInt(@intCast(index));
        defer ig.popID();
        const flags: ig.SelectableFlags = if (edit != null) .{ .allow_double_click = true } else .{};
        if (ig.selectableEx(entry.name, false, flags, .{ .x = 0, .y = 0 }) and edit != null and ig.isMouseDoubleClicked(.left)) chosen = entry;
        if (ig.beginDragDropSource(.{})) {
            imgui.payload.offer(kind, entry.handle);
            ig.text("%s", entry.name.ptr);
            ig.endDragDropSource();
        }
        ig.setItemTooltip(tooltip);
        if (edit) |label| if (ig.beginPopupContextItem()) {
            defer ig.endPopup();
            if (ig.menuItem(label)) chosen = entry;
        };
    }
    return chosen;
}

/// The textures, each chosen to be shown and a drag source offering its handle: placed as a sprite of
/// the whole texture, or set on a texture field.
fn listTextures(self: *AssetBrowser, textures: []const RegistryIndex.Texture) void {
    ig.separatorText("Textures");
    ig.pushID("textures");
    defer ig.popID();
    for (textures, 0..) |entry, index| {
        ig.pushIDInt(@intCast(index));
        defer ig.popID();
        const chosen = switch (self.shown) {
            .texture => |at| at == index,
            .atlas => false,
        };
        if (ig.selectableEx(entry.name, chosen, .{}, .{ .x = 0, .y = 0 })) self.shown = .{ .texture = index };
        offerTexture(entry);
    }
}

/// The sounds, each a drag source offering its handle, set on a source's Sound, with a button before
/// it that plays it once through the editor's mixer, or stops it while it plays (`SoundPreview`).
/// What a press cannot do is said under its row. Out of memory is the press's failure, returned.
fn listSounds(self: *AssetBrowser, sounds: []const RegistryIndex.Sound, audio: engine.Audio, owned: *engine.AssetSet) std.mem.Allocator.Error!void {
    ig.separatorText("Sounds");
    ig.pushID("sounds");
    defer ig.popID();
    for (sounds, 0..) |entry, index| {
        ig.pushIDInt(@intCast(index));
        defer ig.popID();
        const playing = self.preview.isPlaying(entry.handle);
        if (ig.smallButton(if (playing) icons.stop else icons.play)) {
            const pressed: SoundPreview.PlayError!void = if (playing) self.preview.stop() else self.preview.play(audio, owned, entry.handle);
            if (pressed) |_| {
                self.refused_sound = null;
            } else |failure| {
                if (failure == error.OutOfMemory) return error.OutOfMemory;
                self.refused_sound = .{ .sound = entry.handle, .failure = failure };
            }
        }
        ig.setItemTooltip(if (playing) "Stop it" else "Play it once, through the editor's own output");
        ig.sameLine();
        _ = ig.selectableEx(entry.name, false, .{}, .{ .x = 0, .y = 0 });
        if (ig.beginDragDropSource(.{})) {
            imgui.payload.offer(payload_kinds.sound, entry.handle);
            ig.text("%s", entry.name.ptr);
            ig.endDragDropSource();
        }
        ig.setItemTooltip("Drag onto a source's Sound");
        if (self.refused_sound) |refused| if (refused.sound.eql(entry.handle)) {
            ig.textDisabled("Cannot play it: %s", @errorName(refused.failure).ptr);
        };
    }
}

/// The last item a drag source offering `entry` — what a texture's row and its picture both are.
/// What a kind is called where the form offers it, as its section in the panel names it.
fn kindLabel(kind: asset.Kind) [:0]const u8 {
    return switch (kind) {
        .texture => "Texture",
        .shader => "Shader",
        .atlas => "Atlas",
        .scene => "Scene",
        .tilemap => "Tilemap",
        .prefab => "Prefab",
        .font => "Font",
        .animator => "Animator",
        .mesh => "Mesh",
        .collision_mesh => "Collision mesh",
        .sound => "Sound",
        .rig => "Rig",
        .rig_clip => "Rig clip",
    };
}

fn offerTexture(entry: RegistryIndex.Texture) void {
    if (ig.beginDragDropSource(.{})) {
        imgui.payload.offer(payload_kinds.texture, entry.handle);
        ig.text("%s", entry.name.ptr);
        ig.endDragDropSource();
    } else ig.setItemTooltip("Drag into a 2D scene's Viewport to place it as a sprite, or onto a backdrop's or a sprite's texture");
}

/// The files no entry names, each chosen to be registered; a button to look again.
fn listUnregistered(self: *AssetBrowser) void {
    ig.separatorText("Unregistered");
    if (ig.smallButton(icons.revert ++ "  Look again")) self.rescan();
    const found = self.found orelse return ig.textDisabled("The asset directory cannot be read.");
    if (found.candidates.len == 0) return ig.textDisabled("Every asset file is registered.");
    ig.pushID("unregistered");
    defer ig.popID();
    for (found.candidates, 0..) |candidate, index| {
        ig.pushIDInt(@intCast(index));
        defer ig.popID();
        const chosen = if (self.registering) |at| at == index else false;
        if (ig.selectableEx(candidate.source_path, chosen, .{}, .{ .x = 0, .y = 0 })) {
            self.registering = index;
            self.form.resetFor(candidate.kind, candidate.source_path);
        }
        ig.setItemTooltip("Register it");
    }
}

/// The form for registering `index`: its kind, its name and its metadata, and the button that asks.
fn showRegistrationForm(self: *AssetBrowser, index: usize) ?Request {
    const found = self.found orelse return null;
    if (index >= found.candidates.len) return null;
    const candidate = found.candidates[index];
    ig.text(icons.file ++ "  %s", candidate.source_path.ptr);
    ig.sameLine();
    if (ig.smallButton("Close")) self.registering = null;
    ig.separator();
    const kind = std.meta.activeTag(self.form.value);
    if (ig.beginCombo("Kind", kindLabel(kind), .{})) {
        defer ig.endCombo();
        inline for (@typeInfo(asset.Kind).@"enum".field_names) |name| {
            const other = @field(asset.Kind, name);
            if (ig.selectableEx(kindLabel(other), other == kind, .{}, .{ .x = 0, .y = 0 })) self.form.resetFor(other, candidate.source_path);
        }
    }
    _ = self.form.show();
    switch (kind) {
        .scene, .prefab, .tilemap, .animator => ig.textDisabled("Used at once: the editor reads it from its file."),
        .texture, .atlas, .font, .shader, .mesh, .collision_mesh => ig.textWrapped("Built by the next build: drawn after it, and a restart of the editor."),
        .sound, .rig, .rig_clip => ig.textWrapped("Built by the next build."),
    }
    if (!ig.button(icons.add ++ "  Register")) return null;
    return .{ .register = .{ .source_path = candidate.source_path, .name = self.form.chosenName(), .metadata = self.form.value } };
}

/// One atlas's sprites as a grid of thumbnails, each a drag source.
fn showSprites(self: *AssetBrowser, entry: RegistryIndex.Atlas, owned: *engine.AssetSet, gui: *imgui.Gui) void {
    const atlas = owned.loadAtlas(entry.handle) catch |err| {
        ig.textDisabled("Cannot load %s: %s", entry.name.ptr, @errorName(err).ptr);
        return;
    };

    ig.setNextItemWidth(12 * ig.getFontSize());
    _ = ig.inputTextWithHint("##filter", icons.search ++ "  Filter", &self.filter[0], self.filter.len + 1, .{});
    ig.sameLine();
    ig.setNextItemWidth(8 * ig.getFontSize());
    _ = ig.sliderFloatEx("##size", &self.tile_size, 32, 128, "Size %.0f", .{});
    const filter = std.mem.sliceTo(&self.filter, 0);

    const style = ig.getStyle().?;
    const tile = self.tile_size;
    const label_height = ig.getTextLineHeight();
    const columns: usize = @max(1, @as(usize, @intFromFloat((ig.getContentRegionAvail().x + style.item_spacing.x) / (tile + style.item_spacing.x))));
    const draw_list = ig.getWindowDrawList().?;
    var column: usize = 0;
    for (atlas.layout.frames, 0..) |frame, index| {
        if (filter.len > 0 and std.ascii.findIgnoreCase(frame.filename, filter) == null) continue;
        ig.pushIDInt(@intCast(index));
        defer ig.popID();
        if (column > 0) ig.sameLine();
        column = (column + 1) % columns;

        var name: [32:0]u8 = undefined;
        const text = imgui.c_string.terminate(&name, frame.filename);
        const origin = ig.getCursorScreenPos();
        _ = ig.invisibleButton("##tile", .{ .x = tile, .y = tile + label_height }, .{});
        if (ig.isItemHovered(.{})) draw_list.addRectFilled(origin, .{ .x = origin.x + tile, .y = origin.y + tile + label_height }, ig.getColorU32(.header_hovered));
        gui.drawSprite(draw_list, atlas, @intCast(index), origin, tile, false);
        // The name under its thumbnail, cut at the tile's edge.
        draw_list.pushClipRect(origin, .{ .x = origin.x + tile, .y = origin.y + tile + label_height }, true);
        draw_list.addText(.{ .x = origin.x, .y = origin.y + tile }, ig.getColorU32(.text), text);
        draw_list.popClipRect();

        if (ig.beginDragDropSource(.{})) {
            var ref: engine.renderer2d.sprite.SpriteRef = .{ .atlas = entry.handle, .name = .{} };
            ref.name.set(frame.filename) catch {};
            imgui.payload.offer(payload_kinds.sprite, ref);
            const preview_origin = ig.getCursorScreenPos();
            ig.dummy(.{ .x = 48, .y = 48 });
            gui.drawSprite(ig.getWindowDrawList().?, atlas, @intCast(index), preview_origin, 48, false);
            ig.text("%s", text.ptr);
            ig.endDragDropSource();
        } else if (ig.beginItemTooltip()) {
            const size = atlas.sprite(@intCast(index)).?.size;
            ig.text("%s  %u x %u", text.ptr, size.width, size.height);
            ig.textDisabled("Drag into a 2D scene's Viewport to place it, or onto a sprite field");
            ig.endTooltip();
        }
    }
}

/// One texture, as large as the panel allows, its size beneath, and a drag source.
fn showTexture(self: *AssetBrowser, entry: RegistryIndex.Texture, owned: *engine.AssetSet, gui: *imgui.Gui) void {
    const texture = self.loadTexture(owned, entry.handle) catch |err| {
        ig.textDisabled("Cannot load %s: %s", entry.name.ptr, @errorName(err).ptr);
        return;
    };
    ig.text("%s  %u x %u", entry.name.ptr, texture.size.width, texture.size.height);
    const available = ig.getContentRegionAvail();
    const side = @max(@min(available.x, available.y), 1);
    const origin = ig.getCursorScreenPos();
    _ = ig.invisibleButton("##texture", .{ .x = side, .y = side }, .{});
    gui.drawTexture(ig.getWindowDrawList().?, texture, origin, side);
    offerTexture(entry);
}

/// `handle` loaded through `owned`, or the failure it was refused with since the assets last reloaded.
fn loadTexture(self: *AssetBrowser, owned: *engine.AssetSet, handle: engine.asset.TextureHandle) engine.Assets.Error!engine.Assets.Texture {
    const revision = owned.assets.revision();
    if (self.refused_texture) |refused| {
        if (refused.texture.eql(handle) and refused.revision == revision) return refused.failure;
    }
    return owned.loadTexture(handle) catch |failure| {
        // Out of memory is no answer about the texture: it is tried again.
        if (failure != error.OutOfMemory) self.refused_texture = .{ .texture = handle, .failure = failure, .revision = revision };
        return failure;
    };
}

test "a texture that cannot be loaded is asked for again only once the assets reload" {
    const Undecodable = struct {
        loads: u32 = 0,
        reloads: u64 = 1,
        fn loadTexture(ctx: *anyopaque, _: engine.asset.TextureHandle) anyerror!void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            self.loads += 1;
            return error.TextureImageUnrecognized;
        }
        fn revision(ctx: *anyopaque) u64 {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            return self.reloads;
        }
    };
    const vtab = comptime @import("../assets/assets_overlay.zig").fake(struct {
        pub const loadTexture = Undecodable.loadTexture;
        pub const revision = Undecodable.revision;
    });
    var undecodable: Undecodable = .{};
    var owned = engine.AssetSet.init(std.testing.allocator, .{ .ctx = &undecodable, .vtab = &vtab });
    defer owned.deinit();
    var browser: AssetBrowser = .{};
    const photo: engine.asset.TextureHandle = .fromInt(0x00000000_0000_4000_8000_0000000000b1);

    for (0..3) |_| try std.testing.expectError(error.TextureImageUnrecognized, browser.loadTexture(&owned, photo));
    try std.testing.expectEqual(@as(u32, 1), undecodable.loads);
    // Another texture is another question.
    try std.testing.expectError(error.TextureImageUnrecognized, browser.loadTexture(&owned, .fromInt(0x00000000_0000_4000_8000_0000000000b2)));
    try std.testing.expectEqual(@as(u32, 2), undecodable.loads);
    // A reload may have built it.
    undecodable.reloads += 1;
    try std.testing.expectError(error.TextureImageUnrecognized, browser.loadTexture(&owned, .fromInt(0x00000000_0000_4000_8000_0000000000b2)));
    try std.testing.expectEqual(@as(u32, 3), undecodable.loads);
}

test "a texture refused for want of memory is asked for again at once" {
    // Out of memory says nothing about the texture: kept as its answer, it would stay refused until
    // the assets next reloaded.
    const Starved = struct {
        loads: u32 = 0,
        fn loadTexture(ctx: *anyopaque, _: engine.asset.TextureHandle) anyerror!void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            self.loads += 1;
            return error.OutOfMemory;
        }
        fn revision(_: *anyopaque) u64 {
            return 1;
        }
    };
    const vtab = comptime @import("../assets/assets_overlay.zig").fake(struct {
        pub const loadTexture = Starved.loadTexture;
        pub const revision = Starved.revision;
    });
    var starved: Starved = .{};
    var owned = engine.AssetSet.init(std.testing.allocator, .{ .ctx = &starved, .vtab = &vtab });
    defer owned.deinit();
    var browser: AssetBrowser = .{};
    const photo: engine.asset.TextureHandle = .fromInt(0x00000000_0000_4000_8000_0000000000b1);

    for (0..2) |_| try std.testing.expectError(error.OutOfMemory, browser.loadTexture(&owned, photo));
    try std.testing.expectEqual(@as(u32, 2), starved.loads);
}
