//! Loading a 3D scene asset: its file's bytes read into a `Scene3D` and checked.

const std = @import("std");
const physics3d = @import("../physics3d/physics3d.zig");
const Source = @import("../audio/Source.zig");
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
/// no turn, a body or a source the simulation or the mixer would refuse.
pub const LoadError = core.Assets.Error || storage.LoadError || Hierarchy.BuildError || CheckError;

/// What `check` fails with.
pub const CheckError = physics3d.BodyDesc.CheckError || Source.CheckError || error{ EntityUntagged, EntityUntransformed, CameraUnknown, DirectionalLightRepeated, RotationNotUnit };

/// The 3D scene asset `handle`, deserialized and checked. Nothing is spawned: what its entities become
/// is the app's, or `engine.World3D`'s. The caller owns the result; the file is unloaded on every path.
///
/// A scene that cannot be placed fails here rather than in the app: an entity without a tag
/// (`error.EntityUntagged`) or a transform (`error.EntityUntransformed`), a parent naming nothing
/// (`error.ParentUnknown`) or a cycle of parents (`error.ParentCycle`), a starting camera that is no
/// camera (`error.CameraUnknown`), more than one directional light (`error.DirectionalLightRepeated` —
/// a scene has one sun), a rotation that is not unit length (`error.RotationNotUnit`, which would
/// stretch what it turns), a body whose mesh shape moves (`error.MeshBodyMoving` — a surface has no
/// inside to push), a static body that turns (`error.StaticBodyTurning`) or a dynamic one with no mass
/// (`error.DynamicBodyMassless`, a density of zero or less), a source the mixer would not play — its
/// volume, its pitch, its spatial range (`error.SourceVolumeOutOfRange`, `SourcePitchOutOfRange`,
/// `SourceSpatialRangeInvalid`) — a 2D scene's file
/// (`error.SceneOfAnotherKind`), and the loader's and
/// `Scene3D.parse`'s own errors. Each is logged with what it is about: the field and entity, or the
/// entity and the rule.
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
    var culprit: ?asset.EntityUuid = null;
    check(allocator, &authored, &culprit) catch |err| {
        const rule: []const u8 = switch (err) {
            error.OutOfMemory => return err,
            error.EntityUntagged => "has no tag; every entity of a scene has one",
            error.EntityUntransformed => "has no transform; every entity of a scene has one",
            error.ParentUnknown, error.ParentCycle => "a parent names no entity of the scene, or parents form a cycle",
            error.CameraUnknown => "its settings' starting camera names no entity with a camera",
            error.DirectionalLightRepeated => "is a second directional light; a scene has one sun",
            error.RotationNotUnit => "has a rotation that is not unit length, which would stretch what it turns",
            error.MeshBodyMoving => "has a mesh shape on a body that moves; a surface has no inside to push",
            error.StaticBodyTurning => "is a static body that turns; a static body never moves",
            error.DynamicBodyMassless => "is a dynamic body with no mass; give its collider a density",
            error.SourceVolumeOutOfRange, error.SourcePitchOutOfRange, error.SourceSpatialRangeInvalid => "has a source the mixer would not play: a volume, pitch or spatial range out of its bounds",
        };
        if (culprit) |uuid| {
            log.warn("scene {f}: entity {f} {s}", .{ handle, uuid, rule });
        } else log.warn("scene {f}: {t}: {s}", .{ handle, err, rule });
        return err;
    };
    return authored;
}

/// The rules a 3D scene keeps, as `load` checks them, and a tool before saving: every entity tagged and
/// placed, its parents naming entities of it with no cycle, its starting camera a camera, one
/// directional light at most, every rotation unit length, and no body or source the simulation or the
/// mixer would refuse.
/// `culprit`, when given, is set to the entity a refusal is about — `null` for one about the scene's
/// settings or its parents as a whole.
pub fn check(allocator: std.mem.Allocator, of: *const Scene3D, culprit: ?*?asset.EntityUuid) (CheckError || Hierarchy.BuildError)!void {
    var about: ?asset.EntityUuid = null;
    defer if (culprit) |out| {
        out.* = about;
    };
    if (tags.findUntagged(Scene3D, of)) |uuid| {
        about = uuid;
        return error.EntityUntagged;
    }
    if (hierarchy.findUntransformed(Scene3D, of)) |uuid| {
        about = uuid;
        return error.EntityUntransformed;
    }
    var placed = try Hierarchy.build(allocator, of, .fail);
    placed.deinit();
    try of.settings.check(of);
    var sun: ?asset.EntityUuid = null;
    var lights = of.constQuery(&.{.light});
    while (lights.next()) |entity| {
        if (entity.light.kind != .directional) continue;
        if (sun != null) {
            about = entity.uuid;
            return error.DirectionalLightRepeated;
        }
        sun = entity.uuid;
    }
    var transforms = of.constQuery(&.{.transform});
    while (transforms.next()) |entity| {
        about = entity.uuid;
        if (!entity.transform.rotation.isUnit()) return error.RotationNotUnit;
    }
    var bodies = of.constQuery(&.{.body});
    while (bodies.next()) |entity| {
        about = entity.uuid;
        try entity.body.check();
    }
    var sources = of.constQuery(&.{.source});
    while (sources.next()) |entity| {
        about = entity.uuid;
        try entity.source.check();
    }
    about = null;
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
    try check(testing.allocator, &level, null);

    var untagged = try makeKeptScene();
    defer untagged.deinit();
    try untagged.put(testUuid(3), .{ .transform = origin });
    try testing.expectError(error.EntityUntagged, check(testing.allocator, &untagged, null));

    var nowhere = try makeKeptScene();
    defer nowhere.deinit();
    try nowhere.put(testUuid(3), .{ .tag = try .fromText("nowhere") });
    try testing.expectError(error.EntityUntransformed, check(testing.allocator, &nowhere, null));

    var orphan = try makeKeptScene();
    defer orphan.deinit();
    try orphan.put(testUuid(3), .{ .tag = try .fromText("orphan"), .transform = origin, .parent = testUuid(9) });
    try testing.expectError(error.ParentUnknown, check(testing.allocator, &orphan, null));

    var cycle = try makeKeptScene();
    defer cycle.deinit();
    try cycle.put(testUuid(3), .{ .tag = try .fromText("a"), .transform = origin, .parent = testUuid(4) });
    try cycle.put(testUuid(4), .{ .tag = try .fromText("b"), .transform = origin, .parent = testUuid(3) });
    try testing.expectError(error.ParentCycle, check(testing.allocator, &cycle, null));

    var blind = try makeKeptScene();
    defer blind.deinit();
    blind.settings.camera = testUuid(1);
    try testing.expectError(error.CameraUnknown, check(testing.allocator, &blind, null));

    var two_suns = try makeKeptScene();
    defer two_suns.deinit();
    try two_suns.put(testUuid(3), .{ .tag = try .fromText("moon"), .transform = origin, .light = .{ .kind = .{ .directional = .{} } } });
    try testing.expectError(error.DirectionalLightRepeated, check(testing.allocator, &two_suns, null));
    // Named by the entity it is about: the second sun, not the first.
    var culprit: ?asset.EntityUuid = null;
    try testing.expectError(error.DirectionalLightRepeated, check(testing.allocator, &two_suns, &culprit));
    try testing.expect(culprit.?.eql(testUuid(3)));
    // And by none once every rule is kept.
    try check(testing.allocator, &level, &culprit);
    try testing.expectEqual(@as(?asset.EntityUuid, null), culprit);
    // A point light beside the sun is no second sun.
    var lamp = try makeKeptScene();
    defer lamp.deinit();
    try lamp.put(testUuid(3), .{ .tag = try .fromText("lamp"), .transform = origin, .light = .{} });
    try check(testing.allocator, &lamp, null);

    var stretched = try makeKeptScene();
    defer stretched.deinit();
    try stretched.put(testUuid(3), .{ .tag = try .fromText("bent"), .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = .{ .x = 0, .y = 0, .z = 0, .w = 2 } } });
    try testing.expectError(error.RotationNotUnit, check(testing.allocator, &stretched, null));

    var moving_mesh = try makeKeptScene();
    defer moving_mesh.deinit();
    try moving_mesh.put(testUuid(3), .{ .tag = try .fromText("ground"), .transform = origin, .body = .{ .collider = .{ .shape = .{ .mesh = .{ .mesh = .fromInt(0x00000000_0000_4000_8000_0000000000e2) } } }, .kind = .kinematic } });
    try testing.expectError(error.MeshBodyMoving, check(testing.allocator, &moving_mesh, null));

    // Each of a source's refusals is the component's (`Source.check`); the rule refuses by it, naming the
    // entity.
    var shrill = try makeKeptScene();
    defer shrill.deinit();
    try shrill.put(testUuid(3), .{ .tag = try .fromText("siren"), .transform = origin, .source = .{ .sound = .fromInt(0x00000000_0000_4000_8000_0000000000e5), .pitch = 100 } });
    try testing.expectError(error.SourcePitchOutOfRange, check(testing.allocator, &shrill, &culprit));
    try testing.expect(culprit.?.eql(testUuid(3)));

    var turning = try makeKeptScene();
    defer turning.deinit();
    try turning.put(testUuid(3), .{ .tag = try .fromText("pillar"), .transform = origin, .body = .{ .collider = .{ .shape = .{ .box = .{} } }, .angular_velocity = .{ .x = 0, .y = 1, .z = 0 } } });
    try testing.expectError(error.StaticBodyTurning, check(testing.allocator, &turning, null));
    // Turning while kinematic is a platform.
    turning.get(testUuid(3), .body).?.kind = .kinematic;
    try check(testing.allocator, &turning, null);
    // Dynamic, it falls — unless it weighs nothing.
    turning.get(testUuid(3), .body).?.kind = .dynamic;
    try check(testing.allocator, &turning, null);
    turning.get(testUuid(3), .body).?.collider.density = 0;
    try testing.expectError(error.DynamicBodyMassless, check(testing.allocator, &turning, null));
}

test "every 3D component is written and read back as it was" {
    var level: Scene3D = .init(testing.allocator);
    defer level.deinit();
    const turned = @import("math").Quat.fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, 0.5);
    try level.put(testUuid(1), .{
        .tag = try .fromText("crate"),
        .transform = .{ .position = .{ .x = 1, .y = 2, .z = 3 }, .rotation = turned, .scale = .{ .x = 2, .y = 1, .z = 0.5 } },
        .mesh = .{
            .mesh = .fromInt(0x00000000_0000_4000_8000_0000000000e1),
            .cast_shadows = false,
            .detail_map = .{ .normal = .fromInt(0x00000000_0000_4000_8000_0000000000e3), .size = 0.25, .strength = 0.5 },
        },
        .body = .{
            .collider = .{ .shape = .{ .capsule = .{ .radius = 0.25, .half_height = 0.6 } }, .offset = .{ .x = 0, .y = 0.85, .z = 0 }, .rotation = turned, .friction = 0.2 },
            .kind = .kinematic,
            .mask = .{ .bits = 5 },
            .angular_velocity = .{ .x = 0, .y = 2, .z = 0 },
        },
    });
    try level.put(testUuid(2), .{
        .tag = try .fromText("sun"),
        .parent = testUuid(1),
        .transform = origin,
        .light = .{ .intensity = 3, .kind = .{ .directional = .{ .shadow = .{ .distance = 25 } } } },
        .camera = .{ .projection = .{ .perspective = .{ .fov_y = 1 } } },
        .source = .{ .sound = .fromInt(0x00000000_0000_4000_8000_0000000000e5), .volume = 0.5, .pitch = 1.5, .looping = true, .autoplay = false, .spatial = .{ .min_distance = 2, .max_distance = 40, .rolloff = .exponential } },
    });
    level.settings.environment.ambient = .{ .r = 0.3, .g = 0.2, .b = 0.1, .a = 1 };
    level.settings.camera = testUuid(2);
    level.settings.gravity = .{ .x = 0, .y = -20, .z = 1 };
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
    const detail_map = read.constGet(testUuid(1), .mesh).?.detail_map.?;
    try testing.expectEqual(@as(?asset.TextureHandle, null), detail_map.color);
    try testing.expect(detail_map.normal.?.eql(.fromInt(0x00000000_0000_4000_8000_0000000000e3)));
    try testing.expectEqual(@as(f32, 0.25), detail_map.size);
    try testing.expectEqual(turned.y, read.constGet(testUuid(1), .transform).?.rotation.y);
    try testing.expectEqual(@as(f32, 0.6), read.constGet(testUuid(1), .body).?.collider.shape.capsule.half_height);
    try testing.expectEqual(@as(u32, 5), read.constGet(testUuid(1), .body).?.mask.bits);
    try testing.expectEqual(@as(f32, -20), read.settings.gravity.y);
    try testing.expectEqual(level.constGet(testUuid(2), .source).?.*, read.constGet(testUuid(2), .source).?.*);
}

test "a 2D scene's file is refused by a 3D scene's parse by name" {
    try testing.expectError(error.SceneOfAnotherKind, Scene3D.parse(testing.allocator,
        \\{"format":"egg9.scene2d","version":2,"entities":[]}
    , null));
}
