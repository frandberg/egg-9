//! Laying out a string in a font: where each glyph goes, in em units from the text's origin — the
//! first line's baseline, at the alignment's anchor — y up. Pure: a loaded font in, positions out, no
//! device and no allocation, so every rule here is unit-tested with a font made by hand.

const std = @import("std");
const builtin = @import("builtin");
const math = @import("math");
const core = @import("core");
const asset = @import("asset");

const Font = core.Assets.Font;

/// Where each line sits against the origin: starting at it, centered on it, or ending at it. Per line,
/// so a centered sign of two lines centers both.
pub const Alignment = enum { left, center, right };

/// What stands in for a codepoint the font has no glyph for.
const fallback: u21 = '?';

/// One glyph placed.
pub const Glyph = struct {
    /// Its quad's box, in em from the text's origin, y up — the field's padding included.
    plane: math.AABB2f,
    /// Where it is in the font's page, normalized.
    uv: math.Rectf,
};

/// The glyphs of a string, in order, as an iterator: each line's width is measured when the line
/// starts, which alignment needs, so nothing is buffered. Glyphs that draw nothing — a space — move
/// the pen and are not returned.
pub const Layout = struct {
    font: Font,
    alignment: Alignment,
    codepoints: std.unicode.Utf8Iterator,
    /// The pen, in em: x along the line, y the line's baseline.
    pen: math.Vec2f,
    /// The codepoint before the pen, for kerning; `null` at a line's start.
    previous: ?u21 = null,
    at_line_start: bool = true,
    /// Codepoints the font had no glyph for, drawn as `?` — so a caller can say so once.
    missing: usize = 0,

    /// `error.InvalidUtf8` for bytes that are not text.
    /// A string that is not UTF-8.
    pub const Error = error{InvalidUtf8};

    pub fn init(font: Font, string: []const u8, alignment: Alignment) Error!Layout {
        const view = std.unicode.Utf8View.init(string) catch return error.InvalidUtf8;
        return .{ .font = font, .alignment = alignment, .codepoints = view.iterator(), .pen = .{ .x = 0, .y = 0 } };
    }

    pub fn next(self: *Layout) ?Glyph {
        while (true) {
            if (self.at_line_start) {
                self.pen.x = self.lineStart();
                self.at_line_start = false;
            }
            const codepoint = self.codepoints.nextCodepoint() orelse return null;
            if (codepoint == '\n') {
                self.pen.y -= self.font.layout.line_height;
                self.previous = null;
                self.at_line_start = true;
                continue;
            }
            const found = self.font.findGlyph(codepoint) orelse fallback: {
                self.missing += 1;
                break :fallback self.font.findGlyph(fallback) orelse continue;
            };
            if (self.previous) |previous| self.pen.x += self.font.findKerning(previous, codepoint);
            self.previous = codepoint;
            const origin = self.pen;
            self.pen.x += found.advance;
            const ink = found.ink orelse continue;
            return .{
                .plane = .{
                    .min = .{ .x = origin.x + ink.plane.min.x, .y = origin.y + ink.plane.min.y },
                    .max = .{ .x = origin.x + ink.plane.max.x, .y = origin.y + ink.plane.max.y },
                },
                .uv = ink.uv,
            };
        }
    }

    /// Where the pen starts the line about to be laid out: 0, or back by its width or half of it.
    fn lineStart(self: *const Layout) f32 {
        if (self.alignment == .left) return 0;
        var ahead = self.codepoints;
        const width = measureLineWidth(self.font, &ahead);
        return switch (self.alignment) {
            .left => unreachable,
            .center => -width / 2,
            .right => -width,
        };
    }
};

/// How far the pen moves along the line `codepoints` is at the start of: advances and kerning, up to
/// the next newline. Missing codepoints are measured as their fallback, as they are drawn.
fn measureLineWidth(font: Font, codepoints: *std.unicode.Utf8Iterator) f32 {
    var width: f32 = 0;
    var previous: ?u21 = null;
    while (codepoints.nextCodepoint()) |codepoint| {
        if (codepoint == '\n') break;
        const drawn = if (font.findGlyph(codepoint) != null) codepoint else fallback;
        const found = font.findGlyph(drawn) orelse continue;
        if (previous) |before| width += font.findKerning(before, codepoint);
        previous = codepoint;
        width += found.advance;
    }
    return width;
}

/// How far the pen moves along `string`'s widest line, in em: advances and kerning, the room a line
/// takes beside what follows it — not its ink, which `measureBounds` gives. Missing codepoints are
/// measured as their fallback, as they are drawn.
pub fn measureWidth(font: Font, string: []const u8) Layout.Error!f32 {
    const view = std.unicode.Utf8View.init(string) catch return error.InvalidUtf8;
    var codepoints = view.iterator();
    var widest: f32 = 0;
    while (true) {
        widest = @max(widest, measureLineWidth(font, &codepoints));
        if (codepoints.i >= string.len) return widest;
    }
}

/// The box around every glyph `string` draws, in em from its origin — `empty` when it draws nothing.
pub fn measureBounds(font: Font, string: []const u8, alignment: Alignment) Layout.Error!math.AABB2f {
    var layout = try Layout.init(font, string, alignment);
    var bounds = math.AABB2f.empty;
    while (layout.next()) |glyph| bounds = bounds.merge(glyph.plane);
    return bounds;
}

/// A font made by hand: `A`, `V`, `?` and `é` with ink, a space without, `AV` kerned closer. Test
/// builds only, shared with `quads.zig`'s tests.
pub const testing = if (builtin.is_test) struct {
    const ink_box: asset.FontLayout.Plane = .{ .left = 0, .bottom = 0, .right = 0.5, .top = 0.7 };
    const rect: asset.FontLayout.Rect = .{ .x = 0, .y = 0, .w = 8, .h = 8 };
    pub const layout: asset.FontLayout = .{
        .page = "page.png",
        .page_size = .{ .w = 32, .h = 32 },
        .bake_size = 16,
        .distance_range = 4,
        .line_height = 1.2,
        .ascent = 0.9,
        .descent = -0.3,
        .glyphs = &.{
            .{ .codepoint = ' ', .advance = 0.25 },
            .{ .codepoint = '?', .advance = 0.4, .ink = .{ .plane = ink_box, .rect = rect } },
            .{ .codepoint = 'A', .advance = 0.5, .ink = .{ .plane = ink_box, .rect = rect } },
            .{ .codepoint = 'V', .advance = 0.5, .ink = .{ .plane = ink_box, .rect = rect } },
            .{ .codepoint = 0xe9, .advance = 0.5, .ink = .{ .plane = ink_box, .rect = rect } },
        },
        .kerning = &.{.{ .left = 'A', .right = 'V', .advance = -0.1 }},
    };

    pub fn font() Font {
        return .{ .page = .next(), .layout = &layout };
    }
} else @compileError("text layout's testing font is for test builds");

test "a width is the widest line's advances and kerning, a missing codepoint its fallback's" {
    const font = testing.font();
    // "AV" is 0.5 + 0.5 less 0.1 kerned; " A" a space's 0.25 and an A's 0.5.
    try std.testing.expectApproxEqAbs(@as(f32, 0.9), try measureWidth(font, "AV"), 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.9), try measureWidth(font, " A\nAV\nA"), 1e-6);
    // An unknown codepoint is measured as the '?' drawn for it.
    try std.testing.expectApproxEqAbs(@as(f32, 0.4), try measureWidth(font, "z"), 1e-6);
    try std.testing.expectEqual(@as(f32, 0), try measureWidth(font, ""));
    try std.testing.expectError(error.InvalidUtf8, measureWidth(font, "\xff"));
}

fn expectStarts(string: []const u8, alignment: Alignment, expected: []const math.Vec2f) !void {
    var layout = try Layout.init(testing.font(), string, alignment);
    for (expected) |start| {
        const glyph = layout.next() orelse return error.TestExpectedMoreGlyphs;
        try std.testing.expectApproxEqAbs(start.x, glyph.plane.min.x, 1e-6);
        try std.testing.expectApproxEqAbs(start.y, glyph.plane.min.y, 1e-6);
    }
    try std.testing.expectEqual(@as(?Glyph, null), layout.next());
}

test "each glyph starts where the one before it advanced the pen, a space included" {
    try expectStarts("AA", .left, &.{ .{ .x = 0, .y = 0 }, .{ .x = 0.5, .y = 0 } });
    try expectStarts("A A", .left, &.{ .{ .x = 0, .y = 0 }, .{ .x = 0.75, .y = 0 } });
}

test "a kerned pair sits closer, and only in its own order" {
    try expectStarts("AV", .left, &.{ .{ .x = 0, .y = 0 }, .{ .x = 0.4, .y = 0 } });
    try expectStarts("VA", .left, &.{ .{ .x = 0, .y = 0 }, .{ .x = 0.5, .y = 0 } });
}

test "a newline starts the next line a line's height down, unkerned against the last" {
    try expectStarts("A\nV", .left, &.{ .{ .x = 0, .y = 0 }, .{ .x = 0, .y = -1.2 } });
}

test "each line is aligned on its own: centered on the origin, or ending at it" {
    // "AV" is 0.9 wide, kerning included; "A" 0.5.
    try expectStarts("AV\nA", .center, &.{ .{ .x = -0.45, .y = 0 }, .{ .x = -0.05, .y = 0 }, .{ .x = -0.25, .y = -1.2 } });
    try expectStarts("AV\nA", .right, &.{ .{ .x = -0.9, .y = 0 }, .{ .x = -0.5, .y = 0 }, .{ .x = -0.5, .y = -1.2 } });
}

test "a two-byte codepoint is one glyph" {
    try expectStarts("\u{e9}A", .left, &.{ .{ .x = 0, .y = 0 }, .{ .x = 0.5, .y = 0 } });
}

test "a codepoint the font lacks is drawn as its fallback, advances as it, and is counted" {
    var layout = try Layout.init(testing.font(), "BA", .left);
    _ = layout.next().?;
    // The fallback's advance, 0.4, not nothing.
    try std.testing.expectApproxEqAbs(@as(f32, 0.4), layout.next().?.plane.min.x, 1e-6);
    try std.testing.expectEqual(@as(usize, 1), layout.missing);
    // Measured as drawn, so a centered line with a missing codepoint is still centered.
    try expectStarts("B", .center, &.{.{ .x = -0.2, .y = 0 }});
}

test "the bounds are tight around what is drawn, and empty for nothing" {
    const bounds = try measureBounds(testing.font(), "AV", .left);
    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 0 }, bounds.min);
    try std.testing.expectApproxEqAbs(@as(f32, 0.9), bounds.max.x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.7), bounds.max.y, 1e-6);
    try std.testing.expect((try measureBounds(testing.font(), " ", .left)).isEmpty());
}

test "bytes that are not text are refused" {
    try std.testing.expectError(error.InvalidUtf8, Layout.init(testing.font(), "\xff", .left));
}
