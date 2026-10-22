//! `utils.pe` on a Windows DLL Zig's own linker wrote — not a hand-made image: a tiny library
//! cross-compiled for x86_64-windows by the build (`build/internal/modules.zig`, `windows_dll_fixture`),
//! so the CodeView record read is the one a game library built for Windows carries.

const std = @import("std");
const utils = @import("utils");

test "a Windows DLL Zig built names its pdb by file name, which stripping leaves as it is" {
    const built = @embedFile("windows_dll_fixture");
    const image = try std.testing.allocator.dupe(u8, built);
    defer std.testing.allocator.free(image);
    const stripped = (try utils.pe.stripDebugInfoPath(image)).?;
    try std.testing.expectEqualStrings("fixture.pdb", stripped.name);
    try std.testing.expect(!stripped.rewritten);
    try std.testing.expectEqualSlices(u8, built, image);
}
