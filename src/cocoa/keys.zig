//! What a Cocoa key event means in the engine's vocabulary: the key by its position (a virtual key
//! code, as `kVK_*` names them), the modifiers held, and which characters are text.

const std = @import("std");
const core = @import("core");
const darwin = @import("darwin");

const Key = core.Input.Key;
const Modifiers = core.Input.Modifiers;

/// The key at a virtual key code's position, `.unknown` for a code with none.
pub fn keyFromCode(code: u16) Key {
    return if (code < codes.len) codes[code] else .unknown;
}

/// Every virtual key code below 0x80 and the key at its position; the rest are `.unknown`.
const codes: [0x80]Key = codes: {
    var table: [0x80]Key = @splat(.unknown);
    for ([_]struct { u16, Key }{
        .{ 0x00, .a },           .{ 0x01, .s },             .{ 0x02, .d },             .{ 0x03, .f },
        .{ 0x04, .h },           .{ 0x05, .g },             .{ 0x06, .z },             .{ 0x07, .x },
        .{ 0x08, .c },           .{ 0x09, .v },             .{ 0x0A, .world_1 },       .{ 0x0B, .b },
        .{ 0x0C, .q },           .{ 0x0D, .w },             .{ 0x0E, .e },             .{ 0x0F, .r },
        .{ 0x10, .y },           .{ 0x11, .t },             .{ 0x12, .one },           .{ 0x13, .two },
        .{ 0x14, .three },       .{ 0x15, .four },          .{ 0x16, .six },           .{ 0x17, .five },
        .{ 0x18, .equal },       .{ 0x19, .nine },          .{ 0x1A, .seven },         .{ 0x1B, .minus },
        .{ 0x1C, .eight },       .{ 0x1D, .zero },          .{ 0x1E, .right_bracket }, .{ 0x1F, .o },
        .{ 0x20, .u },           .{ 0x21, .left_bracket },  .{ 0x22, .i },             .{ 0x23, .p },
        .{ 0x24, .enter },       .{ 0x25, .l },             .{ 0x26, .j },             .{ 0x27, .apostrophe },
        .{ 0x28, .k },           .{ 0x29, .semicolon },     .{ 0x2A, .backslash },     .{ 0x2B, .comma },
        .{ 0x2C, .slash },       .{ 0x2D, .n },             .{ 0x2E, .m },             .{ 0x2F, .period },
        .{ 0x30, .tab },         .{ 0x31, .space },         .{ 0x32, .grave_accent },  .{ 0x33, .backspace },
        .{ 0x35, .escape },      .{ 0x36, .right_super },   .{ 0x37, .left_super },    .{ 0x38, .left_shift },
        .{ 0x39, .caps_lock },   .{ 0x3A, .left_alt },      .{ 0x3B, .left_control },  .{ 0x3C, .right_shift },
        .{ 0x3D, .right_alt },   .{ 0x3E, .right_control }, .{ 0x40, .f17 },           .{ 0x41, .kp_decimal },
        .{ 0x43, .kp_multiply }, .{ 0x45, .kp_add },        .{ 0x47, .num_lock },      .{ 0x4B, .kp_divide },
        .{ 0x4C, .kp_enter },    .{ 0x4E, .kp_subtract },   .{ 0x4F, .f18 },           .{ 0x50, .f19 },
        .{ 0x51, .kp_equal },    .{ 0x52, .kp_0 },          .{ 0x53, .kp_1 },          .{ 0x54, .kp_2 },
        .{ 0x55, .kp_3 },        .{ 0x56, .kp_4 },          .{ 0x57, .kp_5 },          .{ 0x58, .kp_6 },
        .{ 0x59, .kp_7 },        .{ 0x5A, .f20 },           .{ 0x5B, .kp_8 },          .{ 0x5C, .kp_9 },
        .{ 0x60, .f5 },          .{ 0x61, .f6 },            .{ 0x62, .f7 },            .{ 0x63, .f3 },
        .{ 0x64, .f8 },          .{ 0x65, .f9 },            .{ 0x67, .f11 },           .{ 0x69, .f13 },
        .{ 0x6A, .f16 },         .{ 0x6B, .f14 },           .{ 0x6D, .f10 },           .{ 0x6E, .menu },
        .{ 0x6F, .f12 },         .{ 0x71, .f15 },           .{ 0x72, .insert },        .{ 0x73, .home },
        .{ 0x74, .page_up },     .{ 0x75, .delete },        .{ 0x76, .f4 },            .{ 0x77, .end },
        .{ 0x78, .f2 },          .{ 0x79, .page_down },     .{ 0x7A, .f1 },            .{ 0x7B, .left },
        .{ 0x7C, .right },       .{ 0x7D, .down },          .{ 0x7E, .up },
    }) |entry| table[entry[0]] = entry[1];
    break :codes table;
};

const Flags = darwin.appkit.EventModifierFlags;

/// The modifiers an event's flags hold. A Mac keyboard has no num lock, so it is never held.
pub fn modifiersFromFlags(flags: Flags) Modifiers {
    return .{
        .shift = flags.shift,
        .control = flags.control,
        .alt = flags.option,
        .super = flags.command,
        .caps_lock = flags.caps_lock,
        .num_lock = false,
    };
}

/// Whether a modifier key — one a flags-changed event reports — is held by `flags`: the flag its key
/// sets. Both shifts set one flag, so a shift released while the other is held reads as still held:
/// the key's own state decides then (`Window`'s `flagsChanged`). `null` for a key that is no
/// modifier.
pub fn isModifierHeld(key: Key, flags: Flags) ?bool {
    return switch (key) {
        .left_shift, .right_shift => flags.shift,
        .left_control, .right_control => flags.control,
        .left_alt, .right_alt => flags.option,
        .left_super, .right_super => flags.command,
        .caps_lock => flags.caps_lock,
        else => null,
    };
}

/// Whether a character an input method inserts is text: not a control character and not one of the
/// private-use characters AppKit gives the function keys (U+F700–U+F8FF).
pub fn isText(codepoint: u21) bool {
    if (codepoint < 0x20 or codepoint == 0x7F) return false;
    return !(codepoint >= 0xF700 and codepoint <= 0xF8FF);
}

/// The distance a precise scroll — a trackpad's, in points — is scaled by to read as a wheel's
/// notches, as other window systems report them.
pub const precise_scroll_scale = 0.1;

test "the letters, digits and arrows are where their codes put them" {
    try std.testing.expectEqual(Key.a, keyFromCode(0x00));
    try std.testing.expectEqual(Key.s, keyFromCode(0x01));
    try std.testing.expectEqual(Key.q, keyFromCode(0x0C));
    try std.testing.expectEqual(Key.five, keyFromCode(0x17));
    try std.testing.expectEqual(Key.six, keyFromCode(0x16));
    try std.testing.expectEqual(Key.zero, keyFromCode(0x1D));
    try std.testing.expectEqual(Key.left, keyFromCode(0x7B));
    try std.testing.expectEqual(Key.up, keyFromCode(0x7E));
    try std.testing.expectEqual(Key.backspace, keyFromCode(0x33));
    try std.testing.expectEqual(Key.delete, keyFromCode(0x75));
}

test "a code with no key, or past the table, is unknown" {
    try std.testing.expectEqual(Key.unknown, keyFromCode(0x34));
    try std.testing.expectEqual(Key.unknown, keyFromCode(0x7F));
    try std.testing.expectEqual(Key.unknown, keyFromCode(0x80));
    try std.testing.expectEqual(Key.unknown, keyFromCode(0xFFFF));
}

test "no two codes name one key" {
    var seen: std.EnumSet(Key) = .empty;
    for (codes) |key| {
        if (key == .unknown) continue;
        try std.testing.expect(!seen.contains(key));
        seen.insert(key);
    }
}

test "option is alt and command is super, and caps lock is read" {
    const modifiers = modifiersFromFlags(.{ .option = true, .command = true, .caps_lock = true });
    try std.testing.expectEqual(Modifiers{ .alt = true, .super = true, .caps_lock = true }, modifiers);
    try std.testing.expectEqual(Modifiers{ .shift = true, .control = true }, modifiersFromFlags(.{ .shift = true, .control = true }));
}

test "a modifier key is held by its own flag, and another key is no modifier" {
    try std.testing.expectEqual(true, isModifierHeld(.right_shift, .{ .shift = true }));
    try std.testing.expectEqual(false, isModifierHeld(.left_control, .{ .shift = true }));
    try std.testing.expectEqual(true, isModifierHeld(.left_alt, .{ .option = true }));
    try std.testing.expectEqual(true, isModifierHeld(.right_super, .{ .command = true }));
    try std.testing.expectEqual(null, isModifierHeld(.a, .{ .shift = true }));
}

test "control characters and the function keys' private-use characters are not text" {
    try std.testing.expect(isText('a'));
    try std.testing.expect(isText(0xE9));
    try std.testing.expect(isText(0x1F600));
    try std.testing.expect(!isText('\r'));
    try std.testing.expect(!isText(0x1B));
    try std.testing.expect(!isText(0x7F));
    // NSUpArrowFunctionKey and NSF1FunctionKey.
    try std.testing.expect(!isText(0xF700));
    try std.testing.expect(!isText(0xF704));
    try std.testing.expect(!isText(0xF8FF));
    try std.testing.expect(isText(0xF900));
}
