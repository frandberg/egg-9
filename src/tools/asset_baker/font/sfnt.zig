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

/// A directory of two tables, `abcd` at 44 (4 bytes) and `wxyz` at 48 (2 bytes, but claiming 9).
fn testFont() [50]u8 {
    var font: [50]u8 = @splat(0);
    std.mem.writeInt(u16, font[4..6], 2, .big);
    @memcpy(font[12..16], "abcd");
    std.mem.writeInt(u32, font[20..24], 44, .big);
    std.mem.writeInt(u32, font[24..28], 4, .big);
    @memcpy(font[28..32], "wxyz");
    std.mem.writeInt(u32, font[36..40], 48, .big);
    std.mem.writeInt(u32, font[40..44], 9, .big);
    @memcpy(font[44..48], "DATA");
    return font;
}

test "a table is found by its tag, and one pointing outside the file is not" {
    const font = testFont();
    try std.testing.expectEqualStrings("DATA", findTable(&font, "abcd").?);
    try std.testing.expectEqual(@as(?[]const u8, null), findTable(&font, "wxyz"));
    try std.testing.expectEqual(@as(?[]const u8, null), findTable(&font, "none"));
}

test "any directory gives a table inside the font where its record says, or none" {
    // A read past the font, or a table that is not where its record puts it, fails here. The input is
    // the hand-made directory edited; the corpus's empty input is that directory unedited.
    try std.testing.fuzz({}, findInEditedFont, .{ .corpus = &.{""} });
}

fn findInEditedFont(_: void, smith: *std.testing.Smith) anyerror!void {
    var font = testFont();
    for (0..smith.valueRangeAtMost(u8, 0, 8)) |_| {
        const at = smith.index(font.len);
        const len = @min(smith.valueRangeAtMost(u8, 1, 4), font.len - at);
        smith.bytes(font[at..][0..len]);
    }
    const bytes = font[0 .. font.len - smith.valueRangeAtMost(u32, 0, font.len)];
    const tags = [_]*const [4]u8{ "abcd", "wxyz", &smith.value([4]u8) };
    const tag = tags[smith.index(tags.len)];

    const table = findTable(bytes, tag) orelse return;
    const offset = @intFromPtr(table.ptr) - @intFromPtr(bytes.ptr);
    try std.testing.expect(offset + table.len <= bytes.len);
    // Some record of the directory names this tag at this offset and length.
    for (0..std.mem.readInt(u16, bytes[4..6], .big)) |index| {
        if (12 + (index + 1) * 16 > bytes.len) break;
        const record = bytes[12 + index * 16 ..][0..16];
        if (std.mem.eql(u8, record[0..4], tag) and
            std.mem.readInt(u32, record[8..12], .big) == offset and
            std.mem.readInt(u32, record[12..16], .big) == table.len) return;
    }
    return error.TestUnexpectedResult;
}
