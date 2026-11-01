//! Baking a TrueType face into a distance-field page and its `asset.FontLayout`.
//!
//! Each glyph's field is stb_truetype's, computed analytically from the outline at `bake_size` pixels
//! per em, `distance_range / 2` pixels each side of the edge: 128 on the outline, 0 that far outside,
//! near 255 that far inside. The page is that byte per texel, so a sampler reading it as `r8_unorm`
//! finds the edge at 0.5 whatever the size it is drawn at.

const std = @import("std");
const asset = @import("asset");

const TrueType = @import("TrueType.zig");
const pack = @import("pack.zig");
const sfnt = @import("sfnt.zig");
const gpos = @import("gpos.zig");

const FontLayout = asset.FontLayout;

/// The field's value on a glyph's outline: half of a byte's range, so the edge reads as 0.5.
const onedge: u8 = 128;
/// How far apart glyphs' edges sit on the page, their padding included: what lets the page be mipped
/// five levels deep (`FontLayout.countMipLevels`), so text drawn a sixteenth of its bake size still
/// samples a level made for that size rather than skipping strokes. The cost is page space
/// (`CLAUDE.md` beside the baker).
const mip_gap = 32;

/// Pixels left between glyphs on the page beyond each glyph's own padding: enough to reach `mip_gap`,
/// and never less than one, which keeps one glyph's field out of its neighbour's under linear filtering
/// at level 0.
fn measureSpacing(distance_range: u32) u32 {
    return if (distance_range + 1 >= mip_gap) 1 else mip_gap - distance_range;
}

/// What `bake` fails with: metadata it cannot bake, a face it cannot open, glyphs no page holds, a GPOS
/// table it cannot read, a layout that fails its own checks, and out of memory.
pub const BakeError = asset.font.MetaData.ValidateError || TrueType.OpenError || error{ PageTooSmall, MalformedGpos } || FontLayout.ValidateError;

pub const Baked = struct {
    layout: FontLayout,
    /// One byte per texel, top row first, `layout.page_size` in size.
    page: []u8,
};

/// Bakes `ttf` as `metadata` says, naming the page `page_name` in the layout. Everything returned is in
/// `allocator` — pass an arena. A codepoint of the charset the face has no glyph for is left out, and
/// whoever lays out text finds it missing.
pub fn bake(allocator: std.mem.Allocator, ttf: []const u8, metadata: asset.font.MetaData, page_name: []const u8) BakeError!Baked {
    try metadata.validate();
    const face = try TrueType.open(ttf);
    defer face.close();

    const em = face.computeEmScale(1);
    const bake_scale = face.computeEmScale(@floatFromInt(metadata.bake_size));
    const padding = metadata.distance_range / 2;
    const bake_size: f32 = @floatFromInt(metadata.bake_size);

    const Entry = struct { codepoint: u21, glyph: TrueType.Glyph, advance: f32, field: ?TrueType.Field };
    var entries: std.ArrayList(Entry) = .empty;
    defer for (entries.items) |entry| if (entry.field) |field| field.deinit();
    for (metadata.charset.ranges()) |range| {
        var codepoint = range.first;
        while (codepoint <= range.last) : (codepoint += 1) {
            const glyph = face.findGlyph(codepoint) orelse continue;
            try entries.append(allocator, .{
                .codepoint = codepoint,
                .glyph = glyph,
                .advance = @as(f32, @floatFromInt(face.measureAdvance(glyph))) * em,
                .field = face.renderField(glyph, bake_scale, padding, onedge),
            });
        }
    }

    // Only glyphs with a field take page space.
    var sizes: std.ArrayList(asset.FontLayout.Size) = .empty;
    for (entries.items) |entry| {
        if (entry.field) |field| try sizes.append(allocator, .{ .w = field.width, .h = field.height });
    }
    const packing = try pack.packShelves(allocator, sizes.items, measureSpacing(metadata.distance_range));

    // 0 is "far outside", which is what the page between glyphs is.
    const page = try allocator.alloc(u8, @as(usize, packing.page.w) * packing.page.h);
    @memset(page, 0);

    const glyphs = try allocator.alloc(FontLayout.Glyph, entries.items.len);
    var packed_index: usize = 0;
    for (entries.items, glyphs) |entry, *glyph| {
        glyph.* = .{ .codepoint = entry.codepoint, .advance = entry.advance };
        const field = entry.field orelse continue;
        const rect = packing.rects[packed_index];
        packed_index += 1;
        for (0..field.height) |row| {
            const from = field.texels[row * field.width ..][0..field.width];
            const to = page[(rect.y + row) * packing.page.w + rect.x ..][0..field.width];
            @memcpy(to, from);
        }
        // The field's box, from the pen, in em and y up: its offsets are pixels, y down.
        const left: f32 = @floatFromInt(field.x_offset);
        const top: f32 = @floatFromInt(-field.y_offset);
        glyph.ink = .{
            .plane = .{
                .left = left / bake_size,
                .top = top / bake_size,
                .right = (left + @as(f32, @floatFromInt(field.width))) / bake_size,
                .bottom = (top - @as(f32, @floatFromInt(field.height))) / bake_size,
            },
            .rect = rect,
        };
    }

    // Every ordered pair the face adjusts, left then right in codepoint order: already sorted. From the
    // `kern` feature's pair lookups where the face has one (`gpos.zig`, which stb reads too little of),
    // else from its legacy `kern` table through stb.
    const gpos_table = sfnt.findTable(ttf, "GPOS");
    const kern_lookups = if (gpos_table) |table| try gpos.findKernLookups(allocator, table) else &.{};
    var kerning: std.ArrayList(FontLayout.Pair) = .empty;
    for (entries.items) |left| for (entries.items) |right| {
        const adjust = if (kern_lookups.len > 0)
            try gpos.findPairAdjustment(gpos_table.?, kern_lookups, glyphId(left.glyph), glyphId(right.glyph))
        else
            face.findKerning(left.glyph, right.glyph);
        if (adjust == 0) continue;
        try kerning.append(allocator, .{ .left = left.codepoint, .right = right.codepoint, .advance = @as(f32, @floatFromInt(adjust)) * em });
    };

    const vertical = face.readVerticalMetrics();
    const ascent = @as(f32, @floatFromInt(vertical.ascent)) * em;
    const descent = @as(f32, @floatFromInt(vertical.descent)) * em;
    const layout: FontLayout = .{
        .page = page_name,
        .page_size = packing.page,
        .bake_size = metadata.bake_size,
        .distance_range = metadata.distance_range,
        .line_height = ascent - descent + @as(f32, @floatFromInt(vertical.line_gap)) * em,
        .ascent = ascent,
        .descent = descent,
        .glyphs = glyphs,
        .kerning = kerning.items,
    };
    try layout.validate();
    return .{ .layout = layout, .page = page };
}

fn glyphId(glyph: TrueType.Glyph) u16 {
    return @intCast(glyph.index);
}

test {
    _ = @import("pack.zig");
    _ = @import("TrueType.zig");
    _ = @import("gpos.zig");
    _ = @import("sfnt.zig");
}
