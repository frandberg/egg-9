//! Kerning from an OpenType `GPOS` table: the pair adjustments of the lookups its `kern` feature
//! names.
//!
//! **The baker reads this itself because stb_truetype reads too little of it.** stb takes pair
//! adjustment lookups (type 2) as it finds them, but not one wrapped in an Extension lookup (type 9),
//! which is how large fonts reach subtables past 64 KB — Inter's letter pairs among them, so through
//! stb `AV` and `To` are unkerned with nothing to say so. This reads both, and only the lookups the
//! `kern` feature lists, as a shaper does with no other features enabled, where stb reads every pair
//! lookup whatever feature it serves. stb still reads a legacy `kern` table, for a font with no `kern`
//! feature here.
//!
//! What is read of a pair: the first glyph's X advance, which is what horizontal kerning changes.
//! Placements, Y values and device tables are other features' business.

const std = @import("std");

/// A reader over part of the table that fails rather than reads past its end: the table is the font's,
/// and a malformed one is the font's mistake, not a crash.
const Span = struct {
    bytes: []const u8,

    fn readU16(self: Span, at: usize) !u16 {
        if (at + 2 > self.bytes.len) return error.GposMalformed;
        return std.mem.readInt(u16, self.bytes[at..][0..2], .big);
    }

    fn readI16(self: Span, at: usize) !i16 {
        return @bitCast(try self.readU16(at));
    }

    fn readU32(self: Span, at: usize) !u32 {
        if (at + 4 > self.bytes.len) return error.GposMalformed;
        return std.mem.readInt(u32, self.bytes[at..][0..4], .big);
    }

    fn from(self: Span, at: usize) !Span {
        if (at > self.bytes.len) return error.GposMalformed;
        return .{ .bytes = self.bytes[at..] };
    }
};

const pair_adjustment = 2;
const extension = 9;
/// The value-record bits before X advance (X and Y placement), and X advance's own.
const placement_bits = 0x3;
const x_advance_bit = 0x4;

/// The indices of every lookup a `kern` feature lists, in lookup-list order — the order a shaper
/// applies them — each once. Empty for a font whose GPOS has no `kern` feature. In `allocator`.
pub fn findKernLookups(allocator: std.mem.Allocator, table: []const u8) (std.mem.Allocator.Error || error{GposMalformed})![]u16 {
    const gpos: Span = .{ .bytes = table };
    const features = try gpos.from(try gpos.readU16(6));
    var lookups: std.ArrayList(u16) = .empty;
    errdefer lookups.deinit(allocator);

    const feature_count = try features.readU16(0);
    for (0..feature_count) |index| {
        const record = 2 + index * 6;
        if (record + 6 > features.bytes.len) return error.GposMalformed;
        if (!std.mem.eql(u8, features.bytes[record..][0..4], "kern")) continue;
        const feature = try features.from(try features.readU16(record + 4));
        const count = try feature.readU16(2);
        for (0..count) |at| {
            const lookup = try feature.readU16(4 + at * 2);
            if (std.mem.indexOfScalar(u16, lookups.items, lookup) == null) try lookups.append(allocator, lookup);
        }
    }
    std.mem.sort(u16, lookups.items, {}, std.sort.asc(u16));
    return lookups.toOwnedSlice(allocator);
}

/// How far `right` moves after `left` beyond their advances, in font units: the sum over `lookups` of
/// the first pair adjustment in each that covers the pair, 0 where none does.
pub fn findPairAdjustment(table: []const u8, lookups: []const u16, left: u16, right: u16) error{GposMalformed}!i32 {
    const gpos: Span = .{ .bytes = table };
    const list = try gpos.from(try gpos.readU16(8));
    const lookup_count = try list.readU16(0);
    var total: i32 = 0;
    for (lookups) |index| {
        if (index >= lookup_count) return error.GposMalformed;
        const lookup = try list.from(try list.readU16(2 + @as(usize, index) * 2));
        const lookup_type = try lookup.readU16(0);
        const subtable_count = try lookup.readU16(4);
        for (0..subtable_count) |at| {
            var subtable = try lookup.from(try lookup.readU16(6 + at * 2));
            var subtable_type = lookup_type;
            if (subtable_type == extension) {
                subtable_type = try subtable.readU16(2);
                subtable = try subtable.from(try subtable.readU32(4));
            }
            if (subtable_type != pair_adjustment) continue;
            // The first subtable that covers the pair is the lookup's answer.
            if (try adjustPair(subtable, left, right)) |adjustment| {
                total += adjustment;
                break;
            }
        }
    }
    return total;
}

/// A pair adjustment subtable's X advance for the pair, or `null` when it does not cover it.
fn adjustPair(subtable: Span, left: u16, right: u16) !?i16 {
    const format = try subtable.readU16(0);
    const covered = try findCoverageIndex(try subtable.from(try subtable.readU16(2)), left) orelse return null;
    const first_format = try subtable.readU16(4);
    const second_format = try subtable.readU16(6);
    const record_size = valueRecordSize(first_format) + valueRecordSize(second_format);
    switch (format) {
        // Pairs listed per first glyph.
        1 => {
            if (covered >= try subtable.readU16(8)) return error.GposMalformed;
            const set = try subtable.from(try subtable.readU16(10 + @as(usize, covered) * 2));
            const count = try set.readU16(0);
            const stride = 2 + record_size;
            for (0..count) |at| {
                const record = 2 + at * stride;
                if (try set.readU16(record) == right) return try readXAdvance(set, record + 2, first_format);
            }
            return null;
        },
        // Pairs by class: every covered first glyph's class against every second glyph's.
        2 => {
            const first_class = try findClass(try subtable.from(try subtable.readU16(8)), left);
            const second_class = try findClass(try subtable.from(try subtable.readU16(10)), right);
            const first_count = try subtable.readU16(12);
            const second_count = try subtable.readU16(14);
            if (first_class >= first_count or second_class >= second_count) return error.GposMalformed;
            const record = 16 + (@as(usize, first_class) * second_count + second_class) * record_size;
            return try readXAdvance(subtable, record, first_format);
        },
        else => return null,
    }
}

fn valueRecordSize(format: u16) usize {
    return @as(usize, @popCount(format)) * 2;
}

/// The X advance in the value record at `at`, or 0 when its format leaves it out.
fn readXAdvance(span: Span, at: usize, format: u16) !i16 {
    if (format & x_advance_bit == 0) return 0;
    return span.readI16(at + valueRecordSize(format & placement_bits));
}

/// `glyph`'s index in a coverage table, or `null` when it is not covered.
fn findCoverageIndex(coverage: Span, glyph: u16) !?u16 {
    switch (try coverage.readU16(0)) {
        1 => {
            const count = try coverage.readU16(2);
            for (0..count) |at| {
                if (try coverage.readU16(4 + at * 2) == glyph) return @intCast(at);
            }
            return null;
        },
        2 => {
            const count = try coverage.readU16(2);
            for (0..count) |at| {
                const range = 4 + at * 6;
                const start = try coverage.readU16(range);
                const end = try coverage.readU16(range + 2);
                if (glyph >= start and glyph <= end) {
                    // A range's first index plus the glyph's place in it, which a malformed table can
                    // carry past the largest index a coverage table has.
                    const index = @as(u32, try coverage.readU16(range + 4)) + (glyph - start);
                    return std.math.cast(u16, index) orelse error.GposMalformed;
                }
            }
            return null;
        },
        else => return error.GposMalformed,
    }
}

/// `glyph`'s class in a class definition table; 0 for a glyph it does not list.
fn findClass(definition: Span, glyph: u16) !u16 {
    switch (try definition.readU16(0)) {
        1 => {
            const start = try definition.readU16(2);
            const count = try definition.readU16(4);
            if (glyph < start or glyph - start >= count) return 0;
            return definition.readU16(6 + @as(usize, glyph - start) * 2);
        },
        2 => {
            const count = try definition.readU16(2);
            for (0..count) |at| {
                const range = 4 + at * 6;
                if (glyph >= try definition.readU16(range) and glyph <= try definition.readU16(range + 2)) return definition.readU16(range + 4);
            }
            return 0;
        },
        else => return error.GposMalformed,
    }
}

/// Builds a GPOS table by hand for the tests: big-endian words at chosen offsets.
const TestTable = struct {
    bytes: [512]u8 = @splat(0),

    fn put(self: *TestTable, at: usize, words: []const u16) void {
        for (words, 0..) |word, index| std.mem.writeInt(u16, self.bytes[at + index * 2 ..][0..2], word, .big);
    }

    fn putTag(self: *TestTable, at: usize, tag: *const [4]u8) void {
        @memcpy(self.bytes[at..][0..4], tag);
    }
};

/// Three lookups: 0, pairs listed per glyph (glyph 10 then 20: −50; 10 then 21: −30), under `kern`;
/// 1, the same kind of pair (10 then 20: −999) under another feature, `cpsp`; and 2, an Extension
/// lookup wrapping pairs by class (class 1 = glyphs 30–31, class 1 = glyph 40: −70), under `kern`.
fn testTable() TestTable {
    var table: TestTable = .{};
    // Header: version 1.0, script list (unused), feature list at 20, lookup list at 60.
    table.put(0, &.{ 1, 0, 0, 20, 60 });
    // Feature list: two features — `kern` (lookups 0 and 2) at 20 + 14, `cpsp` (lookup 1) at 20 + 22.
    table.put(20, &.{2});
    table.putTag(22, "kern");
    table.put(26, &.{14});
    table.putTag(28, "cpsp");
    table.put(32, &.{22});
    table.put(34, &.{ 0, 2, 2, 0 });
    table.put(42, &.{ 0, 1, 1 });
    // Lookup list: three lookups, at 60 + 8, 60 + 60 and 60 + 100.
    table.put(60, &.{ 3, 8, 60, 100 });
    // Lookup 0: pair adjustment, one subtable at +8 (absolute 76).
    table.put(68, &.{ pair_adjustment, 0, 1, 8 });
    // Format 1: coverage at +30, X advance for the first glyph only, one pair set at +16.
    table.put(76, &.{ 1, 30, x_advance_bit, 0, 1, 16 });
    // The set: two pairs, (20, −50) and (21, −30).
    table.put(92, &.{ 2, 20, @bitCast(@as(i16, -50)), 21, @bitCast(@as(i16, -30)) });
    // Coverage format 1: glyph 10.
    table.put(106, &.{ 1, 1, 10 });
    // Lookup 1 (absolute 120): the same subtable shape, for `cpsp`.
    table.put(120, &.{ pair_adjustment, 0, 1, 8 });
    table.put(128, &.{ 1, 20, x_advance_bit, 0, 1, 12 });
    table.put(140, &.{ 1, 20, @bitCast(@as(i16, -999)) });
    table.put(148, &.{ 1, 1, 10 });
    // Lookup 2 (absolute 160): an Extension lookup, one subtable at +8 (absolute 168).
    table.put(160, &.{ extension, 0, 1, 8 });
    // The extension: format 1, wrapping a pair adjustment, 32 bytes on (absolute 200).
    table.put(168, &.{ 1, pair_adjustment, 0, 32 });
    // Format 2 at 200: coverage at +40, X placement and X advance for the first glyph, class
    // definitions at +50 and +60, two classes by two.
    table.put(200, &.{ 2, 40, 0x1 | x_advance_bit, 0, 50, 60, 2, 2 });
    // Records [class1][class2] of (placement, advance): only (1, 1) moves.
    table.put(216, &.{ 0, 0, 0, 0, 0, 0, 5, @bitCast(@as(i16, -70)) });
    // Coverage format 2: glyphs 30–31, from index 0.
    table.put(240, &.{ 2, 1, 30, 31, 0 });
    // First class definition, format 2: glyphs 30–31 are class 1.
    table.put(250, &.{ 2, 1, 30, 31, 1 });
    // Second class definition, format 1: glyph 40 is class 1.
    table.put(260, &.{ 1, 40, 1, 1 });
    return table;
}

test "only the lookups the kern feature lists are read, in lookup order" {
    const table = testTable();
    const lookups = try findKernLookups(std.testing.allocator, &table.bytes);
    defer std.testing.allocator.free(lookups);
    try std.testing.expectEqualSlices(u16, &.{ 0, 2 }, lookups);
}

test "a pair listed per glyph is kerned, and another feature's pairs are not" {
    const table = testTable();
    const kern: []const u16 = &.{ 0, 2 };
    try std.testing.expectEqual(@as(i32, -50), try findPairAdjustment(&table.bytes, kern, 10, 20));
    try std.testing.expectEqual(@as(i32, -30), try findPairAdjustment(&table.bytes, kern, 10, 21));
    try std.testing.expectEqual(@as(i32, 0), try findPairAdjustment(&table.bytes, kern, 20, 10));
    try std.testing.expectEqual(@as(i32, 0), try findPairAdjustment(&table.bytes, kern, 10, 22));
}

test "a pair by class inside an Extension lookup is kerned, its placement skipped" {
    const table = testTable();
    const kern: []const u16 = &.{ 0, 2 };
    try std.testing.expectEqual(@as(i32, -70), try findPairAdjustment(&table.bytes, kern, 31, 40));
    try std.testing.expectEqual(@as(i32, 0), try findPairAdjustment(&table.bytes, kern, 31, 41));
    try std.testing.expectEqual(@as(i32, 0), try findPairAdjustment(&table.bytes, kern, 32, 40));
}

test "a table pointing past its end is refused, not read" {
    var table = testTable();
    // Lookup 0's coverage moved to 276, past a table cut off at 120.
    table.put(76, &.{ 1, 200 });
    try std.testing.expectError(error.GposMalformed, findPairAdjustment(table.bytes[0..120], &.{0}, 10, 20));
}

test "a coverage range whose index passes 65535 is refused, not wrapped" {
    var table = testTable();
    // The Extension lookup's coverage range, glyphs 30–31, now starting at index 65535: glyph 31's
    // index is 65536, which no coverage table has.
    table.put(248, &.{0xffff});
    try std.testing.expectError(error.GposMalformed, findPairAdjustment(&table.bytes, &.{2}, 31, 40));
}

test "any GPOS table gives kerning or GposMalformed, never a crash" {
    // A read past the table, an overflow or a leak on a malformed table fails here: the font is the
    // user's. The input is the hand-built table edited, so the search starts from one that kerns, and
    // the corpus's empty input is that table unedited.
    try std.testing.fuzz({}, readEditedTable, .{ .corpus = &.{""} });
}

fn readEditedTable(_: void, smith: *std.testing.Smith) anyerror!void {
    var table = testTable();
    for (0..smith.valueRangeAtMost(u8, 0, 8)) |_| {
        const at = smith.index(table.bytes.len);
        const len = @min(smith.valueRangeAtMost(u8, 1, 4), table.bytes.len - at);
        smith.bytes(table.bytes[at..][0..len]);
    }
    const bytes = table.bytes[0 .. table.bytes.len - smith.valueRangeAtMost(u32, 0, table.bytes.len)];

    const lookups = findKernLookups(std.testing.allocator, bytes) catch |err| switch (err) {
        error.GposMalformed => return,
        else => return err,
    };
    defer std.testing.allocator.free(lookups);
    // In lookup-list order, each once.
    if (lookups.len > 1) for (lookups[0 .. lookups.len - 1], lookups[1..]) |earlier, later| {
        try std.testing.expect(earlier < later);
    };
    const pairs = [_][2]u16{ .{ 10, 20 }, .{ 10, 21 }, .{ 31, 40 }, .{ smith.value(u16), smith.value(u16) } };
    for (pairs) |pair| {
        _ = findPairAdjustment(bytes, lookups, pair[0], pair[1]) catch |err| switch (err) {
            error.GposMalformed => {},
        };
    }
}
