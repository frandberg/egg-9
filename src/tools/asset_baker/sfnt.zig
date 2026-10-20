//! The table directory of a TrueType/OpenType file: which tables it holds and where. Read here for the
//! tables the baker reads itself (`gpos.zig`); stb_truetype reads the rest.

const std = @import("std");

/// The bytes of the table tagged `tag`, or `null` when the font has none or its directory points
/// outside the file. Only a single font, not a collection.
pub fn findTable(font: []const u8, tag: *const [4]u8) ?[]const u8 {
    if (font.len < 12) return null;
    const count = std.mem.readInt(u16, font[4..6], .big);
    for (0..count) |index| {
        const start = 12 + index * 16;
        if (start + 16 > font.len) return null;
        const record = font[start..][0..16];
        if (!std.mem.eql(u8, record[0..4], tag)) continue;
        const offset = std.mem.readInt(u32, record[8..12], .big);
        const length = std.mem.readInt(u32, record[12..16], .big);
        if (@as(u64, offset) + length > font.len) return null;
        return font[offset..][0..length];
    }
    return null;
}

test "a table is found by its tag, and one pointing outside the file is not" {
    // A directory of two tables, `abcd` at 44 (4 bytes) and `wxyz` at 48 (2 bytes, but claiming 9).
    var font: [50]u8 = @splat(0);
    std.mem.writeInt(u16, font[4..6], 2, .big);
    @memcpy(font[12..16], "abcd");
    std.mem.writeInt(u32, font[20..24], 44, .big);
    std.mem.writeInt(u32, font[24..28], 4, .big);
    @memcpy(font[28..32], "wxyz");
    std.mem.writeInt(u32, font[36..40], 48, .big);
    std.mem.writeInt(u32, font[40..44], 9, .big);
    @memcpy(font[44..48], "DATA");

    try std.testing.expectEqualStrings("DATA", findTable(&font, "abcd").?);
    try std.testing.expectEqual(@as(?[]const u8, null), findTable(&font, "wxyz"));
    try std.testing.expectEqual(@as(?[]const u8, null), findTable(&font, "none"));
}
