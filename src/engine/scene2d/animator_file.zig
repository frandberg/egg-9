//! An animator asset read and written: an `animation.Animator` in its own file, the scene format's
//! way — the envelope `asset.animator` defines (`checkEnvelope`), then the animator's fields by
//! reflection, as a component's are (`storage`). The authored side, so here beside the scene's, which
//! the animation system — a system — sits below.

const std = @import("std");
const core = @import("core");
const asset = @import("asset");
const storage = @import("../scene/storage/storage.zig");
const Animator = @import("../animation/Animator.zig");

const log = std.log.scoped(.engine);

/// The animator file `bytes`, read. A field it leaves out takes its default; an unknown one is ignored,
/// as a component's are. Errors: the envelope's (`error.AnimatorFileUnrecognized`,
/// `error.AnimatorVersionUnsupported`), and a value's own, with `diagnostics` saying which field.
/// What `parseAnimator` fails with: the JSON, the envelope, and a name past its capacity.
pub const ParseError = std.json.ParseError(std.json.Scanner) || asset.animator.EnvelopeError || error{CapacityExceeded};

/// What `loadAnimator` fails with: loading the file, and `ParseError`.
pub const LoadError = core.Assets.Error || ParseError;

pub fn parseAnimator(allocator: std.mem.Allocator, bytes: []const u8, diagnostics: ?*storage.Diagnostics) ParseError!Animator {
    var arena_state = std.heap.ArenaAllocator.init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // Numbers stay strings until `readValue` knows the field's type, as a scene's are.
    const root = try std.json.parseFromSliceLeaky(std.json.Value, arena, bytes, .{ .parse_numbers = false });
    _ = try asset.animator.checkEnvelope(root);
    return storage.readValue(Animator, "animator", arena, root, diagnostics);
}

/// `animator` as its file: the envelope, then every field, defaults included, as a scene writes its
/// components — what `parseAnimator` reads back to the same value.
pub fn saveAnimator(animator: Animator, writer: *std.Io.Writer, diagnostics: ?*storage.Diagnostics) storage.WriteError!void {
    var jws: std.json.Stringify = .{ .writer = writer, .options = .{ .whitespace = .indent_2 } };
    try jws.beginObject();
    try jws.objectField("format");
    try jws.write(asset.animator.format_name);
    try jws.objectField("version");
    try jws.write(asset.animator.format_version);
    inline for (comptime std.meta.fieldNames(Animator)) |name| {
        try jws.objectField(name);
        try storage.writeValue(@FieldType(Animator, name), name, @field(animator, name), &jws, diagnostics);
    }
    try jws.endObject();
}

/// The animator asset `handle`, read through `assets`: loaded, parsed, and unloaded on every path —
/// the animator keeps nothing pointing into the file. Errors: the load's, `error.AssetNotLoaded`, and
/// `parseAnimator`'s, logged with the field.
pub fn loadAnimator(allocator: std.mem.Allocator, assets: core.Assets, handle: asset.AnimatorHandle) LoadError!Animator {
    try assets.loadAnimator(handle);
    defer assets.unload(.{ .animator = handle });
    try assets.wait(.{ .animator = handle });
    const bytes = assets.animatorBytes(handle) orelse return error.AssetNotLoaded;
    var diagnostics: storage.Diagnostics = .{};
    return parseAnimator(allocator, bytes, &diagnostics) catch |err| {
        if (err != error.OutOfMemory) log.warn("animator {f}: {t} {f}", .{ handle, err, diagnostics });
        return err;
    };
}

test "an animator written and read back is the same, a trigger, a condition and a directional state included" {
    var animator: Animator = .{ .facing = try .fromText("facing") };
    animator.states.append(.{ .name = try .fromText("idle") }) catch unreachable;
    animator.states.append(.{ .name = try .fromText("jump"), .speed = 2 }) catch unreachable;
    var walk: Animator.State = .{ .name = try .fromText("walk") };
    walk.directions.append(.{ .animation = try .fromText("walk_se"), .angle = -30 }) catch unreachable;
    walk.directions.append(.{ .animation = try .fromText("walk_se"), .angle = 210, .mirrored = true }) catch unreachable;
    animator.states.append(walk) catch unreachable;
    animator.parameters.append(.{ .name = try .fromText("facing"), .value = .{ .float = -90 } }) catch unreachable;
    animator.parameters.append(.{ .name = try .fromText("grounded"), .value = .{ .bool = true } }) catch unreachable;
    animator.parameters.append(.{ .name = try .fromText("bounce"), .value = .trigger }) catch unreachable;
    var jump: Animator.Transition = .{ .to = try .fromText("jump") };
    jump.when.append(.{ .parameter = try .fromText("bounce"), .is = .fired }) catch unreachable;
    animator.transitions.append(jump) catch unreachable;

    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try saveAnimator(animator, &out.writer, null);
    const read = try parseAnimator(std.testing.allocator, out.written(), null);
    try std.testing.expect(storage.eql(Animator, animator, read));
    // The build reads the parameters from the same bytes, kinds and all.
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const parameters = try asset.animator.readParameters(arena.allocator(), out.written());
    try std.testing.expectEqual(asset.animator.ParameterKind.trigger, parameters[2].kind);
    var again: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer again.deinit();
    try saveAnimator(read, &again.writer, null);
    try std.testing.expectEqualStrings(out.written(), again.written());
}

test "an animator file from before directional states reads, every state plain and facing nothing" {
    const read = try parseAnimator(std.testing.allocator,
        \\{"format": "egg9.animator", "version": 1, "states": [{"name": "idle", "speed": 1}], "parameters": [], "transitions": []}
    , null);
    try std.testing.expectEqual(@as(usize, 0), read.states.constSlice()[0].directions.len);
    try std.testing.expectEqualStrings("", read.facing.text());
}

test "another format is refused by name" {
    try std.testing.expectError(error.AnimatorFileUnrecognized, parseAnimator(std.testing.allocator, "{\"format\": \"egg9.scene2d\", \"version\": 2}", null));
}
