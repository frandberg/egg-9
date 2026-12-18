//! A font baked into a distance-field page: each glyph's place in the page, how far the pen moves past
//! it, the pairs that sit closer or further, and the face's vertical metrics. What `asset_baker font`
//! writes and the loader reads — the one definition both go through, as `Tilemap.zig` is for maps.
//!
//! **Metrics are in em units, y up from the baseline**, so a text's size is one number — its em in
//! world units — whatever size the field was baked at. Page positions are pixels from the page's
//! top-left, as an atlas's are.
//!
//! **A font owns its page**, named beside this file as an atlas's `meta.image` is (`pages.zig`): one
//! registry entry is one asset with one lifetime.

const std = @import("std");
const envelope = @import("envelope.zig");
const pages = @import("pages.zig");

pub const format_name = "egg9.font";
pub const format_version = 2;

pub const Rect = pages.Rect;
pub const Size = pages.Size;

/// A glyph's box in em units relative to its pen position, y up — its distance field's padding
/// included, since the quad drawn must cover the whole field for the edge to be resolved inside it.
pub const Plane = struct { left: f32, bottom: f32, right: f32, top: f32 };

/// What a glyph draws: where its quad goes and which part of the page fills it.
pub const Ink = struct {
    plane: Plane,
    rect: Rect,
};

pub const Glyph = struct {
    codepoint: u21,
    /// How far the pen moves past it, in em.
    advance: f32,
    /// `null` for a glyph that draws nothing — a space.
    ink: ?Ink = null,
};

/// A pair set closer (negative) or further apart than their advances say, in em.
pub const Pair = struct { left: u21, right: u21, advance: f32 };

const FontLayout = @This();

/// The page, a baked texture of one byte a texel (`TextureImage`, `r8_unorm`) with its mip levels,
/// relative to the directory holding this file.
page: []const u8,
page_size: Size,
/// Pixels per em the field was baked at.
bake_size: u32,
/// The field's span in page pixels: a texel's value runs 0 to 1 from `distance_range / 2` pixels
/// outside an edge to as far inside it, the edge at 0.5.
distance_range: u32,
/// Baseline to baseline, in em.
line_height: f32,
/// How far the face rises above the baseline and falls below it (negative), in em.
ascent: f32,
descent: f32,
/// Sorted by codepoint, each once: `find` searches them.
glyphs: []const Glyph,
/// Sorted by `left` then `right`, each pair once, none of zero: `findKerning` searches them.
kerning: []const Pair = &.{},

/// Every string and slice is owned by `allocator` — pass an arena.
/// What `validate` refuses.
pub const ValidateError = error{
    FontPageMissing,
    FontPageNotBeside,
    FontPageEmpty,
    FontBakeInvalid,
    FontMetricsInvalid,
    FontGlyphsUnsorted,
    FontGlyphEmpty,
    FontGlyphOutOfBounds,
    FontKerningUnsorted,
};

/// What `parse` fails with: the JSON, a file of another format or version, and `ValidateError`.
pub const ParseError = std.json.ParseError(std.json.Scanner) || std.json.ParseFromValueError || error{ FontFileUnrecognized, FontVersionUnsupported } || ValidateError;

pub fn parse(allocator: std.mem.Allocator, bytes: []const u8) ParseError!FontLayout {
    const root = try std.json.parseFromSliceLeaky(std.json.Value, allocator, bytes, .{});
    _ = envelope.checkEnvelope(root, format_name, format_version) catch |err| return switch (err) {
        error.OtherFormat => error.FontFileUnrecognized,
        error.VersionUnsupported => error.FontVersionUnsupported,
    };

    const layout = try std.json.parseFromValueLeaky(FontLayout, allocator, root, .{ .ignore_unknown_fields = true });
    try layout.validate();
    return layout;
}

pub fn validate(self: FontLayout) ValidateError!void {
    if (self.page.len == 0) return error.FontPageMissing;
    if (!pages.isBeside(self.page)) return error.FontPageNotBeside;
    if (self.page_size.w == 0 or self.page_size.h == 0) return error.FontPageEmpty;
    if (self.bake_size == 0 or self.distance_range == 0) return error.FontBakeInvalid;
    if (!std.math.isFinite(self.ascent) or !std.math.isFinite(self.descent) or !(self.line_height > 0) or !std.math.isFinite(self.line_height)) return error.FontMetricsInvalid;

    for (self.glyphs, 0..) |glyph, index| {
        if (index > 0 and self.glyphs[index - 1].codepoint >= glyph.codepoint) return error.FontGlyphsUnsorted;
        if (!std.math.isFinite(glyph.advance)) return error.FontMetricsInvalid;
        const ink = glyph.ink orelse continue;
        const plane = ink.plane;
        if (!std.math.isFinite(plane.left) or !std.math.isFinite(plane.bottom) or !std.math.isFinite(plane.right) or !std.math.isFinite(plane.top)) return error.FontMetricsInvalid;
        if (!(plane.left < plane.right) or !(plane.bottom < plane.top)) return error.FontMetricsInvalid;
        if (ink.rect.w == 0 or ink.rect.h == 0) return error.FontGlyphEmpty;
        if (ink.rect.x + ink.rect.w > self.page_size.w or ink.rect.y + ink.rect.h > self.page_size.h) return error.FontGlyphOutOfBounds;
    }
    for (self.kerning, 0..) |pair, index| {
        if (index > 0 and !pairBefore(self.kerning[index - 1], pair)) return error.FontKerningUnsorted;
        if (!std.math.isFinite(pair.advance) or pair.advance == 0) return error.FontMetricsInvalid;
    }
}

fn pairBefore(a: Pair, b: Pair) bool {
    return a.left < b.left or (a.left == b.left and a.right < b.right);
}

/// The glyph for `codepoint`, or `null` when the font has none.
pub fn find(self: FontLayout, codepoint: u21) ?*const Glyph {
    const index = std.sort.binarySearch(Glyph, self.glyphs, codepoint, struct {
        fn order(key: u21, glyph: Glyph) std.math.Order {
            return std.math.order(key, glyph.codepoint);
        }
    }.order) orelse return null;
    return &self.glyphs[index];
}

/// How much closer (negative) or further apart `right` sits after `left` than their advances say, in
/// em: 0 for a pair the font does not adjust.
pub fn findKerning(self: FontLayout, left: u21, right: u21) f32 {
    const key: Pair = .{ .left = left, .right = right, .advance = 0 };
    const index = std.sort.binarySearch(Pair, self.kerning, key, struct {
        fn order(wanted: Pair, pair: Pair) std.math.Order {
            if (wanted.left != pair.left) return std.math.order(wanted.left, pair.left);
            return std.math.order(wanted.right, pair.right);
        }
    }.order) orelse return 0;
    return self.kerning[index].advance;
}

/// How many mip levels the page may have before glyphs bleed into each other — `pages`' rule, over
/// the smallest gap between two glyphs' *edges*: the rects' own gap plus the field's padding on each
/// side, since a glyph's padding holds only its own distances, fading to nothing where its rect ends.
pub fn countMipLevels(self: FontLayout, full: u32) u32 {
    var gap: ?u32 = null;
    for (self.glyphs, 0..) |a, i| {
        const a_ink = a.ink orelse continue;
        for (self.glyphs[i + 1 ..]) |b| {
            const b_ink = b.ink orelse continue;
            const between = pages.measureGap(a_ink.rect, b_ink.rect) + self.distance_range;
            gap = if (gap) |smallest| @min(smallest, between) else between;
        }
    }
    return pages.countMipLevels(gap, full);
}

/// The file, envelope first — what the baker writes, and `parse` reads back unchanged.
pub fn write(self: FontLayout, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    const File = struct {
        format: []const u8 = format_name,
        version: u32 = format_version,
        page: []const u8,
        page_size: Size,
        bake_size: u32,
        distance_range: u32,
        line_height: f32,
        ascent: f32,
        descent: f32,
        glyphs: []const Glyph,
        kerning: []const Pair,
    };
    const file: File = .{
        .page = self.page,
        .page_size = self.page_size,
        .bake_size = self.bake_size,
        .distance_range = self.distance_range,
        .line_height = self.line_height,
        .ascent = self.ascent,
        .descent = self.descent,
        .glyphs = self.glyphs,
        .kerning = self.kerning,
    };
    try std.json.Stringify.value(file, .{ .whitespace = .indent_1, .emit_null_optional_fields = false }, writer);
}

/// Two inked glyphs four pixels apart, a space, and one kerning pair.
fn testLayout() FontLayout {
    return .{
        .page = "test.texture",
        .page_size = .{ .w = 64, .h = 32 },
        .bake_size = 16,
        .distance_range = 4,
        .line_height = 1.25,
        .ascent = 0.9,
        .descent = -0.25,
        .glyphs = &.{
            .{ .codepoint = ' ', .advance = 0.25 },
            .{ .codepoint = 'A', .advance = 0.6, .ink = .{ .plane = .{ .left = -0.1, .bottom = -0.1, .right = 0.7, .top = 0.8 }, .rect = .{ .x = 0, .y = 0, .w = 14, .h = 15 } } },
            .{ .codepoint = 'V', .advance = 0.6, .ink = .{ .plane = .{ .left = -0.1, .bottom = -0.1, .right = 0.7, .top = 0.8 }, .rect = .{ .x = 18, .y = 0, .w = 14, .h = 15 } } },
        },
        .kerning = &.{.{ .left = 'A', .right = 'V', .advance = -0.08 }},
    };
}

test "a font layout writes and parses back the same" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var written: std.Io.Writer.Allocating = .init(arena.allocator());
    try testLayout().write(&written.writer);

    const parsed = try parse(arena.allocator(), written.written());
    var rewritten: std.Io.Writer.Allocating = .init(arena.allocator());
    try parsed.write(&rewritten.writer);
    try std.testing.expectEqualStrings(written.written(), rewritten.written());
    try std.testing.expectEqual(@as(usize, 3), parsed.glyphs.len);
    try std.testing.expectEqual(@as(?Ink, null), parsed.glyphs[0].ink);
    try std.testing.expectEqual(@as(u32, 18), parsed.glyphs[2].ink.?.rect.x);
}

test "a file that is not a font, or of another version, is refused by name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.FontFileUnrecognized, parse(arena.allocator(), "{\"format\":\"egg9.tilemap\",\"version\":1}"));
    try std.testing.expectError(error.FontVersionUnsupported, parse(arena.allocator(), "{\"format\":\"egg9.font\",\"version\":3}"));
}

test "glyphs and pairs are found by binary search, and an absent pair kerns nothing" {
    const layout = testLayout();
    try std.testing.expectEqual(@as(f32, 0.6), layout.find('V').?.advance);
    try std.testing.expectEqual(@as(u21, ' '), layout.find(' ').?.codepoint);
    try std.testing.expectEqual(@as(?*const Glyph, null), layout.find('B'));
    try std.testing.expectEqual(@as(f32, -0.08), layout.findKerning('A', 'V'));
    try std.testing.expectEqual(@as(f32, 0), layout.findKerning('V', 'A'));
}

test "an inconsistent font layout is refused" {
    var unsorted = testLayout();
    unsorted.glyphs = &.{ testLayout().glyphs[1], testLayout().glyphs[0] };
    try std.testing.expectError(error.FontGlyphsUnsorted, unsorted.validate());

    var outside = testLayout();
    outside.page_size = .{ .w = 30, .h = 32 };
    try std.testing.expectError(error.FontGlyphOutOfBounds, outside.validate());

    var escaping = testLayout();
    escaping.page = "../test.texture";
    try std.testing.expectError(error.FontPageNotBeside, escaping.validate());

    var kerned_twice = testLayout();
    kerned_twice.kerning = &.{ .{ .left = 'A', .right = 'V', .advance = -0.08 }, .{ .left = 'A', .right = 'V', .advance = -0.08 } };
    try std.testing.expectError(error.FontKerningUnsorted, kerned_twice.validate());

    var no_page = testLayout();
    no_page.page = "";
    try std.testing.expectError(error.FontPageMissing, no_page.validate());

    var empty_page = testLayout();
    empty_page.page_size = .{ .w = 64, .h = 0 };
    try std.testing.expectError(error.FontPageEmpty, empty_page.validate());

    var unbaked = testLayout();
    unbaked.distance_range = 0;
    try std.testing.expectError(error.FontBakeInvalid, unbaked.validate());

    var no_line = testLayout();
    no_line.line_height = 0;
    try std.testing.expectError(error.FontMetricsInvalid, no_line.validate());

    var empty_glyph = testLayout();
    var glyphs = testLayout().glyphs[0..3].*;
    glyphs[1].ink.?.rect.w = 0;
    empty_glyph.glyphs = &glyphs;
    try std.testing.expectError(error.FontGlyphEmpty, empty_glyph.validate());
}

test "a font page is mipped as deep as its glyphs' edges are apart, padding included" {
    // Rects 4 px apart plus 2 px of padding each side: edges 8 apart, half is 4 — levels 0, 1 and 2.
    try std.testing.expectEqual(@as(u32, 3), testLayout().countMipLevels(7));
    var touching = testLayout();
    touching.distance_range = 0;
    touching.glyphs = &.{ testLayout().glyphs[1], .{ .codepoint = 'V', .advance = 0.6, .ink = .{ .plane = testLayout().glyphs[2].ink.?.plane, .rect = .{ .x = 14, .y = 0, .w = 14, .h = 15 } } } };
    try std.testing.expectEqual(@as(u32, 1), touching.countMipLevels(7));
}
