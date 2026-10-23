//! Sprites kept and drawn: each an atlas frame at a placement, reached by a handle the app keeps with
//! its entity. The sprite's name is found in its atlas once, when it is added; `draw` hands every one
//! to a renderer each frame, in the order they were added. An animator changes which frame shows
//! (`setFrame`); the app moves one with its entity (`setTransform`).
//!
//! The set holds what drawing needs and nothing of the app's: which entity a sprite is, and what it
//! means, stay with the app.

const std = @import("std");
const asset = @import("asset");
const utils = @import("utils");

const Renderer2D = @import("../Renderer2D.zig");
const AssetSet = @import("../../assets/AssetSet.zig");
const WorldTransform = @import("../../entities/entities.zig").WorldTransform;
const screen = @import("../screen/screen.zig");
const Sprite = @import("Sprite.zig");
const resolution = @import("resolve.zig");

const SpriteSet = @This();

/// A sprite's identity in a `SpriteSet`.
pub const Handle = utils.SlotHandle(.sprite);

pub const Entry = struct {
    atlas: asset.AtlasHandle,
    /// The atlas frame drawn: the sprite's own, or the one its animator shows.
    frame: u32,
    /// Its tint and whether it is lit.
    sprite: Sprite,
    /// Where it is: the entity's world placement, or its placement in points on the screen layer.
    transform: WorldTransform,
    space: screen.Space = .world,
};

entries: utils.SlotMap(.sprite, Entry),

pub fn init(allocator: std.mem.Allocator) SpriteSet {
    return .{ .entries = .init(allocator) };
}

pub fn deinit(self: *SpriteSet) void {
    self.entries.deinit();
}

/// `sprite` added at `transform`, its atlas loaded into `assets` if it was not. Errors as
/// `sprite.lookup`'s — a name the atlas lacks is `error.UnknownAtlasSprite`, logged with the name.
pub fn add(self: *SpriteSet, assets: *AssetSet, sprite: Sprite, transform: WorldTransform, space: screen.Space) !Handle {
    const found = try resolution.lookup(assets, sprite.ref);
    return self.entries.create(.{ .atlas = sprite.ref.atlas, .frame = found.index, .sprite = sprite, .transform = transform, .space = space });
}

/// A stale handle is logged and ignored: this is a cleanup path.
pub fn remove(self: *SpriteSet, handle: Handle) void {
    self.entries.destroy(handle);
}

/// The sprite `handle` names, or `null` once it is removed.
pub fn get(self: *const SpriteSet, handle: Handle) ?*Entry {
    return self.entries.get(handle);
}

/// The sprite moved, turned or scaled to `transform`. Nothing for a removed one.
pub fn setTransform(self: *SpriteSet, handle: Handle, transform: WorldTransform) void {
    if (self.entries.get(handle)) |entry| entry.transform = transform;
}

/// The sprite showing frame `frame` of its atlas. Nothing for a removed one.
pub fn setFrame(self: *SpriteSet, handle: Handle, frame: u32) void {
    if (self.entries.get(handle)) |entry| entry.frame = frame;
}

/// Every sprite handed to `renderer` for its next frame — in the world, or on the screen layer of
/// `view` — in the order they were added, one added after a removal perhaps in the removed one's
/// place: the order equal depths tie by. A sprite whose atlas `assets` no longer holds draws nothing.
pub fn draw(self: *const SpriteSet, assets: *const AssetSet, renderer: *Renderer2D, view: screen.View) !void {
    var it = self.entries.constIterator();
    while (it.next()) |entry| {
        const sprite = entry.value;
        const atlas = assets.atlas(sprite.atlas) orelse continue;
        const quad = resolution.resolveFrame(atlas, sprite.frame, sprite.sprite.placeAt(sprite.space.place(sprite.transform, view))) orelse continue;
        switch (sprite.space) {
            .world => try renderer.draw(quad),
            .screen => try renderer.drawScreen(quad),
        }
    }
}
