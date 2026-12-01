//! Loading a 3D scene asset: its file's bytes read into a `Scene3D` and checked.

const std = @import("std");
const core = @import("core");
const asset = @import("asset");
const storage = @import("../scene/storage/storage.zig");
const scene = @import("scene3d.zig");

const Scene3D = scene.Scene3D;
const tags = @import("../scene/tags.zig");
const hierarchy = @import("../scene/hierarchy.zig");
const Hierarchy = hierarchy.Hierarchy(Scene3D);

const log = std.log.scoped(.engine);

/// What `load` fails with: loading the file, reading it, and the scene's rules — an entity untagged or
/// placed nowhere, a parent or a starting camera naming nothing, two directional lights, a turn that is
/// no turn.
pub const LoadError = core.Assets.Error || storage.LoadError || Hierarchy.BuildError || CheckError;

/// What `check` fails with.
pub const CheckError = error{ UntaggedEntity, UntransformedEntity, UnknownCamera, SeveralDirectionalLights, RotationNotUnit };

/// The 3D scene asset `handle`, deserialized and checked. Nothing is spawned: what its entities become
/// is the app's, or `engine.World3D`'s. The caller owns the result; the file is unloaded on every path.
///
/// A scene that cannot be placed fails here rather than in the app: an entity without a tag
/// (`error.UntaggedEntity`) or a transform (`error.UntransformedEntity`), a parent naming nothing
/// (`error.UnknownParent`) or a cycle of parents (`error.ParentCycle`), a starting camera that is no
/// camera (`error.UnknownCamera`), more than one directional light (`error.SeveralDirectionalLights` —
/// a scene has one sun), a rotation that is not unit length (`error.RotationNotUnit`, which would
/// stretch what it turns), a 2D scene's file (`error.SceneOfAnotherKind`), and the loader's and
/// `Scene3D.parse`'s own errors. Each is logged with what it is about.
pub fn load(allocator: std.mem.Allocator, assets: core.Assets, handle: asset.SceneHandle) LoadError!Scene3D {
    try assets.loadScene(handle);
    defer assets.unload(.{ .scene = handle });
    try assets.wait(.{ .scene = handle });
    const bytes = assets.sceneBytes(handle) orelse return error.AssetNotLoaded;
    var diagnostics: storage.Diagnostics = .{};
    var authored = Scene3D.parse(allocator, bytes, &diagnostics) catch |err| {
        if (err != error.OutOfMemory) log.warn("scene {f}: {t} {f}", .{ handle, err, diagnostics });
        return err;
    };
    errdefer authored.deinit();
    check(allocator, &authored) catch |err| {
        if (err != error.OutOfMemory) log.warn("scene {f}: {t}", .{ handle, err });
        return err;
    };
    return authored;
}

/// The rules a 3D scene keeps, as `load` checks them, and a tool before saving: every entity tagged and
/// placed, its parents naming entities of it with no cycle, its starting camera a camera, one
/// directional light at most, and every rotation unit length.
pub fn check(allocator: std.mem.Allocator, of: *const Scene3D) (CheckError || Hierarchy.BuildError)!void {
    if (tags.findUntagged(Scene3D, of) != null) return error.UntaggedEntity;
    if (hierarchy.findUntransformed(Scene3D, of) != null) return error.UntransformedEntity;
    var placed = try Hierarchy.build(allocator, of, .fail);
    placed.deinit();
    try of.settings.check(of);
    var suns: usize = 0;
    var lights = of.constQuery(&.{.light});
    while (lights.next()) |entity| {
        if (entity.light.kind == .directional) suns += 1;
    }
    if (suns > 1) return error.SeveralDirectionalLights;
    var transforms = of.constQuery(&.{.transform});
    while (transforms.next()) |entity| {
        if (!entity.transform.rotation.isUnit()) return error.RotationNotUnit;
    }
}

const testing = std.testing;

fn testUuid(n: u8) asset.EntityUuid {
    return .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

const origin: @import("math").Transform3D = .identity;

/// A sun, and a camera under it the scene starts with: every rule kept.
fn makeKeptScene() !Scene3D {
    var level: Scene3D = .init(testing.allocator);
    errdefer level.deinit();
    try level.put(testUuid(1), .{ .tag = try .fromText("sun"), .transform = origin, .light = .{ .kind = .{ .directional = .{} } } });
    try level.put(testUuid(2), .{ .tag = try .fromText("eye"), .transform = origin, .camera = .{}, .parent = testUuid(1) });
    level.settings.camera = testUuid(2);
    return level;
}

test "a 3D scene breaking a rule is refused by name, and one keeping them all passes" {
    var level = try makeKeptScene();
    defer level.deinit();
    try check(testing.allocator, &level);

    var untagged = try makeKeptScene();
    defer untagged.deinit();
    try untagged.put(testUuid(3), .{ .transform = origin });
    try testing.expectError(error.UntaggedEntity, check(testing.allocator, &untagged));

    var nowhere = try makeKeptScene();
    defer nowhere.deinit();
    try nowhere.put(testUuid(3), .{ .tag = try .fromText("nowhere") });
    try testing.expectError(error.UntransformedEntity, check(testing.allocator, &nowhere));

    var orphan = try makeKeptScene();
    defer orphan.deinit();
    try orphan.put(testUuid(3), .{ .tag = try .fromText("orphan"), .transform = origin, .parent = testUuid(9) });
    try testing.expectError(error.UnknownParent, check(testing.allocator, &orphan));

    var cycle = try makeKeptScene();
    defer cycle.deinit();
    try cycle.put(testUuid(3), .{ .tag = try .fromText("a"), .transform = origin, .parent = testUuid(4) });
    try cycle.put(testUuid(4), .{ .tag = try .fromText("b"), .transform = origin, .parent = testUuid(3) });
    try testing.expectError(error.ParentCycle, check(testing.allocator, &cycle));

    var blind = try makeKeptScene();
    defer blind.deinit();
    blind.settings.camera = testUuid(1);
    try testing.expectError(error.UnknownCamera, check(testing.allocator, &blind));

    var two_suns = try makeKeptScene();
    defer two_suns.deinit();
    try two_suns.put(testUuid(3), .{ .tag = try .fromText("moon"), .transform = origin, .light = .{ .kind = .{ .directional = .{} } } });
    try testing.expectError(error.SeveralDirectionalLights, check(testing.allocator, &two_suns));
    // A point light beside the sun is no second sun.
    var lamp = try makeKeptScene();
    defer lamp.deinit();
    try lamp.put(testUuid(3), .{ .tag = try .fromText("lamp"), .transform = origin, .light = .{} });
    try check(testing.allocator, &lamp);

    var stretched = try makeKeptScene();
    defer stretched.deinit();
    try stretched.put(testUuid(3), .{ .tag = try .fromText("bent"), .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = .{ .x = 0, .y = 0, .z = 0, .w = 2 } } });
    try testing.expectError(error.RotationNotUnit, check(testing.allocator, &stretched));
}

test "every 3D component is written and read back as it was" {
    var level: Scene3D = .init(testing.allocator);
    defer level.deinit();
    const turned = @import("math").Quat.fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, 0.5);
    try level.put(testUuid(1), .{
        .tag = try .fromText("crate"),
        .transform = .{ .position = .{ .x = 1, .y = 2, .z = 3 }, .rotation = turned, .scale = .{ .x = 2, .y = 1, .z = 0.5 } },
        .mesh = .{ .mesh = .fromInt(0x00000000_0000_4000_8000_0000000000e1), .cast_shadows = false },
    });
    try level.put(testUuid(2), .{
        .tag = try .fromText("sun"),
        .parent = testUuid(1),
        .transform = origin,
        .light = .{ .intensity = 3, .kind = .{ .directional = .{ .shadow = .{ .distance = 25 } } } },
        .camera = .{ .projection = .{ .perspective = .{ .fov_y = 1 } } },
    });
    level.settings.environment.ambient = .{ .r = 0.3, .g = 0.2, .b = 0.1, .a = 1 };
    level.settings.camera = testUuid(2);
    var written: std.Io.Writer.Allocating = .init(testing.allocator);
    defer written.deinit();
    try level.save(&written.writer, null);
    var read = try Scene3D.parse(testing.allocator, written.written(), null);
    defer read.deinit();
    var again: std.Io.Writer.Allocating = .init(testing.allocator);
    defer again.deinit();
    try read.save(&again.writer, null);
    try testing.expectEqualStrings(written.written(), again.written());
    try testing.expectEqual(@as(f32, 25), read.constGet(testUuid(2), .light).?.kind.directional.shadow.?.distance);
    try testing.expect(!read.constGet(testUuid(1), .mesh).?.cast_shadows);
    try testing.expectEqual(turned.y, read.constGet(testUuid(1), .transform).?.rotation.y);
}

test "a 2D scene's file is refused by a 3D scene's parse by name" {
    try testing.expectError(error.SceneOfAnotherKind, Scene3D.parse(testing.allocator,
        \\{"format":"egg9.scene","version":2,"entities":[]}
    , null));
}
