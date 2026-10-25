//! Whether text is a version-4 uuid — everything `utils.Uuid.parse` checks, restated because
//! `format/` is pure `std`: what a format naming an asset or an entity by uuid checks of it.

const std = @import("std");

/// `text` is a version-4 uuid, in its 36-character form, either case.
pub fn isUuidText(text: []const u8) bool {
    if (text.len != 36) return false;
    for (text, 0..) |char, index| {
        const dash = index == 8 or index == 13 or index == 18 or index == 23;
        if (dash != (char == '-')) return false;
        if (!dash and !std.ascii.isHex(char)) return false;
    }
    // The version is the third group's first digit; the variant, the top two bits of the fourth's.
    if (text[14] != '4') return false;
    return switch (text[19]) {
        '8', '9', 'a', 'b', 'A', 'B' => true,
        else => false,
    };
}

test "a version-4 uuid is uuid text, and a wrong length, version or variant is not" {
    try std.testing.expect(isUuidText("8e77f352-1c4e-4d0a-9b1e-0123456789ab"));
    try std.testing.expect(!isUuidText("8e77f352-1c4e-4d0a-9b1e-0123456789a"));
    try std.testing.expect(!isUuidText("8e77f352-1c4e-3d0a-9b1e-0123456789ab"));
    try std.testing.expect(!isUuidText("8e77f352-1c4e-4d0a-7b1e-0123456789ab"));
}
