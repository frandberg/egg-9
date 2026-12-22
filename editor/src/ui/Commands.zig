//! Every action the editor offers, defined once: its label, its keys, when it can be done and what it
//! does. The menu bar, the toolbar, the shortcuts, the panels' context menus and the command palette all
//! draw from here, so an action is enabled the same wherever it is offered and a new one is one entry.
//!
//! **Panels ask; the application acts.** A panel never takes the application: it is handed this, which
//! holds each command's state for the frame — whether it is enabled, checked, what it is called — and
//! a queue a panel adds to. The application runs what was asked once the panels are drawn
//! (`runAsked`), inside the frame's history session, so an action from a context menu is one undo step
//! like any other edit.
//!
//! **What acts on the document in front acts on the rig while its tab is in front** (`findForRig`):
//! Save, Revert, Undo, Redo, Delete, Rename and Frame are the rig's then, and the scene's own edits are
//! off; the rig's own commands are offered whenever a rig is open.
//!
//! **Four rules decide when, and nothing else** (`editor/CLAUDE.md`, commands). An action that edits
//! the scene (`Spec.edits`) is off while the game plays, wherever it is offered. An action that is a
//! scene's alone (`Spec.only_scene`) — moving to the top, saving a selection as a prefab, making a
//! scene, playing, painting, opening a project — is off while a prefab is edited, whose entities hang
//! from one root. An action that is a 2D scene's alone (`Spec.only_2d`) is off while a 3D one is
//! edited. And while the game plays, or a text field has the keyboard, a key reaches an action only if it says so (`Spec.keys_in_play`,
//! `Spec.keys_in_text`): otherwise those keys are the game's, or the field's own undo, clipboard and
//! letters.

const std = @import("std");
const builtin = @import("builtin");
const engine = @import("egg-9");
const imgui = @import("imgui_integration");
const Application = @import("../Application.zig");
const ViewOptions = @import("ViewOptions.zig");
const document_file = @import("../document/document.zig");
const Format = @import("asset").scene.Format;
const clipboard = @import("../document/clipboard.zig");
const icons = @import("icons.zig");
const SceneView2D = @import("../scene_view2d/SceneView2D.zig");

const ig = imgui.ig;

const Commands = @This();

/// Each command's state this frame, as `refresh` found it.
states: std.EnumArray(Id, State) = .initFill(.{}),
/// What was asked this frame — by a key, a menu, a button — run after the panels (`runAsked`).
asked: engine.utils.BoundedArray(Id, 16) = .{},

pub const Id = enum {
    save,
    revert,
    undo,
    redo,
    cut,
    copy,
    paste,
    duplicate,
    delete,
    select_all,
    frame_selection,
    new_entity,
    new_child,
    rename,
    unparent,
    play,
    pause,
    step,
    restart_play,
    move_tool,
    rotate_tool,
    scale_tool,
    local_axes,
    grid,
    snap,
    colliders,
    lighting,
    brush,
    command_palette,
    new_scene_2d,
    new_scene_3d,
    new_prefab,
    new_animator,
    save_as_prefab,
    new_collection,
    back_to_scene,
    reset_layout,
    imgui_demo,
    run_game,
    export_game,
    new_project,
    open_project,
    new_rig,
    add_bone,
    rig_build,
    rig_pose,
    rig_rest,
    save_pose,
    link_sides,
    close_rig,
};

/// A key and the modifiers held with it. `ctrl` is Cmd on a Mac, as ImGui maps it there.
pub const Chord = struct {
    key: ig.Key,
    ctrl: bool = false,
    shift: bool = false,

    fn imguiChord(self: Chord) ig.KeyChord {
        var chord: ig.KeyChord = @backingInt(self.key);
        if (self.ctrl) chord |= @backingInt(ig.Key.mod_ctrl);
        if (self.shift) chord |= @backingInt(ig.Key.mod_shift);
        return chord;
    }

    /// As a menu shows it: "Ctrl+Shift+Z", or "Cmd+Shift+Z" on a Mac.
    fn format(self: Chord, buffer: []u8) [:0]const u8 {
        const ctrl = if (builtin.os.tag == .macos) "Cmd+" else "Ctrl+";
        return std.fmt.bufPrintSentinel(buffer, "{s}{s}{s}", .{
            if (self.ctrl) ctrl else "",
            if (self.shift) "Shift+" else "",
            keyName(self.key),
        }, 0) catch "";
    }
};

/// What a command is, apart from the frame: its label, its keys, and the rules (above).
pub const Spec = struct {
    label: [:0]const u8,
    /// Its glyph (`icons`), before its label in a menu and alone on a toolbar button.
    icon: [:0]const u8 = "",
    /// Shown in menus; the first of `chords`.
    chords: []const Chord = &.{},
    /// Changes the scene, so it is off while the game plays.
    edits: bool = false,
    /// A scene's alone, so it is off while a prefab is edited: it moves an entity to the top, where a
    /// prefab has only its root, makes a prefab or a scene, plays, paints, or opens another project.
    only_scene: bool = false,
    /// A 2D scene's alone, so it is off while a 3D one is edited: it paints a tilemap, or makes or saves
    /// a prefab — a 2D scene's.
    only_2d: bool = false,
    /// Its keys work while the game plays: the play keys, and Save.
    keys_in_play: bool = false,
    /// Its keys work while a text field has the keyboard — only keys no field uses.
    keys_in_text: bool = false,
    /// What a hover over it explains, where a label alone does not.
    tooltip: ?[:0]const u8 = null,
};

pub fn spec(id: Id) Spec {
    return switch (id) {
        .save => .{ .label = "Save", .icon = icons.save, .chords = &.{.{ .key = .s, .ctrl = true }}, .keys_in_play = true, .keys_in_text = true },
        .revert => .{ .label = "Revert", .icon = icons.revert, .edits = true, .tooltip = "Throw away the changes and read the file again" },
        .undo => .{ .label = "Undo", .icon = icons.undo, .chords = &.{.{ .key = .z, .ctrl = true }}, .edits = true },
        .redo => .{ .label = "Redo", .icon = icons.redo, .chords = &.{ .{ .key = .z, .ctrl = true, .shift = true }, .{ .key = .y, .ctrl = true } }, .edits = true },
        .cut => .{ .label = "Cut", .icon = icons.cut, .chords = &.{.{ .key = .x, .ctrl = true }}, .edits = true },
        .copy => .{ .label = "Copy", .icon = icons.copy, .chords = &.{.{ .key = .c, .ctrl = true }} },
        .paste => .{ .label = "Paste", .icon = icons.paste, .chords = &.{.{ .key = .v, .ctrl = true }}, .edits = true },
        .duplicate => .{ .label = "Duplicate", .icon = icons.duplicate, .chords = &.{.{ .key = .d, .ctrl = true }}, .edits = true },
        .delete => .{ .label = "Delete", .icon = icons.delete, .chords = &.{ .{ .key = .delete }, .{ .key = .backspace } }, .edits = true, .tooltip = "Delete the selection and everything under it" },
        .select_all => .{ .label = "Select all", .chords = &.{.{ .key = .a, .ctrl = true }} },
        .new_collection => .{ .label = "New collection…", .icon = icons.collection, .edits = true, .only_scene = true, .tooltip = "Make a collection, the selected entities its first" },
        .frame_selection => .{ .label = "Frame selection", .icon = icons.frame, .chords = &.{.{ .key = .f }}, .tooltip = "Center the view on the selection, zooming out until it fits" },
        .new_entity => .{ .label = "New entity", .icon = icons.add, .chords = &.{.{ .key = .n, .ctrl = true, .shift = true }}, .edits = true },
        .new_child => .{ .label = "New child", .icon = icons.add, .edits = true, .tooltip = "Add an entity under the selected one" },
        .rename => .{ .label = "Rename", .icon = icons.tag, .chords = &.{.{ .key = .f2 }}, .edits = true, .tooltip = "Retag the selected entity: the name code finds it by" },
        .unparent => .{ .label = "Move to the top", .icon = icons.unparent, .edits = true, .only_scene = true, .tooltip = "Take the selection out of its parents, keeping it where it is" },
        .play => .{ .label = "Play", .icon = icons.play, .chords = &.{.{ .key = .f5 }}, .keys_in_play = true, .keys_in_text = true, .only_scene = true },
        .pause => .{ .label = "Pause", .icon = icons.pause, .chords = &.{.{ .key = .f6 }}, .keys_in_play = true, .keys_in_text = true },
        .step => .{ .label = "Step", .icon = icons.step, .chords = &.{.{ .key = .f10 }}, .keys_in_play = true, .keys_in_text = true, .tooltip = "Run one update of the paused game" },
        .restart_play => .{ .label = "Restart play", .icon = icons.restart, .chords = &.{.{ .key = .f5, .ctrl = true }}, .keys_in_play = true, .keys_in_text = true, .only_scene = true, .tooltip = "Stop and play again: the game's state from its start, on its current code" },
        .move_tool => .{ .label = "Move", .icon = icons.move, .chords = &.{.{ .key = .w }} },
        .rotate_tool => .{ .label = "Rotate", .icon = icons.rotate, .chords = &.{.{ .key = .e }} },
        .scale_tool => .{ .label = "Scale", .icon = icons.scale, .chords = &.{.{ .key = .r }} },
        .local_axes => .{ .label = "Local", .icon = icons.local, .chords = &.{.{ .key = .x }}, .tooltip = "Move and rotate along the entity's own axes rather than the world's" },
        .grid => .{ .label = "Grid", .icon = icons.grid, .chords = &.{.{ .key = .g }} },
        .snap => .{ .label = "Snap", .icon = icons.snap, .chords = &.{.{ .key = .g, .shift = true }}, .tooltip = std.fmt.comptimePrint("Land moves on the grid, rotations on {d} degrees and scales on {d}. Hold {s} to do the opposite.", .{ ViewOptions.rotate_snap, ViewOptions.scale_snap, if (builtin.os.tag == .macos) "Cmd" else "Ctrl" }) },
        .colliders => .{ .label = "Colliders", .icon = icons.colliders, .chords = &.{.{ .key = .c }} },
        .lighting => .{ .label = "Lighting", .icon = icons.lighting, .chords = &.{.{ .key = .l }}, .tooltip = "Light the edit view as the game will: the scene's environment and its lights" },
        .brush => .{ .label = "Tile brush", .icon = icons.brush, .chords = &.{.{ .key = .b }}, .only_scene = true, .only_2d = true, .tooltip = "Paint the selected tilemap" },
        .command_palette => .{ .label = "Command palette", .icon = icons.palette, .chords = &.{.{ .key = .p, .ctrl = true, .shift = true }}, .keys_in_play = true },
        .new_scene_2d => .{ .label = "New 2D scene…", .icon = icons.scene_2d, .edits = true, .only_scene = true, .tooltip = "Make a 2D scene file, register it and open it" },
        .new_scene_3d => .{ .label = "New 3D scene…", .icon = icons.scene_3d, .edits = true, .only_scene = true, .tooltip = "Make a 3D scene file, register it and open it" },
        .new_prefab => .{ .label = "New prefab…", .icon = icons.prefab, .edits = true, .only_2d = true, .tooltip = "Make a prefab file of a root alone, register it and edit it over the 2D scene" },
        .new_animator => .{ .label = "New animator…", .icon = icons.animation, .edits = true, .tooltip = "Make an animator file with nothing in it and register it: an entity's Animation names it, and its inspector edits it" },
        .save_as_prefab => .{ .label = "Save as prefab…", .icon = icons.prefab, .edits = true, .only_scene = true, .only_2d = true, .tooltip = "Make the selected entity and what is under it a prefab, registered, the entity its first instance" },
        .back_to_scene => .{ .label = "Back to the scene", .icon = icons.back, .tooltip = "Leave the prefab for the scene it was opened over" },
        .reset_layout => .{ .label = "Reset layout", .icon = icons.layout },
        .imgui_demo => .{ .label = "ImGui demo" },
        .run_game => .{ .label = "Run game", .icon = icons.run, .chords = &.{.{ .key = .r, .ctrl = true }}, .tooltip = "Build the game as its own program, then run it" },
        .export_game => .{ .label = "Export…", .icon = icons.export_game, .tooltip = "Package the game to ship, into a folder" },
        .new_project => .{ .label = "New project…", .icon = icons.new_project, .only_scene = true, .tooltip = "Make a project, build it and open it here" },
        .open_project => .{ .label = "Open project…", .icon = icons.open_project, .only_scene = true, .tooltip = "Open another project here, built first if it never was" },
        .new_rig => .{ .label = "New rig…", .icon = icons.rig, .edits = true, .tooltip = "Make a rig of a small side-view skeleton in shapes, register it and open it" },
        .add_bone => .{ .label = "Add bone", .icon = icons.add, .edits = true, .tooltip = "A bone at the end of the selected one, or at the root, with a capsule along it" },
        .rig_build => .{ .label = "Build the rest pose", .icon = icons.rest, .tooltip = "Edit the rig as it rests: what every clip is relative to" },
        .rig_pose => .{ .label = "Pose to test", .icon = icons.pose, .tooltip = "Turn bones and drag hands and feet to test the proportions, the rest left as built" },
        .rig_rest => .{ .label = "Back to rest", .icon = icons.rest, .edits = true, .tooltip = "The test pose back at the rest: nothing turned, moved or reached for" },
        .save_pose => .{ .label = "Save pose…", .icon = icons.pose, .edits = true, .tooltip = "Keep the test pose by name beside the rig, to show again" },
        .link_sides => .{ .label = "Link sides", .icon = icons.link, .edits = true, .tooltip = "An edit to a bone ending _l or _r copied to its other side: its place, turn, length and shape" },
        .close_rig => .{ .label = "Close rig", .icon = icons.back, .tooltip = "Close the rig open in the Rig tab, saved first" },
    };
}

/// A command as this frame has it.
pub const State = struct {
    enabled: bool = false,
    /// A toggle's or a mode's: whether it is on. `null` for an action.
    checked: ?bool = null,
    /// Its label now — Play is Stop while the game plays.
    label: [:0]const u8 = "",
};

/// Each command's state, found once at the start of the frame, so everything drawn from it agrees.
/// Asks from the frame before are dropped: what was asked then was run then.
pub fn refresh(self: *Commands, app: *Application) void {
    self.asked.len = 0;
    for (std.enums.values(Id)) |id| {
        var state = find(app, id);
        state.enabled = isOffered(spec(id), state.enabled, app.play.isPlaying(), app.prefab_document != null, app.editing() == .scene3d);
        self.states.set(id, state);
    }
}

/// Ask for `id` to be run once the panels are drawn, if it is enabled. More than the queue holds in
/// one frame is dropped: one gesture asks for one or two.
pub fn ask(self: *Commands, id: Id) void {
    if (!self.states.get(id).enabled) return;
    self.asked.append(id) catch {};
}

pub fn isEnabled(self: *const Commands, id: Id) bool {
    return self.states.get(id).enabled;
}

/// A menu item for `id`: its label, its first key, a check mark for a toggle, grayed when it cannot be
/// done. Chosen, it is asked.
pub fn menuItem(self: *Commands, id: Id) void {
    const state = self.states.get(id);
    var keys: [32]u8 = undefined;
    const shortcut: ?[*:0]const u8 = if (spec(id).chords.len > 0) spec(id).chords[0].format(&keys).ptr else null;
    var label: [64]u8 = undefined;
    const text = std.fmt.bufPrintSentinel(&label, "{s}  {s}", .{ iconOf(id, state), state.label }, 0) catch state.label;
    if (ig.menuItemEx(text, shortcut, state.checked orelse false, state.enabled)) self.ask(id);
    if (spec(id).tooltip) |tooltip| ig.setItemTooltip("%s", tooltip.ptr);
}

/// Its glyph now: Play's is Stop's while the game plays.
fn iconOf(id: Id, state: State) [:0]const u8 {
    return switch (id) {
        .play => if (state.checked orelse false) icons.stop else icons.play,
        .run_game => if (state.checked orelse false) icons.stop else icons.run,
        else => spec(id).icon,
    };
}

/// How wide `iconButton(id)` draws, in pixels: its glyph and the frame's padding.
pub fn iconButtonWidth(self: *const Commands, id: Id) f32 {
    const glyph = iconOf(id, self.states.get(id));
    return ig.calcTextSize(glyph.ptr).x + 2 * ig.getStyle().?.frame_padding.x;
}

/// A toolbar button showing only `id`'s glyph, its label, key and tooltip on hover; drawn pressed while
/// it is checked. Pressed, it is asked.
pub fn iconButton(self: *Commands, id: Id) void {
    const state = self.states.get(id);
    const on = state.checked orelse false;
    if (on) ig.pushStyleColorImVec4(.button, ig.getStyle().?.colors[@backingInt(ig.Col.button_active)]);
    ig.beginDisabled(!state.enabled);
    var label: [48]u8 = undefined;
    const text = std.fmt.bufPrintSentinel(&label, "{s}##{t}", .{ iconOf(id, state), id }, 0) catch state.label;
    if (ig.button(text)) self.ask(id);
    ig.endDisabled();
    if (on) ig.popStyleColor();
    var tooltip: [160]u8 = undefined;
    var keys: [32]u8 = undefined;
    const command = spec(id);
    const chord: []const u8 = if (command.chords.len > 0) command.chords[0].format(&keys) else "";
    const shown: [:0]const u8 = if (chord.len > 0)
        std.fmt.bufPrintSentinel(&tooltip, "{s} ({s})", .{ state.label, chord }, 0) catch state.label
    else
        state.label;
    if (command.tooltip) |explained| {
        ig.setItemTooltip("%s\n%s", shown.ptr, explained.ptr);
    } else ig.setItemTooltip("%s", shown.ptr);
}

/// Ask for every command whose key was pressed, under the rules (above). Routed globally, so a key
/// works whichever panel has the focus.
pub fn readKeys(self: *Commands, app: *Application) void {
    const playing = app.play.isPlaying();
    const typing = ig.getIO().?.want_text_input;
    // While the 3D view is flown, its keys — W, A, S, D, Q, E — move it: only a chord with Ctrl (Cmd)
    // reaches a command.
    const flying = app.editing() == .scene3d and app.view3d.isFlying();
    for (std.enums.values(Id)) |id| {
        const command = spec(id);
        if (!isKeyLive(command, playing, typing)) continue;
        for (command.chords) |chord| {
            if (flying and !chord.ctrl) continue;
            if (ig.shortcut(chord.imguiChord(), .{ .route_global = true })) self.ask(id);
        }
    }
}

/// Whether a command is offered: what the editor's state allows, never an edit while the game plays,
/// never a scene's alone while a prefab is edited, and never a 2D scene's alone while a 3D one is.
fn isOffered(command: Spec, allowed: bool, playing: bool, editing_prefab: bool, editing_3d: bool) bool {
    return allowed and !(command.edits and playing) and !(command.only_scene and editing_prefab) and !(command.only_2d and editing_3d);
}

/// Whether a command's keys reach it: while the game plays they are the game's, and while a text field
/// has the keyboard they are the field's, unless the command says otherwise.
fn isKeyLive(command: Spec, playing: bool, typing: bool) bool {
    if (playing and !command.keys_in_play) return false;
    if (typing and !command.keys_in_text) return false;
    return true;
}

/// Run what was asked this frame, in the order asked.
pub fn runAsked(self: *Commands, app: *Application) (document_file.Document(.scene2d).TreeError || document_file.Document(.scene3d).TreeError || clipboard.WriteError)!void {
    for (self.asked.constSlice()) |id| try run(app, id);
    self.asked.len = 0;
}

/// The state of `id` in the editor as it is: the one place each command's condition is written.
fn find(app: *Application, id: Id) State {
    if (findForRig(app, id)) |state| return state;
    return switch (app.editing()) {
        inline else => |document, format| findIn(format, app, document, id),
    };
}

/// `find` for the rig's own commands, and — while the rig is in front (`Application.rig_front`) — for
/// what acts on the document in front: saved, reverted, undone, deleted and framed on the rig, and the
/// scene's own edits off, since the scene is not what is seen. `null` for a command the scene decides.
fn findForRig(app: *Application, id: Id) ?State {
    const label = spec(id).label;
    const open = app.rig != null;
    switch (id) {
        .new_rig => return .{ .enabled = true, .label = label },
        .add_bone, .rig_rest, .save_pose, .close_rig => return .{ .enabled = open, .label = label },
        .rig_build => return .{ .enabled = open, .label = label, .checked = if (app.rig) |rig| rig.mode == .build else false },
        .rig_pose => return .{ .enabled = open, .label = label, .checked = if (app.rig) |rig| rig.mode == .pose else false },
        .link_sides => return .{ .enabled = open, .label = label, .checked = if (app.rig) |rig| rig.authoring.link_sides else false },
        else => {},
    }
    const rig = app.rig orelse return null;
    if (!app.rig_front) return null;
    return switch (id) {
        .save => .{ .enabled = true, .label = label },
        .revert => .{ .enabled = rig.isDirty(), .label = label },
        .undo => .{ .enabled = rig.history.canUndo(), .label = label },
        .redo => .{ .enabled = rig.history.canRedo(), .label = label },
        .delete, .rename => .{ .enabled = rig.selected != null, .label = label },
        .frame_selection => .{ .enabled = true, .label = label },
        .cut, .copy, .paste, .duplicate, .select_all, .new_entity, .new_child, .unparent, .save_as_prefab, .new_collection, .brush => .{ .enabled = false, .label = label },
        else => null,
    };
}

/// `find` for a document of `format`.
fn findIn(comptime format: Format, app: *Application, document: *document_file.Document(format), id: Id) State {
    const selected = document.selection.count() > 0;
    const made = document.hasInstanceEntitySelected();
    const root = document.hasPrefabRootSelected();
    const playing = app.play.isPlaying();
    const label = spec(id).label;
    return switch (id) {
        .revert => .{ .enabled = document.history.isDirty(), .label = label },
        .undo => .{ .enabled = document.history.canUndo(), .label = label },
        .redo => .{ .enabled = document.history.canRedo(), .label = label },
        .frame_selection => .{ .enabled = selected, .label = label },
        // An instance's entities are its prefab's: copied, moved or deleted only with their instance.
        // A prefab's root is the prefab: not copied, deleted or renamed.
        .cut, .copy, .duplicate, .delete => .{ .enabled = selected and !made and !root, .label = label },
        .new_child => .{ .enabled = document.selection.count() == 1 and !made, .label = label },
        .rename => .{ .enabled = document.selection.count() == 1 and !made and !root, .label = label },
        // One entity, not already an instance: a prefab whose root is another's instance is a variant,
        // not built.
        .save_as_prefab => .{ .enabled = document.selection.count() == 1 and !made and !document.isInstance(document.selection.primary.?), .label = label },
        .unparent => .{ .enabled = !made and hasParented(format, document), .label = label },
        // The scene's own entities: an instance's are its prefab's, and listed by none.
        .new_collection => .{ .enabled = selected and !made, .label = label },
        .play => .{ .enabled = true, .label = if (playing) "Stop play" else "Play", .checked = playing },
        .pause => .{ .enabled = playing, .label = if (app.play.paused) "Resume" else "Pause", .checked = app.play.paused },
        .step => .{ .enabled = app.play.paused, .label = label },
        .restart_play => .{ .enabled = playing, .label = label },
        .move_tool => .{ .enabled = true, .label = label, .checked = app.view_options.tool == .translate },
        .rotate_tool => .{ .enabled = true, .label = label, .checked = app.view_options.tool == .rotate },
        .scale_tool => .{ .enabled = true, .label = label, .checked = app.view_options.tool == .scale },
        .local_axes => .{ .enabled = true, .label = label, .checked = app.view_options.local },
        .grid => .{ .enabled = true, .label = label, .checked = app.view_options.show_grid },
        .snap => .{ .enabled = true, .label = label, .checked = app.view_options.snap },
        .colliders => .{ .enabled = true, .label = label, .checked = app.view_options.show_colliders },
        .lighting => .{ .enabled = true, .label = label, .checked = app.view_options.show_lighting },
        .brush => .{ .enabled = true, .label = label, .checked = app.view2d.brush.painting },
        .imgui_demo => .{ .enabled = true, .label = label, .checked = app.show_demo },
        // One build at a time; a running game can always be stopped.
        .export_game, .new_project, .open_project => .{ .enabled = !app.project.isBuilding(), .label = label },
        .run_game => .{
            .enabled = app.project.isGameRunning() or !app.project.isBuilding(),
            .label = if (app.project.isGameRunning()) "Stop game" else label,
            .checked = app.project.isGameRunning(),
        },
        .back_to_scene => .{ .enabled = app.prefab_document != null, .label = label },
        .save, .paste, .select_all, .new_entity, .command_palette, .new_scene_2d, .new_scene_3d, .new_prefab, .new_animator, .reset_layout => .{ .enabled = true, .label = label },
        // The rig's, decided by `findForRig` before this.
        .new_rig, .add_bone, .rig_build, .rig_pose, .rig_rest, .save_pose, .link_sides, .close_rig => unreachable,
    };
}

fn hasParented(comptime format: Format, document: *document_file.Document(format)) bool {
    for (document.selection.uuids()) |uuid| if (document.scene.has(uuid, .parent)) return true;
    return false;
}

/// What `id` does: the one place each command's effect is written.
fn run(app: *Application, id: Id) !void {
    if (try runForRig(app, id)) return;
    switch (app.editing()) {
        inline else => |document, format| try runIn(format, app, document, id),
    }
}

/// `run` for a document of `format`.
fn runIn(comptime format: Format, app: *Application, document: *document_file.Document(format), id: Id) !void {
    switch (id) {
        .save => try document.save(),
        .revert => {
            app.clearConfirm();
            app.confirm = .revert;
        },
        .undo => try document.undo(),
        .redo => try document.redo(),
        .cut => try document.cutSelection(),
        .copy => try document.copySelection(),
        .paste => try document.pasteClipboard(),
        .duplicate => try document.duplicateSelection(),
        .delete => try document.deleteSelection(),
        .select_all => try document.selectAll(),
        .frame_selection => app.view(format).frameSelection(document, &app.owned),
        // Where the view is looking, so it is seen; a child at its parent's origin.
        .new_entity => try document.add(.{ .transform = app.view(format).findNewEntityPlace() }, "entity"),
        .new_child => try document.add(.{ .parent = document.selection.primary.?, .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } } }, "entity"),
        .rename => app.hierarchy_panel.beginRename(format, document.selection.primary.?, document),
        .unparent => try document.reparent(document.selection.uuids(), null),
        .play => app.togglePlay(),
        .pause => app.play.togglePause() catch |err| switch (err) {
            // The game's audio could not follow: the game is left as it was, for another try.
            error.CommandQueueFull => app.status.set("the game is not paused or resumed: its mixer's queue is full; try again", .{}),
            error.OutOfMemory => |e| return e,
        },
        .step => app.play.step(),
        .restart_play => app.restartPlay(),
        .move_tool => app.view_options.tool = .translate,
        .rotate_tool => app.view_options.tool = .rotate,
        .scale_tool => app.view_options.tool = .scale,
        .local_axes => app.view_options.local = !app.view_options.local,
        .grid => app.view_options.show_grid = !app.view_options.show_grid,
        .snap => app.view_options.snap = !app.view_options.snap,
        .colliders => app.view_options.show_colliders = !app.view_options.show_colliders,
        .lighting => app.view_options.show_lighting = !app.view_options.show_lighting,
        .brush => app.view2d.brush.painting = !app.view2d.brush.painting,
        .command_palette => app.palette.open = true,
        .new_scene_2d => app.naming.begin(.new_scene_2d, ""),
        .new_scene_3d => app.naming.begin(.new_scene_3d, ""),
        .new_prefab => app.naming.begin(.new_prefab, ""),
        .new_animator => app.naming.begin(.new_animator, ""),
        .save_as_prefab => {
            const tag = document.scene.get(document.selection.primary.?, .tag);
            app.naming.begin(.save_as_prefab, if (tag) |t| t.text() else "");
        },
        .new_collection => app.naming.begin(.new_collection, ""),
        .back_to_scene => app.leavePrefab(false),
        .reset_layout => app.reset_layout = true,
        .imgui_demo => app.show_demo = !app.show_demo,
        .run_game => app.project.runGame(app.ctx.allocator, app.ctx.io, &app.status),
        .export_game => app.project_dialog.begin(.export_game, app),
        .new_project => app.project_dialog.begin(.new_project, app),
        .open_project => app.folder_pick = .open_project,
        // The rig's, run by `runForRig` before this.
        .new_rig, .add_bone, .rig_build, .rig_pose, .rig_rest, .save_pose, .link_sides, .close_rig => unreachable,
    }
}

/// `run` for what `findForRig` decides; whether it was one.
fn runForRig(app: *Application, id: Id) std.mem.Allocator.Error!bool {
    switch (id) {
        .new_rig => app.naming.begin(.new_rig, ""),
        .close_rig => try app.closeRig(false),
        else => {
            const rig = app.rig orelse return false;
            switch (id) {
                .add_bone => _ = try rig.addBone(rig.selected),
                .rig_build => rig.mode = .build,
                .rig_pose => rig.mode = .pose,
                .rig_rest => rig.restPose(),
                .save_pose => app.naming.begin(.save_pose, ""),
                .link_sides => rig.authoring.link_sides = !rig.authoring.link_sides,
                else => {
                    if (!app.rig_front) return false;
                    switch (id) {
                        .save => _ = try rig.save(),
                        .revert => {
                            app.clearConfirm();
                            app.confirm = .revert_rig;
                        },
                        .undo => try rig.undo(),
                        .redo => try rig.redo(),
                        // One refused is said in the status line by the document.
                        .delete => if (rig.selected) |bone| rig.removeBone(bone) catch |err| switch (err) {
                            error.OutOfMemory => |e| return e,
                            error.BoneLastRoot, error.BoneInMesh, error.RigWouldBeRefused => {},
                        },
                        .rename => app.rig_panel.focus_name = true,
                        .frame_selection => app.rig_view.frameRig(),
                        else => return false,
                    }
                },
            }
        },
    }
    return true;
}

fn keyName(key: ig.Key) []const u8 {
    return switch (key) {
        .delete => "Del",
        .backspace => "Backspace",
        .f5 => "F5",
        .f6 => "F6",
        .f10 => "F10",
        .f2 => "F2",
        else => blk: {
            const name = @tagName(key);
            // Letters: `.a` … `.z`, shown capitalized — a slice of a constant, never of a temporary,
            // which the caller would read after it was gone.
            const capitals = "ABCDEFGHIJKLMNOPQRSTUVWXYZ";
            if (name.len == 1 and std.ascii.isLower(name[0])) break :blk capitals[name[0] - 'a' ..][0..1];
            break :blk name;
        },
    };
}

test "every command's keys are told apart: no chord runs two commands" {
    const values = std.enums.values(Id);
    for (values, 0..) |a, i| for (values[i + 1 ..]) |b| {
        for (spec(a).chords) |x| for (spec(b).chords) |y| {
            try std.testing.expect(!(x.key == y.key and x.ctrl == y.ctrl and x.shift == y.shift));
        };
    };
}

test "a key shows as a menu writes it" {
    var buffer: [32]u8 = undefined;
    const ctrl = if (builtin.os.tag == .macos) "Cmd+" else "Ctrl+";
    try std.testing.expectEqualStrings(ctrl ++ "Shift+Z", (Chord{ .key = .z, .ctrl = true, .shift = true }).format(&buffer));
    // A letter capitalized, whatever ImGui calls it.
    try std.testing.expectEqualStrings(ctrl ++ "S", (Chord{ .key = .s, .ctrl = true }).format(&buffer));
    try std.testing.expectEqualStrings("W", (Chord{ .key = .w }).format(&buffer));
    try std.testing.expectEqualStrings("F5", (Chord{ .key = .f5 }).format(&buffer));
    try std.testing.expectEqualStrings("Del", (Chord{ .key = .delete }).format(&buffer));
}

test "an edit is never offered while the game plays, and other commands are as the editor allows" {
    try std.testing.expect(!isOffered(spec(.undo), true, true, false, false));
    try std.testing.expect(!isOffered(spec(.revert), true, true, false, false));
    try std.testing.expect(isOffered(spec(.undo), true, false, false, false));
    // Making a prefab writes the registry and opens it, which waits for the game to stop.
    try std.testing.expect(!isOffered(spec(.new_prefab), true, true, false, false));
    // Copying changes nothing, so the menu offers it during play.
    try std.testing.expect(isOffered(spec(.copy), true, true, false, false));
    try std.testing.expect(!isOffered(spec(.copy), false, false, false, false));
}

test "a prefab, entities under one root with no place, is offered nothing that moves to the top, saves a prefab, makes a scene, plays or paints" {
    for ([_]Id{ .unparent, .save_as_prefab, .new_scene_2d, .play, .restart_play, .brush, .new_project, .open_project }) |id| {
        try std.testing.expect(!isOffered(spec(id), true, false, true, false));
        // The scene offers each.
        try std.testing.expect(isOffered(spec(id), true, false, false, false));
    }
    // What edits its entities, saves them and goes back — and makes another prefab, which asks over
    // this one's unsaved edits as Edit prefab does.
    for ([_]Id{ .save, .revert, .undo, .redo, .new_entity, .new_child, .copy, .cut, .paste, .duplicate, .delete, .rename, .select_all, .frame_selection, .back_to_scene, .grid, .colliders, .new_prefab }) |id| {
        try std.testing.expect(isOffered(spec(id), true, false, true, false));
    }
}

test "keys are the game's while it plays and a text field's while it types, but Save and play's are the editor's" {
    try std.testing.expect(!isKeyLive(spec(.copy), true, false));
    try std.testing.expect(isKeyLive(spec(.save), true, false));
    try std.testing.expect(isKeyLive(spec(.play), true, false));
    // A field's own Delete, undo and letters.
    try std.testing.expect(!isKeyLive(spec(.delete), false, true));
    try std.testing.expect(!isKeyLive(spec(.undo), false, true));
    try std.testing.expect(!isKeyLive(spec(.move_tool), false, true));
    try std.testing.expect(isKeyLive(spec(.step), false, true));
    try std.testing.expect(isKeyLive(spec(.delete), false, false));
}

test "a 2D scene's own commands are not offered on a 3D scene, and what every kind has is" {
    for ([_]Id{ .brush, .save_as_prefab, .new_prefab }) |id| {
        try std.testing.expect(!isOffered(spec(id), true, false, false, true));
        try std.testing.expect(isOffered(spec(id), true, false, false, false));
    }
    for ([_]Id{ .save, .revert, .undo, .redo, .copy, .cut, .paste, .duplicate, .delete, .rename, .new_entity, .new_child, .unparent, .new_collection, .play, .new_scene_2d, .new_scene_3d, .grid, .colliders, .lighting }) |id| {
        try std.testing.expect(isOffered(spec(id), true, false, false, true));
    }
}
