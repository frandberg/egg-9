//! What the editor remembers between runs beside its window layout, which ImGui keeps itself: which
//! panels are closed, and the scenes opened last. Kept as JSON in the editor's settings directory
//! (`layout.findSettingsPath`), read once and written whenever it changes, so a crash loses nothing
//! chosen before it.
//!
//! **Closed panels are listed, not open ones**, by title: a panel added later is open the first time,
//! and a title a later editor no longer has is ignored.

const std = @import("std");
const panels = @import("panels.zig");
const Document = @import("../document/Document.zig");
const recent = @import("recent.zig");

const log = std.log.scoped(.editor);

const Settings = @This();

/// How many scenes File → Recent keeps.
pub const recent_kept = 8;

/// Where it is kept, or `null` when there is no settings directory: nothing is then remembered.
path: ?[:0]u8,
open: panels.Open = .initFill(true),
/// The scenes opened, most recent first, as absolute paths. Owned.
recent_scenes: std.ArrayList([:0]u8) = .empty,

/// The file's shape.
const File = struct {
    closed_panels: []const []const u8 = &.{},
    recent_scenes: []const []const u8 = &.{},
};

/// Read what `path` holds; a file that is missing or cannot be read leaves every panel open and no
/// scene remembered.
pub fn load(allocator: std.mem.Allocator, io: std.Io, path: ?[:0]u8) Settings {
    var self: Settings = .{ .path = path };
    const file_path = path orelse return self;
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, file_path, allocator, .limited(1 << 16)) catch |err| switch (err) {
        error.FileNotFound => return self,
        else => {
            log.warn("cannot read {s} ({t}); starting afresh", .{ file_path, err });
            return self;
        },
    };
    defer allocator.free(bytes);
    self.parse(allocator, bytes) catch |err| {
        log.warn("{s} is not the editor's settings ({t}); starting afresh", .{ file_path, err });
        self.clearScenes(allocator);
        self.open = .initFill(true);
    };
    return self;
}

pub fn deinit(self: *Settings, allocator: std.mem.Allocator) void {
    self.clearScenes(allocator);
    self.recent_scenes.deinit(allocator);
    if (self.path) |path| allocator.free(path);
}

fn clearScenes(self: *Settings, allocator: std.mem.Allocator) void {
    for (self.recent_scenes.items) |scene| allocator.free(scene);
    self.recent_scenes.clearRetainingCapacity();
}

fn parse(self: *Settings, allocator: std.mem.Allocator, bytes: []const u8) !void {
    const parsed = try std.json.parseFromSlice(File, allocator, bytes, .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    for (parsed.value.closed_panels) |closed| {
        for (std.enums.values(panels.Id)) |id| {
            if (panels.panel(id).closable and std.mem.eql(u8, closed, panels.title(id))) self.open.set(id, false);
        }
    }
    for (parsed.value.recent_scenes[0..@min(parsed.value.recent_scenes.len, recent_kept)]) |scene| {
        const owned = try allocator.dupeSentinel(u8, scene, 0);
        errdefer allocator.free(owned);
        try self.recent_scenes.append(allocator, owned);
    }
}

/// `scene` opened: first among the recent ones, once, the oldest dropped past `recent_kept`.
pub fn rememberScene(self: *Settings, allocator: std.mem.Allocator, scene: []const u8) !void {
    try recent.remember(allocator, &self.recent_scenes, scene, recent_kept);
}

/// The recent scenes in `directory` or below it — a project's — most recent first.
pub fn findScenesIn(self: *const Settings, directory: []const u8) ScenesIn {
    return .{ .scenes = self.recent_scenes.items, .directory = directory };
}

pub const ScenesIn = struct {
    scenes: []const [:0]u8,
    directory: []const u8,
    index: usize = 0,

    pub fn next(self: *ScenesIn) ?[:0]const u8 {
        while (self.index < self.scenes.len) {
            const scene = self.scenes[self.index];
            self.index += 1;
            if (isInside(scene, self.directory)) return scene;
        }
        return null;
    }
};

/// Whether `path` is in `directory` or below it.
fn isInside(path: []const u8, directory: []const u8) bool {
    if (!std.mem.startsWith(u8, path, directory)) return false;
    return path.len > directory.len and std.fs.path.isSep(path[directory.len]);
}

/// Write it back, all or nothing; a failure is logged and forgotten — the editor works on.
pub fn save(self: *const Settings, allocator: std.mem.Allocator, io: std.Io) void {
    const file_path = self.path orelse return;
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    self.write(&out.writer) catch return;
    Document.writeAtomically(io, file_path, out.written()) catch |err| log.warn("cannot write {s} ({t})", .{ file_path, err });
}

fn write(self: *const Settings, writer: *std.Io.Writer) !void {
    var closed: [std.enums.values(panels.Id).len][]const u8 = undefined;
    var count: usize = 0;
    for (std.enums.values(panels.Id)) |id| if (!self.open.get(id)) {
        closed[count] = panels.title(id);
        count += 1;
    };
    var scenes: [recent_kept][]const u8 = undefined;
    for (self.recent_scenes.items, 0..) |scene, index| scenes[index] = scene;
    try std.json.Stringify.value(File{
        .closed_panels = closed[0..count],
        .recent_scenes = scenes[0..self.recent_scenes.items.len],
    }, .{ .whitespace = .indent_2 }, writer);
}

test "closed panels are written by title and read back, and an unknown title is ignored" {
    const allocator = std.testing.allocator;
    var settings: Settings = .{ .path = null };
    defer settings.deinit(allocator);
    settings.open.set(.log, false);
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    try settings.write(&out.writer);
    var read: Settings = .{ .path = null };
    defer read.deinit(allocator);
    try read.parse(allocator, out.written());
    try std.testing.expect(!read.open.get(.log));
    try std.testing.expect(read.open.get(.inspector));

    var unknown: Settings = .{ .path = null };
    defer unknown.deinit(allocator);
    try unknown.parse(allocator, "{\"closed_panels\": [\"Timeline\", \"Hierarchy\", \"Viewport\"]}");
    try std.testing.expect(!unknown.open.get(.hierarchy));
    try std.testing.expect(unknown.open.get(.log));
    // The viewport cannot be closed, so a file saying so is ignored.
    try std.testing.expect(unknown.open.get(.viewport));
}

test "a scene opened again goes first, once, and the oldest goes past what is kept" {
    const allocator = std.testing.allocator;
    var settings: Settings = .{ .path = null };
    defer settings.deinit(allocator);
    var name: [16]u8 = undefined;
    for (0..recent_kept + 2) |index| try settings.rememberScene(allocator, try std.fmt.bufPrint(&name, "/s/{d}.json", .{index}));
    try std.testing.expectEqual(@as(usize, recent_kept), settings.recent_scenes.items.len);
    try std.testing.expectEqualStrings("/s/9.json", settings.recent_scenes.items[0]);
    try settings.rememberScene(allocator, "/s/5.json");
    try std.testing.expectEqualStrings("/s/5.json", settings.recent_scenes.items[0]);
    try std.testing.expectEqual(@as(usize, recent_kept), settings.recent_scenes.items.len);
    // Once: moved, not added again — and nothing else dropped for it.
    var fives: usize = 0;
    for (settings.recent_scenes.items) |scene| fives += @intFromBool(std.mem.eql(u8, scene, "/s/5.json"));
    try std.testing.expectEqual(@as(usize, 1), fives);
    try std.testing.expectEqualStrings("/s/2.json", settings.recent_scenes.items[recent_kept - 1]);
    // Written and read back in that order.
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    try settings.write(&out.writer);
    var read: Settings = .{ .path = null };
    defer read.deinit(allocator);
    try read.parse(allocator, out.written());
    try std.testing.expectEqualStrings("/s/5.json", read.recent_scenes.items[0]);
    try std.testing.expectEqualStrings("/s/9.json", read.recent_scenes.items[1]);
}

test "a project's recent scenes are the ones in its directory, most recent first" {
    const allocator = std.testing.allocator;
    var settings: Settings = .{ .path = null };
    defer settings.deinit(allocator);
    // Remembered oldest first: `/games/hop/b.json` is the most recent. `/games/hopper` is another
    // project whose name begins with this one's.
    for ([_][]const u8{ "/games/hop/scenes/a.json", "/games/hopper/scenes/c.json", "/elsewhere/d.json", "/games/hop/b.json" }) |scene| {
        try settings.rememberScene(allocator, scene);
    }
    var found = settings.findScenesIn("/games/hop");
    try std.testing.expectEqualStrings("/games/hop/b.json", found.next().?);
    try std.testing.expectEqualStrings("/games/hop/scenes/a.json", found.next().?);
    try std.testing.expectEqual(@as(?[:0]const u8, null), found.next());
}
