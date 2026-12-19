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
const asset = @import("asset");
const imgui = @import("imgui_integration");
const RegistryIndex = @import("../assets/RegistryIndex.zig");
const payload_kinds = @import("../ui/payload_kinds.zig");
const TileEdits = @import("../document/TileEdits.zig");
const Authoring = @import("../document/Authoring.zig");
const Brush = @import("../scene_view2d/Brush.zig");
const theme = @import("../ui/theme.zig");
const icons = @import("../ui/icons.zig");

const ig = imgui.ig;
const inspector = imgui.inspector;
const math = engine.math;

const name_capacity = @FieldType(engine.renderer2d.sprite.SpriteRef, "name").capacity;

const Animator = engine.animation.Animator;

pub const Widgets = struct {
    const Self = @This();

    registry_index: *const RegistryIndex,
    owned: *engine.AssetSet,
    gui: *imgui.Gui,
    /// What is typed into the sprite picker's filter, kept while it is open.
    filter: *[32:0]u8,
    /// The tile brush, which a tilemap's panel turns on and chooses the tile of.
    brush: *Brush,
    /// The maps being painted, in a 2D scene; `null` in a 3D one, which has no tilemaps.
    tile_edits: ?*const TileEdits = null,
    /// The atlas of the entity's sprite, which its animator's states are named in; `null` with no
    /// sprite.
    sprite_atlas: ?engine.asset.AtlasHandle = null,
    /// The animator being drawn, whose states and parameters its transitions and conditions pick
    /// from; set while its panel is.
    animator: ?*const Animator = null,
    /// What the body being drawn is fitted to and what it could be, for a body component — `null`
    /// elsewhere, where a body is drawn with no fit. A tick changed is written back here, and
    /// `fit_changed` set.
    body_fit: ?BodyFit = null,
    fit_changed: bool = false,

    /// What a body component is fitted to (`Authoring`), and what its entities have to fit it to.
    pub const BodyFit = struct {
        /// The primary entity's fit.
        fit: ?Authoring.Fit,
        /// Whether every selected entity has a shape, as drawn — a 2D scene's.
        has_shape: bool = false,
        /// Whether every selected entity has a sprite, as drawn — a 2D scene's.
        has_sprite: bool = false,
        /// Whether every selected entity has a mesh — a 3D scene's.
        has_mesh: bool = false,
    };

    pub fn handles(comptime T: type) bool {
        return T == engine.renderer2d.sprite.Sprite or T == engine.renderer2d.sprite.SpriteRef or
            T == engine.renderer2d.tilemap.Tilemap or T == engine.physics2d.tilemap.TilemapCollider or
            T == engine.asset.PrefabHandle or T == engine.asset.FontHandle or T == engine.asset.TextureHandle or
            T == engine.asset.AnimatorHandle or T == engine.asset.MeshHandle or T == engine.asset.CollisionMeshHandle or T == engine.asset.SoundHandle or
            T == asset.RigHandle or T == asset.RigClipHandle or T == Animator or T == Animator.State or T == Animator.Transition or
            T == Animator.Condition or T == Animator.Direction or T == engine.physics2d.BodyDesc or T == engine.physics3d.BodyDesc;
    }

    pub fn edit(self: *Self, comptime T: type, label: ?[:0]const u8, value: *T) bool {
        // A handle is one picker: the field's own row, not a group around a row of the same name.
        switch (T) {
            engine.asset.PrefabHandle => return pickAsset(RegistryIndex.Prefab, label orelse "Prefab", self.registry_index.prefabs, payload_kinds.prefab, value),
            engine.asset.FontHandle => return pickAsset(RegistryIndex.Font, label orelse "Font", self.registry_index.fonts, payload_kinds.font, value),
            engine.asset.TextureHandle => return pickAsset(RegistryIndex.Texture, label orelse "Texture", self.registry_index.textures, payload_kinds.texture, value),
            engine.asset.AnimatorHandle => return pickAsset(RegistryIndex.Animator, label orelse "Animator", self.registry_index.animators, payload_kinds.animator, value),
            engine.asset.MeshHandle => return pickAsset(RegistryIndex.Mesh, label orelse "Mesh", self.registry_index.meshes, payload_kinds.mesh, value),
            engine.asset.CollisionMeshHandle => return pickAsset(RegistryIndex.CollisionMesh, label orelse "Collision mesh", self.registry_index.collision_meshes, payload_kinds.collision_mesh, value),
            engine.asset.SoundHandle => return pickAsset(RegistryIndex.Sound, label orelse "Sound", self.registry_index.sounds, payload_kinds.sound, value),
            asset.RigHandle => return pickAsset(RegistryIndex.Rig, label orelse "Rig", self.registry_index.rigs, payload_kinds.rig, value),
            asset.RigClipHandle => return pickAsset(RegistryIndex.RigClip, label orelse "Rig clip", self.registry_index.rig_clips, payload_kinds.rig_clip, value),
            // The integration's panel, which opens its own group, with the fit above it.
            engine.physics2d.BodyDesc => return self.editBody2D(label, value),
            // Reflection's, with the fit above it.
            engine.physics3d.BodyDesc => return self.editBody3D(label, value),
            else => {},
        }
        if (!inspector.beginGroup(label)) return false;
        defer inspector.endGroup(label);
        return switch (T) {
            engine.renderer2d.sprite.Sprite => self.editSprite(value),
            engine.renderer2d.sprite.SpriteRef => self.editSpriteRef(value),
            engine.renderer2d.tilemap.Tilemap => self.editTilemap(value),
            engine.physics2d.tilemap.TilemapCollider => self.editTilemapCollider(value),
            Animator => self.editAnimator(value),
            Animator.State => self.editAnimationState(value),
            Animator.Transition => self.editAnimationTransition(value),
            Animator.Condition => self.editAnimationCondition(value),
            Animator.Direction => self.editAnimationDirection(value),
            else => comptime unreachable,
        };
    }

    /// A body as the integration draws it, under "Fit to": Shape and Sprite, one ticked at most, each
    /// offered only while every selected entity has one. While one is ticked, the collider is the
    /// shape's or the sprite's, and is shown, not edited.
    fn editBody2D(self: *Self, label: ?[:0]const u8, value: *engine.physics2d.BodyDesc) bool {
        const fitting = if (label == null) if (self.body_fit) |*held| held else null else null;
        if (fitting) |held| {
            inspector.row("Fit to");
            inline for (.{
                .{ Authoring.Fit.shape, "Shape", held.has_shape, "Give the entity a shape to fit its body to it", "The collider follows the shape: change the shape to change the body" },
                .{ Authoring.Fit.sprite, "Sprite", held.has_sprite, "Give the entity a sprite to fit its body to it", "The collider follows the sprite's trimmed content, or its whole texture: change the sprite to change the body" },
            }, 0..) |choice, index| {
                if (index > 0) ig.sameLine();
                var ticked = if (held.fit) |fit| fit == choice[0] else false;
                ig.beginDisabled(!choice[2]);
                if (ig.checkbox(choice[1], &ticked)) {
                    held.fit = if (ticked) choice[0] else null;
                    self.fit_changed = true;
                }
                ig.endDisabled();
                ig.setItemTooltip(if (choice[2]) choice[4] else choice[3]);
            }
        }
        const fitted = if (fitting) |held| held.fit != null else false;
        return inspector.editBody(label, value, .{ .collider_read_only = fitted });
    }

    /// A 3D body by reflection under "Fit to": Mesh, offered only while every selected entity has one.
    /// While it is ticked, the collider's shape, offset and turn are the mesh's (`fitting.fitToMesh`),
    /// shown, not edited — its kind among them, a sphere or a capsule kept — and its material is still
    /// edited.
    fn editBody3D(self: *Self, label: ?[:0]const u8, value: *engine.physics3d.BodyDesc) bool {
        if (!inspector.beginGroup(label)) return false;
        defer inspector.endGroup(label);
        const fitting = if (label == null) if (self.body_fit) |*held| held else null else null;
        if (fitting) |held| {
            inspector.row("Fit to");
            var ticked = if (held.fit) |fit| fit == .mesh else false;
            ig.beginDisabled(!held.has_mesh);
            if (ig.checkbox("Mesh", &ticked)) {
                held.fit = if (ticked) .mesh else null;
                self.fit_changed = true;
            }
            ig.endDisabled();
            ig.setItemTooltip(if (held.has_mesh) "The collider is the box round the mesh — or the sphere or capsule in it — and follows it" else "Give the entity a mesh to fit its body to it");
        }
        const fitted = if (fitting) |held| held.fit != null else false;
        // Reflection with the editor's widgets, so a mesh shape's collision mesh is a registry picker.
        const reflection: inspector.Inspector(Widgets) = .{ .overrides = self };
        var changed = false;
        const collider = &value.collider;
        if (inspector.beginGroup("Collider")) {
            defer inspector.endGroup("Collider");
            ig.beginDisabled(fitted);
            changed = reflection.edit(@TypeOf(collider.shape), "Shape", &collider.shape) or changed;
            changed = reflection.edit(math.Vec3f, "Offset", &collider.offset) or changed;
            changed = reflection.edit(math.Quat, "Rotation", &collider.rotation) or changed;
            ig.endDisabled();
            changed = reflection.editOtherFields(engine.physics3d.Collider, collider, &.{ "shape", "offset", "rotation" }) or changed;
        }
        return reflection.editOtherFields(engine.physics3d.BodyDesc, value, &.{"collider"}) or changed;
    }

    /// The engine's sprite component flat — what it is drawn from, that source's rows, then the tint —
    /// rather than the picker folded under a row called "Source". A sprite or a texture dragged from
    /// the Assets panel onto its From row or its preview replaces what it is drawn from.
    fn editSprite(self: *Self, value: *engine.renderer2d.sprite.Sprite) bool {
        var changed = self.pickSource(value);
        switch (value.source) {
            .atlas_sprite => |*ref| changed = self.editSpriteRef(ref) or changed,
            .texture => |*texture| {
                changed = pickAsset(RegistryIndex.Texture, "Texture", self.registry_index.textures, payload_kinds.texture, texture) or changed;
                // As drawn: the edit view loads what it draws, and a texture it could not load says
                // why under the inspector.
                if (self.owned.texture(texture.*)) |loaded| {
                    inspector.row("Preview");
                    const size = 4 * ig.getFrameHeight();
                    const origin = ig.getCursorScreenPos();
                    ig.dummy(.{ .x = size, .y = size });
                    self.gui.drawTexture(ig.getWindowDrawList().?, loaded, origin, size);
                    changed = dropSource(value) or changed;
                }
            },
        }
        return inspector.edit(math.Color, "Tint", &value.tint) or changed;
    }

    /// What a sprite is drawn from: an atlas's sprite or a whole texture. Switching starts from the
    /// registry's first of the kind — an atlas's first sprite — so the sprite draws at once.
    fn pickSource(self: *Self, value: *engine.renderer2d.sprite.Sprite) bool {
        var changed = false;
        inspector.row("From");
        const kind = std.meta.activeTag(value.source);
        if (ig.beginCombo("##from", sourceLabel(kind), .{})) {
            defer ig.endCombo();
            if (ig.selectableEx(sourceLabel(.atlas_sprite), kind == .atlas_sprite, .{}, .{ .x = 0, .y = 0 }) and kind != .atlas_sprite) {
                var ref: engine.renderer2d.sprite.SpriteRef = .{ .atlas = self.registry_index.findFirst(engine.asset.AtlasHandle) orelse .{ .value = 0 }, .name = .{} };
                if (self.loadListedAtlas(ref.atlas)) |atlas| if (atlas.layout.frames.len > 0) ref.name.set(atlas.layout.frames[0].filename) catch {};
                value.source = .{ .atlas_sprite = ref };
                changed = true;
            }
            if (ig.selectableEx(sourceLabel(.texture), kind == .texture, .{}, .{ .x = 0, .y = 0 }) and kind != .texture) {
                value.source = .{ .texture = self.registry_index.findFirst(engine.asset.TextureHandle) orelse .{ .value = 0 } };
                changed = true;
            }
        }
        return dropSource(value) or changed;
    }

    fn sourceLabel(kind: @typeInfo(engine.renderer2d.sprite.Sprite.Source).@"union".tag_type.?) [:0]const u8 {
        return switch (kind) {
            .atlas_sprite => "Atlas sprite",
            .texture => "Texture",
        };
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
            self.drawThumbnail(loaded, index, 4 * ig.getFrameHeight(), false);
            changed = dropSprite(ref) or changed;
        };
        return changed;
    }

    /// An animator: its states, parameters and transitions by reflection — each state's animation
    /// picked from the frame tags of its sprite's atlas, each transition's states and each condition's
    /// parameter from the animator's own — the float parameter its directional states face by, then a
    /// preview of its first state, playing as the edit view plays it.
    fn editAnimator(self: *Self, value: *Animator) bool {
        self.animator = value;
        defer self.animator = null;
        var changed = self.walk().editOtherFields(Animator, value, &.{"facing"});
        var floats: [Animator.max_parameters][]const u8 = undefined;
        var count: usize = 0;
        for (value.parameters.constSlice()) |*parameter| if (parameter.value == .float) {
            floats[count] = parameter.name.text();
            count += 1;
        };
        changed = pickName("Facing", &value.facing, floats[0..count], "None") or changed;
        ig.setItemTooltip("The float parameter, an angle in degrees counterclockwise from the right, that picks each directional state's direction");
        const atlas = if (self.sprite_atlas) |handle| self.loadListedAtlas(handle) else null;
        // Its first state at the time the UI has run, as the edit view plays it by its clock.
        if (atlas) |loaded| if (value.findStartFrame(loaded, @floatCast(ig.getTime()))) |frame| {
            inspector.row("Preview");
            self.drawThumbnail(loaded, frame.index, 4 * ig.getFrameHeight(), frame.mirrored);
        };
        return changed;
    }

    /// A state: with no directions, its animation picked from the frame tags of the sprite's atlas;
    /// with them, a name of its own, each direction picking its animation (`editAnimationDirection`).
    /// Then its speed and directions.
    fn editAnimationState(self: *Self, value: *Animator.State) bool {
        var changed = false;
        if (value.directions.len == 0) {
            changed = self.pickFrameTag("Animation", &value.name);
        } else {
            changed = self.walk().editOtherFields(Animator.State, value, &.{ "speed", "directions" });
        }
        changed = self.walk().editOtherFields(Animator.State, value, &.{"name"}) or changed;
        return changed;
    }

    /// A direction: its animation picked from the frame tags of the sprite's atlas, then its angle and
    /// whether it is mirrored.
    fn editAnimationDirection(self: *Self, value: *Animator.Direction) bool {
        var changed = self.pickFrameTag("Animation", &value.animation);
        changed = self.walk().editOtherFields(Animator.Direction, value, &.{"animation"}) or changed;
        return changed;
    }

    /// A frame tag of the sprite's atlas picked as the field `label`, disabled with no atlas.
    fn pickFrameTag(self: *Self, label: [:0]const u8, value: *Animator.Name) bool {
        const atlas = if (self.sprite_atlas) |handle| self.loadListedAtlas(handle) else null;
        var tags: [64][]const u8 = undefined;
        var count: usize = 0;
        if (atlas) |loaded| for (loaded.layout.meta.frameTags) |tag| {
            if (count == tags.len) break;
            tags[count] = tag.name;
            count += 1;
        };
        ig.beginDisabled(atlas == null);
        const changed = pickName(label, value, tags[0..count], null);
        ig.endDisabled();
        if (atlas == null) ig.setItemTooltip("Give the entity a sprite from an atlas: an animation plays its atlas's frame tags");
        return changed;
    }

    /// A transition: the state it goes from (or any) and to, picked from the animator's states, then
    /// its conditions and whether it waits for the animation to finish.
    fn editAnimationTransition(self: *Self, value: *Animator.Transition) bool {
        var names: [Animator.max_states][]const u8 = undefined;
        const states = self.collectNames(.states, &names);
        var changed = false;
        var from = value.from orelse Animator.Name{};
        if (pickName("From", &from, states, "Any")) {
            value.from = if (from.text().len == 0) null else from;
            changed = true;
        }
        changed = pickName("To", &value.to, states, null) or changed;
        changed = self.walk().editOtherFields(Animator.Transition, value, &.{ "from", "to" }) or changed;
        return changed;
    }

    /// A condition: the parameter it tests, picked from the animator's parameters, then the test.
    fn editAnimationCondition(self: *Self, value: *Animator.Condition) bool {
        var names: [Animator.max_parameters][]const u8 = undefined;
        var changed = pickName("Parameter", &value.parameter, self.collectNames(.parameters, &names), null);
        changed = self.walk().editOtherFields(Animator.Condition, value, &.{"parameter"}) or changed;
        return changed;
    }

    /// The reflected inspector asking these widgets at every level, for a value whose fields hold types
    /// they draw: an animator's states, transitions and conditions.
    fn walk(self: *Self) inspector.Inspector(Widgets) {
        return .{ .overrides = self };
    }

    /// The names of the animator's states or parameters, into `buffer`.
    fn collectNames(self: *const Self, comptime list: enum { states, parameters }, buffer: [][]const u8) []const []const u8 {
        const animator = self.animator orelse return buffer[0..0];
        const items = @field(animator, @tagName(list)).constSlice();
        for (items, buffer[0..items.len]) |*item, *name| name.* = item.name.text();
        return buffer[0..items.len];
    }

    /// The sprite combo's list: a filter field, then every sprite whose name holds what is typed,
    /// each with its thumbnail.
    fn pickSprite(self: *Self, atlas: engine.Assets.Atlas, ref: *engine.renderer2d.sprite.SpriteRef) bool {
        if (ig.isWindowAppearing()) {
            self.filter[0] = 0;
            ig.setKeyboardFocusHere();
        }
        ig.setNextItemWidth(inspector.fill_width);
        _ = ig.inputTextWithHint("##filter", icons.search ++ "  Filter", &self.filter[0], self.filter.len + 1, .{});
        const filter = std.mem.sliceTo(self.filter, 0);
        var changed = false;
        const size = ig.getFrameHeight();
        for (atlas.layout.frames, 0..) |frame, index| {
            if (filter.len > 0 and std.ascii.findIgnoreCase(frame.filename, filter) == null) continue;
            ig.pushIDInt(@intCast(index));
            defer ig.popID();
            self.drawThumbnail(atlas, @intCast(index), size, false);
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
    fn editTilemapCollider(self: *Self, value: *engine.physics2d.tilemap.TilemapCollider) bool {
        var changed = pickAsset(RegistryIndex.Tilemap, "Map", self.registry_index.tilemaps, payload_kinds.tilemap, &value.map);
        inspector.row("Friction");
        changed = ig.dragFloatEx("##friction", &value.friction, 0.01, 0, std.math.floatMax(f32), "%.3f", .{ .clamp_on_input = true }) or changed;
        changed = inspector.editOtherFields(engine.physics2d.tilemap.TilemapCollider, value, &.{ "map", "friction" }) or changed;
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
        const map = (self.tile_edits orelse return).get(handle) orelse {
            ig.textDisabled("Its source could not be read: the Log has why.");
            return;
        };
        _ = ig.checkbox("##paint", &self.brush.painting);
        ig.setItemTooltip("Left paints, right or Shift erases; a stroke is one undo step.");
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
            if (atlas) |loaded| if (loaded.find(entry.sprite)) |index_in_atlas| self.gui.drawSprite(draw_list, loaded, index_in_atlas, origin, size, false);
            if (self.brush.tile == tile) draw_list.addRectEx(origin, max, theme.selection, 0, 2, .{});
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

    /// Sprite `index` of `atlas`, mirrored left to right or not, as an item of `size` points square at
    /// the cursor.
    fn drawThumbnail(self: *Self, atlas: engine.Assets.Atlas, index: u32, size: f32, mirrored: bool) void {
        const origin = ig.getCursorScreenPos();
        ig.dummy(.{ .x = size, .y = size });
        self.gui.drawSprite(ig.getWindowDrawList().?, atlas, index, origin, size, mirrored);
    }
};

/// A sprite or a texture dragged from the Assets panel and dropped on the last item, made what `sprite`
/// is drawn from.
fn dropSource(sprite: *engine.renderer2d.sprite.Sprite) bool {
    if (!ig.beginDragDropTarget()) return false;
    defer ig.endDragDropTarget();
    if (imgui.payload.accept(engine.renderer2d.sprite.SpriteRef, payload_kinds.sprite)) |ref| {
        sprite.source = .{ .atlas_sprite = ref };
        return true;
    }
    if (imgui.payload.accept(engine.asset.TextureHandle, payload_kinds.texture)) |texture| {
        sprite.source = .{ .texture = texture };
        return true;
    }
    return false;
}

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

/// A name picked among `names` as the field `label`, with `none` — written as an empty name — first
/// when there is one. Returns whether it changed.
fn pickName(label: [:0]const u8, value: *Animator.Name, names: []const []const u8, none: ?[:0]const u8) bool {
    ig.pushID(label);
    defer ig.popID();
    inspector.row(label);
    var preview: [name_capacity:0]u8 = undefined;
    const shown: [:0]const u8 = if (value.text().len == 0) (none orelse "") else imgui.c_string.terminate(&preview, value.text());
    if (!ig.beginCombo("##name", shown, .{})) return false;
    defer ig.endCombo();
    var changed = false;
    if (none) |text| if (ig.selectableEx(text, value.text().len == 0, .{}, .{ .x = 0, .y = 0 }) and value.text().len != 0) {
        value.* = .{};
        changed = true;
    };
    for (names, 0..) |name, index| {
        ig.pushIDInt(@intCast(index));
        defer ig.popID();
        var text: [name_capacity:0]u8 = undefined;
        const selected = std.mem.eql(u8, name, value.text());
        if (ig.selectableEx(imgui.c_string.terminate(&text, name), selected, .{}, .{ .x = 0, .y = 0 }) and !selected) {
            value.set(name) catch {};
            changed = true;
        }
    }
    return changed;
}
