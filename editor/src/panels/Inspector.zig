//! The Inspector panel: the selection's components, through `imgui_integration.inspector` with the
//! editor's widgets, an edit carried to every selected entity — or, with nothing selected in a scene,
//! the scene's settings.

const std = @import("std");
const engine = @import("egg-9");
const utils = @import("utils");
const imgui = @import("imgui_integration");
const instances = @import("../document/instances.zig");
const document_file = @import("../document/document.zig");
const SceneView2D = @import("../scene_view2d/SceneView2D.zig");
const SceneView3D = @import("../scene_view3d/SceneView3D.zig");
const SceneDrawing2D = @import("../scene_view2d/SceneDrawing2D.zig");
const RegistryIndex = @import("../assets/RegistryIndex.zig");
const Widgets = @import("widgets.zig").Widgets;
const panels = @import("../ui/panels.zig");
const icons = @import("../ui/icons.zig");
const theme = @import("../ui/theme.zig");
const Status = @import("../ui/Status.zig");

const ig = imgui.ig;

const Scene2D = engine.scene2d.Scene2D;
const Format = @import("asset").scene.Format;

const Inspector = @This();

/// The sprite picker's filter text, kept while the picker is open.
sprite_filter: [32:0]u8 = @splat(0),
/// "Add component"'s filter.
add_filter: [32:0]u8 = @splat(0),
/// Components copied from a header's menu, one of each type at most, to paste onto another entity's —
/// of a 2D scene, and of a 3D one.
copied_2d: Scene2D.Entity = .{},
copied_3d: engine.scene3d.Scene3D.Entity = .{},
/// The collection being renamed in the Scene panel, and the name being typed for it.
renaming_collection: ?usize = null,
collection_text: [64:0]u8 = @splat(0),
/// The rename field takes the keyboard the frame after it opens.
collection_focus: bool = false,

/// What the inspector asks of the application: a prefab to edit, over the scene.
pub const Request = union(enum) {
    edit_prefab: engine.asset.PrefabHandle,
};

/// The selection's components — or, with nothing selected in a scene, its settings — in a document of
/// `format`, a 2D or a 3D scene. `view` is asked why an entity draws nothing, `owned` holds what the
/// pickers load.
pub fn show(self: *Inspector, gui: *imgui.Gui, comptime format: Format, document: *document_file.Document(format), view2d: *SceneView2D, view3d: *const SceneView3D, registry_index: *const RegistryIndex, owned: *engine.AssetSet, open: *bool) ?Request {
    return For(format).show(self, gui, document, view2d, view3d, registry_index, owned, open);
}

/// The panel's work on a document of `format`, written once for every kind: what is a 2D scene's alone
/// — prefab instances and overrides, animators, fitted bodies, why a sprite draws nothing — only for a
/// 2D one.
fn For(comptime format: Format) type {
    return struct {
        const Document = document_file.Document(format);
        /// The components a scene of this kind holds, as a struct of them.
        const Components = switch (format) {
            .scene2d => engine.scene2d.Components,
            .scene3d => engine.scene3d.Components3D,
        };

        /// Where a header's menu copies this kind's components to.
        fn copiedOf(self: *Inspector) *Document.Scene.Entity {
            return if (format == .scene2d) &self.copied_2d else &self.copied_3d;
        }

        /// The selection's components, an edit to the primary carried to the rest. `view` is asked why an
        /// entity draws nothing, `owned` holds what the pickers load.
        fn show(self: *Inspector, gui: *imgui.Gui, document: *Document, view2d: *SceneView2D, view3d: *const SceneView3D, registry_index: *const RegistryIndex, owned: *engine.AssetSet, open: *bool) ?Request {
            defer ig.end();
            if (!ig.begin(panels.title(.inspector), open, .{})) return null;
            var request: ?Request = null;
            const primary = document.selection.primary orelse {
                if (!document.isPrefab()) {
                    var widgets: Widgets = .{
                        .registry_index = registry_index,
                        .owned = owned,
                        .gui = gui,
                        .filter = &self.sprite_filter,
                        .brush = &view2d.brush,
                        .tile_edits = if (format == .scene2d) &document.tile_edits else null,
                    };
                    showSettings(self, document, &widgets, &view2d.drawing);
                    return null;
                }
                ig.textDisabled(icons.inspector ++ "  Nothing selected.");
                ig.textWrapped("Click something in the Viewport, or pick it in the Hierarchy. Its components are edited here.");
                return null;
            };
            if (!document.scene.contains(primary) and !document.drawn().contains(primary)) return null;
            const made = if (format == .scene2d) instances.isInstanceEntity(&document.scene, &document.resolution, primary) else false;
            // Which entity, with its uuid on hover.
            var text: [96]u8 = undefined;
            const is_root = if (document.findPrefabRoot()) |root| root.eql(primary) else false;
            const named: [:0]const u8 = if (made)
                std.fmt.bufPrintSentinel(&text, icons.prefab ++ "  {s}", .{document.findLabel(primary) orelse "(an entity of its prefab)"}, 0) catch "?"
            else if (is_root)
                std.fmt.bufPrintSentinel(&text, icons.prefab ++ "  Prefab {s}", .{document.findName()}, 0) catch "?"
            else
                std.fmt.bufPrintSentinel(&text, icons.entity ++ "  {s}", .{document.findLabel(primary) orelse "(untagged)"}, 0) catch "?";
            ig.text("%s", named.ptr);
            var uuid_text: [40]u8 = undefined;
            ig.setItemTooltip("%s", (std.fmt.bufPrintSentinel(&uuid_text, "{f}", .{primary}, 0) catch unreachable).ptr);
            if (document.selection.count() > 1) {
                ig.sameLine();
                ig.textDisabled("and %d more", @as(c_int, @intCast(document.selection.count() - 1)));
            }
            // A prefab's root has no parent — where an instance is placed is the instance's — and where an
            // instance's entity hangs is its prefab's.
            if (made) {
                ig.pushStyleColorImVec4(.text, ig.getStyle().?.colors[@backingInt(ig.Col.text_disabled)]);
                ig.textWrapped("Made by its instance from the prefab: values can be overridden here, its place in the tree is the prefab's.");
                ig.popStyleColor();
            } else if (!document.isPrefab() or document.scene.has(primary, .parent)) pickParent(document, primary) catch |err| document.status.set("cannot reparent: {t}", .{err});
            showMembership(document, primary);

            var widgets: Widgets = .{
                .registry_index = registry_index,
                .owned = owned,
                .gui = gui,
                .filter = &self.sprite_filter,
                .brush = &view2d.brush,
                .tile_edits = if (format == .scene2d) &document.tile_edits else null,
                // An animation is named in its sprite's atlas: as drawn, so an instance's is its prefab's.
                .sprite_atlas = if (format == .scene2d) if (document.resolved.get(primary, .sprite)) |drawn| switch (drawn.source) {
                    .atlas_sprite => |ref| ref.atlas,
                    .texture => null,
                } else null else null,
                // A body fits what every selected entity draws: a shape or a sprite, as drawn, or a mesh.
                .body_fit = if (format == .scene2d) .{
                    .fit = document.authoring.findFit(primary),
                    .has_shape = isAllDrawn(document, .shape),
                    .has_sprite = isAllDrawn(document, .sprite),
                } else .{
                    .fit = document.authoring.findFit(primary),
                    .has_mesh = isAllDrawn(document, .mesh),
                },
            };
            const inspector: imgui.inspector.Inspector(Widgets) = .{ .overrides = &widgets };

            // One header per component every selected entity has, showing the primary's. An edit is made to
            // the primary and carried to the others leaf by leaf (`copyChanged`), so dragging X moves each
            // along X and leaves its own Y. Closing a header removes the component from all of them.
            const info = @typeInfo(Components).@"struct";
            inline for (info.field_names, info.field_types) |name, T| {
                const component = @field(Document.Scene.Component, name);
                // The parent is the picker above: setting it keeps the entity where it is, which editing the
                // uuid would not.
                // Nor what makes an override entry one: which entity it overrides is not a value to edit.
                if (comptime !isNamed(name, &.{ "parent", "override_entry" })) if (findSelectionCoverage(document, component) == .all) {
                    // Each entity's own components: the entity's, or an instance's entity's override entry's.
                    const value = findOwnValue(document, primary, component).?;
                    ig.pushID(name);
                    defer ig.popID();
                    var keep = true;
                    // Every entity of a scene has a tag and a transform, so neither header has a close button.
                    const header = comptime componentIcon(name) ++ "  " ++ imgui.inspector.title(name);
                    const expanded = if (component == .tag or (component == .transform and !made))
                        ig.collapsingHeader(header, .{ .default_open = true })
                    else
                        ig.collapsingHeaderBoolPtr(header, &keep, .{ .default_open = true });
                    showHeaderMenu(self, T, component, document, &keep);
                    if (expanded) {
                        if (component == .transform and document.scene.has(primary, .parent)) ig.textDisabled("Relative to its parent");
                        const before = value.*;
                        // A tag is one entity's — what the game's code finds it by — so it is the primary's
                        // alone, never carried to the rest of the selection.
                        if (inspector.editFields(T, value) and component != .tag) {
                            for (document.selection.uuids()) |uuid| {
                                if (uuid.eql(primary)) continue;
                                copyChanged(T, &before, value, findOwnValue(document, uuid, component).?);
                            }
                        }
                        if (component == .tag) warnOfTag(document, primary, value.text());
                        // An instance's own component that its prefab also has is an override: dropping it
                        // shows the prefab's again, and applying it makes it the prefab's, for every instance.
                        // Last, since either removes what `value` points at.
                        if (format == .scene2d) if (isAllOverride(document, component)) {
                            const reverting = ig.smallButton("Revert to prefab");
                            // One entity's value: which of several would become the prefab's is not a question
                            // to guess at. One button per prefab its value could go to, outermost first.
                            var applying: ?Document.ApplyTarget = null;
                            if (document.selection.count() == 1) {
                                const targets = document.findApplyTargets(primary);
                                for (targets.constSlice(), 0..) |target, index| {
                                    ig.sameLine();
                                    ig.pushIDInt(@intCast(index));
                                    defer ig.popID();
                                    var label: [80]u8 = undefined;
                                    const prefab_name = if (RegistryIndex.find(RegistryIndex.Prefab, registry_index.prefabs, target.prefab)) |entry| entry.name else "its prefab";
                                    const button: [:0]const u8 = std.fmt.bufPrintSentinel(&label, "Apply to {s}", .{prefab_name}, 0) catch "Apply";
                                    if (ig.smallButton(button.ptr)) applying = target;
                                    ig.setItemTooltip("Write this component into that prefab's file: everything made from it that does not override it follows");
                                }
                            }
                            if (reverting) {
                                instances.revert(&document.scene, &document.resolution, document.selection.uuids(), component);
                            } else if (applying) |target| {
                                document.applyToPrefab(primary, component, target) catch |err| document.status.set("cannot apply {s}: {t}", .{ name, err });
                            }
                        };
                    }
                    if (!keep) for (document.selection.uuids()) |uuid| {
                        if (format == .scene2d) instances.removeOwn(&document.scene, &document.resolution, uuid, component) else _ = document.scene.remove(uuid, component);
                    };
                    // A fit ticked or unticked is every selected entity's; the frame's refit then fits each to
                    // what it draws.
                    if (comptime isNamed(name, &.{"body"})) if (widgets.fit_changed) {
                        widgets.fit_changed = false;
                        for (document.selection.uuids()) |uuid| document.authoring.setFit(uuid, widgets.body_fit.?.fit) catch |err| {
                            document.status.set("cannot fit the body: {t}", .{err});
                        };
                    };
                };
            }

            // What its prefabs give: shown as the game will see it, read-only, each with "Override" to make it
            // its own. Only while every selected entity has prefabs giving it values, which is what each would
            // be overridden from — each its own; the primary's are shown.
            if (format == .scene2d) if (findDefiningPrefab(document)) |prefab_handle| if (document.resolution.origins.get(primary)) |origin| {
                const prefab = origin.inherited;
                var title: [64:0]u8 = undefined;
                const prefab_name = if (RegistryIndex.find(RegistryIndex.Prefab, registry_index.prefabs, prefab_handle)) |entry| entry.name else "its prefab";
                const heading: [:0]const u8 = std.fmt.bufPrintSentinel(&title, "From {s}", .{prefab_name}, 0) catch "From its prefab";
                ig.separatorText(heading.ptr);
                if (ig.smallButton(icons.prefab ++ "  Edit prefab")) request = .{ .edit_prefab = prefab_handle };
                ig.setItemTooltip("Open the prefab that defines it, over the scene: everything made from it follows when it is saved");
                inline for (info.field_names, info.field_types) |name, T| {
                    const component = @field(Document.Scene.Component, name);
                    if (comptime engine.scene2d.isOverridable(component)) {
                        if (isAllFromPrefab(document, component)) {
                            ig.pushID("from_prefab_" ++ name);
                            defer ig.popID();
                            if (ig.collapsingHeader(comptime imgui.inspector.title(name), .{})) {
                                var shown = @field(prefab, name).?;
                                ig.beginDisabled(true);
                                _ = inspector.editFields(T, &shown);
                                ig.endDisabled();
                            }
                            if (ig.smallButton("Override")) {
                                instances.override(&document.scene, &document.resolution, document.prng.random(), document.selection.uuids(), component) catch |err| {
                                    document.status.set("cannot override {s}: {t}", .{ name, err });
                                };
                            }
                        }
                    }
                }
            };

            // The animator the primary's sprite is drawn by, as drawn: an instance's is its prefab's.
            if (format == .scene2d) if (document.resolved.get(primary, .animation)) |animation| showAnimator(document, inspector, registry_index, animation.animator);

            ig.separator();
            // What some selected entity lacks; adding it gives each that lacks it the default. A filter at
            // the top, as the list grows with a game's needs.
            if (ig.beginCombo("##add", icons.add ++ "  Add component", .{})) {
                defer ig.endCombo();
                if (ig.isWindowAppearing()) {
                    @memset(&self.add_filter, 0);
                    ig.setKeyboardFocusHere();
                }
                _ = ig.inputTextWithHint("##add_filter", icons.search ++ "  Filter", &self.add_filter[0], self.add_filter.len + 1, .{});
                const filter = std.mem.sliceTo(&self.add_filter, 0);
                inline for (info.field_names, info.field_types) |name, T| {
                    const component = @field(Document.Scene.Component, name);
                    // Not what the prefab gives — that is "Override" — nor `prefab`: an instance is made by
                    // placing a prefab; nor `parent`, which is the picker's; nor a tag or a transform, which
                    // every entity has.
                    if (comptime !isNamed(name, &.{ "prefab", "parent", "tag", "transform", "override_entry" })) if (findSelectionCoverage(document, component) != .all and !isAllFromPrefab(document, component) and
                        (filter.len == 0 or std.ascii.findIgnoreCase(comptime imgui.inspector.title(name), filter) != null) and
                        ig.selectable(comptime componentIcon(name) ++ "  " ++ imgui.inspector.title(name)))
                    {
                        for (document.selection.uuids()) |uuid| {
                            // An instance's entity takes it in its override entry, made if need be.
                            const own = if (format == .scene2d) instances.ensureOwn(&document.scene, &document.resolution, document.prng.random(), uuid) catch |err| {
                                document.status.set("cannot add {s}: {t}", .{ name, err });
                                break;
                            } else uuid;
                            if (document.scene.has(own, component)) continue;
                            var added = engine.scene.storage.makeDefault(T);
                            fillUnsetAssets(T, &added, registry_index);
                            document.scene.add(own, component, added) catch |err| {
                                document.status.set("cannot add {s}: {t}", .{ name, err });
                                break;
                            };
                        }
                    };
                }
            }
            if (document.selection.count() > 1) {
                // Components only some of the selection has are not shown, so say so rather than let them seem
                // missing.
                var partial: usize = 0;
                inline for (info.field_names) |name| {
                    if (findSelectionCoverage(document, @field(Document.Scene.Component, name)) == .some) partial += 1;
                }
                if (partial > 0) ig.textDisabled("%d %s on only some of the selection %s not shown.", @as(c_int, @intCast(partial)), Status.pluralize(partial, "component", "components").ptr, Status.pluralize(partial, "is", "are").ptr);
            }

            if (format == .scene3d) {
                // A mesh its view could not draw would otherwise show only as nothing where it stands.
                if (view3d.drawing.findFailure(primary)) |err| ig.textColored(theme.error_text, "Cannot draw: %s", @errorName(err).ptr);
                return request;
            }
            // A name the atlas lacks — the atlas re-exported, or typed into the file — would otherwise show
            // only as the sprite vanishing from the viewport. As drawn: an instance's sprite may be its
            // prefab's.
            if (document.resolved.has(primary, .transform) and document.resolved.has(primary, .sprite)) {
                if (view2d.drawing.resolveSprite(view2d.drawnOf(document), owned, primary)) |_| {} else |err| {
                    ig.textColored(theme.error_text, "Cannot draw: %s", @errorName(err).ptr);
                }
                // An animator plays an atlas's frame tags; a whole texture stands still, in the game as here.
                if (document.resolved.get(primary, .sprite).?.source == .texture and document.resolved.has(primary, .animation)) {
                    ig.textColored(theme.error_text, "Not animated: an animator plays an atlas's frames, and this sprite is a whole texture.");
                }
            }
            if (document.resolved.has(primary, .tilemap) and document.resolved.has(primary, .transform)) {
                if (view2d.drawing.findFailure(primary, .tilemap)) |err| {
                    ig.textColored(theme.error_text, "Cannot draw the tilemap: %s", @errorName(err).ptr);
                }
            }
            if (document.resolved.has(primary, .text) and document.resolved.has(primary, .transform)) {
                if (view2d.drawing.findFailure(primary, .text)) |err| {
                    ig.textColored(theme.error_text, "Cannot draw the text: %s", @errorName(err).ptr);
                }
            }
            // An unlit scene draws no light at all, which would otherwise look like a light that does not
            // work. A prefab has no settings: its lights show in the scenes it is placed in.
            if (!document.isPrefab() and document.resolved.has(primary, .light) and document.scene.settings.environment.ambient == null) {
                ig.textColored(theme.error_text, "This scene is unlit: lights show once its Environment has an ambient.");
                if (ig.button(icons.lighting ++ "  Light the scene")) lightScene(&document.scene.settings);
                ig.setItemTooltip("Set the ambient to white: the scene looks as it does now, its lights added on top. Darker, under the Scene's Environment, dims it so they stand out.");
            }
            return request;
        }

        /// The animator `handle` under a header of its own: an asset, so every entity drawn by it follows an
        /// edit, edited in place in the scene's animator edits (`AnimatorEdits`) and written by Save. A scene's
        /// alone: a prefab's document is drawn through the scene's edits, and says so.
        fn showAnimator(document: *Document, inspector: imgui.inspector.Inspector(Widgets), registry_index: *const RegistryIndex, handle: engine.asset.AnimatorHandle) void {
            var title: [80:0]u8 = undefined;
            const name = if (RegistryIndex.find(RegistryIndex.Animator, registry_index.animators, handle)) |entry| entry.name else "(unregistered)";
            const heading = std.fmt.bufPrintSentinel(&title, icons.animation ++ "  Animator {s}", .{name}, 0) catch icons.animation ++ "  Animator";
            ig.pushID("animator_asset");
            defer ig.popID();
            if (!ig.collapsingHeader(heading.ptr, .{ .default_open = true })) return;
            ig.setItemTooltip("The animator asset: every entity it animates follows an edit, and Save writes its file");
            if (document.isPrefab()) return ig.textDisabled("Edited from a scene it animates, which a prefab is drawn through.");
            const edited = document.animator_edits.get(handle) orelse {
                if (document.animator_edits.isKnown(handle)) return ig.textDisabled("Its source could not be read: the Log has why.");
                return ig.textDisabled("Being read.");
            };
            if (inspector.editFields(engine.animation.Animator, &edited.animator)) edited.touch();
        }

        /// A component header's right-click menu: back to its defaults, removed (`keep`, as its close button
        /// does), its values copied, or the copied ones pasted over it — each for every selected entity, as
        /// an edit is carried.
        fn showHeaderMenu(self: *Inspector, comptime T: type, comptime component: Document.Scene.Component, document: *Document, keep: *bool) void {
            if (!ig.beginPopupContextItem()) return;
            defer ig.endPopup();
            const name = @tagName(component);
            const primary = document.selection.primary.?;
            // A tag is one entity's: never reset, pasted or removed across a selection.
            const shared = component != .tag;
            if (ig.menuItemEx("Reset to defaults", null, false, shared)) {
                for (document.selection.uuids()) |uuid| if (findOwnValue(document, uuid, component)) |value| {
                    value.* = engine.scene.storage.makeDefault(T);
                };
            }
            const copied = copiedOf(self);
            if (ig.menuItemEx("Copy values", null, false, true)) @field(copied, name) = findOwnValue(document, primary, component).?.*;
            if (ig.menuItemEx("Paste values", null, false, shared and @field(copied, name) != null)) {
                for (document.selection.uuids()) |uuid| if (findOwnValue(document, uuid, component)) |value| {
                    value.* = @field(copied, name).?;
                };
            }
            ig.separator();
            // Every entity has a tag and a transform: neither is removed — but an override of an instance's
            // entity's transform is, which reverts it.
            const removable = component != .tag and (component != .transform or (format == .scene2d and instances.isInstanceEntity(&document.scene, &document.resolution, primary)));
            if (ig.menuItemEx("Remove", null, false, removable)) keep.* = false;
        }

        /// The scene's settings (`engine.scene2d.Settings`, `engine.scene3d.Settings3D`): what it has one of,
        /// each part under a header of its own, and its collections. Edited in place, inside the frame's history
        /// session, so each edit is one undo step. A backdrop the edit view could not draw says why (`drawing`).
        fn showSettings(self: *Inspector, document: *Document, widgets: *Widgets, drawing: *const SceneDrawing2D) void {
            const settings = &document.scene.settings;
            const inspector: imgui.inspector.Inspector(Widgets) = .{ .overrides = widgets };
            ig.text(icons.environment ++ "  Scene %s", document.findName().ptr);
            ig.pushStyleColorImVec4(.text, ig.getStyle().?.colors[@backingInt(ig.Col.text_disabled)]);
            ig.textWrapped("What the scene has one of. Select an entity to edit it instead.");
            ig.popStyleColor();
            if (ig.collapsingHeader(icons.camera ++ "  Camera", .{ .default_open = true })) pickCamera(document);
            if (format == .scene3d) {
                if (ig.collapsingHeader(icons.lighting ++ "  Environment", .{ .default_open = true })) _ = inspector.editFields(@TypeOf(settings.environment), &settings.environment);
                if (ig.collapsingHeader(icons.palette ++ "  Clear color", .{ .default_open = true })) _ = inspector.editFields(engine.math.Color, &settings.clear_color);
                if (ig.collapsingHeader(icons.body ++ "  Gravity", .{ .default_open = true })) _ = inspector.editFields(engine.math.Vec3f, &settings.gravity);
                if (ig.collapsingHeader(icons.collection ++ "  Collections", .{ .default_open = true })) showCollections(self, document);
                return;
            }
            if (ig.collapsingHeader(icons.lighting ++ "  Environment", .{ .default_open = true })) _ = inspector.editFields(engine.renderer2d.light.Environment, &settings.environment);
            if (ig.collapsingHeader(icons.palette ++ "  Clear color", .{ .default_open = true })) _ = inspector.editFields(engine.math.Color, &settings.clear_color);
            if (ig.collapsingHeader(icons.body ++ "  Gravity", .{ .default_open = true })) _ = inspector.editFields(engine.math.Vec2f, &settings.gravity);
            if (ig.collapsingHeader(icons.sprite ++ "  Backdrops", .{ .default_open = true })) {
                ig.textDisabled("Farthest first, drawn behind everything.");
                var index: usize = 0;
                while (index < settings.backdrops.len) {
                    ig.pushIDInt(@intCast(index));
                    defer ig.popID();
                    var label: [24]u8 = undefined;
                    ig.separatorText((std.fmt.bufPrintSentinel(&label, "Backdrop {d}", .{index + 1}, 0) catch unreachable).ptr);
                    const backdrop = &settings.backdrops.slice()[index];
                    _ = inspector.editFields(engine.renderer2d.background.Backdrop, backdrop);
                    if (drawing.findBackdropFailure(backdrop.texture)) |err| ig.textColored(theme.error_text, "Cannot draw: %s", @errorName(err).ptr);
                    if (ig.smallButton(icons.delete ++ "  Remove")) {
                        _ = settings.backdrops.orderedRemove(index);
                        continue;
                    }
                    index += 1;
                }
                const room = settings.backdrops.len < engine.scene2d.Settings.max_backdrops;
                const texture = document.registry_index.findFirst(engine.asset.TextureHandle);
                ig.beginDisabled(!room or texture == null);
                if (ig.button(icons.add ++ "  Add backdrop")) settings.backdrops.append(.{ .texture = texture.? }) catch {};
                ig.endDisabled();
                if (texture == null) ig.setItemTooltip("The registry lists no texture to make one of");
            }
            if (ig.collapsingHeader(icons.collection ++ "  Collections", .{ .default_open = true })) showCollections(self, document);
        }

        /// The scene's collections, each renamable, its members in order — moved up or down, or taken out —
        /// and the collection removable. Made from a selection: Edit → Add to collection ▸ New….
        fn showCollections(self: *Inspector, document: *Document) void {
            const collections = &document.collections;
            if (collections.list.items.len == 0) {
                ig.textDisabled("None. Select entities, then Edit → Add to collection ▸ New…");
                return;
            }
            var index: usize = 0;
            while (index < collections.list.items.len) {
                ig.pushIDInt(@intCast(index));
                defer ig.popID();
                if (self.renaming_collection == index) {
                    if (self.collection_focus) {
                        ig.setKeyboardFocusHere();
                        self.collection_focus = false;
                    }
                    _ = ig.inputText("##name", &self.collection_text[0], self.collection_text.len + 1, .{ .auto_select_all = true });
                    if (ig.isItemDeactivated()) {
                        self.renaming_collection = null;
                        const typed = std.mem.trim(u8, std.mem.sliceTo(&self.collection_text, 0), " ");
                        if (!ig.isKeyPressed(.escape)) collections.rename(index, typed) catch |err| document.status.set("'{s}' cannot name the collection: {t}", .{ typed, err });
                    }
                } else {
                    var name: [72:0]u8 = undefined;
                    ig.separatorText(imgui.c_string.terminate(&name, collections.list.items[index].name.text()).ptr);
                    if (ig.smallButton("Rename")) {
                        self.renaming_collection = index;
                        self.collection_focus = true;
                        _ = imgui.c_string.terminate(&self.collection_text, collections.list.items[index].name.text());
                    }
                    ig.sameLine();
                    if (ig.smallButton(icons.delete ++ "  Remove collection")) {
                        collections.remove(index);
                        continue;
                    }
                }
                const members = collections.list.items[index].members.items;
                if (members.len == 0) ig.textDisabled("No entities.");
                var at: usize = 0;
                while (at < members.len) : (at += 1) {
                    ig.pushIDInt(@intCast(at));
                    defer ig.popID();
                    var label: [80:0]u8 = undefined;
                    const shown = std.fmt.bufPrintSentinel(&label, "{d}. {s}", .{ at, document.findLabel(members[at]) orelse "(untagged)" }, 0) catch "?";
                    ig.text("%s", shown.ptr);
                    ig.sameLine();
                    ig.beginDisabled(at == 0);
                    const up = ig.smallButton("Up");
                    ig.endDisabled();
                    ig.sameLine();
                    ig.beginDisabled(at + 1 == members.len);
                    const down = ig.smallButton("Down");
                    ig.endDisabled();
                    ig.sameLine();
                    const out = ig.smallButton(icons.delete);
                    ig.setItemTooltip("Take it out of the collection; it stays in the scene");
                    if (up) collections.moveMember(index, at, at - 1) catch {};
                    if (down) collections.moveMember(index, at, at + 1) catch {};
                    if (out) collections.removeMember(index, members[at]);
                    if (up or down or out) break;
                }
                index += 1;
            }
        }

        /// Which collections the entity is in, under its name: a line, nothing when it is in none.
        fn showMembership(document: *Document, uuid: engine.asset.EntityUuid) void {
            const collections = &document.collections;
            var names: [128]u8 = undefined;
            var written: usize = 0;
            for (0..collections.list.items.len) |index| {
                if (!collections.has(index, uuid)) continue;
                const name = collections.list.items[index].name.text();
                const piece = std.fmt.bufPrint(names[written..], "{s}{s}", .{ if (written == 0) "" else ", ", name }) catch break;
                written += piece.len;
            }
            if (written == 0) return;
            var line: [160:0]u8 = undefined;
            ig.textDisabled("%s", (std.fmt.bufPrintSentinel(&line, icons.collection ++ "  In {s}", .{names[0..written]}, 0) catch return).ptr);
        }

        /// The camera the scene starts with: none, or an entity with a `camera` component.
        fn pickCamera(document: *Document) void {
            const settings = &document.scene.settings;
            var preview_buffer: [64:0]u8 = undefined;
            const preview: [:0]const u8 = if (settings.camera) |uuid| preview: {
                if (!document.scene.has(uuid, .camera)) break :preview "(an entity with no camera)";
                break :preview imgui.c_string.terminate(&preview_buffer, document.findLabel(uuid) orelse "(untagged)");
            } else "None";
            ig.setNextItemWidth(-std.math.floatMin(f32));
            if (ig.beginCombo("##camera", preview, .{})) {
                defer ig.endCombo();
                if (ig.selectableEx("None", settings.camera == null, .{}, .{ .x = 0, .y = 0 })) settings.camera = null;
                var cameras = document.scene.constQuery(&.{.camera});
                while (cameras.next()) |entry| {
                    var label: [80:0]u8 = undefined;
                    const text = std.fmt.bufPrintSentinel(&label, "{s}##{f}", .{ document.findLabel(entry.uuid) orelse "(untagged)", entry.uuid }, 0) catch continue;
                    const chosen = if (settings.camera) |uuid| uuid.eql(entry.uuid) else false;
                    if (ig.selectableEx(text, chosen, .{}, .{ .x = 0, .y = 0 })) settings.camera = entry.uuid;
                }
            }
            ig.setItemTooltip("The camera the game first sees the scene through: an entity with a Camera component");
        }

        /// The selection's parent, as a list of every entity it may have: none — the world — or any entity but
        /// one selected or below one, which would close a cycle. Choosing one moves the selection under it,
        /// each kept where it is (`Document.reparent`). Shows the primary's.
        fn pickParent(document: *Document, primary: engine.asset.EntityUuid) !void {
            const none = "None (the world)";
            var preview_buffer: [engine.scene.Tag.capacity:0]u8 = undefined;
            const current = document.scene.get(primary, .parent);
            const preview: [:0]const u8 = if (current) |above|
                (if (document.scene.contains(above.*)) imgui.c_string.terminate(&preview_buffer, document.findLabel(above.*) orelse "(untagged)") else "(an entity the scene lacks)")
            else
                none;
            // Label first, as every field below is, the list filling the rest of the row.
            ig.alignTextToFramePadding();
            ig.textDisabled(icons.parent ++ "  Parent");
            ig.sameLine();
            ig.setNextItemWidth(-std.math.floatMin(f32));
            if (!ig.beginCombo("##parent", preview.ptr, .{})) return;
            defer ig.endCombo();
            // A prefab has one root, so nothing in it hangs from the world.
            if (!document.isPrefab() and ig.selectableEx(none, current == null, .{}, .{ .x = 0, .y = 0 })) return document.reparent(document.selection.uuids(), null);
            for (document.scene.uuids()) |uuid| {
                if (document.selection.contains(uuid) or document.selection.containsAncestorOf(Document.Scene, &document.hierarchy, uuid)) continue;
                // Override entries are not entities.
                if (document.scene.isOverrideEntry(uuid)) continue;
                var label: [64]u8 = undefined;
                const text = std.fmt.bufPrintSentinel(&label, "{s}##{f}", .{ document.findLabel(uuid) orelse "(untagged)", uuid }, 0) catch continue;
                const chosen = if (current) |above| above.eql(uuid) else false;
                if (ig.selectableEx(text, chosen, .{}, .{ .x = 0, .y = 0 })) return document.reparent(document.selection.uuids(), uuid);
            }
        }

        /// Under a tag another entity has, or an empty one, say so: the scene will not save until it is
        /// changed (`Document.save`), since the build makes a constant of each tag. Flagged rather than
        /// refused as it is typed — refusing would stop a tag being cleared and retyped, or typed through a
        /// prefix another entity has.
        fn warnOfTag(document: *Document, primary: engine.asset.EntityUuid, tag: []const u8) void {
            const why: [:0]const u8 = if (tag.len == 0)
                "An empty tag: the scene will not save until it has one."
            else if (engine.scene.findTagOwner(Document.Scene, &document.scene, tag, primary) != null)
                "Another entity has this tag, and a tag is one entity's. The scene will not save."
            else
                return;
            ig.textColored(theme.error_text, "%s", why.ptr);
        }

        /// The prefab that defines the primary — an instance's own, or, for an instance's entity, the one its
        /// prefab entity is in — when every selected entity has prefabs giving it values; `null` otherwise.
        fn findDefiningPrefab(document: *Document) ?engine.asset.PrefabHandle {
            for (document.selection.uuids()) |uuid| if (!document.resolution.origins.contains(uuid)) return null;
            const targets = document.findApplyTargets(document.selection.primary orelse return null);
            var defining: ?engine.asset.PrefabHandle = null;
            for (targets.constSlice()) |target| switch (target.place) {
                .root, .entity => {
                    defining = target.prefab;
                    break;
                },
                .entry => {},
            };
            return defining;
        }

        /// `uuid`'s own `component`: the entity's, or, for an entity an instance made, its override entry's.
        fn findOwnValue(document: *Document, uuid: engine.asset.EntityUuid, comptime component: Document.Scene.Component) ?*Document.Scene.Type(component) {
            if (format == .scene3d) return document.scene.get(uuid, component);
            return document.scene.get(instances.findOwn(&document.scene, &document.resolution, uuid) orelse return null, component);
        }

        /// Whether every selected entity draws `component`: its own, or its prefabs'.
        fn isAllDrawn(document: *Document, comptime component: Document.Scene.Component) bool {
            if (document.selection.count() == 0) return false;
            for (document.selection.uuids()) |uuid| {
                if (!document.drawn().has(uuid, component)) return false;
            }
            return true;
        }

        /// Whether `component` comes from the prefab on every selected entity. Never in 3D, which has no
        /// prefabs.
        fn isAllFromPrefab(document: *Document, comptime component: Document.Scene.Component) bool {
            if (format == .scene3d) return false;
            if (document.selection.count() == 0) return false;
            for (document.selection.uuids()) |uuid| {
                if (!instances.isFromPrefab(&document.scene, &document.resolution, uuid, component)) return false;
            }
            return true;
        }

        /// Whether `component` is an override of the prefab's on every selected entity.
        fn isAllOverride(document: *Document, comptime component: Document.Scene.Component) bool {
            if (document.selection.count() == 0) return false;
            for (document.selection.uuids()) |uuid| {
                if (!instances.isOverride(&document.scene, &document.resolution, uuid, component)) return false;
            }
            return true;
        }

        /// How many selected entities have a component of their own: every one, some, or none.
        const Coverage = enum { all, some, none };

        /// Whether every selected entity has `component` of its own, some do, or none.
        fn findSelectionCoverage(document: *Document, comptime component: Document.Scene.Component) Coverage {
            var with: usize = 0;
            for (document.selection.uuids()) |uuid| {
                if (findOwnValue(document, uuid, component) != null) with += 1;
            }
            if (with == 0) return .none;
            return if (with == document.selection.count()) .all else .some;
        }
    };
}

/// `settings` lit by a white ambient: what is drawn looks as it did unlit — multiplied by one — with
/// its lights added on top. Everything else about the environment is kept.
fn lightScene(settings: *engine.scene2d.Settings) void {
    settings.environment.ambient = .white;
}

/// A component's glyph in its header and in "Add component".
fn componentIcon(comptime name: []const u8) [:0]const u8 {
    // Compared by name at compile time, inside a walk over every component that shares one budget.
    @setEvalBranchQuota(10_000);
    const pairs = .{
        .{ "tag", icons.tag },                    .{ "transform", icons.transform },
        .{ "sprite", icons.sprite },              .{ "animation", icons.animation },
        .{ "body", icons.body },                  .{ "tilemap", icons.tilemap },
        .{ "tilemap_collider", icons.colliders }, .{ "text", icons.text },
        .{ "shape", icons.shape },                .{ "light", icons.light },
        .{ "camera", icons.camera },              .{ "prefab", icons.prefab },
        .{ "parent", icons.parent },              .{ "screen_anchor", icons.viewport },
        .{ "mesh", icons.mesh },
    };
    inline for (pairs) |pair| if (comptime std.mem.eql(u8, pair[0], name)) return pair[1];
    return icons.entity;
}

/// Whether `name` is one of `names`: a component a kind may not have, compared by name so the
/// comparison compiles for both.
fn isNamed(comptime name: []const u8, comptime names: []const []const u8) bool {
    inline for (names) |other| if (comptime std.mem.eql(u8, name, other)) return true;
    return false;
}

/// `value`, a component just added, with each asset it names left unset — the zero handle, which names
/// nothing — naming the registry's first of that kind instead: a text gets a font, a map a map, a
/// sprite its source's atlas or texture, which their pickers then change. Left unset when the registry
/// has none. A union's active variant is walked, as a struct's fields are.
fn fillUnsetAssets(comptime T: type, value: *T, registry_index: *const RegistryIndex) void {
    if (comptime RegistryIndex.isListed(T)) {
        if (value.value == 0) if (registry_index.findFirst(T)) |first| {
            value.* = first;
        };
        return;
    }
    switch (@typeInfo(T)) {
        .@"struct" => |info| inline for (info.field_names, info.field_types) |name, Field| {
            fillUnsetAssets(Field, &@field(value, name), registry_index);
        },
        .@"union" => |info| if (info.tag_type != null) switch (value.*) {
            inline else => |*payload| fillUnsetAssets(@TypeOf(payload.*), payload, registry_index),
        },
        else => {},
    }
}

/// Make `target` what an edit made of another value: every leaf of `after` that differs from
/// `before` is copied, and nothing else. How one edit applies to every selected entity — move one
/// along X, and each moves to that X while keeping its own Y, as in Unity — rather than making them
/// all copies of the one edited.
///
/// A leaf is a scalar, an enum, a string, a uuid or a bounded list — a vector or a color is walked,
/// so one axis or one channel carries alone. A union whose variant changed, or whose variant the
/// target does not have, is copied whole; so is an optional turned on or off. Values compare by
/// `eql`, so an unchanged name with a different undefined tail is no change.
fn copyChanged(comptime T: type, before: *const T, after: *const T, target: *T) void {
    if (comptime isLeaf(T)) {
        if (!engine.scene.storage.eql(T, before.*, after.*)) target.* = after.*;
        return;
    }
    switch (@typeInfo(T)) {
        .@"struct" => |info| inline for (info.field_names, info.field_attrs) |field_name, attrs| {
            if (attrs.@"comptime") continue;
            copyChanged(@FieldType(T, field_name), &@field(before, field_name), &@field(after, field_name), &@field(target, field_name));
        },
        .@"union" => {
            if (engine.scene.storage.eql(T, before.*, after.*)) return;
            const tag = std.meta.activeTag(after.*);
            if (std.meta.activeTag(before.*) != tag or std.meta.activeTag(target.*) != tag) {
                target.* = after.*;
                return;
            }
            switch (after.*) {
                inline else => |*variant, known| {
                    const name = @tagName(known);
                    copyChanged(@TypeOf(variant.*), &@field(before.*, name), variant, &@field(target.*, name));
                },
            }
        },
        .optional => |info| {
            if (before.* != null and after.* != null and target.* != null) {
                copyChanged(info.child, &before.*.?, &after.*.?, &target.*.?);
            } else if (!engine.scene.storage.eql(T, before.*, after.*)) target.* = after.*;
        },
        .array => |info| for (before, after, target) |*b, *a, *t| copyChanged(info.child, b, a, t),
        else => comptime unreachable,
    }
}

/// Copied whole by `copyChanged`: no fields worth carrying one at a time.
fn isLeaf(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        // A turn is one value: its four numbers carried one by one would mix two turns into none.
        .@"struct" => T == engine.math.Quat or utils.isBoundedString(T) or utils.isBoundedArray(T) or utils.isUuid(T) or std.meta.hasFn(T, "jsonStringify"),
        .@"union", .optional, .array => false,
        else => true,
    };
}

const TestVec = struct { x: f32, y: f32 };
const TestShape = union(enum) { circle: struct { radius: f32 }, box: struct { half: TestVec } };

test "an edit carries to another value only the leaf it changed" {
    const Thing = struct { position: TestVec, rotation: f32 = 0, name: utils.BoundedString(8), shape: TestShape, flag: ?TestVec };
    const before = Thing{
        .position = .{ .x = 1, .y = 2 },
        .name = try .fromText("one"),
        .shape = .{ .box = .{ .half = .{ .x = 1, .y = 1 } } },
        .flag = .{ .x = 0, .y = 0 },
    };
    // Y moved, the box widened, the optional's X changed.
    var after = before;
    after.position.y = 5;
    after.shape.box.half.x = 4;
    after.flag.?.x = 9;

    var target = Thing{
        .position = .{ .x = 7, .y = 8 },
        .rotation = 2,
        .name = try .fromText("two"),
        .shape = .{ .box = .{ .half = .{ .x = 2, .y = 3 } } },
        .flag = .{ .x = 6, .y = 6 },
    };
    copyChanged(Thing, &before, &after, &target);
    try std.testing.expectEqual(TestVec{ .x = 7, .y = 5 }, target.position);
    try std.testing.expectEqual(@as(f32, 2), target.rotation);
    try std.testing.expectEqualStrings("two", target.name.text());
    try std.testing.expectEqual(TestVec{ .x = 4, .y = 3 }, target.shape.box.half);
    try std.testing.expectEqual(TestVec{ .x = 9, .y = 6 }, target.flag.?);
}

test "a turn edited carries whole, so another entity's stays a turn" {
    const Quat = engine.math.Quat;
    const before = engine.math.Transform3D{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = Quat.fromEuler(.{ .x = 0, .y = 0.3, .z = 0 }) };
    var after = before;
    // Yawed further: every number of the turn moves but its x and z, which stay 0.
    after.rotation = Quat.fromEuler(.{ .x = 0, .y = 1.1, .z = 0 });
    var target = engine.math.Transform3D{ .position = .{ .x = 4, .y = 0, .z = 0 }, .rotation = Quat.fromEuler(.{ .x = 0.7, .y = 0, .z = 0.2 }) };
    copyChanged(engine.math.Transform3D, &before, &after, &target);
    try std.testing.expectEqual(after.rotation, target.rotation);
    try std.testing.expect(target.rotation.isUnit());
    try std.testing.expectEqual(@as(f32, 4), target.position.x);
}

test "a union switched to another variant, or edited in one the target lacks, is copied whole" {
    const box: TestShape = .{ .box = .{ .half = .{ .x = 1, .y = 1 } } };
    var target: TestShape = .{ .circle = .{ .radius = 3 } };
    var widened = box;
    widened.box.half.x = 2;
    copyChanged(TestShape, &box, &widened, &target);
    try std.testing.expectEqual(widened, target);

    const circle: TestShape = .{ .circle = .{ .radius = 0.5 } };
    target = .{ .box = .{ .half = .{ .x = 7, .y = 7 } } };
    copyChanged(TestShape, &box, &circle, &target);
    try std.testing.expectEqual(circle, target);
}

test "a component added names the registry's first asset of each kind it leaves unset, and nothing else changes" {
    var registry_index = try RegistryIndex.parse(std.testing.allocator, ".",
        \\[{"name": "inter", "uuid": "00000000-0000-4000-8000-0000000000f1", "source_path": "fonts/inter.ttf", "metadata": {"font": {}}},
        \\ {"name": "ground", "uuid": "00000000-0000-4000-8000-0000000000a1", "source_path": "tilemaps/ground.json", "metadata": {"tilemap": {}}}]
    );
    defer registry_index.deinit();
    var text = engine.scene.storage.makeDefault(engine.renderer2d.text.Text);
    fillUnsetAssets(engine.renderer2d.text.Text, &text, &registry_index);
    try std.testing.expect(text.font.eql(.fromInt(0x00000000_0000_4000_8000_0000000000f1)));
    try std.testing.expectEqual(@as(f32, 1), text.size);
    // A sprite's atlas, inside its source: none listed, so left unset.
    var sprite = engine.scene.storage.makeDefault(engine.renderer2d.sprite.Sprite);
    fillUnsetAssets(engine.renderer2d.sprite.Sprite, &sprite, &registry_index);
    try std.testing.expectEqual(@as(u128, 0), sprite.source.atlas_sprite.atlas.value);
    // One already named is kept.
    var map: engine.renderer2d.tilemap.Tilemap = .{ .map = .fromInt(0x00000000_0000_4000_8000_0000000000a9) };
    fillUnsetAssets(engine.renderer2d.tilemap.Tilemap, &map, &registry_index);
    try std.testing.expect(map.map.eql(.fromInt(0x00000000_0000_4000_8000_0000000000a9)));
}

test "a sprite added names the registry's first atlas through its source, and a texture sprite its first texture" {
    var registry_index = try RegistryIndex.parse(std.testing.allocator, ".",
        \\[{"name": "art", "uuid": "00000000-0000-4000-8000-0000000000a1", "source_path": "atlases/art.json", "metadata": {"atlas": {}}},
        \\ {"name": "photo", "uuid": "00000000-0000-4000-8000-0000000000b1", "source_path": "textures/photo.png", "metadata": {"texture": {}}}]
    );
    defer registry_index.deinit();
    var sprite = engine.scene.storage.makeDefault(engine.renderer2d.sprite.Sprite);
    fillUnsetAssets(engine.renderer2d.sprite.Sprite, &sprite, &registry_index);
    try std.testing.expect(sprite.source.atlas_sprite.atlas.eql(.fromInt(0x00000000_0000_4000_8000_0000000000a1)));
    var photo: engine.renderer2d.sprite.Sprite = .{ .source = .{ .texture = .{ .value = 0 } } };
    fillUnsetAssets(engine.renderer2d.sprite.Sprite, &photo, &registry_index);
    try std.testing.expect(photo.source.texture.eql(.fromInt(0x00000000_0000_4000_8000_0000000000b1)));
}

test "lighting a scene gives it a white ambient and keeps the rest of its environment" {
    var settings: engine.scene2d.Settings = .{};
    settings.environment.exposure = 2;
    settings.environment.tonemap = .aces;
    lightScene(&settings);
    try std.testing.expectEqual(@as(?engine.math.Color, .white), settings.environment.ambient);
    try std.testing.expectEqual(@as(f32, 2), settings.environment.exposure);
    try std.testing.expectEqual(engine.render_parts.Tonemap.aces, settings.environment.tonemap);
}
