//! What the editor remembers between runs beside its window layout, which ImGui keeps itself: which
//! panels are closed. Kept as JSON in the editor's settings directory (`layout.findSettingsPath`),
//! read once and written whenever it changes, so a crash loses nothing chosen before it.
//!
//! **Closed panels are listed, not open ones**, by title: a panel added later is open the first time,
//! and a title a later editor no longer has is ignored.

const std = @import("std");
const panels = @import("panels.zig");
const Document = @import("../document/Document.zig");

const log = std.log.scoped(.editor);

const Settings = @This();

/// Where it is kept, or `null` when there is no settings directory: nothing is then remembered.
path: ?[:0]u8,
open: panels.Open = .initFill(true),

/// The file's shape.
const File = struct {
    closed_panels: []const []const u8 = &.{},
};

/// Read what `path` holds; a file that is missing or cannot be read leaves every panel open.
pub fn load(allocator: std.mem.Allocator, io: std.Io, path: ?[:0]u8) Settings {
    var self: Settings = .{ .path = path };
    const file_path = path orelse return self;
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, file_path, allocator, .limited(1 << 16)) catch |err| switch (err) {
        error.FileNotFound => return self,
        else => {
            log.warn("cannot read {s} ({t}); every panel is open", .{ file_path, err });
            return self;
        },
    };
    defer allocator.free(bytes);
    self.open = parse(allocator, bytes) catch |err| {
        log.warn("{s} is not the editor's settings ({t}); every panel is open", .{ file_path, err });
        return self;
    };
    return self;
}

pub fn deinit(self: *Settings, allocator: std.mem.Allocator) void {
    if (self.path) |path| allocator.free(path);
}

fn parse(allocator: std.mem.Allocator, bytes: []const u8) !panels.Open {
    const parsed = try std.json.parseFromSlice(File, allocator, bytes, .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    var open: panels.Open = .initFill(true);
    for (parsed.value.closed_panels) |closed| {
        for (std.enums.values(panels.Id)) |id| {
            if (panels.panel(id).closable and std.mem.eql(u8, closed, panels.title(id))) open.set(id, false);
        }
    }
    return open;
}

/// Write it back, all or nothing; a failure is logged and forgotten — the editor works on.
pub fn save(self: *const Settings, allocator: std.mem.Allocator, io: std.Io) void {
    const file_path = self.path orelse return;
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    write(self.open, &out.writer) catch return;
    Document.writeAtomically(io, file_path, out.written()) catch |err| log.warn("cannot write {s} ({t})", .{ file_path, err });
}

fn write(open: panels.Open, writer: *std.Io.Writer) !void {
    var closed: [std.enums.values(panels.Id).len][]const u8 = undefined;
    var count: usize = 0;
    for (std.enums.values(panels.Id)) |id| if (!open.get(id)) {
        closed[count] = panels.title(id);
        count += 1;
    };
    try std.json.Stringify.value(File{ .closed_panels = closed[0..count] }, .{ .whitespace = .indent_2 }, writer);
}

test "closed panels are written by title and read back, and an unknown title is ignored" {
    var open: panels.Open = .initFill(true);
    open.set(.log, false);
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try write(open, &out.writer);
    const read = try parse(std.testing.allocator, out.written());
    try std.testing.expect(!read.get(.log));
    try std.testing.expect(read.get(.inspector));

    const unknown = try parse(std.testing.allocator, "{\"closed_panels\": [\"Timeline\", \"Hierarchy\"]}");
    try std.testing.expect(!unknown.get(.hierarchy));
    try std.testing.expect(unknown.get(.log));
    // The viewport cannot be closed, so a file saying so is ignored.
    try std.testing.expect((try parse(std.testing.allocator, "{\"closed_panels\": [\"Viewport\"]}")).get(.viewport));
}
