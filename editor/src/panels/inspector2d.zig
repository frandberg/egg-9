//! What the Inspector shows of a 2D scene alone: an instance's prefab — what it gives, overridden,
//! reverted and applied — the animator a sprite is drawn by, why a sprite, a tilemap or a text draws
//! nothing, a light in an unlit scene, and the backdrops among the scene's settings. The Inspector and the
//! Scene panel call each at the point they call `inspector3d`'s of the same name.

const std = @import("std");
const engine = @import("egg-9");
const imgui = @import("imgui_integration");
const instances = @import("../document/instances.zig");
const document_file = @import("../document/document.zig");
const Parts2D = @import("../document/Parts2D.zig");
const SceneView2D = @import("../scene_view2d/SceneView2D.zig");
const SceneView3D = @import("../scene_view3d/SceneView3D.zig");
const SceneDrawing2D = @import("../scene_view2d/SceneDrawing2D.zig");
const RegistryIndex = @import("../assets/RegistryIndex.zig");
const Widgets = @import("widgets.zig").Widgets;
const Request = @import("Inspector.zig").Request;
const icons = @import("../ui/icons.zig");
const theme = @import("../ui/theme.zig");

const ig = imgui.ig;

const Document = document_file.Document(.scene2d);
const Scene = Document.Scene;
const EntityUuid = engine.asset.EntityUuid;
const info = @typeInfo(engine.scene2d.Components).@"struct";

/// The widgets' 2D parts: the painted maps the tilemap picker reads, and, with `primary`, the atlas its
/// animation is named in and the shape or sprite a body may be fitted to.
pub fn fillWidgets(widgets: *Widgets, document: *Document, primary: ?EntityUuid) void {
    widgets.tile_edits = &document.parts.tile_edits;
    const uuid = primary orelse return;
    // An animation is named in its sprite's atlas: as drawn, so an instance's is its prefab's.
    widgets.sprite_atlas = if (document.drawn().constGet(uuid, .sprite)) |drawn| switch (drawn.source) {
        .atlas_sprite => |ref| ref.atlas,
        .texture => null,
    } else null;
    // A body fits what every selected entity draws: a shape or a sprite, as drawn.
    widgets.body_fit = .{
        .fit = document.authoring.findFit(uuid),
        .has_shape = document.isSelectionDrawing(.shape),
        .has_sprite = document.isSelectionDrawing(.sprite),
    };
}

/// "Revert to prefab" and an Apply per prefab under an own component its prefabs also give, an override
/// on every selected entity: reverting drops it and shows the prefab's again, applying writes it into the
/// prefab for every instance. Either removes the component's value, so it is drawn last.
pub fn showOverride(document: *Document, primary: EntityUuid, comptime component: Scene.Component, registry_index: *const RegistryIndex) void {
    if (!document.isSelectionOverride(component)) return;
    const name = @tagName(component);
    const reverting = ig.smallButton("Revert to prefab");
    // One entity's value: which of several would become the prefab's is not a question
    // to guess at. One button per prefab its value could go to, outermost first.
    var applying: ?Parts2D.ApplyTarget = null;
    if (document.selection.count() == 1) {
        const targets = document.parts.findApplyTargets(&document.scene, primary);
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
        instances.revert(&document.scene, &document.parts.resolution, document.selection.uuids(), component);
    } else if (applying) |target| {
        document.parts.applyToPrefab(&document.scene, document.prng.random(), primary, component, target) catch |err| document.status.set("cannot apply {s}: {t}", .{ name, err });
    }
}

/// Below the components: what the primary's prefabs give, and the animator its sprite is drawn by, as
/// drawn — an instance's is its prefab's. A request to edit the prefab, if asked.
pub fn showSections(document: *Document, primary: EntityUuid, inspector: imgui.inspector.Inspector(Widgets), registry_index: *const RegistryIndex) ?Request {
    const request = showFromPrefab(document, primary, inspector, registry_index);
    if (document.drawn().constGet(primary, .animation)) |animation| showAnimator(document, inspector, registry_index, animation.animator);
    return request;
}

/// What its prefabs give: shown as the game will see it, read-only, each with "Override" to make it its
/// own. Only while every selected entity has prefabs giving it values, which is what each would be
/// overridden from — each its own; the primary's are shown. A request to edit the prefab, if asked.
fn showFromPrefab(document: *Document, primary: engine.asset.EntityUuid, inspector: imgui.inspector.Inspector(Widgets), registry_index: *const RegistryIndex) ?Request {
    const prefab_handle = findDefiningPrefab(document) orelse return null;
    const origin = document.parts.resolution.origins.get(primary) orelse return null;
    var request: ?Request = null;
    const prefab = origin.inherited;
    var title: [64:0]u8 = undefined;
    const prefab_name = if (RegistryIndex.find(RegistryIndex.Prefab, registry_index.prefabs, prefab_handle)) |entry| entry.name else "its prefab";
    const heading: [:0]const u8 = std.fmt.bufPrintSentinel(&title, "From {s}", .{prefab_name}, 0) catch "From its prefab";
    ig.separatorText(heading.ptr);
    if (ig.smallButton(icons.prefab ++ "  Edit prefab")) request = .{ .edit_prefab = prefab_handle };
    ig.setItemTooltip("Open the prefab that defines it, over the scene: everything made from it follows when it is saved");
    inline for (info.field_names, info.field_types) |name, T| {
        const component = @field(Scene.Component, name);
        if (comptime engine.scene2d.isOverridable(component)) {
            if (document.isSelectionFromPrefab(component)) {
                ig.pushID("from_prefab_" ++ name);
                defer ig.popID();
                if (ig.collapsingHeader(comptime imgui.inspector.title(name), .{})) {
                    var shown = @field(prefab, name).?;
                    ig.beginDisabled(true);
                    _ = inspector.editFields(T, &shown);
                    ig.endDisabled();
                }
                if (ig.smallButton("Override")) {
                    instances.override(&document.scene, &document.parts.resolution, document.prng.random(), document.selection.uuids(), component) catch |err| {
                        document.status.set("cannot override {s}: {t}", .{ name, err });
                    };
                }
            }
        }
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
    const edited = document.parts.animator_edits.get(handle) orelse {
        if (document.parts.animator_edits.isKnown(handle)) return ig.textDisabled("Its source could not be read: the Log has why.");
        return ig.textDisabled("Being read.");
    };
    if (inspector.editFields(engine.animation.Animator, &edited.animator)) edited.touch();
}

/// The prefab that defines the primary — an instance's own, or, for an instance's entity, the one its
/// prefab entity is in — when every selected entity has prefabs giving it values; `null` otherwise.
fn findDefiningPrefab(document: *Document) ?engine.asset.PrefabHandle {
    for (document.selection.uuids()) |uuid| if (!document.parts.resolution.origins.contains(uuid)) return null;
    const targets = document.parts.findApplyTargets(&document.scene, document.selection.primary orelse return null);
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

/// Why the primary draws nothing — a sprite its atlas lacks, a whole texture an animator cannot play, a
/// tilemap or a text the edit view could not draw — and a light in an unlit scene, which would otherwise
/// look like a light that does not work.
pub fn showDrawFailures(document: *Document, primary: EntityUuid, view2d: *SceneView2D, _: *const SceneView3D, owned: *engine.AssetSet) void {
    const drawn = document.drawn();
    // A name the atlas lacks — the atlas re-exported, or typed into the file — would otherwise show only as
    // the sprite vanishing from the viewport. As drawn: an instance's sprite may be its prefab's.
    if (drawn.has(primary, .transform) and drawn.has(primary, .sprite)) {
        if (view2d.drawing.resolveSprite(view2d.drawnOf(document), owned, primary)) |_| {} else |err| {
            ig.textColored(theme.error_text, "Cannot draw: %s", @errorName(err).ptr);
        }
        // An animator plays an atlas's frame tags; a whole texture stands still, in the game as here.
        if (drawn.constGet(primary, .sprite).?.source == .texture and drawn.has(primary, .animation)) {
            ig.textColored(theme.error_text, "Not animated: an animator plays an atlas's frames, and this sprite is a whole texture.");
        }
    }
    if (drawn.has(primary, .tilemap) and drawn.has(primary, .transform)) {
        if (view2d.drawing.findFailure(primary, .tilemap)) |err| {
            ig.textColored(theme.error_text, "Cannot draw the tilemap: %s", @errorName(err).ptr);
        }
    }
    if (drawn.has(primary, .text) and drawn.has(primary, .transform)) {
        if (view2d.drawing.findFailure(primary, .text)) |err| {
            ig.textColored(theme.error_text, "Cannot draw the text: %s", @errorName(err).ptr);
        }
    }
    // A prefab has no settings: its lights show in the scenes it is placed in.
    if (!document.isPrefab() and drawn.has(primary, .light) and document.scene.settings.environment.ambient == null) {
        ig.textColored(theme.error_text, "This scene is unlit: lights show once its Environment has an ambient.");
        if (ig.button(icons.lighting ++ "  Light the scene")) lightScene(&document.scene.settings);
        ig.setItemTooltip("Set the ambient to white: the scene looks as it does now, its lights added on top. Darker, under the Scene's Environment, dims it so they stand out.");
    }
}

/// The scene's backdrops, farthest first, each a texture picker and its placement, with Add and Remove of
/// their own: a backdrop added takes the registry's first texture. One the edit view could not draw says
/// why (`drawing`).
pub fn showSettings(document: *Document, inspector: imgui.inspector.Inspector(Widgets), drawing: *const SceneDrawing2D) void {
    const settings = &document.scene.settings;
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
}

/// `settings` lit by a white ambient: what is drawn looks as it did unlit — multiplied by one — with
/// its lights added on top. Everything else about the environment is kept.
fn lightScene(settings: *engine.scene2d.Settings) void {
    settings.environment.ambient = .white;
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
