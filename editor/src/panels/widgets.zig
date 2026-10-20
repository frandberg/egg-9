//! The editor's own inspector widgets: types whose editing needs the game's assets, which the
//! inspector (`imgui_integration.inspector`) cannot see. Handed to it as `Inspector(Widgets)`'s
//! overrides, so a `SpriteRef` gets a picker wherever one is — the engine's `Sprite`, or inside a
//! game's own component.
//!
//! **Picked, not typed.** A sprite used to be named by typing into a text field, and a half-typed name
//! drew nothing until it was right; an atlas was a uuid. Both are choices among things the game's
//! registry and atlases already list, so the widgets list them: atlases and tilemaps by their registry
//! name (`RegistryIndex`), sprites by name with a thumbnail of each. A handle the registry does not have is
//! shown as its uuid, so a scene naming a removed asset still says what it names. A sprite or a tilemap
//! dragged from the Assets panel can be dropped on its field.

const std = @import("std");
const engine = @import("egg-9");
const imgui = @import("imgui_integration");
const RegistryIndex = @import("../assets/RegistryIndex.zig");
const payload_kinds = @import("../ui/payload_kinds.zig");
const TileEdits = @import("../document/TileEdits.zig");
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
    brush: *TileEdits.Brush,
    tile_edits: *const TileEdits,
    /// The atlas of the entity's sprite, which its animation is named in; `null` with no sprite.
    sprite_atlas: ?engine.asset.AtlasHandle = null,

    pub fn handles(comptime T: type) bool {
        return T == engine.renderer2d.sprite.Sprite or T == engine.renderer2d.sprite.SpriteRef or
            T == engine.renderer2d.tilemap.Tilemap or T == engine.physics.tilemap.TilemapCollider or
            T == engine.asset.PrefabHandle or T == engine.asset.FontHandle or
            T == engine.renderer2d.sprite.SpriteAnimation;
    }

    pub fn edit(self: *Self, comptime T: type, label: ?[:0]const u8, value: *T) bool {
        if (!inspector.beginGroup(label)) return false;
        defer inspector.endGroup(label);
        return switch (T) {
            engine.renderer2d.sprite.Sprite => self.sprite(value),
            engine.renderer2d.sprite.SpriteRef => self.spriteRef(value),
            engine.renderer2d.tilemap.Tilemap => self.tilemap(value),
            engine.physics.tilemap.TilemapCollider => self.tilemapCollider(value),
            engine.asset.PrefabHandle => self.prefabPicker(value),
            engine.asset.FontHandle => self.fontPicker(value),
            engine.renderer2d.sprite.SpriteAnimation => self.spriteAnimation(value),
            else => comptime unreachable,
        };
    }

    /// The engine's sprite component flat — the picker's rows, then the tint — rather than the
    /// picker folded under a row called "Ref".
    fn sprite(self: *Self, value: *engine.renderer2d.sprite.Sprite) bool {
        const changed = self.spriteRef(&value.ref);
        return inspector.edit(math.Color, "Tint", &value.tint) or changed;
    }

    fn spriteRef(self: *Self, ref: *engine.renderer2d.sprite.SpriteRef) bool {
        var changed = false;
        inspector.row("Atlas");
        var uuid_text: [37]u8 = undefined;
        const atlas_entry = RegistryIndex.find(RegistryIndex.Atlas, self.registry_index.atlases, ref.atlas);
        const atlas_preview = if (atlas_entry) |entry| entry.name else uuidText(&uuid_text, ref.atlas);
        if (ig.beginCombo("##atlas", atlas_preview, .{})) {
            defer ig.endCombo();
            for (self.registry_index.atlases) |entry| {
                const selected = entry.handle.eql(ref.atlas);
                if (ig.selectableEx(entry.name, selected, .{}, .{ .x = 0, .y = 0 }) and !selected) {
                    ref.atlas = entry.handle;
                    changed = true;
                    // A name the new atlas lacks would draw nothing; its first sprite at least draws.
                    if (self.view(ref.atlas)) |atlas| if (atlas.find(ref.name.text()) == null and atlas.layout.frames.len > 0) {
                        ref.name.set(atlas.layout.frames[0].filename) catch {};
                    };
                }
            }
        }
        changed = dropSprite(ref) or changed;

        inspector.row("Sprite");
        const atlas = self.view(ref.atlas);
        var name_text: [name_capacity + 1]u8 = undefined;
        ig.beginDisabled(atlas == null);
        if (ig.beginCombo("##sprite", zeroTerminated(&name_text, ref.name.text()), .{ .height_large = true })) {
            defer ig.endCombo();
            if (atlas) |loaded| changed = self.pickSprite(loaded, ref) or changed;
        }
        ig.endDisabled();
        changed = dropSprite(ref) or changed;

        if (atlas) |loaded| if (loaded.find(ref.name.text())) |index| {
            inspector.row("Preview");
            self.thumbnail(loaded, index, 4 * ig.getFrameHeight());
            changed = dropSprite(ref) or changed;
        };
        return changed;
    }

    /// An animation, picked from the frame tags of its sprite's atlas, then its speed and whether it
    /// plays; a preview playing it as the edit view does.
    fn spriteAnimation(self: *Self, value: *engine.renderer2d.sprite.SpriteAnimation) bool {
        var changed = false;
        inspector.row("Animation");
        const atlas = if (self.sprite_atlas) |handle| self.view(handle) else null;
        var name_text: [name_capacity + 1]u8 = undefined;
        ig.beginDisabled(atlas == null);
        if (ig.beginCombo("##animation", zeroTerminated(&name_text, value.name.text()), .{})) {
            defer ig.endCombo();
            if (atlas) |loaded| for (loaded.layout.meta.frameTags, 0..) |tag, index| {
                ig.pushIDInt(@intCast(index));
                defer ig.popID();
                var tag_text: [name_capacity + 1]u8 = undefined;
                const selected = std.mem.eql(u8, tag.name, value.name.text());
                if (ig.selectableEx(zeroTerminated(&tag_text, tag.name), selected, .{}, .{ .x = 0, .y = 0 }) and !selected) {
                    value.name.set(tag.name) catch {};
                    changed = true;
                }
            };
        }
        ig.endDisabled();
        if (atlas == null) ig.setItemTooltip("Give the entity a sprite: an animation plays its atlas's frame tags");
        changed = inspector.editOtherFields(engine.renderer2d.sprite.SpriteAnimation, value, &.{"name"}) or changed;
        if (atlas) |loaded| if (loaded.findAnimation(value.name.text())) |index| {
            inspector.row("Preview");
            const seconds: f32 = @floatCast(ig.getTime());
            const frame = loaded.animation(index).?.frameAt(if (value.playing) seconds * value.speed else 0);
            self.thumbnail(loaded, frame.index, 4 * ig.getFrameHeight());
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
            self.thumbnail(atlas, @intCast(index), size);
            ig.sameLine();
            var text: [name_capacity + 1]u8 = undefined;
            const selected = std.mem.eql(u8, frame.filename, ref.name.text());
            if (ig.selectableEx(zeroTerminated(&text, frame.filename), selected, .{}, .{ .x = 0, .y = size }) and !selected) {
                ref.name.set(frame.filename) catch {};
                changed = true;
            }
        }
        return changed;
    }

    /// The drawn map: which one, and the brush that paints it. A cell's size is the map's own
    /// (`cell_size` in its file), not the component's.
    fn tilemap(self: *Self, value: *engine.renderer2d.tilemap.Tilemap) bool {
        var changed = self.mapPicker(&value.map);
        changed = inspector.editOtherFields(engine.renderer2d.tilemap.Tilemap, value, &.{"map"}) or changed;
        self.brushRows(value.map);
        return changed;
    }

    /// What a map collides as: which map, and its friction drawn here for its range, which reflection
    /// does not have — never negative. The collision layers, and whatever the component gains, are
    /// reflection's.
    fn tilemapCollider(self: *Self, value: *engine.physics.tilemap.TilemapCollider) bool {
        var changed = self.mapPicker(&value.map);
        inspector.row("Friction");
        changed = ig.dragFloatEx("##friction", &value.friction, 0.01, 0, std.math.floatMax(f32), "%.3f", .{ .clamp_on_input = true }) or changed;
        changed = inspector.editOtherFields(engine.physics.tilemap.TilemapCollider, value, &.{ "map", "friction" }) or changed;
        return changed;
    }

    /// The prefab an instance is of, picked from the registry's or dropped from the Assets panel. A
    /// handle the registry lacks is shown as its uuid.
    fn prefabPicker(self: *Self, prefab: *engine.asset.PrefabHandle) bool {
        var changed = false;
        inspector.row("Prefab");
        var uuid_text: [37]u8 = undefined;
        const entry = RegistryIndex.find(RegistryIndex.Prefab, self.registry_index.prefabs, prefab.*);
        if (ig.beginCombo("##prefab", if (entry) |found| found.name else uuidText(&uuid_text, prefab.*), .{})) {
            defer ig.endCombo();
            for (self.registry_index.prefabs) |candidate| {
                const selected = candidate.handle.eql(prefab.*);
                if (ig.selectableEx(candidate.name, selected, .{}, .{ .x = 0, .y = 0 }) and !selected) {
                    prefab.* = candidate.handle;
                    changed = true;
                }
            }
        }
        if (ig.beginDragDropTarget()) {
            defer ig.endDragDropTarget();
            if (imgui.payload.accept(engine.asset.PrefabHandle, payload_kinds.prefab)) |dropped| {
                prefab.* = dropped;
                changed = true;
            }
        }
        return changed;
    }

    /// A font, picked from the registry's or dropped from the Assets panel. A handle the registry lacks
    /// is shown as its uuid.
    fn fontPicker(self: *Self, font: *engine.asset.FontHandle) bool {
        var changed = false;
        inspector.row("Font");
        var uuid_text: [37]u8 = undefined;
        const entry = RegistryIndex.find(RegistryIndex.Font, self.registry_index.fonts, font.*);
        if (ig.beginCombo("##font", if (entry) |found| found.name else uuidText(&uuid_text, font.*), .{})) {
            defer ig.endCombo();
            for (self.registry_index.fonts) |candidate| {
                const selected = candidate.handle.eql(font.*);
                if (ig.selectableEx(candidate.name, selected, .{}, .{ .x = 0, .y = 0 }) and !selected) {
                    font.* = candidate.handle;
                    changed = true;
                }
            }
        }
        if (ig.beginDragDropTarget()) {
            defer ig.endDragDropTarget();
            if (imgui.payload.accept(engine.asset.FontHandle, payload_kinds.font)) |dropped| {
                font.* = dropped;
                changed = true;
            }
        }
        return changed;
    }

    /// A tilemap asset, picked from the registry's or dropped from the Assets panel.
    fn mapPicker(self: *Self, map: *engine.asset.TilemapHandle) bool {
        var changed = false;
        inspector.row("Map");
        var uuid_text: [37]u8 = undefined;
        const map_entry = RegistryIndex.find(RegistryIndex.Tilemap, self.registry_index.tilemaps, map.*);
        if (ig.beginCombo("##map", if (map_entry) |entry| entry.name else uuidText(&uuid_text, map.*), .{})) {
            defer ig.endCombo();
            for (self.registry_index.tilemaps) |entry| {
                const selected = entry.handle.eql(map.*);
                if (ig.selectableEx(entry.name, selected, .{}, .{ .x = 0, .y = 0 }) and !selected) {
                    map.* = entry.handle;
                    changed = true;
                }
            }
        }
        if (ig.beginDragDropTarget()) {
            defer ig.endDragDropTarget();
            if (imgui.payload.accept(engine.asset.TilemapHandle, payload_kinds.tilemap)) |dropped| {
                map.* = dropped;
                changed = true;
            }
        }
        return changed;
    }

    /// The brush: on or off (B), and which palette entry it paints, picked from thumbnails. The
    /// cells it paints are the map's, not the component's, so none of this is a change to it.
    fn brushRows(self: *Self, handle: engine.asset.TilemapHandle) void {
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
        const atlas = if (atlas_handle) |found| self.view(found) else null;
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
            var name: [name_capacity + 1]u8 = undefined;
            ig.setItemTooltip("%s%s%s", zeroTerminated(&name, entry.sprite).ptr, if (entry.solid) " — solid".ptr else "".ptr, if (entry.one_way) ", one-way".ptr else "".ptr);
        }
    }

    /// The atlas behind `handle`, loaded if this is the first look — or `null` for one the registry
    /// does not list, which is never loaded: the editor would only be told it does not exist, every
    /// frame.
    fn view(self: *Self, handle: engine.asset.AtlasHandle) ?engine.Assets.Atlas {
        _ = RegistryIndex.find(RegistryIndex.Atlas, self.registry_index.atlases, handle) orelse return null;
        return self.owned.loadAtlas(handle) catch null;
    }

    /// Sprite `index` of `atlas` as an item of `size` points square at the cursor.
    fn thumbnail(self: *Self, atlas: engine.Assets.Atlas, index: u32, size: f32) void {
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

fn uuidText(buffer: *[37]u8, uuid: anytype) [:0]const u8 {
    return std.fmt.bufPrintSentinel(buffer, "{f}", .{uuid}, 0) catch unreachable;
}

/// `text` with a terminator, for ImGui; cut at the buffer, which every caller sizes to fit.
fn zeroTerminated(buffer: []u8, text: []const u8) [:0]const u8 {
    const len = @min(text.len, buffer.len - 1);
    @memcpy(buffer[0..len], text[0..len]);
    buffer[len] = 0;
    return buffer[0..len :0];
}
