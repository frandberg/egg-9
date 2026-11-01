//! Files written whole.

const std = @import("std");

/// What `writeAtomically` fails with: making the temporary file, writing, syncing and renaming it.
pub const WriteAtomicallyError = std.Io.Dir.CreateFileAtomicError || std.Io.File.Writer.Error || std.Io.File.SyncError || std.Io.File.Atomic.ReplaceError;

/// Replace the file at `path` with `data`, all or nothing: written to a temporary file beside it, synced,
/// then renamed over it, so the old file is whole until the new one is.
pub fn writeAtomically(io: std.Io, path: []const u8, data: []const u8) WriteAtomicallyError!void {
    var atomic = try std.Io.Dir.cwd().createFileAtomic(io, path, .{ .replace = true });
    defer atomic.deinit(io);
    try atomic.file.writeStreamingAll(io, data);
    // On disk before the rename makes it the file, or a power cut could leave the new name on an
    // empty file.
    try atomic.file.sync(io);
    try atomic.replace(io);
}

test "a file written atomically holds exactly the new bytes, over a longer file that was there" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const directory = try tmp.dir.realPathFileAlloc(std.testing.io, ".", std.testing.allocator);
    defer std.testing.allocator.free(directory);
    const path = try std.fs.path.join(std.testing.allocator, &.{ directory, "settings.json" });
    defer std.testing.allocator.free(path);
    try writeAtomically(std.testing.io, path, "the first, longer contents");
    try writeAtomically(std.testing.io, path, "second");
    const read = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, path, std.testing.allocator, .limited(64));
    defer std.testing.allocator.free(read);
    try std.testing.expectEqualStrings("second", read);
}
