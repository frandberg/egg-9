//! What the Inspector shows with nothing selected in a scene, the Scene panel: the scene's settings
//! (`engine.scene2d.Settings`, `engine.scene3d.Settings`) — what it has one of, each part under a header of
//! its own — and its collections. Edited in place, inside the frame's history session, so each edit is one
//! undo step. A prefab has no settings, and no panel.

const std = @import("std");
const engine = @import("egg-9");
const imgui = @import("imgui_integration");
const document_file = @import("../document/document.zig");
const SceneDrawing2D = @import("../scene_view2d/SceneDrawing2D.zig");
const Widgets = @import("widgets.zig").Widgets;
const icons = @import("../ui/icons.zig");
const theme = @import("../ui/theme.zig");

const ig = imgui.ig;
const Format = @import("asset").scene.Format;

const ScenePanel = @This();

/// The collection being renamed, and the name being typed for it.
renaming_collection: ?usize = null,
collection_text: [64:0]u8 = @splat(0),
/// The rename field takes the keyboard the frame after it opens.
collection_focus: bool = false,

/// The settings and collections of `document`, a scene of `format`, its pickers through `widgets`. A
/// backdrop the edit view could not draw says why (`drawing`).
pub fn show(self: *ScenePanel, comptime format: Format, document: *document_file.Document(format), widgets: *Widgets, drawing: *const SceneDrawing2D) void {
    For(format).show(self, document, widgets, drawing);
}

fn For(comptime format: Format) type {
    return struct {
        const Document = document_file.Document(format);

        fn show(self: *ScenePanel, document: *Document, widgets: *Widgets, drawing: *const SceneDrawing2D) void {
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
        fn showCollections(self: *ScenePanel, document: *Document) void {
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
    };
}
