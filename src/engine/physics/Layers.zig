//! A set of collision layers, as bits: the layers a body is on (`layer`) and the layers it collides
//! with (`mask`). Two bodies collide only when each one's mask overlaps the other's layer.
//!
//! **Its own type, not a `u32`**, so a tool knows a bit set when it sees one — the inspector shows it
//! in hex, where its bits can be read off (as a decimal, a mask of everything is 4294967295) — by its
//! type, as it knows a colour by `math.Color`, never by what a field is called. It was a `u32`, which
//! left the editor drawing every layer and mask field by hand.
//!
//! **Saved as the number it holds**, so a scene file reads as it did when these were plain integers.

const std = @import("std");

const Layers = @This();

bits: u32,

pub const none: Layers = .{ .bits = 0 };
pub const all: Layers = .{ .bits = std.math.maxInt(u32) };

/// Whether the two sets share a layer.
pub fn overlaps(self: Layers, other: Layers) bool {
    return self.bits & other.bits != 0;
}

pub fn jsonStringify(self: Layers, jws: anytype) !void {
    try jws.write(self.bits);
}

/// A number, as a scene file holds it: as text where the reader keeps numbers as their source text
/// (`engine.scene`), as an integer where it does not.
pub fn jsonParseFromValue(allocator: std.mem.Allocator, source: std.json.Value, options: std.json.ParseOptions) !Layers {
    _ = allocator;
    _ = options;
    return switch (source) {
        .number_string => |text| .{ .bits = try std.fmt.parseInt(u32, text, 10) },
        .integer => |value| .{ .bits = std.math.cast(u32, value) orelse return error.Overflow },
        else => error.UnexpectedToken,
    };
}

test "a set of layers is saved and read back as the number it holds" {
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    var jws: std.json.Stringify = .{ .writer = &out.writer };
    try jws.write(struct { mask: Layers }{ .mask = .{ .bits = 6 } });
    try std.testing.expectEqualStrings("{\"mask\":6}", out.written());

    const read = try jsonParseFromValue(std.testing.allocator, .{ .number_string = "6" }, .{});
    try std.testing.expectEqual(@as(u32, 6), read.bits);
}
