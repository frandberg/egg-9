//! The editor's own inspector widgets: types whose editing needs the game's assets, which the
//! inspector (`imgui_integration.inspector`) cannot see. Handed to it as `Inspector(Widgets)`'s
//! overrides, so a `SpriteRef` gets a picker wherever one is — the engine's `Sprite`, or inside any
//! other component that holds one.
//!
//! **Picked, not typed.** Every field here is a choice among things the game's registry and atlases
//! already list, so the widgets list them: atlases, tilemaps, prefabs and fonts by their registry name
//! (`RegistryIndex`), sprites by name with a thumbnail of each, animations by their atlas's frame tags.
//! A handle the registry does not have is shown as its uuid, so a scene naming a removed asset still
//! says what it names — but the zero handle, which names nothing, as "none". An asset dragged from the
//! Assets panel can be dropped on its field.

const std = @import("std");
const engine = @import("egg-9");
const imgui = @import("imgui_integration");
const RegistryIndex = @import("../assets/RegistryIndex.zig");
const payload_kinds = @import("../ui/payload_kinds.zig");
const TileEdits = @import("../document/TileEdits.zig");
const Brush = @import("../scene_view/Brush.zig");
const theme = @import("../ui/theme.zig");

const ig = imgui.ig;
const inspector = imgui.inspector;
const math = engine.math;

const name_capacity = @FieldType(engine.renderer2d.sprite.SpriteRef, "name").capacity;

pub const Widgets = struct {
    const Self = @This();

    registry_index: *const RegistryIndex,
    owned: *engine.AssetSet,
    gui: *imgui.Gui,
    /// What is typed into the sprite picker's filter, kept while it is open.
    filter: *[32:0]u8,
    /// The tile brush, which a tilemap's panel turns on and chooses the tile of.
    brush: *Brush,
    tile_edits: *const TileEdits,
    /// The atlas of the entity's sprite, which its animation is named in; `null` with no sprite.
    sprite_atlas: ?engine.asset.AtlasHandle = null,

    pub fn handles(comptime T: type) bool {
        return T == engine.renderer2d.sprite.Sprite or T == engine.renderer2d.sprite.SpriteRef or
            T == engine.renderer2d.tilemap.Tilemap or T == engine.physics.tilemap.TilemapCollider or
            T == engine.asset.PrefabHandle or T == engine.asset.FontHandle or T == engine.asset.TextureHandle or
            T == engine.renderer2d.sprite.SpriteAnimation;
    }

    pub fn edit(self: *Self, comptime T: type, label: ?[:0]const u8, value: *T) bool {
        // A handle is one picker: the field's own row, not a group around a row of the same name.
        switch (T) {
            engine.asset.PrefabHandle => return pickAsset(RegistryIndex.Prefab, label orelse "Prefab", self.registry_index.prefabs, payload_kinds.prefab, value),
            engine.asset.FontHandle => return pickAsset(RegistryIndex.Font, label orelse "Font", self.registry_index.fonts, payload_kinds.font, value),
            // Nothing drags a texture: the Assets panel lists none to place.
            engine.asset.TextureHandle => return pickAsset(RegistryIndex.Texture, label orelse "Texture", self.registry_index.textures, null, value),
            else => {},
        }
        if (!inspector.beginGroup(label)) return false;
        defer inspector.endGroup(label);
        return switch (T) {
            engine.renderer2d.sprite.Sprite => self.editSprite(value),
            engine.renderer2d.sprite.SpriteRef => self.editSpriteRef(value),
            engine.renderer2d.tilemap.Tilemap => self.editTilemap(value),
            engine.physics.tilemap.TilemapCollider => self.editTilemapCollider(value),
            engine.renderer2d.sprite.SpriteAnimation => self.editSpriteAnimation(value),
            else => comptime unreachable,
        };
    }

    /// The engine's sprite component flat — the picker's rows, then the tint — rather than the
    /// picker folded under a row called "Ref".
    fn editSprite(self: *Self, value: *engine.renderer2d.sprite.Sprite) bool {
        const changed = self.editSpriteRef(&value.ref);
        return inspector.edit(math.Color, "Tint", &value.tint) or changed;
    }

    fn editSpriteRef(self: *Self, ref: *engine.renderer2d.sprite.SpriteRef) bool {
        var changed = false;
        inspector.row("Atlas");
        var uuid_text: [37]u8 = undefined;
        const atlas_preview = findPreview(RegistryIndex.Atlas, self.registry_index.atlases, ref.atlas, &uuid_text);
        if (ig.beginCombo("##atlas", atlas_preview, .{})) {
            defer ig.endCombo();
            for (self.registry_index.atlases) |entry| {
                const selected = entry.handle.eql(ref.atlas);
                if (ig.selectableEx(entry.name, selected, .{}, .{ .x = 0, .y = 0 }) and !selected) {
                    ref.atlas = entry.handle;
                    changed = true;
                    // A name the new atlas lacks would draw nothing; its first sprite at least draws.
                    if (self.loadListedAtlas(ref.atlas)) |atlas| if (atlas.find(ref.name.text()) == null and atlas.layout.frames.len > 0) {
                        ref.name.set(atlas.layout.frames[0].filename) catch {};
                    };
                }
            }
        }
        changed = dropSprite(ref) or changed;

        inspector.row("Sprite");
        const atlas = self.loadListedAtlas(ref.atlas);
        var name_text: [name_capacity:0]u8 = undefined;
        ig.beginDisabled(atlas == null);
        if (ig.beginCombo("##sprite", imgui.c_string.terminate(&name_text, ref.name.text()), .{ .height_large = true })) {
            defer ig.endCombo();
            if (atlas) |loaded| changed = self.pickSprite(loaded, ref) or changed;
        }
        ig.endDisabled();
        changed = dropSprite(ref) or changed;

        if (atlas) |loaded| if (loaded.find(ref.name.text())) |index| {
            inspector.row("Preview");
            self.drawThumbnail(loaded, index, 4 * ig.getFrameHeight());
            changed = dropSprite(ref) or changed;
        };
        return changed;
    }

    /// An animation, picked from the frame tags of its sprite's atlas, then its speed and whether it
    /// plays; a preview playing it as the edit view does.
    fn editSpriteAnimation(self: *Self, value: *engine.renderer2d.sprite.SpriteAnimation) bool {
        var changed = false;
        inspector.row("Animation");
        const atlas = if (self.sprite_atlas) |handle| self.loadListedAtlas(handle) else null;
        var name_text: [name_capacity:0]u8 = undefined;
        ig.beginDisabled(atlas == null);
        if (ig.beginCombo("##animation", imgui.c_string.terminate(&name_text, value.name.text()), .{})) {
            defer ig.endCombo();
            if (atlas) |loaded| for (loaded.layout.meta.frameTags, 0..) |tag, index| {
                ig.pushIDInt(@intCast(index));
                defer ig.popID();
                var tag_text: [name_capacity:0]u8 = undefined;
                const selected = std.mem.eql(u8, tag.name, value.name.text());
                if (ig.selectableEx(imgui.c_string.terminate(&tag_text, tag.name), selected, .{}, .{ .x = 0, .y = 0 }) and !selected) {
                    value.name.set(tag.name) catch {};
                    changed = true;
                }
            };
        }
        ig.endDisabled();
        if (atlas == null) ig.setItemTooltip("Give the entity a sprite: an animation plays its atlas's frame tags");
        changed = inspector.editOtherFields(engine.renderer2d.sprite.SpriteAnimation, value, &.{"name"}) or changed;
        if (atlas) |loaded| if (engine.renderer2d.sprite.Playback.fromComponent(loaded, value.*)) |start| {
            inspector.row("Preview");
            // Started and advanced by the time the UI has run, as the edit view plays it by its clock.
            var playback = start;
            playback.advance(@floatCast(ig.getTime()));
            self.drawThumbnail(loaded, playback.findFrame(loaded).?.index, 4 * ig.getFrameHeight());
        };
        return changed;
    }

    /// The sprite combo's list: a filter field, then every sprite whose name holds what is typed,
    /// each with its thumbnail.
    fn pickSprite(self: *Self, atlas: engine.Assets.Atlas, ref: *engine.renderer2d.sprite.SpriteRef) bool {
        if (ig.isWindowAppearing()) {
            self.filter[0] = 0;
            ig.setKeyboardFocusHere();
        }
        ig.setNextItemWidth(inspector.fill_width);
        _ = ig.inputTextWithHint("##filter", "Filter", &self.filter[0], self.filter.len + 1, .{});
        const filter = std.mem.sliceTo(self.filter, 0);
        var changed = false;
        const size = ig.getFrameHeight();
        for (atlas.layout.frames, 0..) |frame, index| {
            if (filter.len > 0 and std.ascii.findIgnoreCase(frame.filename, filter) == null) continue;
            ig.pushIDInt(@intCast(index));
            defer ig.popID();
            self.drawThumbnail(atlas, @intCast(index), size);
            ig.sameLine();
            var text: [name_capacity:0]u8 = undefined;
            const selected = std.mem.eql(u8, frame.filename, ref.name.text());
            if (ig.selectableEx(imgui.c_string.terminate(&text, frame.filename), selected, .{}, .{ .x = 0, .y = size }) and !selected) {
                ref.name.set(frame.filename) catch {};
                changed = true;
            }
        }
        return changed;
    }

    /// The drawn map: which one, and the brush that paints it. A cell's size is the map's own
    /// (`cell_size` in its file), not the component's.
    fn editTilemap(self: *Self, value: *engine.renderer2d.tilemap.Tilemap) bool {
        var changed = pickAsset(RegistryIndex.Tilemap, "Map", self.registry_index.tilemaps, payload_kinds.tilemap, &value.map);
        changed = inspector.editOtherFields(engine.renderer2d.tilemap.Tilemap, value, &.{"map"}) or changed;
        self.showBrushRows(value.map);
        return changed;
    }

    /// What a map collides as: which map, and its friction drawn here for its range, which reflection
    /// does not have — never negative. The collision layers, and whatever the component gains, are
    /// reflection's.
    fn editTilemapCollider(self: *Self, value: *engine.physics.tilemap.TilemapCollider) bool {
        var changed = pickAsset(RegistryIndex.Tilemap, "Map", self.registry_index.tilemaps, payload_kinds.tilemap, &value.map);
        inspector.row("Friction");
        changed = ig.dragFloatEx("##friction", &value.friction, 0.01, 0, std.math.floatMax(f32), "%.3f", .{ .clamp_on_input = true }) or changed;
        changed = inspector.editOtherFields(engine.physics.tilemap.TilemapCollider, value, &.{ "map", "friction" }) or changed;
        return changed;
    }

    /// An asset of one kind — a prefab, a font, a map — picked from the registry's entries of it or
    /// dropped from the Assets panel. A handle the registry lacks is shown as its uuid.
    fn pickAsset(
        comptime Entry: type,
        label: [:0]const u8,
        entries: []const Entry,
        comptime payload_kind: ?[:0]const u8,
        handle: anytype,
    ) bool {
        const Handle = @TypeOf(handle.*);
        var changed = false;
        ig.pushID(label);
        defer ig.popID();
        inspector.row(label);
        var uuid_text: [37]u8 = undefined;
        if (ig.beginCombo("##asset", findPreview(Entry, entries, handle.*, &uuid_text), .{})) {
            defer ig.endCombo();
            for (entries) |candidate| {
                const selected = candidate.handle.eql(handle.*);
                if (ig.selectableEx(candidate.name, selected, .{}, .{ .x = 0, .y = 0 }) and !selected) {
                    handle.* = candidate.handle;
                    changed = true;
                }
            }
        }
        if (payload_kind) |kind| if (ig.beginDragDropTarget()) {
            defer ig.endDragDropTarget();
            if (imgui.payload.accept(Handle, kind)) |dropped| {
                handle.* = dropped;
                changed = true;
            }
        };
        return changed;
    }

    /// The brush: on or off (B), and which palette entry it paints, picked from thumbnails. The
    /// cells it paints are the map's, not the component's, so none of this is a change to it.
    fn showBrushRows(self: *Self, handle: engine.asset.TilemapHandle) void {
        inspector.row("Paint");
        const map = self.tile_edits.get(handle) orelse {
            ig.textDisabled("its source could not be read; see the log");
            return;
        };
        _ = ig.checkbox("##paint", &self.brush.painting);
        ig.setItemTooltip("B. Left paints, right or Shift erases; a stroke is one undo step.");
        if (!self.brush.painting) return;

        inspector.row("Tile");
        const palette = map.parsed.palette;
        const atlas_handle = engine.asset.AtlasHandle.parse(map.parsed.atlas) catch null;
        const atlas = if (atlas_handle) |found| self.loadListedAtlas(found) else null;
        const size = 2 * ig.getFrameHeight();
        const spacing = ig.getStyle().?.item_spacing.x;
        const per_row: usize = @max(1, @as(usize, @intFromFloat((ig.getContentRegionAvail().x + spacing) / (size + spacing))));
        const draw_list = ig.getWindowDrawList().?;
        for (palette, 0..) |entry, index| {
            const tile: u16 = @intCast(index + 1);
            ig.pushIDInt(@intCast(index));
            defer ig.popID();
            if (index % per_row != 0) ig.sameLine();
            const origin = ig.getCursorScreenPos();
            if (ig.invisibleButton("##tile", .{ .x = size, .y = size }, .{})) self.brush.tile = tile;
            const max = ig.Vec2{ .x = origin.x + size, .y = origin.y + size };
            draw_list.addRectFilled(origin, max, ig.getColorU32(if (ig.isItemHovered(.{})) .frame_bg_hovered else .frame_bg));
            if (atlas) |loaded| if (loaded.find(entry.sprite)) |index_in_atlas| self.gui.drawSprite(draw_list, loaded, index_in_atlas, origin, size);
            if (self.brush.tile == tile) draw_list.addRectEx(origin, max, theme.selection, 0, .{}, 2);
            var name: [name_capacity:0]u8 = undefined;
            ig.setItemTooltip("%s%s%s", imgui.c_string.terminate(&name, entry.sprite).ptr, if (entry.solid) " — solid".ptr else "".ptr, if (entry.one_way) ", one-way".ptr else "".ptr);
        }
    }

    /// The atlas behind `handle`, loaded if this is the first look — or `null` for one the registry
    /// does not list, which is never loaded: the editor would only be told it does not exist, every
    /// frame.
    fn loadListedAtlas(self: *Self, handle: engine.asset.AtlasHandle) ?engine.Assets.Atlas {
        _ = RegistryIndex.find(RegistryIndex.Atlas, self.registry_index.atlases, handle) orelse return null;
        return self.owned.loadAtlas(handle) catch null;
    }

    /// Sprite `index` of `atlas` as an item of `size` points square at the cursor.
    fn drawThumbnail(self: *Self, atlas: engine.Assets.Atlas, index: u32, size: f32) void {
        const origin = ig.getCursorScreenPos();
        ig.dummy(.{ .x = size, .y = size });
        self.gui.drawSprite(ig.getWindowDrawList().?, atlas, index, origin, size);
    }
};

/// A sprite dragged from the Assets panel and dropped on the last item, written into `ref`.
fn dropSprite(ref: *engine.renderer2d.sprite.SpriteRef) bool {
    if (!ig.beginDragDropTarget()) return false;
    defer ig.endDragDropTarget();
    ref.* = imgui.payload.accept(engine.renderer2d.sprite.SpriteRef, payload_kinds.sprite) orelse return false;
    return true;
}

/// What a picker shows for `handle`: its registry name, "none" for the zero handle, which names nothing,
/// or else its uuid — an asset the registry no longer has — written into `buffer`.
fn findPreview(comptime Entry: type, entries: []const Entry, handle: @FieldType(Entry, "handle"), buffer: *[37]u8) [:0]const u8 {
    if (RegistryIndex.find(Entry, entries, handle)) |entry| return entry.name;
    if (handle.value == 0) return "none";
    return std.fmt.bufPrintSentinel(buffer, "{f}", .{handle}, 0) catch unreachable;
}
