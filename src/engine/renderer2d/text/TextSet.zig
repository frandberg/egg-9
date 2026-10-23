//! Texts kept and drawn: each a `Text` at a placement, reached by a handle the app keeps with its
//! entity — the string an app changes (`setString`), a score, a counter. Its font is loaded when it is
//! added; `draw` lays every one out and hands its glyphs to a renderer each frame, in the world or on
//! the screen layer.

const std = @import("std");
const utils = @import("utils");
const core = @import("core");

const Renderer2D = @import("../Renderer2D.zig");
const AssetSet = @import("../../assets/AssetSet.zig");
const WorldTransform = @import("../../entities/entities.zig").WorldTransform;
const screen = @import("../screen/screen.zig");
const Text = @import("Text.zig");
const layout = @import("layout.zig");
const quads = @import("quads.zig");

const log = std.log.scoped(.engine);

const TextSet = @This();

/// A text's identity in a `TextSet`.
pub const Handle = utils.SlotHandle(.text);

pub const Entry = struct {
    text: Text,
    /// Where it is: the entity's world placement, or its placement in points on the screen layer.
    transform: WorldTransform,
    space: screen.Space = .world,
};

entries: utils.SlotMap(.text, Entry),

pub fn init(allocator: std.mem.Allocator) TextSet {
    return .{ .entries = .init(allocator) };
}

pub fn deinit(self: *TextSet) void {
    self.entries.deinit();
}

/// `text` added at `transform`, its font loaded into `assets` if it was not. Codepoints the font lacks
/// are logged once here, rather than every frame they are drawn. Errors: the font's load, and
/// `error.InvalidUtf8`.
pub fn add(self: *TextSet, assets: *AssetSet, text: Text, transform: WorldTransform, space: screen.Space) !Handle {
    try warnMissing(try assets.loadFont(text.font), text);
    return self.entries.create(.{ .text = text, .transform = transform, .space = space });
}

/// A stale handle is logged and ignored: this is a cleanup path.
pub fn remove(self: *TextSet, handle: Handle) void {
    self.entries.destroy(handle);
}

/// The text `handle` names, or `null` once it is removed — to change its colour or size.
pub fn get(self: *const TextSet, handle: Handle) ?*Entry {
    return self.entries.get(handle);
}

/// The text moved, turned or scaled to `transform`. Nothing for a removed one.
pub fn setTransform(self: *TextSet, handle: Handle, transform: WorldTransform) void {
    if (self.entries.get(handle)) |entry| entry.transform = transform;
}

/// The text writing `string` from the next frame — a score, a counter. `error.CapacityExceeded` for a
/// string longer than a `Text` holds, the old one kept; `error.StaleHandle` for a removed text.
pub fn setString(self: *TextSet, assets: *const AssetSet, handle: Handle, string: []const u8) !void {
    const entry = try self.entries.validate(handle);
    try entry.text.string.set(string);
    if (assets.font(entry.text.font)) |font| try warnMissing(font, entry.text);
}

/// Every text handed to `renderer` for its next frame — in the world, or on the screen layer of
/// `view` — its shadow first. A text whose font `assets` no longer holds draws nothing.
pub fn draw(self: *const TextSet, assets: *const AssetSet, renderer: *Renderer2D, view: screen.View) !void {
    var it = self.entries.constIterator();
    while (it.next()) |entry| {
        const text = entry.value;
        const font = assets.font(text.text.font) orelse continue;
        var placement = text.text.placeAt(text.space.place(text.transform, view));
        placement.layer = switch (text.space) {
            .world => .world,
            .screen => .screen,
        };
        _ = try quads.draw(renderer, font, text.text.string.text(), placement);
    }
}

fn warnMissing(font: core.Assets.Font, text: Text) !void {
    var laid = try layout.Layout.init(font, text.string.text(), text.alignment);
    while (laid.next()) |_| {}
    if (laid.missing > 0) log.warn("font {f} has no glyph for {d} of the codepoints in \"{s}\"; drawn as '?'", .{ text.font, laid.missing, text.string.text() });
}

test "a string too long for a text is refused, the old one kept" {
    var set: TextSet = .init(std.testing.allocator);
    defer set.deinit();
    const handle = try set.entries.create(.{ .text = .{ .font = .fromInt(0x00000000_0000_4000_8000_000000000001), .string = try .fromText("Coins 0/5") }, .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = 0, .scale = .{ .x = 1, .y = 1 } } });
    var assets: AssetSet = .init(std.testing.allocator, undefined);
    defer assets.deinit();
    try set.setString(&assets, handle, "Coins 1/5");
    try std.testing.expectEqualStrings("Coins 1/5", set.get(handle).?.text.string.text());
    var long: [129]u8 = undefined;
    @memset(&long, 'x');
    try std.testing.expectError(error.CapacityExceeded, set.setString(&assets, handle, &long));
    try std.testing.expectEqualStrings("Coins 1/5", set.get(handle).?.text.string.text());
    set.remove(handle);
    try std.testing.expectError(error.StaleHandle, set.setString(&assets, handle, "Coins 2/5"));
}
