//! The platform's own folder picker — `NSOpenPanel` on macOS, the shell's dialog on Windows, the XDG
//! desktop portal's on Linux — through nativefiledialog-extended (`editor/build.zig`).
//!
//! **Modal, and only between frames.** `pickFolder` returns when the person has chosen or cancelled,
//! and the platform runs its own event loop meanwhile, so it is never called inside `onRender`, mid
//! ImGui frame and mid recording: the editor asks for a pick (`Application.folder_pick`) and runs it
//! at the top of its next `onUpdate`.

const std = @import("std");

const log = std.log.scoped(.editor);

/// The folder chosen, `start` shown first when it is given — owned by `allocator` — or `null` when the
/// picker was cancelled. `error.FolderPickerFailed` when the platform's picker could not be shown,
/// with its reason logged.
pub fn pickFolder(allocator: std.mem.Allocator, start: ?[:0]const u8) !?[:0]u8 {
    if (NFD_Init() != .okay) return fail("starting");
    defer NFD_Quit();
    var chosen: ?[*:0]u8 = null;
    switch (NFD_PickFolderU8(&chosen, if (start) |path| path.ptr else null)) {
        .okay => {
            defer NFD_FreePathU8(chosen.?);
            return try allocator.dupeSentinel(u8, std.mem.span(chosen.?), 0);
        },
        .cancel => return null,
        .err => return fail("showing"),
    }
}

fn fail(comptime doing: []const u8) error{FolderPickerFailed} {
    log.err("the folder picker failed " ++ doing ++ ": {s}", .{if (NFD_GetError()) |reason| std.mem.span(reason) else "no reason given"});
    return error.FolderPickerFailed;
}

/// `nfdresult_t`.
const Result = enum(c_int) { err, okay, cancel };

// `nfd.h`'s UTF-8 entry points, which every backend defines.
extern fn NFD_Init() Result;
extern fn NFD_Quit() void;
extern fn NFD_PickFolderU8(out_path: *?[*:0]u8, default_path: ?[*:0]const u8) Result;
extern fn NFD_FreePathU8(path: [*:0]u8) void;
extern fn NFD_GetError() ?[*:0]const u8;
