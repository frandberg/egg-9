//! What a scene has exactly one of, beside its entities: how it is lit, what shows behind it, how
//! things fall, and which camera it starts with. Written in the scene file's `settings` block, and
//! only when not all default — so a prefab, which has none (`checkPrefab`), and a scene that sets
//! nothing write none. Each part is the system's that uses it, as a component is.
//!
//! One per scene by construction, so nothing competes: unlike entities, two environments or two
//! starting cameras cannot be written.

const std = @import("std");
const math = @import("math");
const utils = @import("utils");
const asset = @import("asset");
const scene = @import("scene2d.zig");
const Environment = @import("../renderer2d/light/Environment.zig");
const background = @import("../renderer2d/background.zig");

const Settings = @This();

/// How many background layers a scene holds.
pub const max_backdrops = 8;

/// How the scene is lit and tonemapped; the defaults draw it unlit, exactly.
environment: Environment = .{},
/// What shows wherever no backdrop covers, linear.
clear_color: math.Color = .{ .r = 0.1, .g = 0.1, .b = 0.1, .a = 1 },
/// Backgrounds behind the scene, farthest first.
backdrops: utils.BoundedArray(background.Backdrop, max_backdrops) = .{},
/// What the physics simulation a scene is spawned into pulls bodies by, in world units per second
/// squared.
gravity: math.Vec2f = .{ .x = 0, .y = -9.8 },
/// The entity whose `camera` the scene is first seen through, or `null` for none.
camera: ?asset.EntityUuid = null,

/// What showing these settings loads, appended to `handles`: each backdrop's texture
/// (`scene2d.findAssets`).
pub fn listAssets(self: Settings, allocator: std.mem.Allocator, handles: *std.ArrayList(asset.Handle)) std.mem.Allocator.Error!void {
    for (self.backdrops.constSlice()) |backdrop| try handles.append(allocator, .{ .texture = backdrop.texture });
}

/// The rules settings keep against their scene: the starting camera names an entity of it with a
/// `camera` component (`error.CameraUnknown`). What a load checks (`scene2d.load`), and a tool before
/// saving.
pub fn check(self: Settings, of: *const scene.Scene2D) error{CameraUnknown}!void {
    if (self.camera) |uuid| if (!of.has(uuid, .camera)) return error.CameraUnknown;
}

test "a starting camera names an entity with a camera, or nothing" {
    var authored = scene.Scene2D.init(std.testing.allocator);
    defer authored.deinit();
    const view: asset.EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000001);
    const other: asset.EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000002);
    try authored.put(view, .{ .camera = .{} });
    try authored.put(other, .{});
    try (Settings{}).check(&authored);
    try (Settings{ .camera = view }).check(&authored);
    try std.testing.expectError(error.CameraUnknown, (Settings{ .camera = other }).check(&authored));
    try std.testing.expectError(error.CameraUnknown, (Settings{ .camera = .fromInt(0x00000000_0000_4000_8000_000000000009) }).check(&authored));
}

fn saveScene(authored: *const scene.Scene2D) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    errdefer out.deinit();
    try authored.save(&out.writer, null);
    return out.toOwnedSlice();
}

test "a scene's settings are written before its entities, read back as they were, and to the same bytes" {
    var authored = scene.Scene2D.init(std.testing.allocator);
    defer authored.deinit();
    const view: asset.EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000001);
    try authored.put(view, .{ .camera = .{ .projection = .{ .orthographic = .{ .fixed_scale = 48 } } } });
    authored.settings = .{
        .environment = .{ .exposure = 2 },
        .clear_color = .{ .r = 0.2, .g = 0.4, .b = 0.8, .a = 1 },
        .gravity = .{ .x = 0, .y = -30 },
        .camera = view,
    };
    authored.settings.backdrops.append(.{ .texture = .fromInt(0x00000000_0000_4000_8000_0000000000a1), .placement = .{ .parallax = .{ .x = 0.25, .y = 0.25 } } }) catch unreachable;
    const bytes = try saveScene(&authored);
    defer std.testing.allocator.free(bytes);
    try std.testing.expect(std.mem.indexOf(u8, bytes, "\"settings\"").? < std.mem.indexOf(u8, bytes, "\"entities\"").?);

    var read = try scene.Scene2D.parse(std.testing.allocator, bytes, null);
    defer read.deinit();
    try std.testing.expectEqual(@as(f32, 2), read.settings.environment.exposure);
    try std.testing.expectEqual(@as(f32, -30), read.settings.gravity.y);
    try std.testing.expect(read.settings.camera.?.eql(view));
    // The camera's kind is written as the projection's tag, and read back as that kind.
    try std.testing.expect(std.mem.indexOf(u8, bytes, "\"orthographic\"") != null);
    try std.testing.expectEqual(@as(f32, 48), read.get(view, .camera).?.projection.orthographic.fixed_scale);
    try std.testing.expectEqual(@as(f32, 0.25), read.settings.backdrops.constSlice()[0].placement.parallax.x);
    const again = try saveScene(&read);
    defer std.testing.allocator.free(again);
    try std.testing.expectEqualStrings(bytes, again);
}

test "a scene that sets nothing writes no settings, and reads every default" {
    var authored = scene.Scene2D.init(std.testing.allocator);
    defer authored.deinit();
    try authored.put(.fromInt(0x00000000_0000_4000_8000_000000000001), .{ .tag = try .fromText("origin") });
    const bytes = try saveScene(&authored);
    defer std.testing.allocator.free(bytes);
    try std.testing.expect(std.mem.indexOf(u8, bytes, "settings") == null);
    var read = try scene.Scene2D.parse(std.testing.allocator, bytes, null);
    defer read.deinit();
    try std.testing.expectEqual(@as(?asset.EntityUuid, null), read.settings.camera);
    try std.testing.expectEqual(@as(f32, -9.8), read.settings.gravity.y);
}
