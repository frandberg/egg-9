//! The engine's fingerprint: what a game library and the editor loading it each carry, compared across
//! the library's boundary (`application.library`). Each binary's own build makes it, for that binary.

const std = @import("std");

/// The fingerprint of a binary built for `target` in `optimize` from the egg-9 at `engine_builder`'s
/// root, as a Zig file declaring `pub const fingerprint`: a hash of the compiler, the target, the mode
/// and every file under egg-9's `src/`, by `tool` (`src/tools/fingerprint/`). **Run on every build**,
/// since its input is a source tree no step can list — a directory argument hashes only its path. Its
/// output is the same bytes while nothing changed, so what imports it is not rebuilt.
pub fn makeFingerprint(
    b: *std.Build,
    tool: std.Build.LazyPath,
    engine_builder: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) std.Build.LazyPath {
    const run = std.Build.Step.Run.create(b, "run fingerprint");
    run.addFileArg(tool);
    run.has_side_effects = true;
    run.addArg(b.fmt("--zig={s}", .{@import("builtin").zig_version_string}));
    run.addArg(b.fmt("--target={s}", .{target.result.zigTriple(b.allocator) catch @panic("OOM")}));
    run.addArg(b.fmt("--optimize={t}", .{optimize}));
    const output = run.addPrefixedOutputFileArg("--output=", "fingerprint.zig");
    run.addArg(engine_builder.root.joinString(b.allocator, "src") catch @panic("OOM"));
    return output;
}
