//! The editor's own inspector widgets: types whose editing needs the game's assets, which the
//! inspector (`imgui_integration.inspector`) cannot see. Handed to it as `Inspector(Widgets(config))`'s
//! overrides, so a `SpriteRef` gets a picker wherever one is — the engine's `Sprite`, or inside a
//! game's own component.
//!
//! **Picked, not typed.** A sprite used to be named by typing into a text field, and a half-typed name
//! drew nothing until it was right; an atlas was a uuid. Both are choices among things the game's
//! registry and atlases already list, so the widgets list them: atlases and tilemaps by their registry
//! name (`Catalog`), sprites by name with a thumbnail of each. A handle the registry does not have is
//! shown as its uuid, so a scene naming a removed asset still says what it names. A sprite or a tilemap
//! dragged from the Assets panel can be dropped on its field.

const std = @import("std");
const engine = @import("egg-9");
const imgui = @import("imgui_integration");
const Catalog = @import("Catalog.zig");
const payload = @import("payload.zig");
const TileEdits = @import("TileEdits.zig");
const theme = @import("theme.zig");

const ig = imgui.ig;
const inspector = imgui.inspector;
const math = engine.math;

const name_capacity = @FieldType(engine.SpriteRef, "name").capacity;

pub fn Widgets(comptime config: engine.application.Config) type {
    return struct {
        const Self = @This();

        catalog: *const Catalog,
        atlases: *engine.AtlasSet(config),
        gui: *imgui.Gui,
        /// What is typed into the sprite picker's filter, kept while it is open.
        filter: *[32:0]u8,
        /// The tile brush, which a tilemap's panel turns on and chooses the tile of.
        brush: *TileEdits.Brush,
        tile_edits: *const TileEdits,

        pub fn handles(comptime T: type) bool {
            return T == engine.Sprite or T == engine.SpriteRef or T == engine.Tilemap;
        }

        pub fn edit(self: *Self, comptime T: type, label: ?[:0]const u8, value: *T) bool {
            if (!inspector.beginGroup(label)) return false;
            defer inspector.endGroup(label);
            return switch (T) {
                engine.Sprite => self.sprite(value),
                engine.SpriteRef => self.spriteRef(value),
                engine.Tilemap => self.tilemap(value),
                else => comptime unreachable,
            };
        }

        /// The engine's sprite component flat — the picker's rows, then the tint — rather than the
        /// picker folded under a row called "Ref".
        fn sprite(self: *Self, value: *engine.Sprite) bool {
            const changed = self.spriteRef(&value.ref);
            return inspector.edit(math.Color, "Tint", &value.tint) or changed;
        }

        fn spriteRef(self: *Self, ref: *engine.SpriteRef) bool {
            var changed = false;
            inspector.row("Atlas");
            var uuid_text: [37]u8 = undefined;
            const atlas_entry = Catalog.find(Catalog.Atlas, self.catalog.atlases, ref.atlas);
            const atlas_preview = if (atlas_entry) |entry| entry.name else uuidText(&uuid_text, ref.atlas);
            if (ig.beginCombo("##atlas", atlas_preview, .{})) {
                defer ig.endCombo();
                for (self.catalog.atlases) |entry| {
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

        /// The sprite combo's list: a filter field, then every sprite whose name holds what is typed,
        /// each with its thumbnail.
        fn pickSprite(self: *Self, atlas: engine.Atlas, ref: *engine.SpriteRef) bool {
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

        fn tilemap(self: *Self, value: *engine.Tilemap) bool {
            var changed = false;
            inspector.row("Map");
            var uuid_text: [37]u8 = undefined;
            const map_entry = Catalog.find(Catalog.Tilemap, self.catalog.tilemaps, value.map);
            if (ig.beginCombo("##map", if (map_entry) |entry| entry.name else uuidText(&uuid_text, value.map), .{})) {
                defer ig.endCombo();
                for (self.catalog.tilemaps) |entry| {
                    const selected = entry.handle.eql(value.map);
                    if (ig.selectableEx(entry.name, selected, .{}, .{ .x = 0, .y = 0 }) and !selected) {
                        value.map = entry.handle;
                        changed = true;
                    }
                }
            }
            if (ig.beginDragDropTarget()) {
                defer ig.endDragDropTarget();
                if (payload.accept(engine.asset.TilemapHandle, payload.tilemap)) |map| {
                    value.map = map;
                    changed = true;
                }
            }
            inspector.row("Cell size");
            // Never zero: every cell would land on one point and the bodies with it.
            changed = ig.dragFloatEx("##cell_size", &value.cell_size, 0.01, 0.01, std.math.floatMax(f32), "%.3f", .{ .clamp_on_input = true }) or changed;
            inspector.row("Friction");
            changed = ig.dragFloatEx("##friction", &value.friction, 0.01, 0, std.math.floatMax(f32), "%.3f", .{ .clamp_on_input = true }) or changed;
            inspector.row("Layer");
            changed = inspector.editBits("##layer", &value.layer) or changed;
            inspector.row("Mask");
            changed = inspector.editBits("##mask", &value.mask) or changed;
            self.brushRows(value.map);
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
                if (atlas) |loaded| if (loaded.find(entry.sprite)) |index_in_atlas| drawThumbnail(self.gui, draw_list, loaded, index_in_atlas, origin, size);
                if (self.brush.tile == tile) draw_list.addRectEx(origin, max, theme.selection, 0, .{}, 2);
                var name: [name_capacity + 1]u8 = undefined;
                ig.setItemTooltip("%s%s%s", zeroTerminated(&name, entry.sprite).ptr, if (entry.solid) " — solid".ptr else "".ptr, if (entry.one_way) ", one-way".ptr else "".ptr);
            }
        }

        /// The atlas behind `handle`, loaded if this is the first look — or `null` for one the registry
        /// does not list, which is never loaded: the editor would only be told it does not exist, every
        /// frame.
        fn view(self: *Self, handle: engine.asset.AtlasHandle) ?engine.Atlas {
            _ = Catalog.find(Catalog.Atlas, self.catalog.atlases, handle) orelse return null;
            self.atlases.load(handle) catch return null;
            return self.atlases.assets.atlas(handle);
        }

        /// Sprite `index` of `atlas` as an item of `size` points square at the cursor.
        fn thumbnail(self: *Self, atlas: engine.Atlas, index: u32, size: f32) void {
            const origin = ig.getCursorScreenPos();
            ig.dummy(.{ .x = size, .y = size });
            drawThumbnail(self.gui, ig.getWindowDrawList().?, atlas, index, origin, size);
        }
    };
}

/// A sprite dragged from the Assets panel and dropped on the last item, written into `ref`.
fn dropSprite(ref: *engine.SpriteRef) bool {
    if (!ig.beginDragDropTarget()) return false;
    defer ig.endDragDropTarget();
    ref.* = payload.accept(engine.SpriteRef, payload.sprite) orelse return false;
    return true;
}

/// Sprite `index` of `atlas`, upright, fitted into the `size` square at `origin` on `draw_list`. Draws
/// only: the caller lays out the item it belongs to.
pub fn drawThumbnail(gui: *imgui.Gui, draw_list: *ig.DrawList, atlas: engine.Atlas, index: u32, origin: ig.Vec2, size: f32) void {
    const shown = atlas.sprite(index) orelse return;
    const texture = gui.textureRef(atlas.page) catch return;
    const rect = contentRect(shown, size);
    const left = origin.x + rect.origin.x;
    const top = origin.y + rect.origin.y;
    const right = left + rect.size.width;
    const bottom = top + rect.size.height;
    const uv = uvCorners(shown);
    draw_list.addImageQuadEx(
        texture,
        .{ .x = left, .y = top },
        .{ .x = right, .y = top },
        .{ .x = right, .y = bottom },
        .{ .x = left, .y = bottom },
        vec(uv[0]),
        vec(uv[1]),
        vec(uv[2]),
        vec(uv[3]),
        0xFFFFFFFF,
    );
}

/// Where a sprite's page pixels go at its top-left, top-right, bottom-right and bottom-left corners
/// when drawn upright — what `ig.image`'s two corners cannot say for a rotated sprite.
///
/// The page holds a rotated sprite turned 90° clockwise (`asset.atlas.Frame.rotated`), so its upright
/// top-left is the page rect's top-right, and each corner after it one step on: the same shift the
/// sprite pass makes (`batch.vert`'s `(corner + 3) % 4`, whose corners go the other way round).
pub fn uvCorners(sprite: engine.Atlas.Sprite) [4]math.Vec2f {
    const left = sprite.uv.origin.x;
    const top = sprite.uv.origin.y;
    const right = left + sprite.uv.size.width;
    const bottom = top + sprite.uv.size.height;
    const page = [4]math.Vec2f{
        .{ .x = left, .y = top },
        .{ .x = right, .y = top },
        .{ .x = right, .y = bottom },
        .{ .x = left, .y = bottom },
    };
    if (!sprite.rotated) return page;
    return .{ page[1], page[2], page[3], page[0] };
}

/// Where a sprite's surviving pixels sit in a `size` square that holds its untrimmed bounds, centred
/// and scaled to fit — so a trimmed sprite is drawn where its content is, not stretched to fill.
pub fn contentRect(sprite: engine.Atlas.Sprite, size: f32) math.Rectf {
    const width: f32 = @floatFromInt(@max(1, sprite.size.width));
    const height: f32 = @floatFromInt(@max(1, sprite.size.height));
    const scale = size / @max(width, height);
    const box_x = (size - width * scale) / 2;
    const box_y = (size - height * scale) / 2;
    return .{
        .origin = .{ .x = box_x + sprite.local.origin.x * width * scale, .y = box_y + sprite.local.origin.y * height * scale },
        .size = .{ .width = sprite.local.size.width * width * scale, .height = sprite.local.size.height * height * scale },
    };
}

fn vec(v: math.Vec2f) ig.Vec2 {
    return .{ .x = v.x, .y = v.y };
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

fn testSprite(rotated: bool) engine.Atlas.Sprite {
    return .{
        .uv = .{ .origin = .{ .x = 0.25, .y = 0.5 }, .size = .{ .width = 0.25, .height = 0.125 } },
        .local = .{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 1, .height = 1 } },
        .size = .{ .width = 16, .height = 32 },
        .rotated = rotated,
    };
}

test "an upright sprite's corners are its page rect's" {
    const corners = uvCorners(testSprite(false));
    try std.testing.expectEqual(math.Vec2f{ .x = 0.25, .y = 0.5 }, corners[0]);
    try std.testing.expectEqual(math.Vec2f{ .x = 0.5, .y = 0.625 }, corners[2]);
}

test "a sprite stored turned clockwise has its top-left at the page rect's top-right" {
    const corners = uvCorners(testSprite(true));
    // Turning the stored pixels back anticlockwise: what is now at the page's top-right was the
    // sprite's top-left, its bottom-right the sprite's top-right, and so on round.
    try std.testing.expectEqual(math.Vec2f{ .x = 0.5, .y = 0.5 }, corners[0]);
    try std.testing.expectEqual(math.Vec2f{ .x = 0.5, .y = 0.625 }, corners[1]);
    try std.testing.expectEqual(math.Vec2f{ .x = 0.25, .y = 0.625 }, corners[2]);
    try std.testing.expectEqual(math.Vec2f{ .x = 0.25, .y = 0.5 }, corners[3]);
}

test "a trimmed sprite's content sits where it was in its fitted bounds" {
    // 16 by 32 untrimmed in a 64 square: drawn 32 wide and centred, so its bounds start 16 in. The
    // content is its right half, from a quarter of the way down, half its height.
    var sprite = testSprite(false);
    sprite.local = .{ .origin = .{ .x = 0.5, .y = 0.25 }, .size = .{ .width = 0.5, .height = 0.5 } };
    const rect = contentRect(sprite, 64);
    try std.testing.expectEqual(math.Rectf{ .origin = .{ .x = 32, .y = 16 }, .size = .{ .width = 16, .height = 32 } }, rect);
}
