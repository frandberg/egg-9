//! A build step that reconciles a slice of Zig-declared `AssetSpec`s into a `registry.json`.
//!
//! `registry.json` is the source of truth — hand-authorable and committed to git. This step does
//! not own the file; it only guarantees that the entries a project declares in Zig are present and
//! current. Ownership is split by name:
//!
//!   * an entry whose name is specified here is owned by that spec — its `source_path` and
//!     `metadata` are overwritten from it, but its **uuid is preserved**, since that identity is
//!     the whole reason the file is committed;
//!   * an entry whose name is not specified is owned by the file and is never touched.
//!
//! Named after `std.Build.Step.UpdateSourceFiles` — the closest thing in std, and the carrier of
//! the same warning: source-mutating steps "should not be used during the normal build process,
//! but as a utility run by a developer with intention to update source files, which will then be
//! committed to version control."
//!
//! So this is deliberately **not** part of the default build graph, for that reason plus one of
//! its own: the artifact graph is built from `registry.json` at *configure* time, so a newly
//! declared asset needs `zig build update-registry` once before an ordinary `zig build` can see it.

const std = @import("std");

// Imported by relative path, not as a named module: build.zig's own compilation can only resolve
// `std`. This is legal precisely because `src/assets/` is pure `std` — see its root.zig.
const asset = @import("../../src/assets/root.zig");

const UpdateRegistry = @This();

pub const AssetSpec = asset.Registry.AssetSpec;

/// Registry files are small and hand-authored; this is a sanity bound, not a real limit.
pub const max_registry_bytes = 16 * 1024 * 1024;

step: std.Build.Step,
registry_path: []const u8,
specs: []const AssetSpec,

pub fn create(
    b: *std.Build,
    registry_path: []const u8,
    specs: []const AssetSpec,
) *UpdateRegistry {
    const update = b.allocator.create(UpdateRegistry) catch @panic("OOM");
    update.* = .{
        .step = .init(.{
            .id = .custom,
            .name = b.fmt("update {s}", .{registry_path}),
            .owner = b,
            .makeFn = make,
        }),
        .registry_path = b.dupe(registry_path),
        .specs = b.allocator.dupe(AssetSpec, specs) catch @panic("OOM"),
    };
    return update;
}

fn make(step: *std.Build.Step, options: std.Build.Step.MakeOptions) anyerror!void {
    // `Id.custom` has no `Id.Type`, so `step.cast` is unavailable — recover the struct directly.
    const update: *UpdateRegistry = @fieldParentPtr("step", step);
    const b = step.owner;
    const io = b.graph.io;

    var arena: std.heap.ArenaAllocator = .init(options.gpa);
    defer arena.deinit();
    const allocator = arena.allocator();

    const bytes = b.build_root.handle.readFileAlloc(io, update.registry_path, allocator, .limited(max_registry_bytes)) catch |err| {
        return step.fail("unable to read asset registry '{f}{s}': {t}", .{ b.build_root, update.registry_path, err });
    };

    var registry = asset.Registry.parse(allocator, bytes) catch |err| {
        return step.fail("unable to parse asset registry '{f}{s}': {t}", .{ b.build_root, update.registry_path, err });
    };

    var seed_bytes: [8]u8 = undefined;
    io.random(&seed_bytes);
    var prng = std.Random.DefaultPrng.init(std.mem.readInt(u64, &seed_bytes, .little));

    var changed = false;
    for (update.specs) |spec| {
        const entry_changed = registry.ensureEntry(allocator, prng.random(), spec) catch |err| {
            return step.fail("unable to reconcile asset '{s}': {t}", .{ spec.name, err });
        };
        changed = changed or entry_changed;
    }

    if (!changed) {
        step.result_cached = true;
        return;
    }

    var out: std.Io.Writer.Allocating = .init(allocator);
    registry.write(&out.writer) catch |err| {
        return step.fail("unable to render asset registry: {t}", .{err});
    };
    out.writer.writeByte('\n') catch |err| {
        return step.fail("unable to render asset registry: {t}", .{err});
    };

    b.build_root.handle.writeFile(io, .{ .sub_path = update.registry_path, .data = out.written() }) catch |err| {
        return step.fail("unable to write asset registry '{f}{s}': {t}", .{ b.build_root, update.registry_path, err });
    };
}
