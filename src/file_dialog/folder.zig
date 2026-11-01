//! Picking a folder.

const std = @import("std");
const nfd = @import("nfd.zig");

const log = std.log.scoped(.file_dialog);

/// The folder chosen, `start` shown first when it is given — owned by `allocator` — or `null` when the
/// picker was cancelled. `error.FolderPickerUnavailable` when the platform's picker could not be shown,
/// with its reason logged.
pub fn pickFolder(allocator: std.mem.Allocator, start: ?[:0]const u8) (std.mem.Allocator.Error || error{FolderPickerUnavailable})!?[:0]u8 {
    if (nfd.NFD_Init() != .okay) return fail("starting");
    defer nfd.NFD_Quit();
    var chosen: ?[*:0]u8 = null;
    switch (nfd.NFD_PickFolderU8(&chosen, if (start) |path| path.ptr else null)) {
        .okay => {
            defer nfd.NFD_FreePathU8(chosen.?);
            return try allocator.dupeSentinel(u8, std.mem.span(chosen.?), 0);
        },
        .cancel => return null,
        .err => return fail("showing"),
    }
}

fn fail(comptime doing: []const u8) error{FolderPickerUnavailable} {
    log.err("the folder picker failed " ++ doing ++ ": {s}", .{if (nfd.NFD_GetError()) |reason| std.mem.span(reason) else "no reason given"});
    return error.FolderPickerUnavailable;
}
