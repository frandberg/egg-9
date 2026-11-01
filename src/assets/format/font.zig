//! What `registry.json` stores for a font: how the build bakes its TrueType source into a distance
//! field. The baked glyphs and metrics are `FontLayout.zig`'s.

const std = @import("std");

/// Which codepoints are baked. A named set rather than a list of ranges, so the registry's flags stay
/// generated from these fields (`--charset=latin1`) and a typo is refused by name.
pub const Charset = enum {
    /// Printable ASCII, space to tilde: 95 codepoints.
    ascii,
    /// ASCII and Latin-1's printable half, no-break space to ÿ: 191 codepoints.
    latin1,

    pub const Range = struct { first: u21, last: u21 };

    /// The codepoints, as inclusive ranges in ascending order.
    pub fn ranges(self: Charset) []const Range {
        return switch (self) {
            .ascii => &.{.{ .first = 0x20, .last = 0x7e }},
            .latin1 => &.{ .{ .first = 0x20, .last = 0x7e }, .{ .first = 0xa0, .last = 0xff } },
        };
    }

    pub fn count(self: Charset) usize {
        var total: usize = 0;
        for (self.ranges()) |range| total += range.last - range.first + 1;
        return total;
    }
};

/// Plain data, as every kind's metadata is: the field names are the JSON keys.
pub const MetaData = struct {
    /// Pixels per em the field is baked at — its resolution, not the size text is drawn at, which a
    /// distance field scales freely. 48 keeps a stroke's edge well resolved for most faces.
    bake_size: u32 = 48,
    /// The field's span in page pixels, outside to inside: an edge is resolved this far either side of
    /// half of it. Wider costs page space and gives room for outlines and glow; it must be even, half
    /// on each side of the edge.
    distance_range: u32 = 8,
    charset: Charset = .ascii,

    pub const ValidateError = error{ FontBakeSizeInvalid, FontDistanceRangeInvalid };

    pub fn validate(self: MetaData) ValidateError!void {
        if (self.bake_size < 8 or self.bake_size > 256) return error.FontBakeSizeInvalid;
        if (self.distance_range < 2 or self.distance_range > 64 or self.distance_range % 2 != 0) return error.FontDistanceRangeInvalid;
    }
};

test "a charset counts its codepoints" {
    try std.testing.expectEqual(@as(usize, 95), Charset.ascii.count());
    try std.testing.expectEqual(@as(usize, 191), Charset.latin1.count());
}

test "a font's bake size and distance range are bounded, and the range is even" {
    try (MetaData{}).validate();
    try std.testing.expectError(error.FontBakeSizeInvalid, (MetaData{ .bake_size = 4 }).validate());
    try std.testing.expectError(error.FontBakeSizeInvalid, (MetaData{ .bake_size = 512 }).validate());
    try std.testing.expectError(error.FontDistanceRangeInvalid, (MetaData{ .distance_range = 7 }).validate());
    try std.testing.expectError(error.FontDistanceRangeInvalid, (MetaData{ .distance_range = 0 }).validate());
}
