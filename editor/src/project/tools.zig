//! The build tools the editor carries beside its executable (`build/CLAUDE.md`), handed to every build
//! of a project as the options its build reads them from: `-D<tool>=<path>`, each the full path of the
//! tool's executable, named as egg-9's build names them (`editor_options.tool_names`). A project builds
//! no tools of its own, and refuses to build without these.
//!
//! A project naming egg-9 by URL is built against the editor's own egg-9 instead (`findForkFlag`), so
//! the game library it builds carries the editor's fingerprint.
//!
//! The editor hands neither to a build itself: it runs every build through `egg9` (`findCli`), which
//! adds both, and ends the build if the editor ends.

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

/// The path of `egg9`, the editor's command line, beside the running executable, in `allocator`. Fails
/// as `findFlags` does.
pub fn findCli(allocator: std.mem.Allocator, io: std.Io) FindError![:0]u8 {
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    const length = try std.process.executableDirPath(io, &buffer);
    return makeCliPath(allocator, buffer[0..length], builtin.target.exeFileExt());
}

/// `egg9`'s path in `directory`, its executable's name with `extension`.
fn makeCliPath(allocator: std.mem.Allocator, directory: []const u8, extension: []const u8) std.mem.Allocator.Error![:0]u8 {
    return std.fmt.allocPrintSentinel(allocator, "{s}{c}{s}{s}", .{ directory, std.fs.path.sep, options.cli_name, extension }, 0);
}

test "egg9 is found beside the editor by the name its build gives it" {
    const path = try makeCliPath(std.testing.allocator, "/e/bin", ".exe");
    defer std.testing.allocator.free(path);
    try std.testing.expectEqualStrings("/e/bin" ++ std.fs.path.sep_str ++ "egg9.exe", path);
}

/// `path` — egg-9's root or the `zig` the editor builds with, as its build named them
/// (`editor_options`) — as an absolute path in `allocator`: as it is when absolute, a default install's,
/// which names this checkout and this compiler where they are; else from the running executable's
/// directory, a portable install's, which names what its bundle carries (`editor/build.zig`). Fails as
/// `findFlags` does.
pub fn resolveFromExecutable(allocator: std.mem.Allocator, io: std.Io, path: []const u8) FindError![:0]u8 {
    if (std.fs.path.isAbsolute(path)) return allocator.dupeSentinel(u8, path, 0);
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    const length = try std.process.executableDirPath(io, &buffer);
    return resolveFrom(allocator, buffer[0..length], path);
}

/// `path` from `directory`, `..` and `.` taken out.
fn resolveFrom(allocator: std.mem.Allocator, directory: []const u8, path: []const u8) std.mem.Allocator.Error![:0]u8 {
    const resolved = try std.fs.path.resolve(allocator, &.{ directory, path });
    defer allocator.free(resolved);
    return allocator.dupeSentinel(u8, resolved, 0);
}

test "a portable install's paths are found from the executable's directory, in its bundle" {
    const engine = try resolveFrom(std.testing.allocator, "/Applications/egg-9 Editor.app/Contents/MacOS", "../Resources/egg-9");
    defer std.testing.allocator.free(engine);
    try std.testing.expectEqualStrings("/Applications/egg-9 Editor.app/Contents/Resources/egg-9", engine);
}

/// Frees what `findFlags` returned.
pub fn freeFlags(allocator: std.mem.Allocator, flags: *const Flags) void {
    for (flags) |flag| allocator.free(flag);
}

pub const FindForkError = std.mem.Allocator.Error;

/// `--fork=<engine_root>` when the project in `project_root` names egg-9 by URL in its `build.zig.zon`,
/// in `arena`, what reading it needs taken from `gpa` and given back: Zig then builds it against the egg-9 at `engine_root` rather than the commit it
/// names. `null` for a project naming egg-9 by path, which is that egg-9 already and which `--fork`
/// refuses, and for one whose `build.zig.zon` cannot be read, which its build reports itself.
pub fn findForkFlag(gpa: std.mem.Allocator, arena: std.mem.Allocator, io: std.Io, project_root: []const u8, engine_root: []const u8) FindForkError!?[:0]u8 {
    const path = try std.fs.path.join(gpa, &.{ project_root, "build.zig.zon" });
    defer gpa.free(path);
    const source = std.Io.Dir.cwd().readFileAllocOptions(io, path, gpa, .limited(1 << 20), .of(u8), 0) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => return null,
    };
    defer gpa.free(source);
    return if (try isEngineByUrl(gpa, source)) try std.fmt.allocPrintSentinel(arena, "--fork={s}", .{engine_root}, 0) else null;
}

/// Whether a `build.zig.zon`'s `source` names egg-9 by URL. A manifest that does not parse names it by
/// nothing. `gpa` is the parser's scratch, which it gives back: never an arena.
fn isEngineByUrl(gpa: std.mem.Allocator, source: [:0]const u8) std.mem.Allocator.Error!bool {
    const Manifest = struct {
        dependencies: struct {
            egg_9: ?struct { url: ?[]const u8 = null } = null,
        } = .{},
    };
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const manifest = std.zon.parse.fromSlice(Manifest, .{ .gpa = gpa, .arena = arena.allocator(), .source = source, .diagnostics = &diagnostics, .ignore_unknown_fields = true }) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        error.ParseZon => return false,
    };
    const engine = manifest.dependencies.egg_9 orelse return false;
    return engine.url != null;
}

test "a project naming egg-9 by URL is forked onto the editor's, one naming it by path or not at all is not" {
    const by_url =
        \\.{
        \\    .name = .examples,
        \\    .version = "0.0.0",
        \\    .fingerprint = 0x1234,
        \\    .dependencies = .{
        \\        .egg_9 = .{ .url = "https://github.com/frandberg/egg-9/archive/0123.tar.gz", .hash = "egg_9-0.1.0-abc" },
        \\        .other = .{ .path = "../other", .lazy = true },
        \\    },
        \\    .paths = .{""},
        \\}
    ;
    try std.testing.expect(try isEngineByUrl(std.testing.allocator, by_url));
    try std.testing.expect(!try isEngineByUrl(std.testing.allocator, ".{ .name = .game, .dependencies = .{ .egg_9 = .{ .path = \"../..\" } } }"));
    try std.testing.expect(!try isEngineByUrl(std.testing.allocator, ".{ .name = .game, .dependencies = .{} }"));
    try std.testing.expect(!try isEngineByUrl(std.testing.allocator, ".{ .name = "));
}

test "the fork names the engine's root, and a project with no build.zig.zon has none" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(std.testing.io, ".", std.testing.allocator);
    defer std.testing.allocator.free(root);
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectEqual(null, try findForkFlag(std.testing.allocator, arena.allocator(), std.testing.io, root, "/e/egg-9"));
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "build.zig.zon", .data = ".{ .dependencies = .{ .egg_9 = .{ .url = \"https://e/egg-9.tar.gz\" } } }" });
    try std.testing.expectEqualStrings("--fork=/e/egg-9", (try findForkFlag(std.testing.allocator, arena.allocator(), std.testing.io, root, "/e/egg-9")).?);
}

test "each tool is passed as its option, its executable's full path in the directory" {
    const flags = try makeFlags(std.testing.allocator, "/e/bin", ".exe");
    defer freeFlags(std.testing.allocator, &flags);
    const sep = std.fs.path.sep_str;
    try std.testing.expectEqual(7, flags.len);
    try std.testing.expectEqualStrings("-Dmr_glsl=/e/bin" ++ sep ++ "mr_glsl.exe", flags[0]);
    try std.testing.expectEqualStrings("-Dspirv_cross=/e/bin" ++ sep ++ "spirv_cross.exe", flags[1]);
    try std.testing.expectEqualStrings("-Dasset_registry=/e/bin" ++ sep ++ "asset_registry.exe", flags[2]);
    try std.testing.expectEqualStrings("-Dasset_baker=/e/bin" ++ sep ++ "asset_baker.exe", flags[3]);
    try std.testing.expectEqualStrings("-Dfingerprint=/e/bin" ++ sep ++ "fingerprint.exe", flags[4]);
    try std.testing.expectEqualStrings("-Dapple-api=/e/bin" ++ sep ++ "apple-api.exe", flags[5]);
    try std.testing.expectEqualStrings("-Ddarwin-zig-generator=/e/bin" ++ sep ++ "darwin-zig-generator.exe", flags[6]);
}

test "making the options frees what it made when memory runs out" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, struct {
        fn make(allocator: std.mem.Allocator) !void {
            const flags = try makeFlags(allocator, "/e/bin", "");
            freeFlags(allocator, &flags);
        }
    }.make, .{});
}
