//! Bodies fitted to their entity's shape or sprite (`editor/CLAUDE.md`, fitted bodies): the collider
//! each one gives, and the bodies `Authoring` names refitted, once a frame, to what they are fitted to
//! as it is now.
//!
//! The body keeps its own numbers — the game reads its `BodyDesc` and knows nothing of fitting — so a
//! fit writes a collider's shape and offset, and nothing else of it.

const std = @import("std");
const engine = @import("egg-9");
const instances = @import("instances.zig");
const Authoring = @import("Authoring.zig");

const Collider = engine.physics2d.Collider;
const Shape = engine.renderer2d.shape.Shape;
const Atlas = engine.Assets.Atlas;
const Scene2D = engine.scene2d.Scene2D;
const Resolution = engine.scene2d.Resolution;
const EntityUuid = engine.asset.EntityUuid;

/// `collider` the shape `shape` draws: a rectangle's box of its size, a circle of its radius, centred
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

/// `collider` the box around what `sprite` of `atlas` draws: its trimmed content, off its centre by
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

/// `collider` the box around the whole of `texture`, centred, at the texture's `pixels_per_unit` —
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
        } else null;
        const collider = target orelse {
            _ = authoring.fitted.orderedRemove(index);
            continue;
        };
        body.?.collider = collider;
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

test "a shape's collider is its rectangle's size or its circle's radius, centred, the material kept" {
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

test "a sprite's collider is its trimmed content, off centre by the trim, or the whole of an untrimmed frame" {
    const atlas = testAtlas();
    const content = fitToSprite(material, atlas, trimmed);
    // 20×14 pixels at 100 a unit. Its centre is 15px from the left of 30, the frame's own; 11px from
    // the top of 30 is 4px above the frame's centre: 0.04 up.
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
    // 64 by 32 pixels at 16 a unit: four units by two, centred.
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
