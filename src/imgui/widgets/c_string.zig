//! Zig text as the C strings ImGui takes: a label, a tooltip, the text an input field starts with.

const std = @import("std");

/// `text` copied into `buffer` and terminated, for ImGui: what fits, cut at the last whole UTF-8
/// character, so a long name is shortened rather than refused and never split mid-character.
/// Borrowed from `buffer`.
pub fn terminate(buffer: [:0]u8, text: []const u8) [:0]const u8 {
    var len = @min(text.len, buffer.len);
    // Back over the continuation bytes of a character the cut would split.
    if (len < text.len) while (len > 0 and text[len] & 0xc0 == 0x80) {
        len -= 1;
    };
    @memcpy(buffer[0..len], text[0..len]);
    // Through the pointer: at `buffer.len` this is the sentinel's place, which `undefined` leaves unset.
    buffer.ptr[len] = 0;
    return buffer[0..len :0];
}

test "text that fits is copied whole, and terminated" {
    var buffer: [8:0]u8 = @splat('x');
    const copied = terminate(&buffer, "crate");
    try std.testing.expectEqualStrings("crate", copied);
    try std.testing.expectEqual(@as(u8, 0), copied.ptr[copied.len]);
    // Exactly the buffer's length uses its sentinel.
    try std.testing.expectEqualStrings("crate_10", terminate(&buffer, "crate_10"));
}

test "text too long is cut at a whole character" {
    var buffer: [4:0]u8 = undefined;
    try std.testing.expectEqualStrings("tree", terminate(&buffer, "trees"));
    // "aé…": `é` is two bytes, so four bytes would split the `…` after it; three keep `é` whole.
    try std.testing.expectEqualStrings("aé", terminate(&buffer, "aé…"));
    // A character wider than the buffer leaves nothing.
    var narrow: [1:0]u8 = undefined;
    try std.testing.expectEqualStrings("", terminate(&narrow, "é"));
}
