//! A rig's two sides, told apart by name: a bone ending `_l` is the left of the pair whose right ends
//! `_r` (`upper_arm_l`, `upper_arm_r`). While the rig document links sides, an edit to one is copied to
//! the other (`RigDocument.followEdits`).

const std = @import("std");

/// The name of `name`'s other side — `_l` for `_r` and the other way — written into `buffer`, or
/// `null` for a name of neither side, or one too long for `buffer`.
pub fn findOtherSide(buffer: []u8, name: []const u8) ?[]const u8 {
    if (name.len < 3 or name.len > buffer.len) return null;
    const stem = name[0 .. name.len - 2];
    const other: u8 = if (std.mem.endsWith(u8, name, "_l")) 'r' else if (std.mem.endsWith(u8, name, "_r")) 'l' else return null;
    @memcpy(buffer[0..stem.len], stem);
    buffer[stem.len] = '_';
    buffer[stem.len + 1] = other;
    return buffer[0..name.len];
}

test "a side's other side is found by its suffix, and a name of neither side has none" {
    var buffer: [32]u8 = undefined;
    try std.testing.expectEqualStrings("upper_arm_r", findOtherSide(&buffer, "upper_arm_l").?);
    try std.testing.expectEqualStrings("shin_l", findOtherSide(&buffer, "shin_r").?);
    try std.testing.expectEqual(@as(?[]const u8, null), findOtherSide(&buffer, "torso"));
    // A bare suffix is no side of anything, and `_left` is not `_l`.
    try std.testing.expectEqual(@as(?[]const u8, null), findOtherSide(&buffer, "_l"));
    try std.testing.expectEqual(@as(?[]const u8, null), findOtherSide(&buffer, "arm_left"));
}
