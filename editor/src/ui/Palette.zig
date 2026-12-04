//! The command palette (Ctrl+Shift+P, Cmd on a Mac): every command by name, and every entity by tag,
//! found by typing a few of their letters in order — what a project too large to scroll through needs,
//! and what an action without a key is reached by.
//!
//! **Over the commands, not beside them**: a command chosen here is asked of `Commands` like a menu
//! item, so it is enabled here exactly when it is anywhere. An entity chosen is selected and framed.

const std = @import("std");
const engine = @import("egg-9");
const imgui = @import("imgui_integration");
const Application = @import("../Application.zig");
const Commands = @import("Commands.zig");

const ig = imgui.ig;
const EntityUuid = engine.asset.EntityUuid;

const Palette = @This();

/// Opened by its command; shown until something is chosen or it is dismissed.
open: bool = false,
filter: [64:0]u8 = @splat(0),
/// Which match Enter would choose, counted from the best.
highlighted: usize = 0,

const title = "##command_palette";
const shown_at_most = 12;

const Match = struct {
    what: union(enum) { command: Commands.Id, entity: EntityUuid },
    score: u32,
};

pub fn show(self: *Palette, app: *Application) std.mem.Allocator.Error!void {
    if (self.open and !ig.isPopupOpen(title, .{})) {
        _ = ig.openPopup(title, .{});
        @memset(&self.filter, 0);
        self.highlighted = 0;
    }
    const viewport = ig.getMainViewport().?;
    ig.setNextWindowPosEx(.{ .x = viewport.work_pos.x + viewport.work_size.x / 2, .y = viewport.work_pos.y + viewport.work_size.y * 0.15 }, .always, .{ .x = 0.5, .y = 0 });
    ig.setNextWindowSize(.{ .x = @min(560, viewport.work_size.x * 0.8), .y = 0 }, .always);
    if (!ig.beginPopup(title, .{ .no_title_bar = true, .no_saved_settings = true })) {
        self.open = false;
        return;
    }
    defer ig.endPopup();

    if (ig.isWindowAppearing()) ig.setKeyboardFocusHere();
    ig.setNextItemWidth(-std.math.floatMin(f32));
    _ = ig.inputTextWithHint("##filter", "Type a command or an entity's tag", &self.filter[0], self.filter.len + 1, .{});
    const typed = std.mem.sliceTo(&self.filter, 0);

    var matches: std.ArrayList(Match) = .empty;
    defer matches.deinit(app.ctx.allocator);
    for (std.enums.values(Commands.Id)) |id| {
        if (id == .command_palette or !app.commands.isEnabled(id)) continue;
        const score = measureMatch(typed, app.commands.states.get(id).label) orelse continue;
        try matches.append(app.ctx.allocator, .{ .what = .{ .command = id }, .score = score });
    }
    // Entities only once something is typed: a list of every one of them is the Hierarchy.
    if (typed.len > 0) switch (app.editing()) {
        inline else => |document| {
            var tagged = document.scene.constQuery(&.{.tag});
            while (tagged.next()) |entity| {
                const score = measureMatch(typed, entity.tag.text()) orelse continue;
                try matches.append(app.ctx.allocator, .{ .what = .{ .entity = entity.uuid }, .score = score + 1 });
            }
        },
    };
    std.mem.sort(Match, matches.items, {}, struct {
        fn lessThan(_: void, a: Match, b: Match) bool {
            return a.score < b.score;
        }
    }.lessThan);

    const count = @min(matches.items.len, shown_at_most);
    if (count > 0) {
        if (ig.isKeyPressed(.down_arrow)) self.highlighted = (self.highlighted + 1) % count;
        if (ig.isKeyPressed(.up_arrow)) self.highlighted = (self.highlighted + count - 1) % count;
        self.highlighted = @min(self.highlighted, count - 1);
    }
    var chosen: ?Match = null;
    if (count > 0 and ig.isKeyPressed(.enter)) chosen = matches.items[self.highlighted];
    for (matches.items[0..count], 0..) |match, index| {
        var label: [96]u8 = undefined;
        const text = switch (match.what) {
            .command => |id| std.fmt.bufPrintSentinel(&label, "{s}##command{d}", .{ app.commands.states.get(id).label, index }, 0),
            .entity => |uuid| std.fmt.bufPrintSentinel(&label, "Go to {s}##entity{d}", .{ switch (app.editing()) {
                inline else => |document| document.scene.constGet(uuid, .tag).?.text(),
            }, index }, 0),
        } catch continue;
        if (ig.selectableEx(text, index == self.highlighted, .{}, .{ .x = 0, .y = 0 })) chosen = match;
    }
    if (count == 0) ig.textDisabled("Nothing matches.");

    if (ig.isKeyPressed(.escape)) chosen = null;
    if (chosen != null or ig.isKeyPressed(.escape)) {
        self.open = false;
        ig.closeCurrentPopup();
    }
    if (chosen) |match| switch (match.what) {
        .command => |id| app.commands.ask(id),
        .entity => |uuid| {
            switch (app.editing()) {
                .scene2d => |document| {
                    try document.selection.set(app.ctx.allocator, uuid);
                    app.view2d.frameSelection(document, &app.owned);
                },
                .scene3d => |document| {
                    try document.selection.set(app.ctx.allocator, uuid);
                    app.view3d.frameSelection(document, &app.owned);
                },
            }
        },
    };
}

/// How well `typed` matches `name`: its letters in order, any case, each gap between two of them
/// costing what it skips and a later start costing too — so "dup" ranks Duplicate over "Undo pass".
/// `null` when the letters are not all there. Everything matches nothing typed, in order.
fn measureMatch(typed: []const u8, name: []const u8) ?u32 {
    var score: u32 = 0;
    var at: usize = 0;
    var previous: ?usize = null;
    for (typed) |wanted| {
        while (at < name.len and std.ascii.toLower(name[at]) != std.ascii.toLower(wanted)) at += 1;
        if (at == name.len) return null;
        score += @intCast(if (previous) |p| at - p - 1 else at);
        previous = at;
        at += 1;
    }
    return score;
}

test "a match is the typed letters in order, ranked by how little they skip" {
    try std.testing.expectEqual(@as(?u32, 0), measureMatch("dup", "Duplicate"));
    try std.testing.expectEqual(@as(?u32, null), measureMatch("pud", "Duplicate"));
    try std.testing.expectEqual(@as(?u32, 0), measureMatch("", "Save"));
    // Any case.
    try std.testing.expectEqual(@as(?u32, 0), measureMatch("SAVE", "save"));
    // "fs" in "Frame selection" skips "rame " (5); in "Fast" it skips "a" (1).
    try std.testing.expect(measureMatch("fs", "Fast").? < measureMatch("fs", "Frame selection").?);
    // A later start costs what it skips.
    try std.testing.expect(measureMatch("crate", "crate_2").? < measureMatch("crate", "big crate").?);
}
