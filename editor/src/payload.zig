//! What a drag between the editor's panels carries: an asset from the Assets panel, dropped on the
//! viewport or on an inspector field.
//!
//! **Values, copied.** ImGui copies a payload's bytes when the drag starts, so a payload holds an
//! asset's identity — a `SpriteRef`, a tilemap handle — never a pointer into a panel's state, which
//! may have moved on by the time the drop lands.

const std = @import("std");
const imgui = @import("imgui_integration");

const ig = imgui.ig;

/// An `engine.SpriteRef`: an atlas and a sprite in it.
pub const sprite = "EGG9_SPRITE";
/// An `asset.TilemapHandle`.
pub const tilemap = "EGG9_TILEMAP";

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
    const ref = engine.SpriteRef{ .atlas = try .parse("23d87d0e-cb5a-4e3e-b8c0-63e03bee5ff8"), .name = try .fromText("crate") };
    var buffer: [@sizeOf(engine.SpriteRef) + 1]u8 align(16) = undefined;
    // One byte in: a `u128` read in place there would be misaligned.
    @memcpy(buffer[1..], std.mem.asBytes(&ref));
    const read = decode(engine.SpriteRef, buffer[1..]).?;
    try std.testing.expect(read.atlas.eql(ref.atlas));
    try std.testing.expectEqualStrings("crate", read.name.text());
    // Another kind's bytes, of another size, are not a `SpriteRef`.
    try std.testing.expect(decode(engine.SpriteRef, buffer[1..17]) == null);
}
