//! The C library behind the `file_dialog` module (`src/file_dialog/`, `build/CLAUDE.md`, the file
//! dialogs): nativefiledialog-extended, built from its sources for the target's platform.

const std = @import("std");

/// nativefiledialog-extended (zlib), a plain source package pinned by tag: macOS's source of its own,
/// as its CMake build picks it (`build/CLAUDE.md`).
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
    // No type filters are asked for: the filter API of macOS 11 and its framework go unused.
    module.addCSourceFile(.{ .file = upstream.path("src/nfd_cocoa.m"), .flags = &.{"-DNFD_MACOS_ALLOWEDCONTENTTYPES=0"} });
    module.linkFramework("AppKit", .{});
    return library;
}
