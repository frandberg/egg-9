//! Bodies fitted to what their entity draws (`editor/CLAUDE.md`, fitted bodies) — in 2D its shape or
//! sprite, in 3D its mesh: the collider each one gives, and the bodies `Authoring` names refitted, once
//! a frame, to what they are fitted to as it is now.
//!
//! The body keeps its own numbers — the game reads its `BodyDesc` and knows nothing of fitting — so a
//! fit writes a collider's shape and offset, and nothing else of it.

const std = @import("std");
const engine = @import("egg-9");
const instances = @import("instances.zig");
const Authoring = @import("Authoring.zig");

const Collider = engine.physics2d.Collider;
const Collider3D = engine.physics3d.Collider;
const Scene3D = engine.scene3d.Scene3D;
const Shape = engine.renderer2d.shape.Shape;
const Atlas = engine.Assets.Atlas;
const Scene2D = engine.scene2d.Scene2D;
const Resolution = engine.scene2d.Resolution;
const EntityUuid = engine.asset.EntityUuid;

/// `collider` the shape `shape` draws: a rectangle's box of its size, a circle of its radius, centered
/// on the entity. The two scale alike with their entity, so the fit holds at any scale and flip. Its
/// material is kept.
pub fn fitToShape(collider: Collider, shape: Shape) Collider {
    var fitted = collider;
    fitted.shape = switch (shape.kind) {
        .rectangle => |rectangle| .{ .box = .{ .size = rectangle.size } },
        .circle => |circle| .{ .circle = .{ .radius = circle.radius } },
    };
    fitted.offset = .{ .x = 0, .y = 0 };
    return fitted;
}

/// `collider` the box around what `sprite` of `atlas` draws: its trimmed content, off its center by
/// as much as the trim moved it — the full frame for an untrimmed sprite — at the atlas's
/// `pixels_per_unit`. Its material is kept.
pub fn fitToSprite(collider: Collider, atlas: Atlas, sprite: Atlas.Sprite) Collider {
    // The quad the renderer draws it with, for an entity at the origin, unturned and unscaled: the
    // engine's one rule for the trim, its flip and the art's scale.
    const drawn = engine.renderer2d.sprite.makeQuad(atlas.page, atlas.pixels_per_unit, sprite, .{ .position = .{ .x = 0, .y = 0, .z = 0 } }).transform;
    var fitted = collider;
    fitted.shape = .{ .box = .{ .size = .{ .x = @abs(drawn.scale.x), .y = @abs(drawn.scale.y) } } };
    fitted.offset = .{ .x = drawn.position.x, .y = drawn.position.y };
    return fitted;
}

/// `collider` the box around the whole of `texture`, centered, at the texture's `pixels_per_unit` —
/// what a sprite of the whole texture draws. Its material is kept.
pub fn fitToTexture(collider: Collider, texture: engine.Assets.Texture) Collider {
    // The quad the renderer draws it with, for an entity at the origin, unturned and unscaled.
    const drawn = engine.renderer2d.sprite.makeTextureQuad(texture, .{ .position = .{ .x = 0, .y = 0, .z = 0 } }).transform;
    var fitted = collider;
    fitted.shape = .{ .box = .{ .size = .{ .x = @abs(drawn.scale.x), .y = @abs(drawn.scale.y) } } };
    fitted.offset = .{ .x = drawn.position.x, .y = drawn.position.y };
    return fitted;
}

/// Every body `authoring` fits refitted to its entity's shape or sprite as `scene` now has it — each
/// entity's own component, or what its prefabs give it (`resolution`). A body found fitted already is
/// written as it was, which the history's diff sees as no change. A sprite's atlas or texture is read
/// only if `owned` already holds it, so nothing is loaded or logged here; one not loaded yet is fitted once it
/// is. A fit whose entity has no body of its own, or nothing to fit to, is dropped: the entity was
/// deleted, or what it was fitted to removed.
pub fn refitBodies(scene: *Scene2D, resolution: *const Resolution, authoring: *Authoring, owned: *const engine.AssetSet) void {
    var index: usize = 0;
    while (index < authoring.fitted.items.len) {
        const fitted = authoring.fitted.items[index];
        const own = instances.findOwn(scene, resolution, fitted.entity);
        const body = if (own) |uuid| scene.get(uuid, .body) else null;
        const target: ?Collider = if (body) |found| switch (fitted.to) {
            .shape => if (findSource(scene, resolution, fitted.entity, own.?, .shape)) |shape| fitToShape(found.collider, shape) else null,
            .sprite => if (findSource(scene, resolution, fitted.entity, own.?, .sprite)) |sprite| found: {
                const ref = switch (sprite.source) {
                    .atlas_sprite => |ref| ref,
                    .texture => |handle| break :found fitToTexture(found.collider, owned.texture(handle) orelse break :found found.collider),
                };
                const atlas = owned.atlas(ref.atlas) orelse break :found found.collider;
                const frame = atlas.find(ref.name.text()) orelse break :found found.collider;
                break :found fitToSprite(found.collider, atlas, atlas.sprite(frame) orelse break :found found.collider);
            } else null,
            // A 3D scene's: nothing a 2D entity draws.
            .mesh => null,
        } else null;
        const collider = target orelse {
            _ = authoring.fitted.orderedRemove(index);
            continue;
        };
        body.?.collider = collider;
        index += 1;
    }
}

/// `collider` in the box `bounds` holds, a mesh's own: the box itself, or — for a sphere or a capsule,
/// which keep their kind — the sphere of its largest half, or the capsule along its y as tall as it and
/// as round as its larger half across, a character's. Centered in the box and square to it, so it
/// stretches and turns with the entity as the mesh does. Its material is kept.
pub fn fitToMesh(collider: Collider3D, bounds: engine.asset.MeshLayout.Bounds) Collider3D {
    const half: math.Vec3f = .{ .x = (bounds.max[0] - bounds.min[0]) / 2, .y = (bounds.max[1] - bounds.min[1]) / 2, .z = (bounds.max[2] - bounds.min[2]) / 2 };
    var fitted = collider;
    fitted.shape = switch (collider.shape) {
        .sphere => .{ .sphere = .{ .radius = @max(half.x, half.y, half.z) } },
        .capsule => capsule: {
            const radius = @max(half.x, half.z);
            break :capsule .{ .capsule = .{ .radius = radius, .half_height = @max(half.y - radius, 0) } };
        },
        .box, .mesh => .{ .box = .{ .size = .{ .x = half.x * 2, .y = half.y * 2, .z = half.z * 2 } } },
    };
    fitted.offset = .{ .x = (bounds.max[0] + bounds.min[0]) / 2, .y = (bounds.max[1] + bounds.min[1]) / 2, .z = (bounds.max[2] + bounds.min[2]) / 2 };
    fitted.rotation = .identity;
    return fitted;
}

/// Every body `authoring` fits refitted to its entity's mesh as `scene` now has it. A mesh is read only
/// if `owned` already holds it — the edit view's draw loads it — so nothing is loaded here; one not
/// loaded yet is fitted once it is. A fit whose entity has no body or no mesh, or that is to a 2D
/// scene's shape or sprite, is dropped.
pub fn refitBodies3D(scene: *Scene3D, authoring: *Authoring, owned: *const engine.AssetSet) void {
    var index: usize = 0;
    while (index < authoring.fitted.items.len) {
        const fitted = authoring.fitted.items[index];
        const body = scene.get(fitted.entity, .body);
        const mesh = scene.get(fitted.entity, .mesh);
        if (body == null or mesh == null or fitted.to != .mesh) {
            _ = authoring.fitted.orderedRemove(index);
            continue;
        }
        if (owned.mesh(mesh.?.mesh)) |loaded| body.?.collider = fitToMesh(body.?.collider, loaded.layout.bounds);
        index += 1;
    }
}

/// `entity`'s `component`: its own (`own`), or what its prefabs give it, which cannot change while its
/// scene is edited.
fn findSource(scene: *Scene2D, resolution: *const Resolution, entity: EntityUuid, own: EntityUuid, comptime component: Scene2D.Component) ?Scene2D.Type(component) {
    if (scene.get(own, component)) |value| return value.*;
    const origin = resolution.origins.get(entity) orelse return null;
    return @field(origin.inherited, @tagName(component));
}

const History = @import("history.zig").History(engine.scene2d.Scene2D);
const BodyDesc = engine.physics2d.BodyDesc;
const math = engine.math;

const crate: EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000001);
const material: Collider = .{ .shape = .{ .circle = .{ .radius = 0.5 } }, .offset = .{ .x = 1, .y = 2 }, .density = 3, .friction = 0.1, .restitution = 0.7 };

test "a shape's collider is its rectangle's size or its circle's radius, centered, the material kept" {
    const box = fitToShape(material, .{ .kind = .{ .rectangle = .{ .size = .{ .x = 1.5, .y = 0.5 } } } });
    try std.testing.expectEqual(math.Vec2f{ .x = 1.5, .y = 0.5 }, box.shape.box.size);
    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 0 }, box.offset);
    try std.testing.expectEqual(@as(f32, 3), box.density);
    try std.testing.expectEqual(@as(f32, 0.1), box.friction);
    try std.testing.expectEqual(@as(f32, 0.7), box.restitution);
    const circle = fitToShape(box, .{ .kind = .{ .circle = .{ .radius = 0.75 } } });
    try std.testing.expectEqual(@as(f32, 0.75), circle.shape.circle.radius);
}

test "a fitted body collides where its shape draws, however its entity is turned, stretched and flipped" {
    const world = math.Transform2D{ .position = .{ .x = 3, .y = 4, .z = 0.5 }, .rotation = 0.25, .scale = .{ .x = -2, .y = 3 } };
    const rectangle: Shape = .{ .kind = .{ .rectangle = .{ .size = .{ .x = 1.5, .y = 0.5 } } } };
    const drawn = rectangle.placeAt(world).transform;
    const placed = (BodyDesc{ .collider = fitToShape(material, rectangle) }).placeAt(.{ .x = 3, .y = 4 }, world.rotation, world.scale).box;
    try expectSameCorners(drawn.corners(), placed.corners());

    // A circle is drawn round, by the larger axis; so is its collider.
    const disc: Shape = .{ .kind = .{ .circle = .{ .radius = 0.4 } } };
    const round = (BodyDesc{ .collider = fitToShape(material, disc) }).placeAt(.{ .x = 3, .y = 4 }, world.rotation, world.scale).circle;
    try std.testing.expectApproxEqAbs(disc.placeAt(world).transform.scale.x / 2, round.radius, 1e-6);
    try std.testing.expectEqual(math.Vec2f{ .x = 3, .y = 4 }, round.center);
}

/// A 30×30 sprite whose content is the 20×14 rect starting 5px in and 4px down, drawn at 100 pixels a
/// unit — `resolve.zig`'s trimmed sprite.
const trimmed: Atlas.Sprite = .{
    .uv = .{ .origin = .{ .x = 0.5, .y = 0 }, .size = .{ .width = 20.0 / 64.0, .height = 14.0 / 64.0 } },
    .local = .{ .origin = .{ .x = 5.0 / 30.0, .y = 4.0 / 30.0 }, .size = .{ .width = 20.0 / 30.0, .height = 14.0 / 30.0 } },
    .size = .{ .width = 30, .height = 30 },
    .rotated = false,
};

fn testAtlas() Atlas {
    return .{ .page = .next(), .layout = undefined, .pixels_per_unit = 100, .filter = .nearest };
}

test "a sprite's collider is its trimmed content, off center by the trim, or the whole of an untrimmed frame" {
    const atlas = testAtlas();
    const content = fitToSprite(material, atlas, trimmed);
    // 20×14 pixels at 100 a unit. Its center is 15px from the left of 30, the frame's own; 11px from
    // the top of 30 is 4px above the frame's center: 0.04 up.
    try std.testing.expectApproxEqAbs(@as(f32, 0.2), content.shape.box.size.x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.14), content.shape.box.size.y, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0), content.offset.x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.04), content.offset.y, 1e-6);
    try std.testing.expectEqual(@as(f32, 3), content.density);

    var whole = trimmed;
    whole.local = .{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 1, .height = 1 } };
    const frame = fitToSprite(material, atlas, whole);
    try std.testing.expectApproxEqAbs(@as(f32, 0.3), frame.shape.box.size.x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.3), frame.shape.box.size.y, 1e-6);
    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 0 }, frame.offset);
}

test "a body fitted to a sprite collides where the sprite draws on a turned and flipped entity" {
    const atlas = testAtlas();
    const placement: engine.renderer2d.sprite.Placement = .{ .position = .{ .x = 1, .y = 2, .z = 0 }, .rotation = 0.4, .scale = .{ .x = -2, .y = 3 } };
    const drawn = engine.renderer2d.sprite.makeQuad(atlas.page, atlas.pixels_per_unit, trimmed, placement).transform;
    const placed = (BodyDesc{ .collider = fitToSprite(material, atlas, trimmed) }).placeAt(.{ .x = 1, .y = 2 }, placement.rotation, placement.scale).box;
    try expectSameCorners(drawn.corners(), placed.corners());
}

test "a texture sprite's collider is the whole texture, colliding where it draws on a turned and flipped entity" {
    // 64 by 32 pixels at 16 a unit: four units by two, centered.
    const texture: engine.Assets.Texture = .{ .handle = .next(), .size = .{ .width = 64, .height = 32 }, .pixels_per_unit = 16, .filter = .nearest };
    const whole = fitToTexture(material, texture);
    try std.testing.expectEqual(math.Vec2f{ .x = 4, .y = 2 }, whole.shape.box.size);
    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 0 }, whole.offset);
    try std.testing.expectEqual(@as(f32, 3), whole.density);

    const placement: engine.renderer2d.sprite.Placement = .{ .position = .{ .x = 1, .y = 2, .z = 0 }, .rotation = 0.4, .scale = .{ .x = -2, .y = 3 } };
    const drawn = engine.renderer2d.sprite.makeTextureQuad(texture, placement).transform;
    const placed = (BodyDesc{ .collider = whole }).placeAt(.{ .x = 1, .y = 2 }, placement.rotation, placement.scale).box;
    try expectSameCorners(drawn.corners(), placed.corners());
}

/// Whether two quadrilaterals have the same corners, in whatever order each lists them.
fn expectSameCorners(expected: [4]math.Vec2f, actual: [4]math.Vec2f) !void {
    for (expected) |corner| {
        var found = false;
        for (actual) |other| {
            if (@abs(corner.x - other.x) < 1e-5 and @abs(corner.y - other.y) < 1e-5) found = true;
        }
        if (!found) {
            std.debug.print("corner {any} is not among {any}\n", .{ corner, actual });
            return error.TestExpectedEqual;
        }
    }
}

/// A scene of one entity, a crate with a rectangle and a round body fitted to the rectangle.
fn fittedCrate(scene: *Scene2D, authoring: *Authoring) !void {
    try scene.put(crate, .{
        .tag = try .fromText("crate"),
        .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } },
        .shape = .{ .kind = .{ .rectangle = .{ .size = .{ .x = 2, .y = 1 } } } },
        .body = .{ .collider = material },
    });
    try authoring.setFit(crate, .shape);
}

test "a fitted body follows its shape in the edit's own undo step, and a refit with nothing to do records nothing" {
    const allocator = std.testing.allocator;
    var scene: Scene2D = .init(allocator);
    defer scene.deinit();
    var authoring: Authoring = .init(allocator);
    defer authoring.deinit();
    var owned: engine.AssetSet = .init(allocator, undefined);
    defer owned.deinit();
    const resolution: Resolution = .{};
    var history: History = .init(allocator);
    defer history.deinit();
    const subject: History.Subject = .{ .scene = &scene, .authoring = &authoring };

    try fittedCrate(&scene, &authoring);
    try history.begin(subject);
    refitBodies(&scene, &resolution, &authoring, &owned);
    try history.commit(subject);
    try std.testing.expectEqual(math.Vec2f{ .x = 2, .y = 1 }, scene.get(crate, .body).?.collider.shape.box.size);

    try history.begin(subject);
    scene.get(crate, .shape).?.kind.rectangle.size = .{ .x = 3, .y = 0.5 };
    refitBodies(&scene, &resolution, &authoring, &owned);
    try history.commit(subject);
    try std.testing.expectEqual(math.Vec2f{ .x = 3, .y = 0.5 }, scene.get(crate, .body).?.collider.shape.box.size);

    // One step back takes the shape and the body back together.
    try history.undo(subject);
    try std.testing.expectEqual(math.Vec2f{ .x = 2, .y = 1 }, scene.get(crate, .shape).?.kind.rectangle.size);
    try std.testing.expectEqual(math.Vec2f{ .x = 2, .y = 1 }, scene.get(crate, .body).?.collider.shape.box.size);
    // The next frame's refit finds the body fitted already: nothing recorded, and the redo is still there.
    try history.begin(subject);
    refitBodies(&scene, &resolution, &authoring, &owned);
    try history.commit(subject);
    try std.testing.expect(history.canRedo());
}

test "a fit is dropped with what it fits to, or with its entity, and undo brings it back" {
    const allocator = std.testing.allocator;
    var scene: Scene2D = .init(allocator);
    defer scene.deinit();
    var authoring: Authoring = .init(allocator);
    defer authoring.deinit();
    var owned: engine.AssetSet = .init(allocator, undefined);
    defer owned.deinit();
    const resolution: Resolution = .{};
    var history: History = .init(allocator);
    defer history.deinit();
    const subject: History.Subject = .{ .scene = &scene, .authoring = &authoring };
    try fittedCrate(&scene, &authoring);

    try history.begin(subject);
    _ = scene.remove(crate, .shape);
    refitBodies(&scene, &resolution, &authoring, &owned);
    try history.commit(subject);
    try std.testing.expectEqual(@as(?Authoring.Fit, null), authoring.findFit(crate));
    try history.undo(subject);
    try std.testing.expectEqual(@as(?Authoring.Fit, .shape), authoring.findFit(crate));

    _ = scene.destroy(crate);
    refitBodies(&scene, &resolution, &authoring, &owned);
    try std.testing.expect(authoring.isEmpty());
}

test "a body fitted to a sprite whose atlas is not loaded yet is left as it is, and its fit kept" {
    const allocator = std.testing.allocator;
    var scene: Scene2D = .init(allocator);
    defer scene.deinit();
    var authoring: Authoring = .init(allocator);
    defer authoring.deinit();
    var owned: engine.AssetSet = .init(allocator, undefined);
    defer owned.deinit();
    const resolution: Resolution = .{};
    try scene.put(crate, .{
        .tag = try .fromText("crate"),
        .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } },
        .sprite = .{ .source = .{ .atlas_sprite = .{ .atlas = .fromInt(0x00000000_0000_4000_8000_0000000000a1), .name = try .fromText("crate") } } },
        .body = .{ .collider = material },
    });
    try authoring.setFit(crate, .sprite);
    refitBodies(&scene, &resolution, &authoring, &owned);
    try std.testing.expectEqual(@as(?Authoring.Fit, .sprite), authoring.findFit(crate));
    try std.testing.expect(engine.scene.storage.eql(Collider, material, scene.get(crate, .body).?.collider));
}

test "a body fitted to a texture sprite the editor holds is refitted to the whole texture" {
    const allocator = std.testing.allocator;
    // An `Assets` holding one texture, 64 by 32 pixels at 16 a unit.
    const OneTexture = struct {
        var texture: engine.Assets.Texture = undefined;
        fn loadTexture(_: *anyopaque, _: engine.asset.TextureHandle) anyerror!void {}
        fn wait(_: *anyopaque, _: engine.asset.Handle) anyerror!void {}
        fn get(_: *anyopaque, _: engine.asset.TextureHandle) ?engine.Assets.Texture {
            return texture;
        }
        fn unload(_: *anyopaque, _: engine.asset.Handle) void {}
    };
    const vtab = comptime @import("../assets/assets_overlay.zig").fake(struct {
        pub const loadTexture = OneTexture.loadTexture;
        pub const wait = OneTexture.wait;
        pub const texture = OneTexture.get;
        pub const unload = OneTexture.unload;
    });
    OneTexture.texture = .{ .handle = .next(), .size = .{ .width = 64, .height = 32 }, .pixels_per_unit = 16, .filter = .nearest };
    var context: u8 = 0;
    var owned: engine.AssetSet = .init(allocator, .{ .ctx = &context, .vtab = &vtab });
    defer owned.deinit();
    const photo: engine.asset.TextureHandle = .fromInt(0x00000000_0000_4000_8000_0000000000b1);
    // As the edit view holds what it draws.
    _ = try owned.loadTexture(photo);

    var scene: Scene2D = .init(allocator);
    defer scene.deinit();
    var authoring: Authoring = .init(allocator);
    defer authoring.deinit();
    const resolution: Resolution = .{};
    try scene.put(crate, .{
        .tag = try .fromText("photo"),
        .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } },
        .sprite = .{ .source = .{ .texture = photo } },
        .body = .{ .collider = material },
    });
    try authoring.setFit(crate, .sprite);
    refitBodies(&scene, &resolution, &authoring, &owned);
    try std.testing.expect(engine.scene.storage.eql(Collider, fitToTexture(material, OneTexture.texture), scene.get(crate, .body).?.collider));
    try std.testing.expectEqual(math.Vec2f{ .x = 4, .y = 2 }, scene.get(crate, .body).?.collider.shape.box.size);
}

/// A mesh's box, off its entity's origin: 2 wide, 1 tall from the ground up, 0.5 deep.
const crate_bounds: engine.asset.MeshLayout.Bounds = .{ .min = .{ -1, 0, 0.5 }, .max = .{ 1, 1, 1 } };
const material_3d: Collider3D = .{ .shape = .{ .sphere = .{ .radius = 0.5 } }, .offset = .{ .x = 1, .y = 2, .z = 3 }, .rotation = math.Quat.fromEuler(.{ .x = 0.3, .y = 0, .z = 0 }), .density = 3, .friction = 0.1, .restitution = 0.7 };

test "a box fitted to a mesh collides where the mesh's box is drawn, however its entity is turned and stretched" {
    var boxed = material_3d;
    boxed.shape = .{ .box = .{ .size = .{ .x = 1, .y = 1, .z = 1 } } };
    const fitted = fitToMesh(boxed, crate_bounds);
    try std.testing.expectEqual(@as(f32, 3), fitted.density);
    try std.testing.expectEqual(@as(f32, 0.7), fitted.restitution);
    const world: math.Transform3D = .{ .position = .{ .x = 4, .y = 1, .z = -2 }, .rotation = math.Quat.fromEuler(.{ .x = 0.4, .y = 1.1, .z = -0.2 }), .scale = .{ .x = 2, .y = 0.5, .z = 3 } };
    const placed = (engine.physics3d.BodyDesc{ .collider = fitted }).placeAt(world, null).box;
    // The mesh's box as it is drawn: each corner through the entity's matrix.
    const matrix = world.mat4();
    var drawn: [8]math.Vec3f = undefined;
    for (&drawn, 0..) |*corner, bits| {
        const local: math.Vec3f = .{
            .x = if (bits & 1 != 0) crate_bounds.max[0] else crate_bounds.min[0],
            .y = if (bits & 2 != 0) crate_bounds.max[1] else crate_bounds.min[1],
            .z = if (bits & 4 != 0) crate_bounds.max[2] else crate_bounds.min[2],
        };
        corner.* = math.Matrix.mulVecAffine(matrix, local);
    }
    // The same eight corners, in the same order — the box's corners are by the same bits.
    for (drawn, placed.corners()) |want, got| {
        try std.testing.expectApproxEqAbs(want.x, got.x, 1e-4);
        try std.testing.expectApproxEqAbs(want.y, got.y, 1e-4);
        try std.testing.expectApproxEqAbs(want.z, got.z, 1e-4);
    }
}

test "a sphere or a capsule fitted to a mesh keeps its kind, the capsule a character's in its box" {
    const sphere = fitToMesh(material_3d, crate_bounds);
    try std.testing.expectEqual(@as(f32, 1), sphere.shape.sphere.radius);
    try std.testing.expectEqual(math.Vec3f{ .x = 0, .y = 0.5, .z = 0.75 }, sphere.offset);
    try std.testing.expectEqual(math.Quat.identity, sphere.rotation);
    // A character 1.8 tall and 0.6 across: round by 0.3, its middle 1.2 long.
    var upright = material_3d;
    upright.shape = .{ .capsule = .{ .radius = 1, .half_height = 1 } };
    const capsule = fitToMesh(upright, .{ .min = .{ -0.3, 0, -0.2 }, .max = .{ 0.3, 1.8, 0.2 } });
    try std.testing.expectApproxEqAbs(@as(f32, 0.3), capsule.shape.capsule.radius, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.6), capsule.shape.capsule.half_height, 1e-6);
    try std.testing.expectEqual(math.Vec3f{ .x = 0, .y = 0.9, .z = 0 }, capsule.offset);
}

test "a 3D body fitted to a mesh not loaded yet is left as it is, and a fit with no mesh or another kind's is dropped" {
    const allocator = std.testing.allocator;
    var scene: Scene3D = .init(allocator);
    defer scene.deinit();
    var authoring: Authoring = .init(allocator);
    defer authoring.deinit();
    var owned: engine.AssetSet = .init(allocator, undefined);
    defer owned.deinit();
    const pillar: EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000002);
    for ([_]EntityUuid{ crate, pillar }) |uuid| try scene.put(uuid, .{
        .tag = if (uuid.eql(crate)) try .fromText("crate") else try .fromText("pillar"),
        .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } },
        .mesh = .{ .mesh = .fromInt(0x00000000_0000_4000_8000_0000000000c1) },
        .body = .{ .collider = material_3d },
    });
    try authoring.setFit(crate, .mesh);
    // A 2D scene's fit in a 3D scene's file fits nothing here.
    try authoring.setFit(pillar, .shape);
    refitBodies3D(&scene, &authoring, &owned);
    try std.testing.expectEqual(@as(?Authoring.Fit, .mesh), authoring.findFit(crate));
    try std.testing.expect(engine.scene.storage.eql(Collider3D, material_3d, scene.get(crate, .body).?.collider));
    try std.testing.expectEqual(@as(?Authoring.Fit, null), authoring.findFit(pillar));

    _ = scene.remove(crate, .mesh);
    refitBodies3D(&scene, &authoring, &owned);
    try std.testing.expect(authoring.isEmpty());
}

test "a 3D body fitted to a mesh the editor holds is refitted to its box" {
    const allocator = std.testing.allocator;
    // An `Assets` holding one mesh, whose layout says its bounds.
    const OneMesh = struct {
        var layout: engine.asset.MeshLayout = undefined;
        fn loadMesh(_: *anyopaque, _: engine.asset.MeshHandle) anyerror!void {}
        fn wait(_: *anyopaque, _: engine.asset.Handle) anyerror!void {}
        fn get(_: *anyopaque, _: engine.asset.MeshHandle) ?engine.Assets.Mesh {
            return .{ .vertices = .next(), .indices = .next(), .clusters = null, .textures = &.{}, .layout = &layout };
        }
        fn unload(_: *anyopaque, _: engine.asset.Handle) void {}
    };
    const vtab = comptime @import("../assets/assets_overlay.zig").fake(struct {
        pub const loadMesh = OneMesh.loadMesh;
        pub const wait = OneMesh.wait;
        pub const mesh = OneMesh.get;
        pub const unload = OneMesh.unload;
    });
    OneMesh.layout = .{ .buffer = "crate.bin", .vertex_count = 0, .index_count = 0, .bounds = crate_bounds, .submeshes = &.{}, .materials = &.{}, .textures = &.{} };
    var context: u8 = 0;
    var owned: engine.AssetSet = .init(allocator, .{ .ctx = &context, .vtab = &vtab });
    defer owned.deinit();
    const model: engine.asset.MeshHandle = .fromInt(0x00000000_0000_4000_8000_0000000000c1);
    // As the edit view holds what it draws.
    _ = try owned.loadMesh(model);

    var scene: Scene3D = .init(allocator);
    defer scene.deinit();
    var authoring: Authoring = .init(allocator);
    defer authoring.deinit();
    var boxed = material_3d;
    boxed.shape = .{ .box = .{ .size = .{ .x = 1, .y = 1, .z = 1 } } };
    try scene.put(crate, .{ .tag = try .fromText("crate"), .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } }, .mesh = .{ .mesh = model }, .body = .{ .collider = boxed } });
    try authoring.setFit(crate, .mesh);
    refitBodies3D(&scene, &authoring, &owned);
    try std.testing.expectEqual(math.Vec3f{ .x = 2, .y = 1, .z = 0.5 }, scene.get(crate, .body).?.collider.shape.box.size);
    try std.testing.expectEqual(math.Vec3f{ .x = 0, .y = 0.5, .z = 0.75 }, scene.get(crate, .body).?.collider.offset);
}
