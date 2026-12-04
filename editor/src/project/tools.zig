//! The build tools the editor carries beside its executable (`build/CLAUDE.md`), handed to every build
//! of a project as the options its build reads them from: `-D<tool>=<path>`, each the full path of the
//! tool's executable, named as egg-9's build names them (`editor_options.tool_names`). A project builds
//! no tools of its own, and refuses to build without these.

const std = @import("std");
const builtin = @import("builtin");
const options = @import("editor_options");

/// One option per tool.
pub const Flags = [options.tool_names.len][]u8;

pub const FindError = std.process.ExecutablePathError || std.mem.Allocator.Error;

/// The options for the tools beside the running executable, each owned by `allocator`. Fails as
/// `std.process.executableDirPath` does when the platform will not say where the executable is.
pub fn findFlags(allocator: std.mem.Allocator, io: std.Io) FindError!Flags {
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    const length = try std.process.executableDirPath(io, &buffer);
    return makeFlags(allocator, buffer[0..length], builtin.target.exeFileExt());
}

/// The options for the tools in `directory`, each its executable's name with `extension`.
fn makeFlags(allocator: std.mem.Allocator, directory: []const u8, extension: []const u8) std.mem.Allocator.Error!Flags {
    var flags: Flags = undefined;
    var made: usize = 0;
    errdefer for (flags[0..made]) |flag| allocator.free(flag);
    for (options.tool_names, &flags) |name, *flag| {
        flag.* = try std.fmt.allocPrint(allocator, "-D{s}={s}{c}{s}{s}", .{ name, directory, std.fs.path.sep, name, extension });
        made += 1;
    }
    return flags;
}

/// Frees what `findFlags` returned.
pub fn freeFlags(allocator: std.mem.Allocator, flags: *const Flags) void {
    for (flags) |flag| allocator.free(flag);
}

test "each tool is passed as its option, its executable's full path in the directory" {
    const flags = try makeFlags(std.testing.allocator, "/e/bin", ".exe");
    defer freeFlags(std.testing.allocator, &flags);
    const sep = std.fs.path.sep_str;
    try std.testing.expectEqual(5, flags.len);
    try std.testing.expectEqualStrings("-Dmr_glsl=/e/bin" ++ sep ++ "mr_glsl.exe", flags[0]);
    try std.testing.expectEqualStrings("-Dspirv_cross=/e/bin" ++ sep ++ "spirv_cross.exe", flags[1]);
    try std.testing.expectEqualStrings("-Dasset_registry=/e/bin" ++ sep ++ "asset_registry.exe", flags[2]);
    try std.testing.expectEqualStrings("-Dasset_baker=/e/bin" ++ sep ++ "asset_baker.exe", flags[3]);
    try std.testing.expectEqualStrings("-Dfingerprint=/e/bin" ++ sep ++ "fingerprint.exe", flags[4]);
}

test "making the options frees what it made when memory runs out" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, struct {
        fn make(allocator: std.mem.Allocator) !void {
            const flags = try makeFlags(allocator, "/e/bin", "");
            freeFlags(allocator, &flags);
        }
    }.make, .{});
}
