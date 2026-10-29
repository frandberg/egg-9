//! The C library behind the `file_dialog` module (`src/file_dialog/`, `build/CLAUDE.md`, the file
//! dialogs): nativefiledialog-extended, built from its sources for the target's platform.

const std = @import("std");

/// nativefiledialog-extended (zlib), a plain source package pinned by tag: the one source per OS its
/// own CMake build picks, Linux's the desktop portal's (`build/CLAUDE.md`).
pub fn createNfd(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Step.Compile {
    const upstream = b.dependency("nfd", .{});
    const library = b.addLibrary(.{
        .name = "nfd",
        .root_module = b.createModule(.{
            .target = target,
            // As ImGui is built (`imgui.zig`): C++ in debug is slow, and the library's own checks are
            // what matter.
            .optimize = if (optimize == .debug) .safe else optimize,
            .link_libc = true,
        }),
    });
    const module = library.root_module;
    module.addIncludePath(upstream.path("src/include"));
    // As its CMake build compiles it with GCC or Clang.
    const cpp_flags: []const []const u8 = &.{ "-fno-exceptions", "-fno-rtti" };
    switch (target.result.os.tag) {
        .macos => {
            // No type filters are asked for: the filter API of macOS 11 and its framework go unused.
            module.addCSourceFile(.{ .file = upstream.path("src/nfd_cocoa.m"), .flags = &.{"-DNFD_MACOS_ALLOWEDCONTENTTYPES=0"} });
            module.linkFramework("AppKit", .{});
        },
        .windows => {
            module.link_libcpp = true;
            module.addCSourceFile(.{ .file = upstream.path("src/nfd_win.cpp"), .flags = cpp_flags });
            for ([_][]const u8{ "ole32", "uuid", "shell32" }) |system| module.linkSystemLibrary(system, .{});
        },
        .linux => {
            module.link_libcpp = true;
            module.addCSourceFile(.{ .file = upstream.path("src/nfd_portal.cpp"), .flags = cpp_flags ++ &[_][]const u8{"-DNFD_PORTAL"} });
            module.linkSystemLibrary("dbus-1", .{});
        },
        else => std.debug.panic("file_dialog: nativefiledialog-extended has no backend for {t}", .{target.result.os.tag}),
    }
    return library;
}
