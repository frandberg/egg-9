//! The registry operations, and the IO they need. **The one write path** — for the command line and
//! for the editor, which registers what it makes (a scene, a prefab) through the same calls.
//!
//! Split from `main.zig` so that file is argument parsing and nothing else: everything that reads
//! or writes `registry.json`, validates a source path, or prints an entry lives here.
//!
//! **An operation fails with an error and a sentence, never by ending the process.** Each names what
//! is wrong as an error (`error.DuplicateAssetName`) and writes the sentence a person needs into the
//! context's `Problem`; the command line prints it and exits, the editor shows it in its status line.
//! They exited once, which was right for a build tool and would close an editor over a typo.
//!
//! A separate module rather than a plain sibling file, which is what makes its tests run — a
//! module's tests are not collected by a root that merely imports it, so `asset_registry`'s test step
//! does not reach them and `build.zig` gives this one its own. That is easy to get wrong silently,
//! because the test binary builds and passes either way.
//!
//! The apply half is deliberately *not* generic over `Kind`: `add` takes an already-built
//! `asset.MetaData` union, so the per-kind `inline for` stays in whichever caller is collecting.

const std = @import("std");
const asset = @import("asset");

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
    /// A single anchor, with no cwd fallback and no second convention, is what makes the path you
    /// type the path that gets stored — no relativization, no "escapes the root" check, nothing to
    /// disagree with itself. The asset tree therefore sits beside `registry.json` rather than under
    /// a directory of its own.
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

/// The registry this invocation acts on: `--registry=<path>` when given, else the nearest
/// `registry.json` at or above the working directory.
///
/// The upward search is what makes the installed binary usable on its own — `cd` into the asset tree and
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

/// What a caller has collected, however it collected it. `name` is `null` when the caller wants the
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
        error.DuplicateAssetName => return ctx.report(error.DuplicateAssetName, "an asset named '{s}' is already in the registry", .{name}),
        else => return ctx.report(err, "unable to add '{s}': {t}", .{ name, err }),
    };

    try write(ctx, registry);
    return entry;
}

/// Removes one asset by name and writes the registry back. A name that was not there is an error
/// rather than a silent no-op — it almost always means a typo.
pub fn remove(ctx: Context, name: []const u8) !void {
    var registry = try load(ctx);
    if (!registry.remove(name)) return ctx.report(error.UnknownAsset, "no asset named '{s}' in the registry", .{name});
    try write(ctx, registry);
}

pub fn load(ctx: Context) !asset.Registry {
    const bytes = try readFile(ctx, ctx.registry_path);
    return asset.Registry.parse(ctx.allocator, bytes) catch |err| {
        return ctx.report(err, "unable to parse registry '{s}': {t}", .{ ctx.registry_path, err });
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
        return ctx.report(
            error.AssetSourceMissing,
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
    // One writer for the whole entry, flushed once. `print` is for single lines; using it here meant
    // wrapping stdout and issuing a write syscall per field.
    var out = stdout(ctx);
    const w = &out.interface;
    defer out.interface.flush() catch {};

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
                // This switch must cover every type `args.parseValue` accepts, or a metadata field
                // of a newly supported type parses fine and then fails to compile *here*. It did:
                // `bool` and `int` were accepted there and formatted `{s}` here, so a `bool` field —
                // `mipmaps`, as `format/texture.zig` has now — was a build break waiting to happen.
                // Keep the two in step.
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
        .optional => |optional| if (value) |set| try echoValue(w, optional.child, set) else try w.writeAll("none"),
        else => @compileError("unsupported metadata field type: " ++ @typeName(T)),
    }
}

pub fn readFile(ctx: Context, path: []const u8) ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(ctx.io, path, ctx.allocator, max_input_bytes) catch |err| {
        return ctx.report(err, "unable to read '{s}': {t}", .{ path, err });
    };
}

/// `bytes` as the file at `path`, all or nothing: written beside it, synced and renamed over it. A
/// registry half written by a crash or a full disk would be the one file every build reads.
pub fn writeFile(ctx: Context, path: []const u8, bytes: []const u8) !void {
    writeAtomically(ctx.io, path, bytes) catch |err| {
        return ctx.report(err, "unable to write '{s}': {t}", .{ path, err });
    };
}

fn writeAtomically(io: std.Io, path: []const u8, bytes: []const u8) !void {
    var atomic = try std.Io.Dir.cwd().createFileAtomic(io, path, .{ .replace = true });
    defer atomic.deinit(io);
    try atomic.file.writeStreamingAll(io, bytes);
    try atomic.file.sync(io);
    try atomic.replace(io);
}

/// Resolves a path against the working directory when it is not already absolute.
///
/// `asset_registry manifest` needs this because the build system renders a `Run` path argument relative
/// to the child's working directory whenever the cache root itself is relative, which it is by
/// default (`.zig-cache`). Doing it in the child is the only place that cwd is available.
pub fn absolute(ctx: Context, path: []const u8) ![]const u8 {
    if (std.fs.path.isAbsolute(path)) return path;

    const cwd = std.process.currentPathAlloc(ctx.io, ctx.allocator) catch |err| {
        return ctx.report(err, "unable to resolve '{s}' against the working directory: {t}", .{ path, err });
    };
    return std.fs.path.resolve(ctx.allocator, &.{ cwd, path });
}

/// A buffered stdout writer.
///
/// **`writerStreaming`, not `writer`.** `writer` initialises in *positional* mode — the returned
/// value carries `pos = 0` and writes with `fileWritePositional` — so each new writer starts at byte
/// offset 0 of the target. Against a terminal that is invisible, but with stdout redirected to a
/// file every writer overwrites from the start: `asset-reg -- list > out.txt` produced only the last
/// line it printed, on top of the stale tail of a longer earlier one. Streaming appends at the
/// shared file offset, which is the only correct mode for a stdio stream.
///
/// The buffer is a field of the returned value, so the caller must keep it alive while writing —
/// hence `var out = stdout(ctx)` rather than a bare writer.
pub fn stdout(ctx: Context) std.Io.File.Writer {
    return std.Io.File.stdout().writerStreaming(ctx.io, &stdout_buffer);
}
var stdout_buffer: [4096]u8 = undefined;

/// One line, written and flushed. Multi-line output should take a writer from `stdout` and flush
/// once — see `echoEntry`.
pub fn print(ctx: Context, comptime fmt: []const u8, fmt_args: anytype) !void {
    var out = stdout(ctx);
    try out.interface.print(fmt, fmt_args);
    try out.interface.flush();
}

/// The command line's failure: the message, and the process ends — an authoring or build-script error,
/// surfaced rather than recovered from. Never called by an operation (above), only by the command
/// line's own parsing and by `resolveRegistryPath`, which only it calls.
pub fn fail(comptime fmt: []const u8, fmt_args: anytype) noreturn {
    std.debug.print("asset_registry: " ++ fmt ++ "\n", fmt_args);
    std.process.exit(1);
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
}
