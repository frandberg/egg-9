//! What a new project is made of: its files, rendered from the templates beside this file with the
//! project's name, package name, bundle identifier, fingerprint and path to egg-9 filled in. Pure — no
//! file is read or written here — so every rule is tested without a disk.

const std = @import("std");
const asset = @import("asset");

/// The longest name Zig takes for a package (`build.zig.zon`'s `.name`).
pub const max_package_name_len = 32;

/// What a project is called, every way it is called.
pub const Names = struct {
    /// As given: the executable, the macOS bundle, the window's title. Letters, digits, `_` and `-`,
    /// starting with a letter.
    name: []const u8,
    /// `build.zig.zon`'s `.name`: the name lowercased, `-` as `_`.
    package: []const u8,
    /// Reverse-DNS: given, or `com.example.<name>` to be replaced before shipping.
    bundle_identifier: []const u8,
};

pub const NameError = error{ InvalidName, NameTooLong, NameIsKeyword, InvalidBundleIdentifier };

/// Every name the project is known by, from the name it is given and the bundle identifier, if one is.
/// Refuses a name that makes no package Zig accepts, rather than writing a `build.zig.zon` the first
/// build would refuse.
pub fn deriveNames(arena: std.mem.Allocator, name: []const u8, bundle_identifier: ?[]const u8) (NameError || std.mem.Allocator.Error)!Names {
    if (name.len == 0 or !std.ascii.isAlphabetic(name[0])) return error.InvalidName;
    for (name) |c| if (!(std.ascii.isAlphanumeric(c) or c == '_' or c == '-')) return error.InvalidName;
    if (name.len > max_package_name_len) return error.NameTooLong;

    const package = try arena.alloc(u8, name.len);
    for (package, name) |*out, c| out.* = if (c == '-') '_' else std.ascii.toLower(c);
    // A keyword is no bare identifier: `.name = .fn` does not parse.
    if (std.zig.Token.getKeyword(package) != null) return error.NameIsKeyword;

    const identifier = if (bundle_identifier) |given| given else blk: {
        const tail = try arena.alloc(u8, name.len);
        for (tail, name) |*out, c| out.* = if (c == '_') '-' else std.ascii.toLower(c);
        break :blk try std.fmt.allocPrint(arena, "com.example.{s}", .{tail});
    };
    if (!isBundleIdentifier(identifier)) return error.InvalidBundleIdentifier;
    return .{ .name = name, .package = package, .bundle_identifier = identifier };
}

/// Apple's rule: letters, digits, `-` and `.`, in at least two parts, none empty.
fn isBundleIdentifier(text: []const u8) bool {
    if (std.mem.findScalar(u8, text, '.') == null) return false;
    var parts = std.mem.splitScalar(u8, text, '.');
    while (parts.next()) |part| {
        if (part.len == 0) return false;
        for (part) |c| if (!(std.ascii.isAlphanumeric(c) or c == '-')) return false;
    }
    return true;
}

/// A package's fingerprint, as `zig init` makes one: a random id in the low half, never `0` or all
/// ones, and the CRC-32 of the package name in the high half, which Zig checks against `.name`.
pub fn makeFingerprint(random: std.Random, package: []const u8) u64 {
    const id: u64 = random.intRangeLessThan(u32, 1, 0xffffffff);
    const checksum: u64 = std.hash.Crc32.hash(package);
    return checksum << 32 | id;
}

/// egg-9's root as the project's `build.zig.zon` names it, both given absolute: relative, as Zig
/// requires of a path dependency ("expected path relative to build root"), even when the two share
/// nothing but the filesystem's root. `/` between parts on every platform, which Zig reads everywhere.
pub fn makeEnginePath(arena: std.mem.Allocator, project_root: []const u8, engine_root: []const u8) std.mem.Allocator.Error![]const u8 {
    const path = try std.fs.path.relativeAlloc(arena, project_root, null, project_root, engine_root);
    std.mem.replaceScalar(u8, path, '\\', '/');
    return if (path.len == 0) "." else path;
}

/// A placeholder's value: `{{key}}` in a template becomes `value`.
pub const Value = struct { key: []const u8, value: []const u8 };

pub const RenderError = error{ UnknownPlaceholder, UnterminatedPlaceholder } || std.mem.Allocator.Error;

/// `template` with every `{{key}}` replaced by its value. A placeholder with no value, or one never
/// closed, is an error, never left in the output: a file that compiled with `{{name}}` in a string
/// would ship it.
pub fn render(allocator: std.mem.Allocator, template: []const u8, values: []const Value) RenderError![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var rest = template;
    while (std.mem.find(u8, rest, "{{")) |open| {
        try out.appendSlice(allocator, rest[0..open]);
        const after = rest[open + 2 ..];
        const close = std.mem.find(u8, after, "}}") orelse return error.UnterminatedPlaceholder;
        const key = after[0..close];
        const value = for (values) |candidate| {
            if (std.mem.eql(u8, candidate.key, key)) break candidate.value;
        } else return error.UnknownPlaceholder;
        try out.appendSlice(allocator, value);
        rest = after[close + 2 ..];
    }
    try out.appendSlice(allocator, rest);
    return out.toOwnedSlice(allocator);
}

/// One file of a new project: where it goes, from the project's root, and its contents.
pub const File = struct { path: []const u8, bytes: []const u8 };

/// The templates, each with where its file goes. The registry is not among them: it is written by the
/// registry's own writer (`asset.Registry.write`), so it is in the format the next build reads.
const templates = [_]struct { path: []const u8, template: []const u8 }{
    .{ .path = "build.zig", .template = @embedFile("templates/build.zig.tmpl") },
    .{ .path = "build.zig.zon", .template = @embedFile("templates/build.zig.zon.tmpl") },
    .{ .path = "project.zon", .template = @embedFile("templates/project.zon.tmpl") },
    .{ .path = "src/root.zig", .template = @embedFile("templates/root.zig.tmpl") },
    .{ .path = "src/game/root.zig", .template = @embedFile("templates/game_root.zig.tmpl") },
    .{ .path = "src/game/Game.zig", .template = @embedFile("templates/Game.zig.tmpl") },
    .{ .path = scene_path, .template = @embedFile("templates/main.json.tmpl") },
    .{ .path = ".gitignore", .template = @embedFile("templates/gitignore.tmpl") },
};

const registry_path = "assets/registry.json";
/// The first scene, from the project's root: `project.zon`'s `first_scene`.
const scene_path = "assets/scenes/main.json";

/// Every file of a new project. `engine_path` is egg-9's root from the project's, with `/` between
/// its parts on every platform.
pub fn makeFiles(arena: std.mem.Allocator, random: std.Random, names: Names, engine_path: []const u8) RenderError![]const File {
    var fingerprint_text: [16]u8 = undefined;
    _ = std.fmt.bufPrint(&fingerprint_text, "{x:0>16}", .{makeFingerprint(random, names.package)}) catch unreachable;
    var entity_uuid: [36]u8 = undefined;
    var camera_uuid: [36]u8 = undefined;
    const values = [_]Value{
        .{ .key = "name", .value = names.name },
        .{ .key = "package", .value = names.package },
        .{ .key = "bundle_identifier", .value = names.bundle_identifier },
        .{ .key = "fingerprint", .value = &fingerprint_text },
        // Escaped as a Zig string's contents: a path may hold a quote or a backslash.
        .{ .key = "engine_path", .value = try std.fmt.allocPrint(arena, "{f}", .{std.zig.fmtString(engine_path)}) },
        .{ .key = "entity_uuid", .value = asset.EntityUuid.generate(random).toString(&entity_uuid) },
        .{ .key = "camera_uuid", .value = asset.EntityUuid.generate(random).toString(&camera_uuid) },
    };

    var files: std.ArrayList(File) = .empty;
    inline for (templates) |entry| {
        try files.append(arena, .{ .path = entry.path, .bytes = try render(arena, entry.template, &values) });
    }

    // One scene, so no name or uuid is taken and nothing fails validation; the registry is written
    // into memory, so a write that fails is out of memory.
    var registry: asset.Registry = .{};
    registry.add(arena, .{
        .name = "main",
        .uuid = .generate(random),
        .source_path = scene_path["assets/".len..],
        .metadata = .{ .scene = .{} },
    }) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        error.DuplicateAssetName, error.DuplicateAssetUuid => unreachable,
    };
    var written: std.Io.Writer.Allocating = .init(arena);
    registry.write(&written.writer) catch |err| switch (err) {
        error.WriteFailed => return error.OutOfMemory,
        else => unreachable,
    };
    written.writer.writeByte('\n') catch return error.OutOfMemory;
    try files.append(arena, .{ .path = registry_path, .bytes = written.written() });
    return files.items;
}

test "a name becomes a package Zig takes, and a bundle identifier Apple does" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const names = try deriveNames(arena.allocator(), "Space-Game_2", null);
    try std.testing.expectEqualStrings("space_game_2", names.package);
    try std.testing.expectEqualStrings("com.example.space-game-2", names.bundle_identifier);
    try std.testing.expect(std.zig.isValidId(names.package));

    try std.testing.expectEqualStrings("org.me.x", (try deriveNames(arena.allocator(), "X", "org.me.x")).bundle_identifier);
}

test "a name no package can have is refused" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectError(error.InvalidName, deriveNames(a, "", null));
    try std.testing.expectError(error.InvalidName, deriveNames(a, "2fast", null));
    try std.testing.expectError(error.InvalidName, deriveNames(a, "My Game", null));
    try std.testing.expectError(error.NameIsKeyword, deriveNames(a, "Fn", null));
    try std.testing.expectError(error.NameTooLong, deriveNames(a, "Abcdefghijklmnopqrstuvwxyz0123456", null));
    _ = try deriveNames(a, "Abcdefghijklmnopqrstuvwxyz012345", null);
    try std.testing.expectError(error.InvalidBundleIdentifier, deriveNames(a, "Game", "game"));
    try std.testing.expectError(error.InvalidBundleIdentifier, deriveNames(a, "Game", "com..game"));
    try std.testing.expectError(error.InvalidBundleIdentifier, deriveNames(a, "Game", "com.my_game"));
}

/// Zig's own check (`Package.Fingerprint.validate`, in the compiler, which no module can import),
/// restated so the test asks what Zig will ask.
fn isValidFingerprint(fingerprint: u64, package: []const u8) bool {
    const id: u32 = @truncate(fingerprint);
    const checksum: u32 = @truncate(fingerprint >> 32);
    if (id == 0 or id == 0xffffffff) return false;
    return checksum == std.hash.Crc32.hash(package);
}

test "a fingerprint is what Zig checks for its package's name" {
    var prng: std.Random.DefaultPrng = .init(7);
    for (0..64) |_| {
        const fingerprint = makeFingerprint(prng.random(), "space_game");
        try std.testing.expect(isValidFingerprint(fingerprint, "space_game"));
        try std.testing.expect(!isValidFingerprint(fingerprint, "space_gamf"));
    }
}

test "egg-9 is named from the project relatively, as Zig requires" {
    if (@import("builtin").os.tag == .windows) return error.SkipZigTest;
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqualStrings("../egg-9", try makeEnginePath(a, "/home/me/dev/game", "/home/me/dev/egg-9"));
    try std.testing.expectEqualStrings("../..", try makeEnginePath(a, "/home/me/dev/egg-9/examples/x", "/home/me/dev/egg-9"));
    try std.testing.expectEqualStrings("../../home/me/egg-9", try makeEnginePath(a, "/tmp/game", "/home/me/egg-9"));
}

test "every placeholder is filled, and one with no value is refused" {
    const values = [_]Value{ .{ .key = "a", .value = "1" }, .{ .key = "bc", .value = "" } };
    const rendered = try render(std.testing.allocator, "x{{a}}y{{bc}}{{a}}", &values);
    defer std.testing.allocator.free(rendered);
    try std.testing.expectEqualStrings("x1y1", rendered);
    try std.testing.expectError(error.UnknownPlaceholder, render(std.testing.allocator, "{{d}}", &values));
    try std.testing.expectError(error.UnterminatedPlaceholder, render(std.testing.allocator, "{{a", &values));
}

test "a new project's sources parse, its scene holds a camera and a square, and its registry names it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var prng: std.Random.DefaultPrng = .init(1);
    const names = try deriveNames(a, "Probe", null);
    const files = try makeFiles(a, prng.random(), names, "../a \"quoted\" path");

    var seen_registry = false;
    for (files) |file| {
        const is_zig = std.mem.endsWith(u8, file.path, ".zig");
        const is_zon = std.mem.endsWith(u8, file.path, ".zon");
        if (is_zig or is_zon) {
            const source = try a.dupeSentinel(u8, file.bytes, 0);
            var tree = try std.zig.Ast.parse(a, source, .{ .mode = if (is_zon) .zon else .zig });
            if (tree.errors.len != 0) {
                std.debug.print("{s} does not parse\n", .{file.path});
                return error.TestUnexpectedResult;
            }
            tree.deinit(a);
        }
        if (std.mem.eql(u8, file.path, scene_path)) {
            const tags = try asset.scene.readEntityTags(a, file.bytes);
            try std.testing.expectEqual(2, tags.len);
            try std.testing.expectEqualStrings("camera", tags[0].tag);
            try std.testing.expectEqualStrings("origin", tags[1].tag);
            // The settings name the camera: the one entity whose uuid the file holds twice.
            try std.testing.expectEqual(2, std.mem.count(u8, file.bytes, tags[0].uuid));
        }
        if (std.mem.eql(u8, file.path, registry_path)) {
            seen_registry = true;
            var registry = try asset.Registry.parse(a, file.bytes);
            const entry = registry.find("main") orelse return error.TestUnexpectedResult;
            try std.testing.expectEqualStrings(scene_path["assets/".len..], entry.source_path);
            try std.testing.expectEqual(.scene, entry.kind());
        }
        if (std.mem.eql(u8, file.path, "build.zig.zon")) {
            try std.testing.expect(std.mem.find(u8, file.bytes, "\"../a \\\"quoted\\\" path\"") != null);
            try std.testing.expect(std.mem.find(u8, file.bytes, ".name = .probe,") != null);
        }
    }
    try std.testing.expect(seen_registry);
}

test "a new project's project.zon names the files the project is made with" {
    // The template writes its paths out, and the scaffold places the files: a path changed on one side
    // alone is a project whose build or editor looks for a file that is not there.
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var prng: std.Random.DefaultPrng = .init(1);
    const names = try deriveNames(a, "Probe", "org.me.probe");
    const files = try makeFiles(a, prng.random(), names, "../egg-9");

    const zon = for (files) |file| {
        if (std.mem.eql(u8, file.path, asset.Project.file_name)) break file.bytes;
    } else return error.TestUnexpectedResult;
    var diagnostics: std.zon.parse.Diagnostics = .{ .errors = &.{} };
    const project = try asset.Project.parse(std.testing.allocator, a, try a.dupeSentinel(u8, zon, 0), &diagnostics);
    try std.testing.expectEqualStrings("Probe", project.name);
    try std.testing.expectEqualStrings("org.me.probe", project.bundle_identifier);
    for ([_][]const u8{ project.registry, project.first_scene, project.game, project.program }) |named| {
        for (files) |file| {
            if (std.mem.eql(u8, file.path, named)) break;
        } else {
            std.debug.print("project.zon names {s}, which the project is not made with\n", .{named});
            return error.TestUnexpectedResult;
        }
    }
}
