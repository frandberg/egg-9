const std = @import("std");
const engine = @import("engine");

const Asset = engine.Asset;

const Entry = Asset.Info;

pub fn main(init: std.process.Init) !void {
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, init.gpa);
    defer args.deinit();

    _ = args.next();
    const asset_root = args.next() orelse return usage();
    const manifest_path = args.next() orelse return usage();
    if (args.next() != null) return usage();

    try generate(init.io, init.gpa, asset_root, manifest_path);
}

fn usage() !void {
    std.debug.print("usage: AssetManifest <asset-root> <manifest-path>\n", .{});
    return error.InvalidArgs;
}

fn generate(io: std.Io, allocator: std.mem.Allocator, asset_root: []const u8, manifest_path: []const u8) !void {
    var entries: std.ArrayList(Entry) = .empty;
    defer deinitEntries(allocator, &entries);

    try loadExistingManifest(io, allocator, manifest_path, &entries);
    const random_source = std.Random.IoSource{ .io = io };
    try scanAssets(io, allocator, asset_root, random_source.interface(), &entries);

    std.mem.sort(Entry, entries.items, {}, lessThanEntry);

    var output: std.ArrayList(u8) = .empty;
    defer output.deinit(allocator);

    try output.appendSlice(allocator, "# uuid kind source_path artifact_path\n");
    for (entries.items) |entry| {
        var id_buffer: [36]u8 = undefined;
        const handle = entry.handle;
        const line = try std.fmt.allocPrint(allocator, "{s} {s} {s} {s}\n", .{
            handle.toString(&id_buffer),
            @tagName(handle.kind()),
            entry.source_path,
            entry.artifact_path,
        });
        defer allocator.free(line);
        try output.appendSlice(allocator, line);
    }

    try std.Io.Dir.cwd().writeFile(io, .{
        .sub_path = manifest_path,
        .data = output.items,
    });
}

fn loadExistingManifest(io: std.Io, allocator: std.mem.Allocator, manifest_path: []const u8, entries: *std.ArrayList(Entry)) !void {
    const bytes = std.Io.Dir.cwd().readFileAlloc(
        io,
        manifest_path,
        allocator,
        .limited(1024 * 1024),
    ) catch |err| switch (err) {
        error.FileNotFound => return,
        else => |e| return e,
    };
    defer allocator.free(bytes);

    var line_it = std.mem.splitScalar(u8, bytes, '\n');
    while (line_it.next()) |raw_line| {
        const without_comment = if (std.mem.indexOfScalar(u8, raw_line, '#')) |comment_start|
            raw_line[0..comment_start]
        else
            raw_line;
        const line = std.mem.trim(u8, without_comment, " \t\r");
        if (line.len == 0) continue;

        var token_it = std.mem.tokenizeAny(u8, line, " \t\r");
        const handle_text = token_it.next() orelse return error.InvalidAssetManifest;
        const kind_text = token_it.next() orelse return error.InvalidAssetManifest;
        const source_path = token_it.next() orelse return error.InvalidAssetManifest;
        const artifact_path = token_it.next() orelse return error.InvalidAssetManifest;
        if (token_it.next() != null) return error.InvalidAssetManifest;

        const kind = Asset.Kind.parse(kind_text) catch return error.InvalidAssetManifestKind;
        const handle = Asset.Handle.parse(kind, handle_text) catch return error.InvalidAssetManifestUuid;
        try appendEntry(allocator, entries, Asset.Info.fromHandle(handle, source_path, artifact_path));
    }
}

fn scanAssets(io: std.Io, allocator: std.mem.Allocator, asset_root: []const u8, random: std.Random, entries: *std.ArrayList(Entry)) !void {
    var dir = try std.Io.Dir.cwd().openDir(io, asset_root, .{ .iterate = true });
    defer dir.close(io);

    var walker = try dir.walk(allocator);
    defer walker.deinit();

    while (try walker.next(io)) |entry| {
        if (entry.kind != .file) continue;

        const kind = inferKind(entry.path) orelse continue;
        const source_path = try std.fs.path.join(allocator, &.{ asset_root, entry.path });
        defer allocator.free(source_path);

        if (findBySourcePath(entries.items, source_path) != null) continue;

        const artifact_path = try artifactPathForSource(allocator, kind, entry.path);
        defer allocator.free(artifact_path);

        try appendEntry(allocator, entries, Asset.Info.fromHandle(generateHandle(kind, random), source_path, artifact_path));
    }
}

fn inferKind(path: []const u8) ?Asset.Kind {
    const extension = std.fs.path.extension(path);
    if (std.mem.eql(u8, extension, ".spv")) return .shader;
    if (std.mem.eql(u8, extension, ".vert")) return .shader;
    if (std.mem.eql(u8, extension, ".frag")) return .shader;
    if (std.mem.eql(u8, extension, ".bmp")) return .texture;
    if (std.mem.eql(u8, extension, ".png")) return .texture;
    return null;
}

fn appendEntry(allocator: std.mem.Allocator, entries: *std.ArrayList(Entry), entry: Entry) !void {
    const source_path = try allocator.dupe(u8, entry.source_path);
    errdefer allocator.free(source_path);

    const artifact_path = try allocator.dupe(u8, entry.artifact_path);
    errdefer allocator.free(artifact_path);

    try entries.append(allocator, Asset.Info.fromHandle(entry.handle, source_path, artifact_path));
}

fn artifactPathForSource(allocator: std.mem.Allocator, kind: Asset.Kind, source_path: []const u8) ![]u8 {
    const basename = std.fs.path.basename(source_path);
    return switch (kind) {
        .shader => shaderArtifactPath(allocator, basename),
        .texture => std.fs.path.join(allocator, &.{ "textures", basename }),
    };
}

fn shaderArtifactPath(allocator: std.mem.Allocator, basename: []const u8) ![]u8 {
    if (std.mem.endsWith(u8, basename, ".spv")) {
        return std.fs.path.join(allocator, &.{ "shaders", basename });
    }

    const artifact_name = try std.fmt.allocPrint(allocator, "{s}.spv", .{basename});
    defer allocator.free(artifact_name);
    return std.fs.path.join(allocator, &.{ "shaders", artifact_name });
}

fn deinitEntries(allocator: std.mem.Allocator, entries: *std.ArrayList(Entry)) void {
    for (entries.items) |entry| {
        allocator.free(entry.source_path);
        allocator.free(entry.artifact_path);
    }
    entries.deinit(allocator);
}

fn findBySourcePath(entries: []const Entry, source_path: []const u8) ?usize {
    for (entries, 0..) |entry, i| {
        if (std.mem.eql(u8, entry.source_path, source_path)) return i;
    }
    return null;
}

fn lessThanEntry(_: void, lhs: Entry, rhs: Entry) bool {
    return std.mem.lessThan(u8, lhs.source_path, rhs.source_path);
}

fn generateHandle(kind: Asset.Kind, random: std.Random) Asset.Handle {
    return switch (kind) {
        .texture => .{ .texture = Asset.TextureHandle.generate(random) },
        .shader => .{ .shader = Asset.ShaderHandle.generate(random) },
    };
}
