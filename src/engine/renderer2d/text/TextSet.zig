//! The renderer's texts: each a `Text` placed by its entity, in a group, reached by a handle
//! (`Renderer2D.addText`) — the string an app changes (`setString`), a score, a counter. Kept ready
//! to draw: its glyphs laid out in the text's own frame when it is added or its string changes, and
//! placed when it moves, so a frame only copies them.

const std = @import("std");
const math = @import("math");
const utils = @import("utils");
const core = @import("core");

const Renderer2D = @import("../Renderer2D.zig");
const SpritePass = @import("../SpritePass.zig");
const AssetSet = @import("../../assets/AssetSet.zig");
const screen = @import("../screen/screen.zig");
const Text = @import("Text.zig");
const quads = @import("quads.zig");

const TextSet = @This();

/// A text's identity in the renderer.
pub const Handle = utils.SlotHandle(.text);

const Entry = struct {
    group: Renderer2D.Group,
    visible: bool = true,
    /// Its font, held loaded by whoever added it.
    font: core.Assets.Font,
    text: Text,
    space: screen.Space,
    /// Where its entity is, as it was handed over: in the world, or in points from its anchor.
    placement: math.Mat4f,
    /// Its glyphs' quads in the text's own frame, the shadow's first.
    local: []SpritePass.Placed,
    /// `local` placed by `placement`, one for one.
    placed: []SpritePass.Placed,
};

allocator: std.mem.Allocator,
entries: utils.SlotMap(.text, Entry),

pub fn init(allocator: std.mem.Allocator) TextSet {
    return .{ .allocator = allocator, .entries = .init(allocator) };
}

pub fn deinit(self: *TextSet) void {
    var it = self.entries.iterator();
    while (it.next()) |entry| self.free(entry.value);
    self.entries.deinit();
}

/// `text` added to `group` at `placement`, its font loaded into `assets` if it was not. Codepoints the
/// font lacks are logged once here, rather than every frame they are drawn. Errors: the font's load,
/// and `error.InvalidUtf8`.
/// What `add` fails with: loading the font, and a string that is not UTF-8.
pub const AddError = core.Assets.Error || error{InvalidUtf8};

/// What `setString` fails with: a removed or never-issued text, a string past the text's capacity or
/// not UTF-8, and out of memory laying it out.
pub const SetStringError = std.mem.Allocator.Error || error{ HandleInvalid, HandleStale, CapacityExceeded, InvalidUtf8 };

pub fn add(self: *TextSet, assets: *AssetSet, group: Renderer2D.Group, text: Text, placement: math.Mat4f, space: screen.Space) AddError!Handle {
    var entry: Entry = .{ .group = group, .font = try assets.loadFont(text.font), .text = text, .space = space, .placement = placement, .local = &.{}, .placed = &.{} };
    try self.layOut(&entry);
    errdefer self.free(&entry);
    return self.entries.create(entry);
}

/// A stale handle is logged and ignored: this is a cleanup path.
pub fn remove(self: *TextSet, handle: Handle) void {
    var entry = self.entries.take(handle) catch |err| {
        std.log.scoped(.engine).err("remove of text {f}: {t}", .{ handle, err });
        return;
    };
    self.free(&entry);
}

/// Every text of `group` removed.
pub fn removeGroup(self: *TextSet, group: Renderer2D.Group) void {
    var it = self.entries.iterator();
    while (it.next()) |entry| if (entry.value.group.eql(group)) self.remove(entry.handle);
}

/// Where the text is, as last handed over; `null` once it is removed.
pub fn transform(self: *const TextSet, handle: Handle) ?math.Mat4f {
    return (self.entries.get(handle) orelse return null).placement;
}

/// The depth at which the text covers `point` in the world — one of its glyphs' boxes as drawn, its
/// shadow's left out — or `null` where it does not, or is hidden, on the screen layer, or removed.
pub fn findDepthAt(self: *const TextSet, handle: Handle, point: math.Vec2f) ?f32 {
    const entry = self.entries.get(handle) orelse return null;
    if (!entry.visible or entry.space != .world) return null;
    const shadow_count = if (entry.text.shadow != null) entry.placed.len / 2 else 0;
    for (entry.placed[shadow_count..]) |glyph| if (glyph.contains(point)) return glyph.data.affine.depth();
    return null;
}

/// The text moved, turned or scaled to `placement`. Nothing for a removed one.
pub fn setTransform(self: *TextSet, handle: Handle, placement: math.Mat4f) void {
    const entry = self.entries.get(handle) orelse return;
    entry.placement = placement;
    place(entry);
}

/// The text writing `string` from the next frame — a score, a counter — laid out again in its font.
/// `error.CapacityExceeded` for a string longer than a `Text` holds and `error.InvalidUtf8` for one
/// that is not text, the old one kept either way; `error.HandleStale` for a removed text.
pub fn setString(self: *TextSet, handle: Handle, string: []const u8) SetStringError!void {
    const entry = try self.entries.validate(handle);
    var changed = entry.*;
    try changed.text.string.set(string);
    try self.layOut(&changed);
    self.free(entry);
    entry.* = changed;
}

/// The text drawn or not. Nothing for a removed one.
pub fn setVisible(self: *TextSet, handle: Handle, visible: bool) void {
    (self.entries.get(handle) orelse return).visible = visible;
}

/// `group`'s visible texts handed to the passes for their next frame — the world's to `world`, the
/// screen layer's to `screen_pass`, placed on `view` — each one's shadow first.
pub fn draw(self: *const TextSet, group: Renderer2D.Group, world: *SpritePass, screen_pass: *SpritePass, view: screen.View) std.mem.Allocator.Error!void {
    var it = self.entries.constIterator();
    while (it.next()) |entry| {
        const text = entry.value;
        if (!text.visible or !text.group.eql(group)) continue;
        switch (text.space) {
            .world => for (text.placed) |glyph| try world.drawPlaced(glyph),
            .screen => |anchor| {
                const on_view = screen.computeAffine(anchor, view);
                for (text.placed) |glyph| try screen_pass.drawPlaced(glyph.placeBy(on_view));
            },
        }
    }
}

/// `entry`'s glyphs laid out afresh for its string, and placed. On an error `entry` keeps what it had.
fn layOut(self: *TextSet, entry: *Entry) !void {
    // In the text's own frame — at the origin, unturned, unscaled — which its placement then takes
    // where it is.
    const built = try quads.writeQuads(self.allocator, entry.font, entry.text, entry.text.placeAt(.identity));
    defer self.allocator.free(built);
    const local = try self.allocator.alloc(SpritePass.Placed, built.len);
    errdefer self.allocator.free(local);
    const placed = try self.allocator.alloc(SpritePass.Placed, built.len);
    for (local, built) |*kept, quad| kept.* = .fromQuad(quad);
    entry.local = local;
    entry.placed = placed;
    place(entry);
}

fn place(entry: *Entry) void {
    const placement: SpritePass.Affine = .fromMat4(entry.placement);
    for (entry.placed, entry.local) |*placed, local| placed.* = local.placeBy(placement);
}

fn free(self: *TextSet, entry: *const Entry) void {
    self.allocator.free(entry.local);
    self.allocator.free(entry.placed);
}

fn testEntry(set: *TextSet, string: []const u8, placement: math.Transform2D) !Handle {
    var entry: Entry = .{
        .group = .{ .index = 0, .generation = 0 },
        .font = @import("layout.zig").testing.font(),
        .text = .{ .font = .fromInt(0x00000000_0000_4000_8000_000000000001), .string = try .fromText(string) },
        .space = .world,
        .placement = placement.mat4(),
        .local = &.{},
        .placed = &.{},
    };
    try set.layOut(&entry);
    return set.entries.create(entry);
}

test "a text is kept as its glyphs where it is placed, laid out again for a new string with no assets" {
    var set: TextSet = .init(std.testing.allocator);
    defer set.deinit();
    const at: math.Transform2D = .{ .position = .{ .x = 4, .y = 1, .z = 0.3 }, .rotation = 0.5, .scale = .{ .x = 2, .y = 2 } };
    const handle = try testEntry(&set, "AV", at);

    // The glyphs an immediate draw writes for the same text at the same place.
    const entry = set.entries.get(handle).?;
    const expected = try quads.writeQuads(std.testing.allocator, entry.font, entry.text, entry.text.placeAt(at));
    defer std.testing.allocator.free(expected);
    try std.testing.expectEqual(expected.len, entry.placed.len);
    for (expected, entry.placed) |want, got| {
        const affine: SpritePass.Affine = .fromTransform(want.transform);
        for (affine.axes, got.data.affine.axes) |a, b| try std.testing.expectApproxEqAbs(a, b, 1e-5);
        for (affine.origin, got.data.affine.origin) |a, b| try std.testing.expectApproxEqAbs(a, b, 1e-5);
    }

    try set.setString(handle, "AVA");
    try std.testing.expectEqual(@as(usize, 3), set.entries.get(handle).?.placed.len);
}

test "a string too long for a text is refused, the old one kept" {
    // The test font has no glyph for most of these characters, each string a warning.
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    var set: TextSet = .init(std.testing.allocator);
    defer set.deinit();
    const handle = try testEntry(&set, "Coins 0/5", .identity);
    try set.setString(handle, "Coins 1/5");
    try std.testing.expectEqualStrings("Coins 1/5", set.entries.get(handle).?.text.string.text());
    var long: [129]u8 = undefined;
    @memset(&long, 'x');
    try std.testing.expectError(error.CapacityExceeded, set.setString(handle, &long));
    try std.testing.expectEqualStrings("Coins 1/5", set.entries.get(handle).?.text.string.text());
    set.remove(handle);
    try std.testing.expectError(error.HandleStale, set.setString(handle, "Coins 2/5"));
}
