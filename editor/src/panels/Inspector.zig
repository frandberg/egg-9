//! The Inspector panel: the selection's components, through `imgui_integration.inspector` with the
//! editor's widgets, an edit carried to every selected entity.

const std = @import("std");
const engine = @import("egg-9");
const utils = @import("utils");
const imgui = @import("imgui_integration");
const instances = @import("../document/instances.zig");
const Document = @import("../document/Document.zig");
const SceneView = @import("../scene_view/SceneView.zig");
const RegistryIndex = @import("../assets/RegistryIndex.zig");
const Widgets = @import("widgets.zig").Widgets;
const panels = @import("../ui/panels.zig");
const icons = @import("../ui/icons.zig");
const theme = @import("../ui/theme.zig");

const ig = imgui.ig;

const Components = engine.scene.Components;
const Scene = engine.scene.Scene;

const Inspector = @This();

/// The sprite picker's filter text, kept while the picker is open.
sprite_filter: [32:0]u8 = @splat(0),
/// "Add component"'s filter.
add_filter: [32:0]u8 = @splat(0),
/// Components copied from a header's menu, one of each type at most, to paste onto another entity's.
copied: Scene.Entity = .{},

/// What the inspector asks of the application: a prefab to edit, over the scene.
pub const Request = union(enum) {
    edit_prefab: engine.asset.PrefabHandle,
};

/// The selection's components, an edit to the primary carried to the rest. `view` is asked why an
/// entity draws nothing, `owned` holds what the pickers load.
pub fn show(self: *Inspector, gui: *imgui.Gui, document: *Document, view: *SceneView, registry_index: *const RegistryIndex, owned: *engine.AssetSet, open: *bool) ?Request {
    defer ig.end();
    if (!ig.begin(panels.title(.inspector), open, .{})) return null;
    var request: ?Request = null;
    const primary = document.selection.primary orelse {
        ig.textDisabled(icons.inspector ++ "  Nothing selected.");
        ig.textWrapped("Click something in the viewport, or pick it in the Hierarchy. Its components are edited here.");
        return null;
    };
    if (!document.scene.contains(primary)) return null;
    // Which entity: its tag, the name everything else calls it by, with its uuid on hover — or, in a
    // prefab, the prefab, which has no tag.
    var text: [96]u8 = undefined;
    const named: [:0]const u8 = switch (document.kind) {
        .scene => std.fmt.bufPrintSentinel(&text, icons.entity ++ "  {s}", .{if (document.scene.get(primary, .tag)) |t| t.text() else "(untagged)"}, 0),
        .prefab => std.fmt.bufPrintSentinel(&text, icons.prefab ++ "  Prefab {s}", .{document.findName()}, 0),
    } catch "?";
    ig.text("%s", named.ptr);
    var uuid_text: [40]u8 = undefined;
    ig.setItemTooltip("%s", (std.fmt.bufPrintSentinel(&uuid_text, "{f}", .{primary}, 0) catch unreachable).ptr);
    if (document.selection.count() > 1) {
        ig.sameLine();
        ig.textDisabled("and %d more", @as(c_int, @intCast(document.selection.count() - 1)));
    }
    // A prefab has no parent: where an instance is placed is the instance's.
    if (document.kind == .scene) pickParent(document, primary) catch |err| document.status.set("cannot reparent: {t}", .{err});

    var widgets: Widgets = .{
        .registry_index = registry_index,
        .owned = owned,
        .gui = gui,
        .filter = &self.sprite_filter,
        .brush = &view.brush,
        .tile_edits = &document.tile_edits,
        // An animation is named in its sprite's atlas: as drawn, so an instance's is its prefab's.
        .sprite_atlas = if (document.resolved.get(primary, .sprite)) |drawn| drawn.ref.atlas else null,
    };
    const inspector: imgui.inspector.Inspector(Widgets) = .{ .overrides = &widgets };

    // One header per component every selected entity has, showing the primary's. An edit is made to
    // the primary and carried to the others leaf by leaf (`copyChanged`), so dragging X moves each
    // along X and leaves its own Y. Closing a header removes the component from all of them.
    const info = @typeInfo(Components).@"struct";
    inline for (info.field_names, info.field_types) |name, T| {
        const component = @field(Scene.Component, name);
        // The parent is the picker above: setting it keeps the entity where it is, which editing the
        // uuid would not.
        // Nor what makes an override entry one: which entity it overrides is not a value to edit.
        if (component != .parent and component != .instance_entity and selectionHas(document, component) == .all) {
            const value = document.scene.get(primary, component).?;
            ig.pushID(name);
            defer ig.popID();
            var keep = true;
            // Every entity of a scene has a tag and a transform, so neither header has a close button.
            const header = comptime componentIcon(name) ++ "  " ++ imgui.inspector.title(name);
            const expanded = if (component == .tag or component == .transform)
                ig.collapsingHeader(header, .{ .default_open = true })
            else
                ig.collapsingHeaderBoolPtr(header, &keep, .{ .default_open = true });
            self.showHeaderMenu(T, component, document, &keep);
            if (expanded) {
                if (component == .transform and document.scene.has(primary, .parent)) ig.textDisabled("Relative to its parent");
                const before = value.*;
                // A tag is one entity's — what the game's code finds it by — so it is the primary's
                // alone, never carried to the rest of the selection.
                if (inspector.editFields(T, value) and component != .tag) {
                    for (document.selection.uuids()) |uuid| {
                        if (uuid.eql(primary)) continue;
                        copyChanged(T, &before, value, document.scene.get(uuid, component).?);
                    }
                }
                if (component == .tag) warnOfTag(document, primary, value.text());
                // An instance's own component that its prefab also has is an override: dropping it
                // shows the prefab's again, and applying it makes it the prefab's, for every instance.
                // Last, since either removes what `value` points at.
                if (isAllOverride(document, component)) {
                    const reverting = ig.smallButton("Revert to prefab");
                    // One instance's value: which of several would become the prefab's is not a
                    // question to guess at.
                    var applying = false;
                    if (document.selection.count() == 1) {
                        ig.sameLine();
                        applying = ig.smallButton("Apply to prefab");
                        ig.setItemTooltip("Write this component into the prefab's file: every instance that does not override it follows");
                    }
                    if (reverting) {
                        instances.revert(&document.scene, &document.prefabs, document.selection.uuids(), component);
                    } else if (applying) {
                        document.applyToPrefab(primary, component) catch |err| document.status.set("cannot apply {s}: {t}", .{ name, err });
                    }
                }
            }
            if (!keep) for (document.selection.uuids()) |uuid| {
                _ = document.scene.remove(uuid, component);
            };
        }
    }

    // What the prefab gives: shown as the game will see it, read-only, each with "Override" to make it
    // the instance's own. Only while every selected entity is an instance of one prefab, which is what
    // they would all be overridden from.
    if (findSharedPrefab(document)) |prefab_handle| if (document.prefabs.get(prefab_handle) catch null) |had| {
        const prefab = had.rootDefinition();
        var title: [64:0]u8 = undefined;
        const prefab_name = if (RegistryIndex.find(RegistryIndex.Prefab, registry_index.prefabs, prefab_handle)) |entry| entry.name else "its prefab";
        const heading: [:0]const u8 = std.fmt.bufPrintSentinel(&title, "From {s}", .{prefab_name}, 0) catch "From its prefab";
        ig.separatorText(heading.ptr);
        if (ig.smallButton(icons.prefab ++ "  Edit prefab")) request = .{ .edit_prefab = prefab_handle };
        ig.setItemTooltip("Open the prefab over the scene: every instance follows when it is saved");
        inline for (info.field_names, info.field_types) |name, T| {
            const component = @field(Scene.Component, name);
            if (comptime component != .tag and component != .prefab and component != .instance_entity) {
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
                        instances.override(&document.scene, &document.prefabs, document.selection.uuids(), component) catch |err| {
                            document.status.set("cannot override {s}: {t}", .{ name, err });
                        };
                    }
                }
            }
        }
    };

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
            const component = @field(Scene.Component, name);
            // Not what the prefab gives — that is "Override" — nor `prefab`: an instance is made by
            // placing a prefab; nor `parent`, which is the picker's; nor a tag or a transform, which
            // every entity has.
            if (component != .prefab and component != .parent and component != .tag and component != .transform and component != .instance_entity and selectionHas(document, component) != .all and !isAllFromPrefab(document, component) and
                (filter.len == 0 or std.ascii.findIgnoreCase(comptime imgui.inspector.title(name), filter) != null) and
                ig.selectable(comptime componentIcon(name) ++ "  " ++ imgui.inspector.title(name)))
            {
                for (document.selection.uuids()) |uuid| {
                    if (document.scene.has(uuid, component)) continue;
                    document.scene.add(uuid, component, engine.entities.makeDefault(T)) catch |err| {
                        document.status.set("cannot add {s}: {t}", .{ name, err });
                        break;
                    };
                }
            }
        }
    }
    if (document.selection.count() > 1) {
        // Components only some of the selection has are not shown, so say so rather than let them seem
        // missing.
        var partial: usize = 0;
        inline for (info.field_names) |name| {
            if (selectionHas(document, @field(Scene.Component, name)) == .some) partial += 1;
        }
        if (partial > 0) ig.textDisabled("%d component(s) on only some of the selection are not shown.", @as(c_int, @intCast(partial)));
    }

    // A name the atlas lacks — the atlas re-exported, or typed into the file — would otherwise show
    // only as the sprite vanishing from the viewport. As drawn: an instance's sprite may be its
    // prefab's.
    if (document.resolved.has(primary, .transform) and document.resolved.has(primary, .sprite)) {
        if (view.drawing.resolveSprite(SceneView.drawnOf(document), owned, primary)) |_| {} else |err| {
            ig.textColored(theme.error_text, "cannot draw: %s", @errorName(err).ptr);
        }
    }
    if (document.resolved.has(primary, .tilemap) and document.resolved.has(primary, .transform)) {
        if (view.drawing.findFailure(primary, .tilemap)) |err| {
            ig.textColored(theme.error_text, "cannot draw tilemap: %s", @errorName(err).ptr);
        }
    }
    if (document.resolved.has(primary, .text) and document.resolved.has(primary, .transform)) {
        if (view.drawing.findFailure(primary, .text)) |err| {
            ig.textColored(theme.error_text, "cannot draw text: %s", @errorName(err).ptr);
        }
    }
    return request;
}

/// A component header's right-click menu: back to its defaults, removed (`keep`, as its close button
/// does), its values copied, or the copied ones pasted over it — each for every selected entity, as
/// an edit is carried.
fn showHeaderMenu(self: *Inspector, comptime T: type, comptime component: Scene.Component, document: *Document, keep: *bool) void {
    if (!ig.beginPopupContextItem()) return;
    defer ig.endPopup();
    const name = @tagName(component);
    const primary = document.selection.primary.?;
    // A tag is one entity's: never reset, pasted or removed across a selection.
    const shared = component != .tag;
    if (ig.menuItemEx("Reset to defaults", null, false, shared)) {
        for (document.selection.uuids()) |uuid| if (document.scene.get(uuid, component)) |value| {
            value.* = engine.entities.makeDefault(T);
        };
    }
    if (ig.menuItemEx("Copy values", null, false, true)) @field(self.copied, name) = document.scene.get(primary, component).?.*;
    if (ig.menuItemEx("Paste values", null, false, shared and @field(self.copied, name) != null)) {
        for (document.selection.uuids()) |uuid| if (document.scene.get(uuid, component)) |value| {
            value.* = @field(self.copied, name).?;
        };
    }
    ig.separator();
    // Every entity has a tag and a transform: neither is removed.
    if (ig.menuItemEx("Remove", null, false, component != .tag and component != .transform)) keep.* = false;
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
        .{ "environment", icons.environment },    .{ "prefab", icons.prefab },
        .{ "parent", icons.parent },
    };
    inline for (pairs) |pair| if (comptime std.mem.eql(u8, pair[0], name)) return pair[1];
    return icons.entity;
}

/// The selection's parent, as a list of every entity it may have: none — the world — or any entity but
/// one selected or below one, which would close a cycle. Choosing one moves the selection under it,
/// each kept where it is (`Document.reparent`). Shows the primary's.
fn pickParent(document: *Document, primary: engine.asset.EntityUuid) !void {
    const none = "None (the world)";
    var preview_buffer: [engine.entities.Tag.capacity:0]u8 = undefined;
    const current = document.scene.get(primary, .parent);
    const preview: [:0]const u8 = if (current) |above|
        (if (document.scene.get(above.*, .tag)) |tag| imgui.c_string.terminate(&preview_buffer, tag.text()) else "(an entity the scene lacks)")
    else
        none;
    // Label first, as every field below is, the list filling the rest of the row.
    ig.alignTextToFramePadding();
    ig.textDisabled(icons.parent ++ "  Parent");
    ig.sameLine();
    ig.setNextItemWidth(-std.math.floatMin(f32));
    if (!ig.beginCombo("##parent", preview.ptr, .{})) return;
    defer ig.endCombo();
    if (ig.selectableEx(none, current == null, .{}, .{ .x = 0, .y = 0 })) return document.reparent(document.selection.uuids(), null);
    for (document.scene.uuids()) |uuid| {
        if (document.selection.contains(uuid) or document.selection.containsAncestorOf(&document.hierarchy, uuid)) continue;
        var label: [64]u8 = undefined;
        const tag = if (document.scene.get(uuid, .tag)) |t| t.text() else "(untagged)";
        const text = std.fmt.bufPrintSentinel(&label, "{s}##{f}", .{ tag, uuid }, 0) catch continue;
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
        "An empty tag; remove the component instead. The scene will not save."
    else if (engine.scene.findTagOwner(&document.scene, tag, primary) != null)
        "Another entity has this tag, and a tag is one entity's. The scene will not save."
    else
        return;
    ig.textColored(theme.error_text, "%s", why.ptr);
}

/// The prefab every selected entity is an instance of, or `null` when they are not all of one.
fn findSharedPrefab(document: *Document) ?engine.asset.PrefabHandle {
    var shared: ?engine.asset.PrefabHandle = null;
    for (document.selection.uuids()) |uuid| {
        const handle = (document.scene.get(uuid, .prefab) orelse return null).*;
        if (shared) |first| if (!first.eql(handle)) return null;
        shared = handle;
    }
    return shared;
}

/// Whether `component` comes from the prefab on every selected entity.
fn isAllFromPrefab(document: *Document, comptime component: Scene.Component) bool {
    if (document.selection.count() == 0) return false;
    for (document.selection.uuids()) |uuid| {
        if (!instances.isFromPrefab(&document.scene, &document.prefabs, uuid, component)) return false;
    }
    return true;
}

/// Whether `component` is an override of the prefab's on every selected entity.
fn isAllOverride(document: *Document, comptime component: Scene.Component) bool {
    if (document.selection.count() == 0) return false;
    for (document.selection.uuids()) |uuid| {
        if (!instances.isOverride(&document.scene, &document.prefabs, uuid, component)) return false;
    }
    return true;
}

/// Whether every selected entity has `component`, some do, or none.
fn selectionHas(document: *Document, comptime component: Scene.Component) enum { all, some, none } {
    var with: usize = 0;
    for (document.selection.uuids()) |uuid| {
        if (document.scene.has(uuid, component)) with += 1;
    }
    if (with == 0) return .none;
    return if (with == document.selection.count()) .all else .some;
}

/// Make `target` what an edit made of another value: every leaf of `after` that differs from
/// `before` is copied, and nothing else. How one edit applies to every selected entity — move one
/// along X, and each moves to that X while keeping its own Y, as in Unity — rather than making them
/// all copies of the one edited.
///
/// A leaf is a scalar, an enum, a string, a uuid or a bounded list — a vector or a colour is walked,
/// so one axis or one channel carries alone. A union whose variant changed, or whose variant the
/// target does not have, is copied whole; so is an optional turned on or off. Values compare by
/// `eql`, so an unchanged name with a different undefined tail is no change.
fn copyChanged(comptime T: type, before: *const T, after: *const T, target: *T) void {
    if (comptime isLeaf(T)) {
        if (!engine.entities.eql(T, before.*, after.*)) target.* = after.*;
        return;
    }
    switch (@typeInfo(T)) {
        .@"struct" => |info| inline for (info.field_names, info.field_attrs) |field_name, attrs| {
            if (attrs.@"comptime") continue;
            copyChanged(@FieldType(T, field_name), &@field(before, field_name), &@field(after, field_name), &@field(target, field_name));
        },
        .@"union" => {
            if (engine.entities.eql(T, before.*, after.*)) return;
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
            } else if (!engine.entities.eql(T, before.*, after.*)) target.* = after.*;
        },
        .array => |info| for (before, after, target) |*b, *a, *t| copyChanged(info.child, b, a, t),
        else => comptime unreachable,
    }
}

/// Copied whole by `copyChanged`: no fields worth carrying one at a time.
fn isLeaf(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .@"struct" => utils.isBoundedString(T) or utils.isBoundedArray(T) or utils.isUuid(T) or std.meta.hasFn(T, "jsonStringify"),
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
