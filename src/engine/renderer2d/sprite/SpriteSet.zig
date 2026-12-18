//! The renderer's sprites: each an atlas frame or a whole texture placed by its entity, in a group,
//! reached by a handle (`Renderer2D.addSprite`). Kept ready to draw — the frame's quad resolved in the
//! sprite's own frame when it is added or shows another frame, composed with its placement when it
//! moves — so a frame only copies it. In the order they were added: the order equal depths tie by.

const std = @import("std");
const math = @import("math");
const core = @import("core");
const utils = @import("utils");

const Renderer2D = @import("../Renderer2D.zig");
const SpritePass = @import("../SpritePass.zig");
const AssetSet = @import("../../assets/AssetSet.zig");
const screen = @import("../screen/screen.zig");
const Sprite = @import("Sprite.zig");
const resolution = @import("resolve.zig");

const SpriteSet = @This();

/// A sprite's identity in the renderer.
pub const Handle = utils.SlotHandle(.sprite);

const Entry = struct {
    group: Renderer2D.Group,
    visible: bool = true,
    /// The atlas its frames are found in, held loaded by whoever added it; `null` for a texture sprite,
    /// which has one frame, the whole texture.
    atlas: ?core.Assets.Atlas,
    sprite: Sprite,
    space: screen.Space,
    /// Where its entity is, as it was handed over: in the world, or in points from its anchor.
    placement: math.Mat4f,
    /// The frame's quad in the sprite's own frame, or `null` for a frame its atlas lacks, which draws
    /// nothing.
    local: ?SpritePass.Placed,
    /// `local` placed by `placement`: what a frame draws, a screen sprite through its view.
    placed: ?SpritePass.Placed,
};

entries: utils.SlotMap(.sprite, Entry),

pub fn init(allocator: std.mem.Allocator) SpriteSet {
    return .{ .entries = .init(allocator) };
}

pub fn deinit(self: *SpriteSet) void {
    self.entries.deinit();
}

/// `sprite` added to `group` at `placement`, its asset loaded into `assets` if it was not: an atlas
/// sprite showing its own frame, a texture sprite the whole texture. Errors as `sprite.resolve`'s — a
/// name the atlas lacks is `error.AtlasSpriteUnknown`, logged with the name.
/// What `add` fails with: finding the sprite (`resolve.LookupError`).
pub const AddError = resolution.LookupError;

pub fn add(self: *SpriteSet, assets: *AssetSet, group: Renderer2D.Group, sprite: Sprite, placement: math.Mat4f, space: screen.Space) AddError!Handle {
    var entry: Entry = .{ .group = group, .atlas = null, .sprite = sprite, .space = space, .placement = placement, .local = null, .placed = null };
    switch (sprite.source) {
        .atlas_sprite => |ref| {
            const found = try resolution.lookup(assets, ref);
            entry.atlas = found.atlas;
            showFrame(&entry, found.index, false);
        },
        .texture => |handle| {
            entry.local = .fromQuad(resolution.makeTextureQuad(try assets.loadTexture(handle), sprite.placeAt(.identity)));
            place(&entry);
        },
    }
    return self.entries.create(entry);
}

/// A stale handle is logged and ignored: this is a cleanup path.
pub fn remove(self: *SpriteSet, handle: Handle) void {
    self.entries.destroy(handle);
}

/// Every sprite of `group` removed.
pub fn removeGroup(self: *SpriteSet, group: Renderer2D.Group) void {
    var it = self.entries.iterator();
    while (it.next()) |entry| if (entry.value.group.eql(group)) self.entries.destroy(entry.handle);
}

/// Where the sprite is, as last handed over; `null` once it is removed.
pub fn transform(self: *const SpriteSet, handle: Handle) ?math.Mat4f {
    return (self.entries.get(handle) orelse return null).placement;
}

/// The depth at which the sprite covers `point` in the world — its frame's rectangle as drawn
/// (`SpritePass.Placed.contains`) — or `null` where it does not, or is hidden, on the screen layer,
/// showing a frame its atlas lacks, or removed.
pub fn findDepthAt(self: *const SpriteSet, handle: Handle, point: math.Vec2f) ?f32 {
    const entry = self.entries.get(handle) orelse return null;
    if (!entry.visible or entry.space != .world) return null;
    const placed = entry.placed orelse return null;
    return if (placed.contains(point)) placed.data.affine.depth() else null;
}

/// The sprite moved, turned or scaled to `placement`. Nothing for a removed one.
pub fn setTransform(self: *SpriteSet, handle: Handle, placement: math.Mat4f) void {
    const entry = self.entries.get(handle) orelse return;
    entry.placement = placement;
    place(entry);
}

/// The sprite showing frame `frame` of its atlas, mirrored left to right or not, nothing for a frame
/// the atlas lacks. Nothing for a removed one, or a texture sprite, which has one frame.
pub fn setFrame(self: *SpriteSet, handle: Handle, frame: u32, mirrored: bool) void {
    showFrame(self.entries.get(handle) orelse return, frame, mirrored);
}

/// The sprite multiplied by `tint` from the next frame — white leaves it as drawn, a red one flashes
/// it red — whatever frame it shows. Nothing for a removed one.
pub fn setTint(self: *SpriteSet, handle: Handle, tint: math.Color) void {
    const entry = self.entries.get(handle) orelse return;
    entry.sprite.tint = tint;
    // The quads carry it already resolved: set there, nothing else of them changes.
    if (entry.local) |*local| local.data.tint = tint;
    if (entry.placed) |*placed| placed.data.tint = tint;
}

/// The sprite drawn or not. Nothing for a removed one.
pub fn setVisible(self: *SpriteSet, handle: Handle, visible: bool) void {
    (self.entries.get(handle) orelse return).visible = visible;
}

/// `group`'s visible sprites handed to the passes for their next frame — the world's to `world`, the
/// screen layer's to `screen`, placed on `view`.
pub fn draw(self: *const SpriteSet, group: Renderer2D.Group, world: *SpritePass, screen_pass: *SpritePass, view: screen.View) std.mem.Allocator.Error!void {
    var it = self.entries.constIterator();
    while (it.next()) |entry| {
        const sprite = entry.value;
        if (!sprite.visible or !sprite.group.eql(group)) continue;
        const placed = sprite.placed orelse continue;
        switch (sprite.space) {
            .world => try world.drawPlaced(placed),
            .screen => |anchor| try screen_pass.drawPlaced(placed.placeBy(screen.computeAffine(anchor, view))),
        }
    }
}

fn showFrame(entry: *Entry, frame: u32, mirrored: bool) void {
    const atlas = entry.atlas orelse return;
    // At the origin, unturned and unscaled: the frame's size, trim and flip in the sprite's own frame,
    // which its placement then takes into the world. Mirrored there, so the trim offset turns over with
    // it and the placement's own turn and scale apply on top.
    var local = entry.sprite.placeAt(.identity);
    if (mirrored) local.scale.x = -local.scale.x;
    const quad = resolution.resolveFrame(atlas, frame, local);
    entry.local = if (quad) |made| .fromQuad(made) else null;
    place(entry);
}

fn place(entry: *Entry) void {
    entry.placed = if (entry.local) |local| local.placeBy(.fromMat4(entry.placement)) else null;
}

/// Two frames of different sizes — 32x16 and 16x16 pixels at 16 to a unit — on a page no device made.
const test_layout: @import("asset").AtlasLayout = .{
    .frames = &.{
        .{ .filename = "wide", .frame = .{ .x = 0, .y = 0, .w = 32, .h = 16 } },
        .{ .filename = "square", .frame = .{ .x = 32, .y = 0, .w = 16, .h = 16 } },
    },
    .meta = .{ .image = "p.png", .size = .{ .w = 64, .h = 64 } },
};

fn testEntry(atlas: core.Assets.Atlas, placement: math.Transform2D) !Entry {
    return .{ .group = .{ .index = 0, .generation = 0 }, .atlas = atlas, .sprite = .{ .source = .{ .atlas_sprite = .{ .atlas = .fromInt(0x00000000_0000_4000_8000_000000000001), .name = try .fromText("wide") } } }, .space = .world, .placement = placement.mat4(), .local = null, .placed = null };
}

/// A sprite pass with no device behind it, which records and nothing else.
fn testPass() SpritePass {
    var pass: SpritePass = undefined;
    pass.allocator = std.testing.allocator;
    pass.draws = .empty;
    return pass;
}

test "a sprite is kept as the quad its frame draws at its placement, and a new frame or place recomputes it" {
    const atlas: core.Assets.Atlas = .{ .page = .next(), .layout = &test_layout, .pixels_per_unit = 16, .filter = .nearest };
    const at: math.Transform2D = .{ .position = .{ .x = 3, .y = -2, .z = 0.4 }, .rotation = 0.5, .scale = .{ .x = -1, .y = 2 } };
    var set: SpriteSet = .init(std.testing.allocator);
    defer set.deinit();
    const handle = try set.entries.create(try testEntry(atlas, at));
    set.setFrame(handle, 0, false);

    // What drawing frame 0 at that placement makes, the way an immediate draw makes it.
    const expected = SpritePass.Placed.fromQuad(resolution.resolveFrame(atlas, 0, set.entries.get(handle).?.sprite.placeAt(at)).?);
    const kept = set.entries.get(handle).?.placed.?;
    for (expected.data.affine.axes, kept.data.affine.axes) |want, got| try std.testing.expectApproxEqAbs(want, got, 1e-5);
    for (expected.data.affine.origin, kept.data.affine.origin) |want, got| try std.testing.expectApproxEqAbs(want, got, 1e-5);
    try std.testing.expectEqual(expected.data.source, kept.data.source);

    // The other frame: half as wide, and sampled from its own rect.
    set.setFrame(handle, 1, false);
    const second = set.entries.get(handle).?.placed.?;
    try std.testing.expectEqual(atlas.sprite(1).?.uv, second.data.source.?);
    try std.testing.expectApproxEqAbs(@abs(kept.data.affine.axes[0]) / 2, @abs(second.data.affine.axes[0]), 1e-5);

    // Moved: the same quad, somewhere else.
    set.setTransform(handle, (math.Transform2D{ .position = .{ .x = 10, .y = 0, .z = 0.4 } }).mat4());
    try std.testing.expectApproxEqAbs(@as(f32, 10), set.entries.get(handle).?.placed.?.data.affine.origin[0], 1e-5);
}

test "a frame its atlas lacks draws nothing, and a hidden sprite or another group's is not handed over" {
    const atlas: core.Assets.Atlas = .{ .page = .next(), .layout = &test_layout, .pixels_per_unit = 16, .filter = .nearest };
    var set: SpriteSet = .init(std.testing.allocator);
    defer set.deinit();
    var pass = testPass();
    defer pass.draws.deinit(std.testing.allocator);
    const group: Renderer2D.Group = .{ .index = 0, .generation = 0 };
    const shown = try set.entries.create(try testEntry(atlas, .identity));
    set.setFrame(shown, 0, false);
    const hidden = try set.entries.create(try testEntry(atlas, .identity));
    set.setFrame(hidden, 0, false);
    set.setVisible(hidden, false);
    const missing = try set.entries.create(try testEntry(atlas, .identity));
    set.setFrame(missing, 7, false);
    var elsewhere = try testEntry(atlas, .identity);
    elsewhere.group = .{ .index = 1, .generation = 0 };
    const in_other = try set.entries.create(elsewhere);
    set.setFrame(in_other, 0, false);

    try set.draw(group, &pass, &pass, .{ .size = .{ .width = 8, .height = 8 } });
    try std.testing.expectEqual(@as(usize, 1), pass.draws.len);

    // A group removed takes its sprites and leaves the others.
    set.removeGroup(group);
    try std.testing.expectEqual(@as(?math.Mat4f, null), set.transform(shown));
    try std.testing.expect(set.transform(in_other) != null);
}

test "a texture sprite is added as the whole texture at its placement, moves with it, and has no frames to show" {
    // An `Assets` holding one texture, 32 by 16 pixels at 16 to a unit: the four calls a set makes to
    // load, wait for, read and give back a texture, and nothing else.
    const OneTexture = struct {
        var texture: core.Assets.Texture = undefined;
        fn loadTexture(_: *anyopaque, _: @import("asset").TextureHandle) core.Assets.Error!void {}
        fn wait(_: *anyopaque, _: @import("asset").Handle) core.Assets.Error!void {}
        fn get(_: *anyopaque, _: @import("asset").TextureHandle) ?core.Assets.Texture {
            return texture;
        }
        fn unload(_: *anyopaque, _: @import("asset").Handle) void {}
        const vtab: core.Assets.VTab = vtab: {
            var table: core.Assets.VTab = undefined;
            table.loadTexture = &loadTexture;
            table.wait = &wait;
            table.texture = &get;
            table.unload = &unload;
            break :vtab table;
        };
    };
    OneTexture.texture = .{ .handle = .next(), .size = .{ .width = 32, .height = 16 }, .pixels_per_unit = 16, .filter = .nearest };
    var context: u8 = 0;
    var assets: AssetSet = .init(std.testing.allocator, .{ .ctx = &context, .vtab = &OneTexture.vtab });
    defer assets.deinit();
    const sprite: Sprite = .{ .source = .{ .texture = .fromInt(0x00000000_0000_4000_8000_000000000002) } };
    const at: math.Transform2D = .{ .position = .{ .x = 3, .y = -2, .z = 0.4 }, .rotation = 0.5, .scale = .{ .x = -1, .y = 2 } };
    var set: SpriteSet = .init(std.testing.allocator);
    defer set.deinit();
    const handle = try set.add(&assets, .{ .index = 0, .generation = 0 }, sprite, at.mat4(), .world);

    // What drawing the whole texture at that placement makes, the way an immediate draw makes it.
    const expected = SpritePass.Placed.fromQuad(resolution.makeTextureQuad(OneTexture.texture, sprite.placeAt(at)));
    const kept = set.entries.get(handle).?.placed.?;
    for (expected.data.affine.axes, kept.data.affine.axes) |want, got| try std.testing.expectApproxEqAbs(want, got, 1e-5);
    for (expected.data.affine.origin, kept.data.affine.origin) |want, got| try std.testing.expectApproxEqAbs(want, got, 1e-5);
    try std.testing.expectEqual(@as(?math.Rectf, null), kept.data.source);

    // A frame is an atlas's: asked for one, it stays the whole texture.
    set.setFrame(handle, 1, false);
    try std.testing.expectEqual(kept, set.entries.get(handle).?.placed.?);

    // Moved: the same quad, somewhere else.
    set.setTransform(handle, (math.Transform2D{ .position = .{ .x = 10, .y = 0, .z = 0.4 } }).mat4());
    try std.testing.expectApproxEqAbs(@as(f32, 10), set.entries.get(handle).?.placed.?.data.affine.origin[0], 1e-5);
}

test "a mirrored frame draws as the frame turned over left to right under its placement, trim and all" {
    const atlas: core.Assets.Atlas = .{ .page = .next(), .layout = &test_layout, .pixels_per_unit = 16, .filter = .nearest };
    const at: math.Transform2D = .{ .position = .{ .x = 3, .y = -2, .z = 0.4 }, .rotation = 0.5, .scale = .{ .x = 1, .y = 2 } };
    var set: SpriteSet = .init(std.testing.allocator);
    defer set.deinit();
    const handle = try set.entries.create(try testEntry(atlas, at));
    set.setFrame(handle, 0, true);

    // Scale applies before the turn, so mirroring in the sprite's own frame is its x scale negated.
    var turned_over = at;
    turned_over.scale.x = -turned_over.scale.x;
    const expected = SpritePass.Placed.fromQuad(resolution.resolveFrame(atlas, 0, set.entries.get(handle).?.sprite.placeAt(turned_over)).?);
    const kept = set.entries.get(handle).?.placed.?;
    for (expected.data.affine.axes, kept.data.affine.axes) |want, got| try std.testing.expectApproxEqAbs(want, got, 1e-5);
    for (expected.data.affine.origin, kept.data.affine.origin) |want, got| try std.testing.expectApproxEqAbs(want, got, 1e-5);

    // Turned back: as it was unmirrored.
    set.setFrame(handle, 0, false);
    const plain = SpritePass.Placed.fromQuad(resolution.resolveFrame(atlas, 0, set.entries.get(handle).?.sprite.placeAt(at)).?);
    for (plain.data.affine.axes, set.entries.get(handle).?.placed.?.data.affine.axes) |want, got| try std.testing.expectApproxEqAbs(want, got, 1e-5);
}

test "a new tint is drawn at once, and kept through a new frame and a move" {
    const atlas: core.Assets.Atlas = .{ .page = .next(), .layout = &test_layout, .pixels_per_unit = 16, .filter = .nearest };
    var set: SpriteSet = .init(std.testing.allocator);
    defer set.deinit();
    const handle = try set.entries.create(try testEntry(atlas, .{ .position = .{ .x = 1, .y = 2, .z = 0.5 } }));
    set.setFrame(handle, 0, false);
    const red: math.Color = .{ .r = 1, .g = 0.3, .b = 0.3, .a = 1 };
    set.setTint(handle, red);
    try std.testing.expectEqual(red, set.entries.get(handle).?.placed.?.data.tint);
    set.setFrame(handle, 1, true);
    try std.testing.expectEqual(red, set.entries.get(handle).?.placed.?.data.tint);
    set.setTransform(handle, (math.Transform2D{ .position = .{ .x = 4, .y = 0, .z = 0.5 } }).mat4());
    try std.testing.expectEqual(red, set.entries.get(handle).?.placed.?.data.tint);
    set.setTint(handle, .white);
    try std.testing.expectEqual(math.Color.white, set.entries.get(handle).?.placed.?.data.tint);
}
