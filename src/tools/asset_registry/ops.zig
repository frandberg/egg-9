//! The registry operations, and the IO they need. **The one write path** — for the command line and
//! for the editor, which registers what it makes (a scene, a prefab) through the same calls.
//! Everything that reads or writes `registry.json`, validates a source path, or formats an entry lives
//! here.
//!
//! **An operation fails with an error and a sentence, never by ending the process.** Each names what
//! is wrong as an error (`error.DuplicateAssetName`) and writes the sentence a person needs into the
//! context's `Problem`; the command line prints it and exits, the editor shows it in its status line.
//!
//! A module of its own, with its own test step in `build.zig`: a module's tests are not collected by
//! a root that merely imports it.
//!
//! The apply half is not generic over `Kind`: `add` takes an already-built `asset.MetaData` union, so
//! the per-kind `inline for` stays in whichever caller is collecting.

const std = @import("std");
const asset = @import("asset");
const utils = @import("utils");

/// Shared with the build graph, which bounds reads of the same `registry.json` at configure time.
const max_input_bytes: std.Io.Limit = .limited(asset.max_source_bytes);

/// Files are read and written relative to the process's working directory. Asset source paths never
/// are — see `anchor`.
pub const Context = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    registry_path: []const u8,
    /// Where a failure's sentence goes, if anywhere.
    problem: ?*Problem = null,

    /// `err`, with `fmt` written into `problem`: what every operation returns on failure.
    fn report(ctx: Context, err: anytype, comptime fmt: []const u8, fmt_args: anytype) @TypeOf(err) {
        if (ctx.problem) |problem| problem.set(fmt, fmt_args);
        return err;
    }

    /// The one directory every asset path is relative to: the one `registry.json` lives in.
    ///
    /// A single anchor, with no cwd fallback and no second convention, is what makes the path typed
    /// the path stored — no relativisation, no "escapes the root" check, nothing to disagree with
    /// itself. The asset tree therefore sits beside `registry.json` rather than under a directory of
    /// its own.
    fn anchor(ctx: Context) []const u8 {
        return std.fs.path.dirname(ctx.registry_path) orelse ".";
    }
};

/// What an operation could not do, in a sentence a person can act on: which asset, which file, why.
pub const Problem = struct {
    buffer: [512]u8 = undefined,
    len: usize = 0,

    fn set(self: *Problem, comptime fmt: []const u8, fmt_args: anytype) void {
        const written: []u8 = std.fmt.bufPrint(&self.buffer, fmt, fmt_args) catch &self.buffer;
        self.len = written.len;
    }

    pub fn text(self: *const Problem) []const u8 {
        return self.buffer[0..self.len];
    }
};

/// What a caller has collected, however it collected it. `name` is `null` when the caller wants the
/// default derived from the source path.
pub const NewAsset = struct {
    name: ?[]const u8 = null,
    source_path: []const u8,
    metadata: asset.MetaData,
};

/// What `load` fails with: reading the file, and a registry `parse` refuses.
pub const LoadError = std.Io.Dir.ReadFileAllocError || asset.Registry.ParseError;
/// What `write` fails with: a registry `parse` would refuse, writing the file, and out of memory.
pub const WriteError = std.mem.Allocator.Error || asset.Registry.ValidateError || utils.file.WriteAtomicallyError;
/// What `add` fails with: its source missing, loading and writing the registry, and a name or uuid
/// already taken.
pub const AddError = LoadError || WriteError || asset.Registry.AddError || error{AssetSourceMissing};
/// What `set` fails with: loading and writing the registry, no asset of that name, a source missing,
/// and metadata of another kind.
pub const SetError = LoadError || WriteError || error{ UnknownAsset, AssetSourceMissing, AssetKindMismatch };

/// Adds one asset and writes the registry back. Returns the entry so the caller can echo it.
pub fn add(ctx: Context, spec: NewAsset) AddError!asset.Registry.Entry {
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
        error.DuplicateAssetName => return ctx.report(error.DuplicateAssetName, "an asset named '{s}' is already in the registry", .{name}),
        else => return ctx.report(err, "unable to add '{s}': {t}", .{ name, err }),
    };

    try write(ctx, registry);
    return entry;
}

/// The entry named `name`, as the registry holds it.
pub fn find(ctx: Context, name: []const u8) (LoadError || error{UnknownAsset})!asset.Registry.Entry {
    var registry = try load(ctx);
    const entry = registry.find(name) orelse return reportUnknown(ctx, name);
    return entry.*;
}

/// What `set` changes of an asset: whichever is given.
pub const Change = struct {
    /// Where the source has moved to, validated as `add` validates one (`requireSource`).
    source_path: ?[]const u8 = null,
    /// The whole metadata, of the asset's own kind (`error.AssetKindMismatch` otherwise).
    metadata: ?asset.MetaData = null,
};

/// Changes the asset named `name` in place and writes the registry back, keeping its uuid — where
/// `remove` then `add` would mint a new one and churn every generated constant for a one-field
/// correction. Returns the entry as written, so the caller can echo it.
pub fn set(ctx: Context, name: []const u8, change: Change) SetError!asset.Registry.Entry {
    var registry = try load(ctx);
    const entry = registry.find(name) orelse return reportUnknown(ctx, name);
    if (change.source_path) |source_path| {
        try requireSource(ctx, source_path);
        entry.source_path = source_path;
    }
    if (change.metadata) |metadata| {
        if (std.meta.activeTag(metadata) != entry.kind()) {
            return ctx.report(error.AssetKindMismatch, "'{s}' is a {s}, so its metadata cannot be a {s}'s", .{
                name,
                entry.kind().toString(),
                std.meta.activeTag(metadata).toString(),
            });
        }
        entry.metadata = metadata;
    }
    const updated = entry.*;
    try write(ctx, registry);
    return updated;
}

fn reportUnknown(ctx: Context, name: []const u8) error{UnknownAsset} {
    return ctx.report(error.UnknownAsset, "no asset named '{s}' in the registry", .{name});
}

/// Removes one asset by name and writes the registry back. A name that was not there is an error
/// rather than a silent no-op — it almost always means a typo.
pub fn remove(ctx: Context, name: []const u8) (LoadError || WriteError || error{UnknownAsset})!void {
    var registry = try load(ctx);
    if (!registry.remove(name)) return reportUnknown(ctx, name);
    try write(ctx, registry);
}

pub fn load(ctx: Context) LoadError!asset.Registry {
    const bytes = try readFile(ctx, ctx.registry_path);
    return asset.Registry.parse(ctx.allocator, bytes) catch |err| {
        return ctx.report(err, "unable to parse registry '{s}': {t}", .{ ctx.registry_path, err });
    };
}

/// `registry` as the file at the context's path, all or nothing — refused, with the file as it was,
/// when the registry is one `parse` would refuse.
pub fn write(ctx: Context, registry: asset.Registry) WriteError!void {
    if (registry.findSharedArtifact()) |shared| {
        return ctx.report(
            error.DuplicateArtifactPath,
            "'{s}' ({s}) and '{s}' ({s}) would be built to one file\n  two assets of a kind need sources of two file names",
            .{ shared.first.name, shared.first.source_path, shared.second.name, shared.second.source_path },
        );
    }
    var rendered: std.Io.Writer.Allocating = .init(ctx.allocator);
    // Rendered into memory: a write that fails is out of memory.
    registry.write(&rendered.writer) catch |err| switch (err) {
        error.WriteFailed => return error.OutOfMemory,
        else => |e| return ctx.report(e, "unable to write registry '{s}': {t}", .{ ctx.registry_path, e }),
    };
    rendered.writer.writeByte('\n') catch return error.OutOfMemory;
    try writeFile(ctx, ctx.registry_path, rendered.written());
}

/// A source path is always anchor-relative, so this both validates it and says what the anchor is
/// when it is wrong — the only form of path diagnostics the single-anchor rule needs.
pub fn requireSource(ctx: Context, source_path: []const u8) (std.mem.Allocator.Error || error{AssetSourceMissing})!void {
    const full = try std.fs.path.join(ctx.allocator, &.{ ctx.anchor(), source_path });
    std.Io.Dir.cwd().access(ctx.io, full, .{}) catch {
        return ctx.report(
            error.AssetSourceMissing,
            "no such asset source '{s}'\n  paths are relative to '{s}', the directory holding registry.json",
            .{ source_path, ctx.anchor() },
        );
    };
}

/// The whole entry, every metadata field included, one per line, to `w`. Does not flush.
///
/// The point is the defaults: `texture.MetaData.color_space` defaults to `.linear`, which is right
/// for data (normal maps, masks) and wrong for colour art, and colour shipped as linear goes unnoticed
/// easily. Echoing what was written makes an unintended default visible, with no per-field special
/// case.
pub fn echoEntry(w: *std.Io.Writer, entry: asset.Registry.Entry, verb: []const u8) std.Io.Writer.Error!void {
    var buffer: [36]u8 = undefined;
    try w.print("{s} {s}\n", .{ verb, entry.name });
    try w.print("  {s: <16} {s}\n", .{ "kind", entry.kind().toString() });
    try w.print("  {s: <16} {s}\n", .{ "source_path", entry.source_path });
    try w.print("  {s: <16} {s}\n", .{ "uuid", entry.uuid.toString(&buffer) });

    switch (entry.metadata) {
        inline else => |metadata| {
            const info = @typeInfo(@TypeOf(metadata)).@"struct";
            inline for (info.field_names, info.field_types) |field_name, FieldType| {
                const value = @field(metadata, field_name);
                // `echoValue` must cover every type `args.parseValue` accepts, or a metadata field of
                // a newly supported type parses fine and then fails to compile *here*. Keep the two
                // in step.
                try w.print("  {s: <16} ", .{field_name});
                try echoValue(w, FieldType, value);
                try w.writeByte('\n');
            }
        },
    }
}

/// One metadata value as `echoEntry` prints it — an unset optional as `none`, which is also what
/// `args.parseValue` reads back to unset one.
fn echoValue(w: *std.Io.Writer, comptime T: type, value: T) !void {
    switch (@typeInfo(T)) {
        .@"enum" => try w.print("{t}", .{value}),
        .bool => try w.print("{}", .{value}),
        .int, .float => try w.print("{d}", .{value}),
        .pointer => try w.print("{s}", .{value}),
        .optional => |optional| if (value) |child| try echoValue(w, optional.child, child) else try w.writeAll("none"),
        else => @compileError("unsupported metadata field type: " ++ @typeName(T)),
    }
}

pub fn readFile(ctx: Context, path: []const u8) std.Io.Dir.ReadFileAllocError![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(ctx.io, path, ctx.allocator, max_input_bytes) catch |err| {
        return ctx.report(err, "unable to read '{s}': {t}", .{ path, err });
    };
}

/// `bytes` as the file at `path`, all or nothing: written beside it, synced and renamed over it. A
/// registry half written by a crash or a full disk would be the one file every build reads.
pub fn writeFile(ctx: Context, path: []const u8, bytes: []const u8) utils.file.WriteAtomicallyError!void {
    utils.file.writeAtomically(ctx.io, path, bytes) catch |err| {
        return ctx.report(err, "unable to write '{s}': {t}", .{ path, err });
    };
}

/// Resolves a path against the working directory when it is not already absolute.
///
/// `asset_registry manifest` needs this because the build system renders a `Run` path argument relative
/// to the child's working directory whenever the cache root itself is relative, which it is by
/// default (`.zig-cache`). Doing it in the child is the only place that cwd is available.
pub fn makeAbsolute(ctx: Context, path: []const u8) std.process.CurrentPathAllocError![]const u8 {
    if (std.fs.path.isAbsolute(path)) return path;

    const cwd = std.process.currentPathAlloc(ctx.io, ctx.allocator) catch |err| {
        return ctx.report(err, "unable to resolve '{s}' against the working directory: {t}", .{ path, err });
    };
    return std.fs.path.resolve(ctx.allocator, &.{ cwd, path });
}

test "the anchor is the directory the registry lives in" {
    // The single-anchor rule: every asset path, typed or stored, is relative to this directory and
    // nothing relativises against anything else. `anchor` reads neither field below it.
    const nested: Context = .{
        .allocator = undefined,
        .io = undefined,
        .registry_path = "game/assets/registry.json",
    };
    try std.testing.expectEqualStrings("game/assets", nested.anchor());

    // A bare filename anchors on the working directory rather than producing an empty prefix.
    const bare: Context = .{
        .allocator = undefined,
        .io = undefined,
        .registry_path = "registry.json",
    };
    try std.testing.expectEqualStrings(".", bare.anchor());
}

test "an operation that cannot be done returns an error and says why, and writes nothing" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const empty: asset.Registry = .{};
    var problem: Problem = .{};
    const ctx: Context = .{
        .allocator = arena,
        .io = std.testing.io,
        .registry_path = try std.fs.path.join(arena, &.{ ".zig-cache", "tmp", &tmp.sub_path, "registry.json" }),
        .problem = &problem,
    };
    try write(ctx, empty);
    const before = try readFile(ctx, ctx.registry_path);

    try std.testing.expectError(error.UnknownAsset, remove(ctx, "hero"));
    try std.testing.expect(std.mem.indexOf(u8, problem.text(), "'hero'") != null);

    try std.testing.expectError(error.AssetSourceMissing, add(ctx, .{ .source_path = "scenes/nowhere.json", .metadata = .{ .scene = .{} } }));
    try std.testing.expect(std.mem.indexOf(u8, problem.text(), "scenes/nowhere.json") != null);
    try std.testing.expectEqualStrings(before, try readFile(ctx, ctx.registry_path));

    // And one that can, registered and read back.
    try tmp.dir.createDirPath(std.testing.io, "scenes");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "scenes/level.json", .data = "{}" });
    const added = try add(ctx, .{ .source_path = "scenes/level.json", .metadata = .{ .scene = .{} } });
    try std.testing.expectEqualStrings("level", added.name);
    try std.testing.expectEqual(@as(usize, 1), (try load(ctx)).entries.items.len);
    try std.testing.expectError(error.DuplicateAssetName, add(ctx, .{ .source_path = "scenes/level.json", .metadata = .{ .scene = .{} } }));

    // A second source of one basename would be built over the first's artifact: refused, both named.
    try tmp.dir.createDirPath(std.testing.io, "scenes/old");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "scenes/old/level.json", .data = "{}" });
    const one = try readFile(ctx, ctx.registry_path);
    try std.testing.expectError(error.DuplicateArtifactPath, add(ctx, .{ .name = "old_level", .source_path = "scenes/old/level.json", .metadata = .{ .scene = .{} } }));
    try std.testing.expect(std.mem.indexOf(u8, problem.text(), "'level' (scenes/level.json) and 'old_level' (scenes/old/level.json)") != null);
    try std.testing.expectEqualStrings(one, try readFile(ctx, ctx.registry_path));
}

test "set changes an asset in place under its uuid, and refuses what add would" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var problem: Problem = .{};
    const ctx: Context = .{
        .allocator = arena,
        .io = std.testing.io,
        .registry_path = try std.fs.path.join(arena, &.{ ".zig-cache", "tmp", &tmp.sub_path, "registry.json" }),
        .problem = &problem,
    };
    try write(ctx, .{});
    try tmp.dir.createDirPath(std.testing.io, "art");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "hero.png", .data = "" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "art/hero.png", .data = "" });
    const added = try add(ctx, .{ .source_path = "hero.png", .metadata = .{ .texture = .{} } });

    const moved = try set(ctx, "hero", .{ .source_path = "art/hero.png", .metadata = .{ .texture = .{ .color_space = .srgb } } });
    try std.testing.expect(moved.uuid.eql(added.uuid));
    const read_back = try find(ctx, "hero");
    try std.testing.expect(read_back.uuid.eql(added.uuid));
    try std.testing.expectEqualStrings("art/hero.png", read_back.source_path);
    try std.testing.expectEqual(.srgb, read_back.metadata.texture.color_space);

    const before = try readFile(ctx, ctx.registry_path);
    try std.testing.expectError(error.UnknownAsset, set(ctx, "villain", .{ .source_path = "hero.png" }));
    try std.testing.expectError(error.AssetSourceMissing, set(ctx, "hero", .{ .source_path = "nowhere.png" }));
    try std.testing.expectError(error.AssetKindMismatch, set(ctx, "hero", .{ .metadata = .{ .scene = .{} } }));
    try std.testing.expect(std.mem.indexOf(u8, problem.text(), "'hero' is a texture") != null);
    try std.testing.expectEqualStrings(before, try readFile(ctx, ctx.registry_path));
}
