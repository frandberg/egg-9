//! The projects opened last, for every project's editor: what File → Recent projects lists and Open
//! project starts beside. Kept as JSON in a settings directory all of egg-9's editors share
//! (`layout.findSharedSettingsPath`), since each project's own is named for its game.

const std = @import("std");
const Document = @import("../document/Document.zig");
const recent = @import("../ui/recent.zig");

const log = std.log.scoped(.editor);

const RecentProjects = @This();

/// How many are kept.
pub const kept = 8;

/// Where it is kept, or `null` when there is no settings directory: nothing is then remembered.
path: ?[:0]u8,
/// Each project's directory, absolute, most recent first. Owned.
projects: std.ArrayList([:0]u8) = .empty,

const File = struct {
    recent_projects: []const []const u8 = &.{},
};

/// What `path` holds; a file missing or unreadable remembers nothing.
pub fn load(allocator: std.mem.Allocator, io: std.Io, path: ?[:0]u8) RecentProjects {
    var self: RecentProjects = .{ .path = path };
    const file_path = path orelse return self;
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, file_path, allocator, .limited(1 << 16)) catch return self;
    defer allocator.free(bytes);
    const parsed = std.json.parseFromSlice(File, allocator, bytes, .{ .ignore_unknown_fields = true }) catch |err| {
        log.warn("{s} is not a list of projects ({t}); starting afresh", .{ file_path, err });
        return self;
    };
    defer parsed.deinit();
    for (parsed.value.recent_projects[0..@min(parsed.value.recent_projects.len, kept)]) |project| {
        const owned = allocator.dupeSentinel(u8, project, 0) catch break;
        self.projects.append(allocator, owned) catch {
            allocator.free(owned);
            break;
        };
    }
    return self;
}

pub fn deinit(self: *RecentProjects, allocator: std.mem.Allocator) void {
    for (self.projects.items) |project| allocator.free(project);
    self.projects.deinit(allocator);
    if (self.path) |path| allocator.free(path);
}

/// `project` opened: first, once, and written.
pub fn remember(self: *RecentProjects, allocator: std.mem.Allocator, io: std.Io, project: []const u8) void {
    recent.remember(allocator, &self.projects, project, kept) catch return;
    const file_path = self.path orelse return;
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    std.json.Stringify.value(File{ .recent_projects = @ptrCast(self.projects.items) }, .{ .whitespace = .indent_2 }, &out.writer) catch return;
    Document.writeAtomically(io, file_path, out.written()) catch |err| log.warn("cannot write {s} ({t})", .{ file_path, err });
}

/// Whether `directory` is a project an editor can be opened on: its own build, and a `project.zon`.
pub fn isProject(io: std.Io, directory: []const u8) bool {
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    for ([_][]const u8{ "project.zon", "build.zig" }) |name| {
        const path = std.fmt.bufPrint(&buffer, "{s}/{s}", .{ directory, name }) catch return false;
        std.Io.Dir.cwd().access(io, path, .{}) catch return false;
    }
    return true;
}
