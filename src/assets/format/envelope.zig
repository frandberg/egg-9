//! The envelope each of egg-9's own JSON formats opens with — `"format"` naming the format and
//! `"version"` its version — checked by one function for all of them: a scene, a tilemap, a baked
//! font. Each format names the failures its own way (`error.TilemapFileUnrecognized`, …).

const std = @import("std");

pub const Error = error{
    /// Not an object, or its `"format"` is missing or names another format.
    OtherFormat,
    /// The format's, at a version that is not the one given.
    VersionUnsupported,
};

/// `root`'s object, once it names the format `name` at `version`.
///
/// A version is read whether the JSON was parsed with numbers or with numbers as strings. Missing, or
/// not an integer, it is not this format's envelope (`error.OtherFormat`); an integer that is not
/// `version` is `error.VersionUnsupported`.
pub fn checkEnvelope(root: std.json.Value, name: []const u8, version: i64) Error!std.json.ObjectMap {
    if (root != .object) return error.OtherFormat;
    const format = root.object.get("format") orelse return error.OtherFormat;
    if (format != .string or !std.mem.eql(u8, format.string, name)) return error.OtherFormat;
    const found: i64 = switch (root.object.get("version") orelse return error.OtherFormat) {
        .integer => |integer| integer,
        .number_string => |text| std.fmt.parseInt(i64, text, 10) catch return error.OtherFormat,
        else => return error.OtherFormat,
    };
    if (found != version) return error.VersionUnsupported;
    return root.object;
}

test "an envelope names its format and version, read with numbers either way" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const parse = struct {
        fn parse(a: std.mem.Allocator, bytes: []const u8, as_strings: bool) !std.json.Value {
            return std.json.parseFromSliceLeaky(std.json.Value, a, bytes, .{ .parse_numbers = !as_strings });
        }
    }.parse;

    for ([_]bool{ false, true }) |as_strings| {
        const ours = try parse(allocator, "{\"format\":\"egg9.thing\",\"version\":3,\"x\":1}", as_strings);
        try std.testing.expect((try checkEnvelope(ours, "egg9.thing", 3)).get("x") != null);
        try std.testing.expectError(error.VersionUnsupported, checkEnvelope(ours, "egg9.thing", 2));
        try std.testing.expectError(error.OtherFormat, checkEnvelope(ours, "egg9.other", 3));
    }
    try std.testing.expectError(error.OtherFormat, checkEnvelope(try parse(allocator, "[]", false), "egg9.thing", 3));
    try std.testing.expectError(error.OtherFormat, checkEnvelope(try parse(allocator, "{\"format\":\"egg9.thing\"}", false), "egg9.thing", 3));
    try std.testing.expectError(error.OtherFormat, checkEnvelope(try parse(allocator, "{\"format\":\"egg9.thing\",\"version\":\"3\"}", false), "egg9.thing", 3));
}
