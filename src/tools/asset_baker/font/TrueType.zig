//! A TrueType face, through `truetype_shim.c` — stb_truetype behind a narrow C interface, its
//! functions declared here by hand.

const std = @import("std");

const TrueType = @This();

handle: *Font,

const Font = opaque {};

extern fn egg9_font_open(data: [*]const u8, size: c_int, out: **Font) c_int;
extern fn egg9_font_close(font: *Font) void;
extern fn egg9_font_scale_for_em(font: *const Font, pixels: f32) f32;
extern fn egg9_font_vertical_metrics(font: *const Font, ascent: *c_int, descent: *c_int, line_gap: *c_int) void;
extern fn egg9_font_glyph_index(font: *const Font, codepoint: c_int) c_int;
extern fn egg9_font_advance(font: *const Font, glyph: c_int) c_int;
extern fn egg9_font_kerning(font: *const Font, left: c_int, right: c_int) c_int;
extern fn egg9_font_distance_field(
    font: *const Font,
    scale: f32,
    glyph: c_int,
    padding: c_int,
    onedge: u8,
    pixel_distance_scale: f32,
    width: *c_int,
    height: *c_int,
    x_offset: *c_int,
    y_offset: *c_int,
) ?[*]u8;
extern fn egg9_font_free_field(field: [*]u8) void;

/// What `open` fails with: bytes that are no TrueType font, a file larger than stb_truetype can
/// address, and out of memory.
pub const OpenError = std.mem.Allocator.Error || error{ FontFileTooLarge, TrueTypeFontUnrecognized };

/// `bytes` must outlive the face: its tables are read in place.
pub fn open(bytes: []const u8) OpenError!TrueType {
    const size = std.math.cast(c_int, bytes.len) orelse return error.FontFileTooLarge;
    var handle: *Font = undefined;
    return switch (egg9_font_open(bytes.ptr, size, &handle)) {
        0 => .{ .handle = handle },
        1 => error.TrueTypeFontUnrecognized,
        2 => error.OutOfMemory,
        else => unreachable,
    };
}

pub fn close(self: TrueType) void {
    egg9_font_close(self.handle);
}

/// The factor from font units to `pixels` per em.
pub fn computeEmScale(self: TrueType, pixels: f32) f32 {
    return egg9_font_scale_for_em(self.handle, pixels);
}

pub const VerticalMetrics = struct { ascent: i32, descent: i32, line_gap: i32 };

/// In font units.
pub fn readVerticalMetrics(self: TrueType) VerticalMetrics {
    var ascent: c_int = 0;
    var descent: c_int = 0;
    var line_gap: c_int = 0;
    egg9_font_vertical_metrics(self.handle, &ascent, &descent, &line_gap);
    return .{ .ascent = ascent, .descent = descent, .line_gap = line_gap };
}

/// The face's glyph for `codepoint`, or `null` when it has none.
pub fn findGlyph(self: TrueType, codepoint: u21) ?Glyph {
    const index = egg9_font_glyph_index(self.handle, codepoint);
    return if (index == 0) null else .{ .index = index };
}

pub const Glyph = struct { index: c_int };

/// In font units.
pub fn measureAdvance(self: TrueType, glyph: Glyph) i32 {
    return egg9_font_advance(self.handle, glyph.index);
}

/// In font units; 0 for a pair the face does not adjust.
pub fn findKerning(self: TrueType, left: Glyph, right: Glyph) i32 {
    return egg9_font_kerning(self.handle, left.index, right.index);
}

/// A glyph's distance field: `width × height` bytes, top row first, placed at `x_offset`, `y_offset`
/// pixels from the pen, y down. Free with `deinit`.
pub const Field = struct {
    texels: []u8,
    width: u32,
    height: u32,
    x_offset: i32,
    y_offset: i32,

    pub fn deinit(self: Field) void {
        egg9_font_free_field(self.texels.ptr);
    }
};

/// `glyph`'s field at `scale`, `padding` pixels past its outline each side, `onedge` on the outline and
/// rising by `onedge / padding` per pixel inward — so the field spans ±`padding` around the edge.
/// `null` for a glyph with no outline (a space).
pub fn renderField(self: TrueType, glyph: Glyph, scale: f32, padding: u32, onedge: u8) ?Field {
    var width: c_int = 0;
    var height: c_int = 0;
    var x_offset: c_int = 0;
    var y_offset: c_int = 0;
    const pixel_distance_scale = @as(f32, @floatFromInt(onedge)) / @as(f32, @floatFromInt(padding));
    const texels = egg9_font_distance_field(self.handle, scale, glyph.index, @intCast(padding), onedge, pixel_distance_scale, &width, &height, &x_offset, &y_offset) orelse return null;
    if (width <= 0 or height <= 0) {
        egg9_font_free_field(texels);
        return null;
    }
    const w: u32 = @intCast(width);
    const h: u32 = @intCast(height);
    return .{
        .texels = texels[0 .. @as(usize, w) * h],
        .width = w,
        .height = h,
        .x_offset = x_offset,
        .y_offset = y_offset,
    };
}

test "bytes that are no TrueType font, or more than stb_truetype addresses, are refused by name" {
    try std.testing.expectError(error.TrueTypeFontUnrecognized, open("not a font file"));
    // Refused on its length alone, before a byte is read: no file that large is made for the test.
    const four: [4]u8 = .{ 0, 1, 0, 0 };
    const huge = @as([*]const u8, &four)[0 .. @as(usize, std.math.maxInt(c_int)) + 1];
    try std.testing.expectError(error.FontFileTooLarge, open(huge));
}
