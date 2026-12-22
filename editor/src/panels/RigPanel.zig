//! The Rig panel: a rig document in a tab of its own (`editor/CLAUDE.md`, the rig document) — its
//! bones as a tree on the left, the rig drawn in the middle (`RigView`), and on the right what the
//! selected bone is and holds, the slots' draw order, the test poses, the reference images and the
//! teaching aids' measures. A line over them says whether the rig is built at rest or posed, and what the
//! rest is.
//!
//! **Its own selection and history**: the bones it edits are the rig document's, not the scene's, so its
//! tree and its properties are its own rather than the Hierarchy and the Inspector — those are the
//! scene's, open beside it. A panel as any other: it is handed `*Commands` and asks, and edits the
//! document inside the frame's session.

const std = @import("std");
const engine = @import("egg-9");
const imgui = @import("imgui_integration");
const RigDocument = @import("../rig_document/RigDocument.zig");
const RigView = @import("../rig_view/RigView.zig");
const starter = @import("../rig_document/starter.zig");
const RegistryIndex = @import("../assets/RegistryIndex.zig");
const Commands = @import("../ui/Commands.zig");
const panels = @import("../ui/panels.zig");
const payload_kinds = @import("../ui/payload_kinds.zig");
const theme = @import("../ui/theme.zig");
const icons = @import("../ui/icons.zig");

const ig = imgui.ig;
const Rig = engine.asset.Rig;

const RigPanel = @This();

/// A bone dragged in the tree: its index.
const bone_payload = "EGG9_RIG_BONE";

/// The name being typed for the selected bone, and which bone it is for.
name: [64:0]u8 = @splat(0),
name_for: ?usize = null,
/// Whether the panel, or a window inside it, had the focus this frame: what the commands act on while
/// it does (`Application.rig_front`).
focused: bool = false,
/// The name field takes the keyboard next frame: Rename asked for.
focus_name: bool = false,

/// The panel. `open` false once its close button is pressed, which closes the rig.
pub fn show(self: *RigPanel, gui: *imgui.Gui, document: *RigDocument, view: *RigView, commands: *Commands, registry_index: *const RegistryIndex, owned: *engine.AssetSet, dt: f32, open: *bool) RigView.ShowError!void {
    ig.setNextWindowSize(.{ .x = 900, .y = 600 }, .first_use_ever);
    // Its title is its window's id, which the layout docks by: the rig is named inside.
    const shown = ig.begin(panels.title(.rig), open, .{ .no_scroll_with_mouse = true, .no_scrollbar = true });
    defer ig.end();
    self.focused = ig.isWindowFocused(.{ .child_windows = true });
    if (!shown) return;

    try self.showBar(document, view, commands);
    const font = ig.getFontSize();
    if (ig.beginChild("##bones", .{ .x = 13 * font, .y = 0 }, .{ .resize_x = true, .borders = true }, .{})) try self.showBones(document, commands);
    ig.endChild();
    ig.sameLine();
    const properties_width = 21 * font;
    const avail = ig.getContentRegionAvail();
    ig.pushStyleVarImVec2(.window_padding, .{ .x = 0, .y = 0 });
    if (ig.beginChild("##view", .{ .x = @max(avail.x - properties_width - ig.getStyle().?.item_spacing.x, 50), .y = 0 }, .{}, imgui.Viewport.window_flags)) try view.show(gui, document, owned, dt);
    ig.endChild();
    ig.popStyleVar();
    ig.sameLine();
    if (ig.beginChild("##properties", .{ .x = 0, .y = 0 }, .{ .borders = true }, .{})) try self.showProperties(document, view, commands, registry_index);
    ig.endChild();
}

/// What the rig is being made as: built at rest, or posed to test it — and what the rest is.
fn showBar(self: *RigPanel, document: *RigDocument, view: *const RigView, commands: *Commands) std.mem.Allocator.Error!void {
    _ = self;
    var name_buffer: [96]u8 = undefined;
    ig.text("%s", (std.fmt.bufPrintSentinel(&name_buffer, "{s}  {s}{s}", .{ icons.rig, document.findName(), if (document.isDirty()) " (unsaved)" else "" }, 0) catch @as([:0]const u8, "")).ptr);
    ig.sameLine();
    if (ig.radioButton("Build", document.mode == .build)) commands.ask(.rig_build);
    ig.setItemTooltip("Build the rest pose: bones, shapes and draw order");
    ig.sameLine();
    if (ig.radioButton("Pose", document.mode == .pose)) commands.ask(.rig_pose);
    ig.setItemTooltip("Turn bones and drag hands and feet to test the proportions; the rest stays as built");
    ig.sameLine();
    var linked = document.authoring.link_sides;
    if (ig.checkbox("Link sides", &linked)) commands.ask(.link_sides);
    ig.setItemTooltip(Commands.spec(.link_sides).tooltip.?);
    ig.sameLine();
    commands.iconButton(.add_bone);
    ig.sameLine();
    commands.iconButton(.rig_rest);
    ig.sameLine();
    commands.iconButton(.save_pose);
    switch (document.mode) {
        .build => ig.textDisabled("The rest pose is what every clip is relative to: side view, an A-pose with the arms 20 to 30 degrees forward, not a T-pose."),
        .pose => ig.textDisabled("Posing tests the proportions: drag a bone to turn it, a hand or a foot to reach, the root's joint to crouch. The rest stays as built."),
    }
    if (view.problem) |problem| ig.textColored(theme.error_text, "Not drawn as it is now: %s", @errorName(problem).ptr);
    // Asked here, in the tab, not by a dialog that stops everything: saving waits for the answer.
    if (document.changed_on_disk) {
        ig.textColored(theme.error_text, "The rig's files changed on disk while it has unsaved changes; nothing is saved until you choose.");
        if (ig.button("Reload from disk")) try document.reloadFromDisk();
        ig.setItemTooltip("Read the files again, dropping the changes made here");
        ig.sameLine();
        if (ig.button("Keep mine")) _ = try document.keepMine();
        ig.setItemTooltip("Write the changes made here over the files on disk");
    }
    if (document.authoring_refused) |refused| {
        ig.textColored(theme.error_text, "Its editor file could not be read (%s), so its poses and references are not shown, and it is left as it is.", @errorName(refused).ptr);
        if (ig.button("Write over it")) _ = try document.overwriteAuthoring();
        ig.setItemTooltip("Save what the editor holds now in its place: the poses and references it held are lost");
    }
}

/// The bones as a tree: a click selects, a drag onto another bone hangs it there, onto the space
/// below the rows makes it a root.
fn showBones(self: *RigPanel, document: *RigDocument, commands: *Commands) std.mem.Allocator.Error!void {
    _ = self;
    commands.iconButton(.add_bone);
    ig.sameLine();
    commands.iconButton(.delete);
    ig.separator();
    for (document.rig.bones, 0..) |bone, index| {
        if (bone.parent == null) try showTreeRow(document, index);
    }
    // The space below the rows: a bone dropped there becomes a root.
    const avail = ig.getContentRegionAvail();
    _ = ig.invisibleButton("##below", .{ .x = @max(avail.x, 1), .y = @max(avail.y, 20) }, .{});
    if (ig.isItemClicked()) document.selected = null;
    if (ig.beginDragDropTarget()) {
        defer ig.endDragDropTarget();
        if (imgui.payload.accept(u32, bone_payload)) |dragged| try reparent(document, dragged, null);
    }
}

fn showTreeRow(document: *RigDocument, index: usize) std.mem.Allocator.Error!void {
    const bone = document.rig.bones[index];
    var has_children = false;
    for (document.rig.bones) |each| {
        if (each.parent) |parent| if (std.mem.eql(u8, parent, bone.name)) {
            has_children = true;
            break;
        };
    }
    ig.pushIDInt(@intCast(index));
    defer ig.popID();
    var label: [80]u8 = undefined;
    const text = std.fmt.bufPrintSentinel(&label, "{s}", .{bone.name}, 0) catch "bone";
    const open = ig.treeNodeEx(text, .{
        .selected = document.selected == index,
        .open_on_arrow = true,
        .default_open = true,
        .leaf = !has_children,
        .span_avail_width = true,
        .draw_lines_to_nodes = true,
    });
    if (ig.isItemClicked() and !ig.isItemToggledOpen()) document.selected = index;
    if (ig.beginDragDropSource(.{})) {
        imgui.payload.offer(bone_payload, @as(u32, @intCast(index)));
        ig.text("%s", text.ptr);
        ig.endDragDropSource();
    }
    if (ig.beginDragDropTarget()) {
        defer ig.endDragDropTarget();
        if (imgui.payload.accept(u32, bone_payload)) |dragged| try reparent(document, dragged, index);
    }
    if (!open) return;
    defer ig.treePop();
    // Indices into the bones as they are now: a drop above reorders them, and the rows show again next
    // frame.
    for (document.rig.bones, 0..) |child, at| {
        const parent = child.parent orelse continue;
        if (std.mem.eql(u8, parent, bone.name) and at != index) try showTreeRow(document, at);
    }
}

/// `dragged` hung from `parent`; one refused is said in the status line by the document.
fn reparent(document: *RigDocument, dragged: u32, parent: ?usize) std.mem.Allocator.Error!void {
    if (dragged >= document.rig.bones.len) return;
    document.reparent(dragged, parent) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        error.BoneParentCycle, error.BoneParentNotRigid, error.RigWouldBeRefused => {},
    };
}

/// The selected bone and its part, then what is the whole rig's: the draw order, the poses, the
/// references and the teaching aids.
fn showProperties(self: *RigPanel, document: *RigDocument, view: *const RigView, commands: *Commands, registry_index: *const RegistryIndex) RigView.ShowError!void {
    if (document.selected) |bone| {
        try self.showBone(document, view, bone);
        // A reparent above may have moved the bone in the list: its index now.
        if (document.selected) |now| try showPart(document, now);
    } else ig.textDisabled("Click a bone in the view or the tree to select it.");
    showDrawOrder(document);
    try showPoses(document, commands);
    try showReferences(document, registry_index);
    showTeaching(document);
}

fn showBone(self: *RigPanel, document: *RigDocument, view: *const RigView, index: usize) RigView.ShowError!void {
    ig.separatorText("Bone");
    // The name typed is applied when the field is left or Enter pressed; refused, the bone keeps its own.
    if (self.name_for != index) {
        _ = imgui.c_string.terminate(&self.name, document.rig.bones[index].name);
        self.name_for = index;
    }
    ig.setNextItemWidth(-1);
    if (self.focus_name) {
        ig.setKeyboardFocusHere();
        self.focus_name = false;
    }
    const entered = ig.inputText("##name", &self.name[0], self.name.len + 1, .{ .enter_returns_true = true });
    if (entered or ig.isItemDeactivatedAfterEdit()) {
        const typed = std.mem.sliceTo(&self.name, 0);
        document.rename(index, typed) catch |err| switch (err) {
            error.OutOfMemory => |e| return e,
            error.BoneNameTaken => document.status.set("another bone is named {s}", .{typed}),
            error.BoneNameEmpty, error.BoneNameNotUtf8 => document.status.set("a bone needs a name", .{}),
        };
    }
    if (!ig.isItemActive()) _ = imgui.c_string.terminate(&self.name, document.rig.bones[index].name);
    const bone = &document.bones()[index];
    // The parent, among the bones not under this one.
    var parent_label: [80]u8 = undefined;
    const parent_text = if (bone.parent) |parent| std.fmt.bufPrintSentinel(&parent_label, "{s}", .{parent}, 0) catch "?" else "None";
    if (ig.beginCombo("Parent", parent_text.ptr, .{})) {
        defer ig.endCombo();
        if (ig.selectableEx("None", bone.parent == null, .{}, .{ .x = 0, .y = 0 })) try reparent(document, @intCast(index), null);
        for (document.rig.bones, 0..) |each, at| {
            if (document.isUnder(at, index)) continue;
            var label: [80]u8 = undefined;
            const text = std.fmt.bufPrintSentinel(&label, "{s}##{d}", .{ each.name, at }, 0) catch continue;
            if (ig.selectableEx(text, bone.parent != null and std.mem.eql(u8, bone.parent.?, each.name), .{}, .{ .x = 0, .y = 0 })) try reparent(document, @intCast(index), at);
        }
    }
    const worlds = try document.allocator.alloc(engine.math.Mat4f, document.rig.bones.len);
    defer document.allocator.free(worlds);
    document.computeRestWorlds(worlds);
    switch (document.mode) {
        .build => {
            _ = ig.dragFloatEx("X", &bone.x, 0.25, 0, 0, "%.2f", .{});
            _ = ig.dragFloatEx("Y", &bone.y, 0.25, 0, 0, "%.2f", .{});
            var world = @import("../rig_document/angles.zig").findWorldAngle(worlds[index]);
            if (ig.dragFloatEx("World angle", &world, 0.5, 0, 0, "%.1f°", .{})) try document.setWorldAngle(index, world);
            ig.setItemTooltip("Which way it points in the rig: 0 right, 90 up, -90 down");
            _ = ig.dragFloatEx("To parent", &document.bones()[index].rotation, 0.5, 0, 0, "%.1f°", .{});
            ig.setItemTooltip("Its turn from its parent's: what the file stores and a clip turns from");
            _ = ig.dragFloatEx("Length", &document.bones()[index].length, 0.25, 0, 10000, "%.2f", .{ .clamp_on_input = true });
        },
        .pose => {
            var turn = document.findTurn(index);
            if (ig.dragFloatEx("Turn from rest", &turn, 0.5, 0, 0, "%.1f°", .{})) try document.setTurn(index, turn);
            if (index < view.shown.items.len) {
                const shown = view.shown.items[index];
                const posed = std.math.radiansToDegrees(std.math.atan2(shown.end.y - shown.start.y, shown.end.x - shown.start.x));
                ig.text("World angle as posed  %.1f°", posed);
            }
            if (document.findParent(index) == null) {
                _ = ig.dragFloat2Ex("Root moved", &document.authoring.pose.root, 0.25, 0, 0, "%.1f", .{});
                ig.setItemTooltip("How far the roots are moved from where they rest: a crouch");
            }
        },
    }
}

fn showPart(document: *RigDocument, bone: usize) RigView.ShowError!void {
    ig.separatorText("Part");
    // What the bone's first slot shows: any of the rig's parts, a sprite kept beside a shape included.
    if (document.findSlot(bone)) |slot| {
        const shown = document.rig.slots[slot].attachment;
        var shown_label: [80]u8 = undefined;
        const shown_text = std.fmt.bufPrintSentinel(&shown_label, "{s}", .{shown orelse "nothing"}, 0) catch @as([:0]const u8, "?");
        if (ig.beginCombo("Shows", shown_text.ptr, .{})) {
            defer ig.endCombo();
            if (ig.selectableEx("Nothing", shown == null, .{}, .{ .x = 0, .y = 0 })) document.setShown(slot, null);
            for (document.rig.attachments, 0..) |attachment, at| {
                var label: [96]u8 = undefined;
                const text = std.fmt.bufPrintSentinel(&label, "{s}  ({s})##{d}", .{ attachment.name, if (attachment.shape != null) "shape" else "sprite", at }, 0) catch continue;
                if (ig.selectableEx(text, shown != null and std.mem.eql(u8, shown.?, attachment.name), .{}, .{ .x = 0, .y = 0 })) document.setShown(slot, at);
            }
        }
        ig.setItemTooltip("Which of the rig's parts the bone's slot shows; the others stay, to be shown again");
    }
    const shape = document.findShape(bone) orelse {
        if (ig.button("Show a new shape")) try document.addShape(bone);
        ig.setItemTooltip("A capsule along the bone, kept as long as it, shown by its slot; a sprite it showed stays among the parts");
        return;
    };
    const kinds = [_][:0]const u8{ "rounded box", "ellipse" };
    if (ig.beginCombo("Shape", kinds[@backingInt(shape.kind)].ptr, .{})) {
        defer ig.endCombo();
        for (kinds, 0..) |label, at| if (ig.selectableEx(label, @backingInt(shape.kind) == at, .{}, .{ .x = 0, .y = 0 })) {
            shape.kind = @fromBackingInt(@intCast(at));
            // An ellipse has no corners to round.
            if (shape.kind == .ellipse) shape.roundness = null;
        };
    }
    _ = ig.dragFloatEx("Length##shape", &shape.length, 0.25, 0, 10000, "%.2f", .{ .clamp_on_input = true });
    ig.setItemTooltip("Kept as long as its bone while the two are the same");
    _ = ig.dragFloat2Ex("Widths", &shape.widths, 0.1, 0.1, 10000, "%.1f", .{ .clamp_on_input = true });
    ig.setItemTooltip("How wide it is at the joint, then at the end: a taper");
    _ = ig.dragFloat2Ex("Overlaps", &shape.overlaps, 0.1, 0, 10000, "%.1f", .{ .clamp_on_input = true });
    ig.setItemTooltip("How far it reaches past the joint and past the end, so a bent joint shows no gap");
    if (shape.kind == .rounded) {
        var roundness = shape.roundness orelse 1;
        if (ig.sliderFloatEx("Roundness", &roundness, 0, 1, "%.2f", .{})) shape.roundness = roundness;
    }
    const channels = shape.readColor();
    var rgb: [3]f32 = .{ @as(f32, @floatFromInt(channels[0])) / 255, @as(f32, @floatFromInt(channels[1])) / 255, @as(f32, @floatFromInt(channels[2])) / 255 };
    if (ig.colorEdit3("Color", &rgb, .{})) try document.setShapeColor(shape, rgb);
    if (document.findSlot(bone)) |slot| if (document.findGroupSlot(slot)) |entry| {
        var far = entry.tone < 1;
        if (ig.checkbox("Far side (darker)", &far)) entry.tone = if (far) starter.far_tone else 1;
        ig.setItemTooltip("Toned darker in its group, as a limb behind the body is");
    };
    if (ig.smallButton("Remove the shape")) document.removeShape(bone);
}

/// The slots in the order they are drawn, the back first: moved one place up or down.
fn showDrawOrder(document: *RigDocument) void {
    if (!ig.collapsingHeader("Draw order", .{ .default_open = true })) return;
    ig.textDisabled("Back at the top, front at the bottom.");
    for (document.rig.slots, 0..) |slot, index| {
        ig.pushIDInt(@intCast(index));
        defer ig.popID();
        if (ig.arrowButton("##up", .up)) document.moveSlot(index, false);
        ig.sameLine();
        if (ig.arrowButton("##down", .down)) document.moveSlot(index, true);
        ig.sameLine();
        var label: [80]u8 = undefined;
        const text = std.fmt.bufPrintSentinel(&label, "{s}", .{slot.name}, 0) catch continue;
        const bone = document.rig.findBone(slot.bone);
        if (ig.selectableEx(text, bone != null and document.selected == bone, .{}, .{ .x = 0, .y = 0 })) document.selected = bone;
    }
}

fn showPoses(document: *RigDocument, commands: *Commands) RigView.ShowError!void {
    if (!ig.collapsingHeader("Test poses", .{ .default_open = true })) return;
    commands.menuItem(.rig_rest);
    commands.menuItem(.save_pose);
    var remove: ?usize = null;
    for (document.authoring.poses, 0..) |pose, index| {
        ig.pushIDInt(@intCast(index));
        defer ig.popID();
        var label: [80]u8 = undefined;
        const text = std.fmt.bufPrintSentinel(&label, "{s}", .{pose.name}, 0) catch continue;
        if (ig.smallButton("Show")) try document.applyPose(index);
        ig.sameLine();
        if (ig.smallButton(icons.delete)) remove = index;
        ig.sameLine();
        ig.text("%s", text.ptr);
    }
    if (remove) |index| try document.removePose(index);
}

fn showReferences(document: *RigDocument, registry_index: *const RegistryIndex) RigView.ShowError!void {
    if (!ig.collapsingHeader("Reference images", .{ .default_open = true })) return;
    ig.textDisabled("A texture of the project's under the rig: register an image as a texture, then pick it here or drop it from the Assets panel.");
    var remove: ?usize = null;
    for (document.references(), 0..) |*reference, index| {
        ig.pushIDInt(@intCast(index));
        defer ig.popID();
        const handle = engine.asset.TextureHandle.parse(reference.texture) catch null;
        const entry = if (handle) |h| RegistryIndex.find(RegistryIndex.Texture, registry_index.textures, h) else null;
        _ = ig.checkbox("##shown", &reference.shown);
        ig.sameLine();
        var label: [80]u8 = undefined;
        ig.text("%s", (std.fmt.bufPrintSentinel(&label, "{s}", .{if (entry) |e| e.name else reference.texture}, 0) catch @as([:0]const u8, "?")).ptr);
        ig.sameLine();
        if (ig.smallButton(icons.delete)) remove = index;
        _ = ig.sliderFloatEx("Opacity", &reference.opacity, 0, 1, "%.2f", .{});
        _ = ig.dragFloatEx("Scale", &reference.scale, 0.005, 0.01, 100, "%.3f", .{ .clamp_on_input = true });
        var place: [2]f32 = .{ reference.x, reference.y };
        if (ig.dragFloat2Ex("Position", &place, 0.5, 0, 0, "%.1f", .{})) {
            reference.x = place[0];
            reference.y = place[1];
        }
    }
    if (remove) |index| try document.removeReference(index);
    if (ig.beginCombo("Add", "a texture…", .{})) {
        defer ig.endCombo();
        if (registry_index.textures.len == 0) ig.textDisabled("The registry lists no textures.");
        for (registry_index.textures, 0..) |texture, at| {
            ig.pushIDInt(@intCast(at));
            defer ig.popID();
            if (ig.selectableEx(texture.name, false, .{}, .{ .x = 0, .y = 0 })) try document.addReference(texture.handle);
        }
    }
    if (ig.beginDragDropTarget()) {
        defer ig.endDragDropTarget();
        if (imgui.payload.accept(engine.asset.TextureHandle, payload_kinds.texture)) |handle| try document.addReference(handle);
    }
}

fn showTeaching(document: *RigDocument) void {
    if (!ig.collapsingHeader("Teaching", .{ .default_open = true })) return;
    var measured = document.authoring.head_height == null;
    if (ig.checkbox("Head from the head bone", &measured)) document.authoring.head_height = if (measured) null else document.findHeadHeight() orelse 30;
    ig.setItemTooltip("The ruler counts the figure's height in heads: the shape on the bone named head, or a height set here");
    if (document.authoring.head_height) |*height| {
        _ = ig.dragFloatEx("Head height", height, 0.25, 1, 10000, "%.1f", .{ .clamp_on_input = true });
    }
    _ = ig.sliderFloatEx("Preview size", &document.authoring.preview_scale, 0.1, 2, "%.2f", .{});
    ig.setItemTooltip("Screen points per rig pixel in the previews: about the size the game shows the figure");
}
