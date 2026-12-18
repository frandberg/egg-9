//! The Hierarchy panel: every entity as a tree of parents and children, by tag — siblings in natural
//! tag order — and the selection over its rows (`editor/CLAUDE.md`, the Hierarchy). A drag reparents,
//! renaming retags, and its right-click menu is the commands'.

const std = @import("std");
const engine = @import("egg-9");
const math = engine.math;
const imgui = @import("imgui_integration");
const document_file = @import("../document/document.zig");
const instances = @import("../document/instances.zig");
const tags = @import("../document/tags.zig");
const RegistryIndex = @import("../assets/RegistryIndex.zig");
const panels = @import("../ui/panels.zig");
const icons = @import("../ui/icons.zig");
const theme = @import("../ui/theme.zig");
const payload_kinds = @import("../ui/payload_kinds.zig");
const Commands = @import("../ui/Commands.zig");
const collection_menus = @import("../ui/collection_menus.zig");

const ig = imgui.ig;
const EntityUuid = engine.asset.EntityUuid;
const Format = @import("asset").scene.Format;

const Hierarchy = @This();

/// The rows shown closed: open is the default, so a child is seen the first time its parent is.
collapsed: std.AutoHashMapUnmanaged(EntityUuid, void) = .empty,
/// Rows whose tag holds this, any case, with the rows above them; empty for every row.
filter: [64:0]u8 = @splat(0),
/// The entity being retagged in place, and what has been typed.
renaming: ?EntityUuid = null,
rename_text: [engine.scene.Tag.capacity:0]u8 = @splat(0),
/// The text field is new this frame and takes the keyboard.
rename_focus: bool = false,
/// The primary selection the panel last showed: a different one was picked elsewhere, and is revealed.
shown_primary: ?EntityUuid = null,
/// The row to scroll to as it is drawn.
scroll_to: ?EntityUuid = null,

pub fn deinit(self: *Hierarchy, allocator: std.mem.Allocator) void {
    self.collapsed.deinit(allocator);
}

/// Start retagging `uuid` in place, its row a text field holding its tag.
pub fn beginRename(self: *Hierarchy, comptime format: Format, uuid: EntityUuid, document: *document_file.Document(format)) void {
    self.renaming = uuid;
    self.rename_focus = true;
    _ = imgui.c_string.terminate(&self.rename_text, if (document.scene.get(uuid, .tag)) |tag| tag.text() else "");
}

/// What `show` fails with, for a document of `format`: a reparent's or a drop's placements, and out of
/// memory.
pub fn ShowError(comptime format: Format) type {
    return For(format).Error;
}

/// The tree drawn for a document of `format` — a 2D or a 3D scene — and what it asks of it.
pub fn show(self: *Hierarchy, comptime format: Format, document: *document_file.Document(format), commands: *Commands, registry_index: *const RegistryIndex, open: *bool) ShowError(format)!void {
    return For(format).show(self, document, commands, registry_index, open);
}

/// The panel's work on a document of `format`, written once for every kind: what is a 2D scene's alone
/// — prefab instances — is asked only of a 2D one.
fn For(comptime format: Format) type {
    return struct {
        const Document = document_file.Document(format);
        const Error = Document.TreeError || engine.scene.storage.PutError;

        /// What the frame's rows were, for a range selection over them, and what was clicked among them.
        const Frame = struct {
            document: *Document,
            commands: *Commands,
            registry_index: *const RegistryIndex,
            /// Every row drawn, in order: a Shift-click selects over these.
            rows: std.ArrayList(EntityUuid) = .empty,
            /// When filtering, the rows to draw: each match and its ancestors.
            shown: ?std.AutoHashMapUnmanaged(EntityUuid, void) = null,
            clicked: ?EntityUuid = null,
            /// What a drop on a row asked, applied once the rows are drawn.
            dropped: ?Drop = null,
        };

        const Drop = struct {
            onto: ?EntityUuid,
            what: union(enum) { entity: EntityUuid, asset: Document.Asset },
        };

        fn show(self: *Hierarchy, document: *Document, commands: *Commands, registry_index: *const RegistryIndex, open: *bool) Error!void {
            defer ig.end();
            if (!ig.begin(panels.title(.hierarchy), open, .{})) return;
            const allocator = document.allocator;

            commands.iconButton(.new_entity);
            ig.sameLine();
            ig.setNextItemWidth(-std.math.floatMin(f32));
            _ = ig.inputTextWithHint("##filter", icons.search ++ "  Filter by tag", &self.filter[0], self.filter.len + 1, .{});
            ig.separator();

            revealPicked(self, document);

            if (!ig.beginChild("##rows", .{ .x = 0, .y = 0 }, .{}, .{})) {
                ig.endChild();
                return;
            }
            defer ig.endChild();

            ig.pushStyleColorImVec4(.header, theme.selected_row);
            defer ig.popStyleColor();
            var frame: Frame = .{ .document = document, .commands = commands, .registry_index = registry_index };
            defer frame.rows.deinit(allocator);
            defer if (frame.shown) |*shown| shown.deinit(allocator);
            const filter = std.mem.sliceTo(&self.filter, 0);
            if (filter.len > 0) frame.shown = try findShown(allocator, document, filter);

            const roots = try sortedChildren(allocator, document, null);
            defer allocator.free(roots);
            for (roots) |uuid| try drawRow(self, &frame, uuid);
            if (document.scene.count() == 0) ig.textDisabled("An empty scene. Drop an asset here or in the Viewport, or add an entity.");
            if (frame.shown) |shown| if (shown.count() == 0) ig.textDisabled("No tag holds that.");

            // The rest of the panel: a drop here makes roots, a click clears the selection, a right-click
            // offers what needs no entity.
            const rest = ig.getContentRegionAvail();
            _ = ig.invisibleButton("##below", .{ .x = @max(rest.x, 1), .y = @max(rest.y, ig.getFrameHeight()) }, .{});
            if (ig.isItemClicked()) document.selection.clear();
            acceptDrop(&frame, null);
            if (ig.beginPopupContextItemEx("##below_menu", .{ .mouse_button_right = true })) {
                defer ig.endPopup();
                inline for (.{ .new_entity, .paste }) |id| commands.menuItem(id);
            }

            try applyClick(&frame);
            try applyDrop(&frame);
            self.shown_primary = document.selection.primary;
        }

        /// A primary picked elsewhere — the viewport, the palette — has its ancestors opened and its row
        /// scrolled to.
        fn revealPicked(self: *Hierarchy, document: *Document) void {
            const primary = document.selection.primary orelse return;
            if (self.shown_primary) |shown| if (shown.eql(primary)) return;
            var above = document.hierarchy.parent(primary);
            while (above) |ancestor| : (above = document.hierarchy.parent(ancestor)) _ = self.collapsed.remove(ancestor);
            self.scroll_to = primary;
        }

        fn drawRow(self: *Hierarchy, frame: *Frame, uuid: EntityUuid) !void {
            const document = frame.document;
            const allocator = document.allocator;
            if (frame.shown) |shown| if (!shown.contains(uuid)) return;
            try frame.rows.append(allocator, uuid);

            const children = try sortedChildren(allocator, document, uuid);
            defer allocator.free(children);
            const selected = document.selection.contains(uuid);
            const made = if (format == .scene2d) instances.isInstanceEntity(&document.scene, &document.parts.resolution, uuid) else false;
            const tag = document.findLabel(uuid) orelse if (made) "(an entity of its prefab)" else "(untagged)";

            // The uuid's bytes are the row's id: its tag may change under a rename, and two rows' tags may
            // read alike while one is being retagged.
            const id_bytes = std.mem.asBytes(&uuid.value);
            ig.pushIDStr(id_bytes.ptr, id_bytes.ptr + id_bytes.len);
            defer ig.popID();

            // Filtering opens every row it shows, so a match is never hidden in a closed parent.
            ig.setNextItemOpen(frame.shown != null or !self.collapsed.contains(uuid), .always);
            const flags: ig.TreeNodeFlags = .{
                .selected = selected,
                .open_on_arrow = true,
                .span_full_width = true,
                .leaf = children.len == 0,
                .draw_lines_to_nodes = true,
                .nav_left_jumps_to_parent = true,
            };
            const instance = made or if (format == .scene2d) document.scene.has(uuid, .prefab) else false;
            // Filtering, a row shown only for a match below it is dimmed.
            const context_only = frame.shown != null and std.ascii.findIgnoreCase(tag, std.mem.sliceTo(&self.filter, 0)) == null;
            const is_renaming = if (self.renaming) |renamed| renamed.eql(uuid) else false;
            var label: [96]u8 = undefined;
            const text = std.fmt.bufPrintSentinel(&label, "{s}  {s}", .{ iconOf(document, uuid), if (is_renaming) "" else tag }, 0) catch "?";
            const color: ?ig.Vec4 = if (context_only) ig.getStyle().?.colors[@backingInt(ig.Col.text_disabled)] else if (instance) theme.prefab_instance else null;
            if (color) |c| ig.pushStyleColorImVec4(.text, c);
            const opened = ig.treeNodeEx(text, flags);
            if (color != null) ig.popStyleColor();

            if (ig.isItemToggledOpen()) {
                if (opened) _ = self.collapsed.remove(uuid) else try self.collapsed.put(allocator, uuid, {});
            }
            if (ig.isItemClicked() and !ig.isItemToggledOpen()) frame.clicked = uuid;
            // Its prefab names an instance's entity: it is not renamed or dragged elsewhere here.
            if (!made and ig.isItemHovered(.{}) and ig.isMouseDoubleClicked(.left) and !ig.isItemToggledOpen()) self.beginRename(format, uuid, document);
            if (self.scroll_to) |target| if (target.eql(uuid)) {
                ig.setScrollHereY(0.5);
                self.scroll_to = null;
            };
            if (!made) offerDrag(document, uuid, tag);
            acceptDrop(frame, uuid);
            if (ig.beginPopupContextItem()) {
                defer ig.endPopup();
                // A right-click acts on the row it was on: it becomes the selection unless it was in it.
                if (ig.isWindowAppearing() and !selected) try document.selection.set(allocator, uuid);
                inline for (.{ .new_child, .rename }) |id| frame.commands.menuItem(id);
                ig.separator();
                inline for (.{ .duplicate, .delete, .unparent, .save_as_prefab }) |id| frame.commands.menuItem(id);
                try collection_menus.show(format, frame.commands, document);
                ig.separator();
                inline for (.{ .copy, .paste, .frame_selection }) |id| frame.commands.menuItem(id);
            }
            if (is_renaming) try drawRename(self, document, uuid);

            if (!opened) return;
            defer ig.treePop();
            for (children) |child| try drawRow(self, frame, child);
        }

        /// The retagging field over the row's label: Enter or a click away commits, Escape cancels.
        fn drawRename(self: *Hierarchy, document: *Document, uuid: EntityUuid) !void {
            ig.sameLine();
            // Back over where the label would be, after the icon.
            ig.setCursorPosX(ig.getCursorPosX() - ig.getStyle().?.item_spacing.x);
            if (self.rename_focus) {
                ig.setKeyboardFocusHere();
                self.rename_focus = false;
            }
            ig.setNextItemWidth(-std.math.floatMin(f32));
            _ = ig.inputText("##rename", &self.rename_text[0], self.rename_text.len + 1, .{ .auto_select_all = true });
            if (!ig.isItemDeactivated()) return;
            self.renaming = null;
            if (ig.isKeyPressed(.escape)) return;
            const typed = std.mem.trim(u8, std.mem.sliceTo(&self.rename_text, 0), " ");
            const tag = document.scene.get(uuid, .tag) orelse return;
            if (std.mem.eql(u8, typed, tag.text())) return;
            if (typed.len == 0) {
                document.status.set("a tag cannot be empty; kept '{s}'", .{tag.text()});
                return;
            }
            const free = tags.free(Document.Scene, &document.scene, typed, uuid);
            if (!std.mem.eql(u8, free.text(), typed)) document.status.set("'{s}' is another entity's tag; tagged '{s}'", .{ typed, free.text() });
            tag.* = free;
        }

        /// Dragging a row carries it — and the rest of the selection with it, when it is selected.
        fn offerDrag(document: *Document, uuid: EntityUuid, tag: []const u8) void {
            if (!ig.beginDragDropSource(.{})) return;
            defer ig.endDragDropSource();
            imgui.payload.offer(payload_kinds.entity, uuid);
            ig.textUnformattedEx(tag.ptr, tag.ptr + tag.len);
            const count = document.selection.count();
            if (document.selection.contains(uuid) and count > 1) {
                ig.sameLine();
                ig.textDisabled("and %d more", @as(c_int, @intCast(count - 1)));
            }
        }

        /// An entity or an asset dropped on the last item: noted, applied once every row is drawn.
        fn acceptDrop(frame: *Frame, onto: ?EntityUuid) void {
            if (!ig.beginDragDropTarget()) return;
            defer ig.endDragDropTarget();
            if (imgui.payload.accept(EntityUuid, payload_kinds.entity)) |dragged| frame.dropped = .{ .onto = onto, .what = .{ .entity = dragged } };
            if (payload_kinds.acceptAsset(format)) |asset| frame.dropped = .{ .onto = onto, .what = .{ .asset = asset } };
        }

        fn applyDrop(frame: *Frame) !void {
            const drop = frame.dropped orelse return;
            const document = frame.document;
            switch (drop.what) {
                .entity => |dragged| {
                    // The selection moves when the dragged row was in it; otherwise the row alone.
                    const moved: []const EntityUuid = if (document.selection.contains(dragged)) document.selection.uuids() else &.{dragged};
                    try document.reparent(moved, drop.onto);
                },
                .asset => |*asset| {
                    const at: Document.Transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } };
                    try document.addAsset(asset.*, payload_kinds.findLabel(format, asset, frame.registry_index), at, drop.onto);
                },
            }
        }

        fn applyClick(frame: *Frame) !void {
            const uuid = frame.clicked orelse return;
            const document = frame.document;
            const io = ig.getIO().?;
            // As in any list: Ctrl (Cmd on a Mac) toggles one, Shift selects the range from the last pick.
            if (io.key_ctrl or io.key_super) {
                try document.selection.toggle(document.allocator, uuid);
            } else if (io.key_shift) {
                try document.selection.selectRange(document.allocator, frame.rows.items, uuid);
            } else try document.selection.set(document.allocator, uuid);
        }

        /// What an entity is, as drawn — an instance's components are its prefab's — by the first it has of
        /// what a person would call it.
        fn iconOf(document: *const Document, uuid: EntityUuid) [:0]const u8 {
            const drawn = document.drawn().entity(uuid) orelse return icons.entity;
            if (format == .scene3d) {
                if (drawn.mesh != null) return icons.mesh;
                if (drawn.light != null) return icons.light;
                if (drawn.camera != null) return icons.camera;
                if (drawn.body != null) return icons.body;
                return icons.entity;
            }
            if (drawn.prefab != null or document.isPrefab()) return icons.prefab;
            if (drawn.tilemap != null) return icons.tilemap;
            if (drawn.text != null) return icons.text;
            if (drawn.sprite != null) return icons.sprite;
            if (drawn.shape != null) return icons.shape;
            if (drawn.light != null) return icons.light;
            if (drawn.camera != null) return icons.camera;
            if (drawn.body != null) return icons.body;
            return icons.entity;
        }

        /// The children of `parent` — the roots for `null` — in natural tag order. Caller owns the slice.
        fn sortedChildren(allocator: std.mem.Allocator, document: *const Document, parent: ?EntityUuid) ![]EntityUuid {
            var list: std.ArrayList(EntityUuid) = .empty;
            errdefer list.deinit(allocator);
            if (parent) |above| {
                try list.appendSlice(allocator, document.hierarchy.children(above));
            } else for (document.hierarchy.order) |uuid| {
                if (document.hierarchy.parent(uuid) == null) try list.append(allocator, uuid);
            }
            std.mem.sort(EntityUuid, list.items, &document.scene, struct {
                fn lessThan(scene: *const Document.Scene, a: EntityUuid, b: EntityUuid) bool {
                    const a_tag = if (scene.constGet(a, .tag)) |t| t.text() else "";
                    const b_tag = if (scene.constGet(b, .tag)) |t| t.text() else "";
                    return isNaturallyBefore(a_tag, b_tag, a.value < b.value);
                }
            }.lessThan);
            return list.toOwnedSlice(allocator);
        }

        /// The rows a filter shows: each entity whose tag holds `filter`, any case, and every ancestor of one.
        fn findShown(allocator: std.mem.Allocator, document: *const Document, filter: []const u8) !std.AutoHashMapUnmanaged(EntityUuid, void) {
            var shown: std.AutoHashMapUnmanaged(EntityUuid, void) = .empty;
            errdefer shown.deinit(allocator);
            var tagged = document.scene.constQuery(&.{.tag});
            while (tagged.next()) |entity| {
                if (std.ascii.findIgnoreCase(entity.tag.text(), filter) == null) continue;
                var at: ?EntityUuid = entity.uuid;
                while (at) |uuid| : (at = document.hierarchy.parent(uuid)) try shown.put(allocator, uuid, {});
            }
            return shown;
        }
    };
}

/// Whether `a` comes before `b` in natural order: any case, and a run of digits compared as the
/// number it is, so `crate_2` is before `crate_10`. `tie` decides two that read the same.
fn isNaturallyBefore(a: []const u8, b: []const u8, tie: bool) bool {
    var i: usize = 0;
    var j: usize = 0;
    while (i < a.len and j < b.len) {
        if (std.ascii.isDigit(a[i]) and std.ascii.isDigit(b[j])) {
            const a_end = digitsEnd(a, i);
            const b_end = digitsEnd(b, j);
            // Leading zeros say nothing of the number.
            const a_digits = std.mem.trimStart(u8, a[i..a_end], "0");
            const b_digits = std.mem.trimStart(u8, b[j..b_end], "0");
            if (a_digits.len != b_digits.len) return a_digits.len < b_digits.len;
            switch (std.mem.order(u8, a_digits, b_digits)) {
                .lt => return true,
                .gt => return false,
                .eq => {},
            }
            i = a_end;
            j = b_end;
            continue;
        }
        const x = std.ascii.toLower(a[i]);
        const y = std.ascii.toLower(b[j]);
        if (x != y) return x < y;
        i += 1;
        j += 1;
    }
    if (a.len - i != b.len - j) return a.len - i < b.len - j;
    return tie;
}

fn digitsEnd(text: []const u8, start: usize) usize {
    var end = start;
    while (end < text.len and std.ascii.isDigit(text[end])) end += 1;
    return end;
}

test "tags are in natural order: numbers as numbers, any case" {
    try std.testing.expect(isNaturallyBefore("crate_2", "crate_10", false));
    try std.testing.expect(!isNaturallyBefore("crate_10", "crate_2", false));
    try std.testing.expect(isNaturallyBefore("coin", "crate", false));
    try std.testing.expect(isNaturallyBefore("Bush", "crate", false));
    try std.testing.expect(isNaturallyBefore("crate", "crate_2", false));
    try std.testing.expect(isNaturallyBefore("glow_02", "glow_3", false));
    // Two that read the same are decided by the tie.
    try std.testing.expect(isNaturallyBefore("Crate", "crate", true));
    try std.testing.expect(!isNaturallyBefore("Crate", "crate", false));
}

/// Forty roots of a scene of `format` drawn in a panel a few rows high, two frames.
fn drawFortyRows(comptime format: Format) !void {
    const Document = document_file.Document(format);
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var scene = Document.Scene.init(std.testing.allocator);
    defer scene.deinit();
    for (1..41) |n| {
        var tag: [16]u8 = undefined;
        try scene.put(.fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n)), .{
            .tag = try .fromText(try std.fmt.bufPrint(&tag, "crate_{d}", .{n})),
            .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } },
        });
    }
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try scene.save(&out.writer, null);
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "level.json", .data = out.written() });
    const path = try std.fs.path.join(std.testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path, "level.json" });
    defer std.testing.allocator.free(path);
    var status: @import("../ui/Status.zig") = .{};
    var registry_index: RegistryIndex = .empty(std.testing.allocator);
    defer registry_index.deinit();
    var document: Document = undefined;
    try document.init(std.testing.allocator, std.testing.io, undefined, undefined, &registry_index, "registry.json", &status, path, .scene);
    defer document.deinit();

    // A headless frame: with `renderer_has_textures` ImGui builds its font atlas lazily and only asks
    // for textures in the draw data, which nothing here reads.
    const context = ig.createContext(null).?;
    defer ig.destroyContext(context);
    const io = ig.getIO().?;
    io.ini_filename = null;
    io.display_size = .{ .x = 800, .y = 600 };
    io.delta_time = 1.0 / 60.0;
    io.backend_flags.renderer_has_textures = true;
    var hierarchy: Hierarchy = .{};
    defer hierarchy.deinit(std.testing.allocator);
    var commands: Commands = .{};
    var open = true;
    // Two frames: the first lays the window out, the second draws it at its size.
    for (0..2) |_| {
        ig.newFrame();
        ig.setNextWindowSize(.{ .x = 240, .y = 120 }, .always);
        try hierarchy.show(format, &document, &commands, &registry_index, &open);
        ig.render();
    }
}

test "rows scrolled out of view at the top level draw without a trap" {
    // Forty roots in a panel a few rows high: most rows are clipped, at tree depth 0, with tree lines
    // on — where ImGui before 1.93 shifts by a depth of -1 and the sanitizer traps the editor.
    try drawFortyRows(.scene2d);
}

test "a 3D scene's rows draw as a 2D scene's do" {
    try drawFortyRows(.scene3d);
}
