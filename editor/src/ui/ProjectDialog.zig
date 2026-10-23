//! The dialog that asks where before the project is exported or a new one made: a folder, and the
//! export's kind or the new project's name. OK starts it; Escape or Cancel starts nothing.
//!
//! The folder is picked with the platform's own picker (Browse…, `folder_picker.zig`) or typed — a
//! path pasted. It starts filled with a place that works — `export` beside the project, a new project
//! beside this one. Opening a project needs only a folder, so it is the picker alone, no dialog.

const std = @import("std");
const builtin = @import("builtin");
const imgui = @import("imgui_integration");
const Application = @import("../Application.zig");
const Project = @import("../project/Project.zig");
const icons = @import("icons.zig");

const ig = imgui.ig;

const ProjectDialog = @This();

/// What the dialog is for, while it is up.
purpose: ?Purpose = null,
folder: [512:0]u8 = @splat(0),
name: [64:0]u8 = @splat(0),
kind: Project.ExportKind = default_kind,

pub const Purpose = enum { export_game, new_project };

/// `dist` where it differs — macOS, MoltenVK in the bundle — and `portable` elsewhere, where the two
/// are the same.
const default_kind: Project.ExportKind = if (builtin.os.tag == .macos) .dist else .portable;

/// One id, whatever the title says.
fn title(purpose: Purpose) [:0]const u8 {
    return switch (purpose) {
        .export_game => "Export###project_dialog",
        .new_project => "New project###project_dialog",
    };
}

/// Ask where for `purpose`, filled in from where the open project is — or, with none open, beside
/// egg-9's own directory.
pub fn begin(self: *ProjectDialog, purpose: Purpose, app: *const Application) void {
    self.purpose = purpose;
    @memset(&self.folder, 0);
    @memset(&self.name, 0);
    switch (purpose) {
        .export_game => fill(&self.folder, &.{ findHere(app), "export" }),
        .new_project => {
            fill(&self.folder, &.{findNeighbourFolder(app)});
            fill(&self.name, &.{"NewGame"});
        },
    }
}

/// The open project's folder, or egg-9's with none open.
fn findHere(app: *const Application) []const u8 {
    return if (app.project.open) |open| open.paths.build_root else app.project.engine_root;
}

/// The folder the open project is in — or egg-9 is, with none open: where another project likely is,
/// and where a new one goes.
pub fn findNeighbourFolder(app: *const Application) []const u8 {
    const here = findHere(app);
    return std.fs.path.dirname(here) orelse here;
}

/// The folder field, `tooltip` on it, then Browse…, which asks for the platform's picker
/// (`Application.folder_pick`).
fn showFolder(label: [:0]const u8, folder: [:0]u8, tooltip: ?[:0]const u8, width: f32, app: *Application) void {
    const browse = ig.calcTextSize("Browse…").x + 2 * ig.getStyle().?.frame_padding.x + ig.getStyle().?.item_spacing.x;
    ig.setNextItemWidth(width - browse);
    _ = ig.inputText(label, &folder[0], folder.len + 1, .{});
    if (tooltip) |text| ig.setItemTooltip("%s", text.ptr);
    ig.sameLine();
    if (ig.button("Browse…")) app.folder_pick = .project_dialog;
}

/// `parts` joined by `/` into `buffer`, cut to fit.
fn fill(buffer: [:0]u8, parts: []const []const u8) void {
    var writer: std.Io.Writer = .fixed(buffer[0..buffer.len]);
    for (parts, 0..) |part, index| {
        if (index > 0) writer.writeByte('/') catch return;
        writer.writeAll(part) catch return;
    }
}

pub fn show(self: *ProjectDialog, app: *Application) !void {
    const purpose = self.purpose orelse return;
    if (!ig.isPopupOpen(title(purpose), .{})) ig.openPopup(title(purpose), .{});
    if (!ig.beginPopupModal(title(purpose), null, .{ .always_auto_resize = true, .no_saved_settings = true })) return;
    defer ig.endPopup();
    const width = 32 * ig.getFontSize();
    switch (purpose) {
        .export_game => {
            ig.text(icons.export_game ++ "  The game packaged to ship, into a folder");
            showFolder("Folder", &self.folder, null, width, app);
            // Only where the kinds differ.
            if (builtin.os.tag == .macos) {
                ig.setNextItemWidth(width / 3);
                if (ig.beginCombo("Kind", @tagName(self.kind), .{})) {
                    defer ig.endCombo();
                    for (std.enums.values(Project.ExportKind)) |kind| {
                        if (ig.selectableEx(@tagName(kind), kind == self.kind, .{}, .{ .x = 0, .y = 0 })) self.kind = kind;
                    }
                }
                ig.setItemTooltip("dist bundles MoltenVK; portable needs a Vulkan SDK where it runs");
            }
        },
        .new_project => {
            ig.text(icons.new_project ++ "  A new project, made, built and opened in this editor");
            if (ig.isWindowAppearing()) ig.setKeyboardFocusHere();
            ig.setNextItemWidth(width);
            _ = ig.inputText("Name", &self.name[0], self.name.len + 1, .{ .auto_select_all = true });
            ig.setItemTooltip("Letters, digits, _ and -, starting with a letter");
            showFolder("In", &self.folder, "The folder the project's own folder is made in", width, app);
        },
    }
    ig.separator();
    const confirmed = ig.button("OK");
    ig.sameLine();
    const cancelled = ig.button("Cancel") or ig.isKeyPressed(.escape);
    if (!confirmed and !cancelled) return;
    self.purpose = null;
    ig.closeCurrentPopup();
    if (cancelled) return;
    const folder = std.mem.sliceTo(&self.folder, 0);
    const allocator = app.ctx.allocator;
    switch (purpose) {
        .export_game => try app.project.exportGame(allocator, app.ctx.io, &app.status, folder, self.kind),
        .new_project => {
            const name = std.mem.sliceTo(&self.name, 0);
            if (name.len == 0) return app.status.set("a project needs a name", .{});
            const directory = try std.fs.path.join(allocator, &.{ folder, name });
            defer allocator.free(directory);
            try app.project.createProject(allocator, app.ctx.io, &app.status, directory, name);
        },
    }
}
