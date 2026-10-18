//! Typed drag-and-drop payloads: a value of a known type under a kind name, offered by a drag source
//! and accepted by a drop target — an asset dragged from a list onto a view or a field.
//!
//! **Values, copied.** ImGui copies a payload's bytes when the drag starts, so a payload holds an
//! identity — an asset handle, a sprite reference — never a pointer into a panel's state, which may
//! have moved on by the time the drop lands. Kind names are the app's: whoever offers a kind and
//! whoever accepts it agree on one.

const std = @import("std");

const ig = @import("dear_imgui");

/// Make `value` what the drag started on the last item carries. Inside `beginDragDropSource`.
pub fn offer(comptime kind: [:0]const u8, value: anytype) void {
    _ = ig.setDragDropPayload(kind, &value, @sizeOf(@TypeOf(value)), .always);
}

/// What a drag of `kind` dropped on the current target this frame, if one did. Inside
/// `beginDragDropTarget`.
pub fn accept(comptime T: type, comptime kind: [:0]const u8) ?T {
    const payload = ig.acceptDragDropPayload(kind, .{}) orelse return null;
    const data: [*]const u8 = @ptrCast(payload.data orelse return null);
    return decode(T, data[0..@intCast(payload.data_size)]);
}

/// `bytes` as a `T`, or `null` if they are not one's size. Copied out rather than pointed into: ImGui
/// keeps a payload in a byte buffer with no promise of alignment, and a `SpriteRef` holds a `u128`.
pub fn decode(comptime T: type, bytes: []const u8) ?T {
    if (bytes.len != @sizeOf(T)) return null;
    var value: T = undefined;
    @memcpy(std.mem.asBytes(&value), bytes);
    return value;
}

test "a payload is read back from bytes at any alignment" {
    const engine = @import("egg-9");
    const ref = engine.renderer2d.sprite.SpriteRef{ .atlas = try .parse("00000000-0000-4000-8000-0000000000a1"), .name = try .fromText("crate") };
    var buffer: [@sizeOf(engine.renderer2d.sprite.SpriteRef) + 1]u8 align(16) = undefined;
    // One byte in: a `u128` read in place there would be misaligned.
    @memcpy(buffer[1..], std.mem.asBytes(&ref));
    const read = decode(engine.renderer2d.sprite.SpriteRef, buffer[1..]).?;
    try std.testing.expect(read.atlas.eql(ref.atlas));
    try std.testing.expectEqualStrings("crate", read.name.text());
    // Another kind's bytes, of another size, are not a `SpriteRef`.
    try std.testing.expect(decode(engine.renderer2d.sprite.SpriteRef, buffer[1..17]) == null);
}
