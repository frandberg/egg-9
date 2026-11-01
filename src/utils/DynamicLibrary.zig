const std = @import("std");
const builtin = @import("builtin");

const is_windows = builtin.os.tag == .windows;

const DynamicLibrary = @This();

inner: Inner,

// `std.DynLib` is a compile error on Windows ("unsupported platform"), so Windows goes straight to
// the OS loader while every other platform delegates to std.
const Inner = if (is_windows) std.os.windows.HMODULE else std.DynLib;

const Win = if (is_windows) struct {
    const windows = std.os.windows;

    extern "kernel32" fn LoadLibraryW(
        lpLibFileName: windows.LPCWSTR,
    ) callconv(.winapi) ?windows.HMODULE;

    extern "kernel32" fn GetProcAddress(
        hModule: windows.HMODULE,
        lpProcName: [*:0]const u8,
    ) callconv(.winapi) ?windows.FARPROC;

    extern "kernel32" fn FreeLibrary(
        hLibModule: windows.HMODULE,
    ) callconv(.winapi) windows.BOOL;
} else struct {};

/// What `open` fails with: std's on every platform it loads through, and on Windows a path that is
/// not UTF-8 or a library the loader cannot open.
pub const OpenError = if (is_windows) std.mem.Allocator.Error || error{ InvalidUtf8, LibraryNotFound } else std.DynLib.Error;

/// `allocator` is only used on Windows, where the path has to be widened to UTF-16 for
/// `LoadLibraryW`. It is taken unconditionally so callers have one signature to target.
/// `error.LibraryNotFound` (Windows only) when the loader cannot open `path`.
pub fn open(allocator: std.mem.Allocator, path: []const u8) OpenError!DynamicLibrary {
    if (is_windows) {
        // Windows copies the path, so the widened copy is ours to free immediately.
        const path_w = try std.unicode.utf8ToUtf16LeAllocZ(allocator, path);
        defer allocator.free(path_w);

        const handle = Win.LoadLibraryW(path_w.ptr) orelse return error.LibraryNotFound;
        return .{ .inner = handle };
    }

    return .{ .inner = try std.DynLib.open(path) };
}

/// The symbol `name` as a `T` (a function pointer, usually), or `null` when the library has none.
pub fn lookup(self: *DynamicLibrary, comptime T: type, name: [:0]const u8) ?T {
    if (is_windows) {
        const proc = Win.GetProcAddress(self.inner, name.ptr) orelse return null;
        return @ptrCast(proc);
    }

    return self.inner.lookup(T, name);
}

pub fn close(self: *DynamicLibrary) void {
    if (is_windows) {
        // Nothing useful to do if it fails, and nothing left to unload either.
        _ = Win.FreeLibrary(self.inner);
        return;
    }

    self.inner.close();
}
