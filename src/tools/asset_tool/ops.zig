//! The registry operations, and the IO they need. **The one write path.**
//!
//! Split from `main.zig` so that file is argument parsing and nothing else: everything that reads
//! or writes `registry.json`, validates a source path, or prints an entry lives here.
//!
//! A separate module rather than a plain sibling file, which is what makes its tests run — a
//! module's tests are not collected by a root that merely imports it, so `asset_tool`'s test step
//! does not reach them and `build.zig` gives this one its own. That is easy to get wrong silently,
//! because the test binary builds and passes either way.
//!
//! The apply half is deliberately *not* generic over `Kind`: `add` takes an already-built
//! `asset.MetaData` union, so the per-kind `inline for` stays in the collecting code. That is what
//! kept it usable by a second front end while one existed, and it is simpler regardless.

const std = @import("std");
const asset = @import("asset");

/// Registry and layout files are small and hand-authored; this is a sanity bound, not a real limit.
pub const max_input_bytes: std.Io.Limit = .limited(16 * 1024 * 1024);

/// Files are read and written relative to the process's working directory. Asset source paths never
/// are — see `anchor`.
pub const Context = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    registry_path: []const u8,

    /// The one directory every asset path is relative to: the one `registry.json` lives in.
    ///
    /// A single anchor, with no cwd fallback and no second convention, is what makes the path you
    /// type the path that gets stored — no relativization, no "escapes the root" check, nothing to
    /// disagree with itself. The asset tree therefore sits beside `registry.json` rather than under
    /// a directory of its own.
    pub fn anchor(ctx: Context) []const u8 {
        return std.fs.path.dirname(ctx.registry_path) orelse ".";
    }
};

/// The registry this invocation acts on: `--registry=<path>` when given, else the nearest
/// `registry.json` at or above the working directory.
///
/// The upward search is what makes the installed binary usable on its own — `cd sandbox/assets` and
/// every command finds the registry with no flag. It is also why asset paths tab-complete: you are
/// standing in the anchor, so the shell can see the tree the stored paths are relative to.
///
/// Upward rather than a scan downward: it cannot pick the wrong registry when a project has
/// several, and it stops at the first match, which is the one you are standing in.
pub fn resolveRegistryPath(io: std.Io, allocator: std.mem.Allocator, given: ?[]const u8) ![]const u8 {
    if (given) |path| return path;

    var dir: []const u8 = std.process.currentPathAlloc(io, allocator) catch |err| {
        return fail("unable to read the working directory: {t}", .{err});
    };

    while (true) {
        const candidate = try std.fs.path.join(allocator, &.{ dir, "registry.json" });
        if (std.Io.Dir.cwd().access(io, candidate, .{})) |_| return candidate else |_| {}
        dir = std.fs.path.dirname(dir) orelse break;
    }

    return fail(
        \\no registry.json at or above the working directory
        \\  run this from inside the asset directory, or pass --registry=<path>
    , .{});
}

/// What a front end collects, however it collects it. `name` is `null` when the caller wants the
/// default derived from the source path.
pub const NewAsset = struct {
    name: ?[]const u8 = null,
    source_path: []const u8,
    metadata: asset.MetaData,
};

/// Adds one asset and writes the registry back. Returns the entry so the caller can echo it.
pub fn add(ctx: Context, spec: NewAsset) !asset.Registry.Entry {
    try requireSource(ctx, spec.source_path);

    const kind = std.meta.activeTag(spec.metadata);
    const name = spec.name orelse
        try asset.nameFromSourcePath(ctx.allocator, kind, spec.source_path);

    var registry = try load(ctx);

    var seed: [8]u8 = undefined;
    ctx.io.random(&seed);
    var prng: std.Random.DefaultPrng = .init(std.mem.readInt(u64, &seed, .little));

    const entry: asset.Registry.Entry = .{
        .name = name,
        .uuid = .generate(prng.random()),
        .source_path = spec.source_path,
        .metadata = spec.metadata,
    };

    registry.add(ctx.allocator, entry) catch |err| switch (err) {
        error.DuplicateAssetName => return fail(
            "an asset named '{s}' is already in the registry",
            .{name},
        ),
        else => return fail("unable to add '{s}': {t}", .{ name, err }),
    };

    try write(ctx, registry);
    return entry;
}

/// Removes one asset by name and writes the registry back. A name that was not there is an error
/// rather than a silent no-op — it almost always means a typo.
pub fn remove(ctx: Context, name: []const u8) !void {
    var registry = try load(ctx);
    if (!registry.remove(name)) {
        return fail("no asset named '{s}' in the registry", .{name});
    }
    try write(ctx, registry);
}

pub fn load(ctx: Context) !asset.Registry {
    const bytes = try readFile(ctx, ctx.registry_path);
    return asset.Registry.parse(ctx.allocator, bytes) catch |err| {
        return fail("unable to parse registry '{s}': {t}", .{ ctx.registry_path, err });
    };
}

pub fn write(ctx: Context, registry: asset.Registry) !void {
    var rendered: std.Io.Writer.Allocating = .init(ctx.allocator);
    try registry.write(&rendered.writer);
    try rendered.writer.writeByte('\n');
    try writeFile(ctx, ctx.registry_path, rendered.written());
}

/// A source path is always anchor-relative, so this both validates it and says what the anchor is
/// when it is wrong — the only form of path diagnostics the single-anchor rule needs.
pub fn requireSource(ctx: Context, source_path: []const u8) !void {
    const full = try std.fs.path.join(ctx.allocator, &.{ ctx.anchor(), source_path });
    std.Io.Dir.cwd().access(ctx.io, full, .{}) catch {
        return fail(
            "no such asset source '{s}'\n  paths are relative to '{s}', the directory holding registry.json",
            .{ source_path, ctx.anchor() },
        );
    };
}

/// Prints the whole entry, every metadata field included.
///
/// The point is the defaults: `texture.MetaData.color_space` defaults to `.linear`, which is right
/// for data (normal maps, masks) and wrong for colour art, and shipping colour as linear is a
/// mistake that already went unnoticed in this repo for a long time. Echoing what was written is
/// what makes an unintended default visible, and it costs no per-field special case.
pub fn echoEntry(ctx: Context, entry: asset.Registry.Entry, verb: []const u8) !void {
    var buffer: [36]u8 = undefined;
    try print(ctx, "{s} {s}\n", .{ verb, entry.name });
    try print(ctx, "  {s: <14}{s}\n", .{ "kind", entry.kind().toString() });
    try print(ctx, "  {s: <14}{s}\n", .{ "source_path", entry.source_path });
    try print(ctx, "  {s: <14}{s}\n", .{ "uuid", entry.uuid.toString(&buffer) });

    switch (entry.metadata) {
        inline else => |metadata| {
            inline for (@typeInfo(@TypeOf(metadata)).@"struct".fields) |field| {
                const value = @field(metadata, field.name);
                switch (@typeInfo(field.type)) {
                    .@"enum" => try print(ctx, "  {s: <14}{t}\n", .{ field.name, value }),
                    else => try print(ctx, "  {s: <14}{s}\n", .{ field.name, value }),
                }
            }
        },
    }
}

pub fn readFile(ctx: Context, path: []const u8) ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(ctx.io, path, ctx.allocator, max_input_bytes) catch |err| {
        return fail("unable to read '{s}': {t}", .{ path, err });
    };
}

pub fn writeFile(ctx: Context, path: []const u8, bytes: []const u8) !void {
    std.Io.Dir.cwd().writeFile(ctx.io, .{ .sub_path = path, .data = bytes }) catch |err| {
        return fail("unable to write '{s}': {t}", .{ path, err });
    };
}

/// Resolves a path against the working directory when it is not already absolute.
///
/// `asset_tool manifest` needs this because the build system renders a `Run` path argument relative
/// to the child's working directory whenever the cache root itself is relative, which it is by
/// default (`.zig-cache`). Doing it in the child is the only place that cwd is available.
pub fn absolute(ctx: Context, path: []const u8) ![]const u8 {
    if (std.fs.path.isAbsolute(path)) return path;

    const cwd = std.process.currentPathAlloc(ctx.io, ctx.allocator) catch |err| {
        return fail("unable to resolve '{s}' against the working directory: {t}", .{ path, err });
    };
    return std.fs.path.resolve(ctx.allocator, &.{ cwd, path });
}

pub fn print(ctx: Context, comptime fmt: []const u8, fmt_args: anytype) !void {
    var buffer: [1024]u8 = undefined;
    var out = std.Io.File.stdout().writer(ctx.io, &buffer);
    try out.interface.print(fmt, fmt_args);
    try out.interface.flush();
}

/// Every failure here is an authoring or build-script error, so it exits rather than unwinding: the
/// caller's job is to surface the message, not to recover.
pub fn fail(comptime fmt: []const u8, fmt_args: anytype) noreturn {
    std.debug.print("asset_tool: " ++ fmt ++ "\n", fmt_args);
    std.process.exit(1);
}

/// The source extensions a kind plausibly uses, for offering a pick list rather than demanding a
/// typed path. A filter for convenience only — `requireSource` is what actually decides, and a
/// path typed by hand is never rejected for its extension.
pub fn sourceExtensions(kind: asset.Kind) []const []const u8 {
    return switch (kind) {
        .texture => &.{ ".png", ".jpg", ".jpeg", ".bmp", ".tga", ".qoi", ".ppm", ".pgm" },
        // Every stage glslang knows, plus the generic name people use when the stage is in the
        // registry rather than the filename — which is exactly why `stage` is metadata here.
        .shader => &.{ ".vert", ".frag", ".comp", ".geom", ".tesc", ".tese", ".glsl" },
        .atlas => &.{".json"},
    };
}

pub fn hasSourceExtension(kind: asset.Kind, path: []const u8) bool {
    for (sourceExtensions(kind)) |extension| {
        if (std.ascii.endsWithIgnoreCase(path, extension)) return true;
    }
    return false;
}

test "source extensions select the right candidates per kind" {
    try std.testing.expect(hasSourceExtension(.texture, "textures/hero.png"));
    try std.testing.expect(hasSourceExtension(.texture, "textures/HERO.PNG"));
    try std.testing.expect(!hasSourceExtension(.texture, "shaders/triangle.vert"));

    try std.testing.expect(hasSourceExtension(.shader, "shaders/triangle.vert"));
    try std.testing.expect(hasSourceExtension(.shader, "shaders/post.glsl"));
    try std.testing.expect(!hasSourceExtension(.shader, "textures/hero.png"));

    try std.testing.expect(hasSourceExtension(.atlas, "atlases/test_atlas.json"));
    // The page image beside a layout must not be offered as the atlas itself.
    try std.testing.expect(!hasSourceExtension(.atlas, "atlases/test_atlas.png"));
}

/// Every anchor-relative source path the registry already accounts for, including the page image
/// an atlas layout names.
///
/// The page matters: it sits under the anchor as an ordinary image, so anything enumerating
/// candidate textures would offer it, and registering it separately would make the same file
/// addressable as both an atlas page and a texture. `atlasPagePath` is the one definition of where
/// it lives — the build copies it with the same function.
pub fn registeredSources(ctx: Context) ![]const []const u8 {
    const registry = try load(ctx);

    var taken: std.ArrayList([]const u8) = .empty;
    for (registry.entries.items) |entry| {
        try taken.append(ctx.allocator, entry.source_path);
        if (entry.kind() != .atlas) continue;

        // A layout we cannot read is not worth failing an unrelated prompt over; the worst case is
        // that its page shows up as a candidate.
        const layout_path = try std.fs.path.join(ctx.allocator, &.{ ctx.anchor(), entry.source_path });
        const bytes = std.Io.Dir.cwd().readFileAlloc(ctx.io, layout_path, ctx.allocator, max_input_bytes) catch continue;
        const layout = asset.atlas.parse(ctx.allocator, bytes) catch continue;
        try taken.append(ctx.allocator, try asset.atlasPagePath(ctx.allocator, entry.source_path, layout.meta.image));
    }
    return taken.items;
}
