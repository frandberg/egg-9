//! Which bone a click in the rig view picks: every bone drawn under the cursor — its shape, or the line
//! from its joint to its end — the frontmost first, and a click again where the last one was taking the
//! next of them, so a near limb drawn over a far one never hides it. The Bones list picks any bone too.

const std = @import("std");
const engine = @import("egg-9");

const math = engine.math;

/// A bone as the view shows it, in the rig's space.
pub const Bone = struct {
    start: math.Vec2f,
    end: math.Vec2f,
    /// How far either side of the line between them its shape reaches; 0 for a bone showing none.
    half_width: f32 = 0,
    /// Where its shape is in the draw order, later in front; a bone with none is behind every shape.
    order: i32 = -1,
};

/// The most bones `findUnder` lists.
pub const max_under = 32;

/// How far `point` is from the segment from `a` to `b`.
pub fn measureDistance(point: math.Vec2f, a: math.Vec2f, b: math.Vec2f) f32 {
    const dx = b.x - a.x;
    const dy = b.y - a.y;
    const length_squared = dx * dx + dy * dy;
    const t = if (length_squared > 0) std.math.clamp(((point.x - a.x) * dx + (point.y - a.y) * dy) / length_squared, 0, 1) else 0;
    const nearest: math.Vec2f = .{ .x = a.x + t * dx, .y = a.y + t * dy };
    return std.math.hypot(point.x - nearest.x, point.y - nearest.y);
}

/// Each of `bones` under `point` — within its shape's half width of its line, or within `tolerance`,
/// both in the rig's units — into `under`, the frontmost first and, among bones of one place, the
/// nearest: their indices into `bones`. Past `max_under` the ones farthest back are left out, never the
/// front.
pub fn findUnder(bones: []const Bone, point: math.Vec2f, tolerance: f32, under: *[max_under]usize) []usize {
    const Order = struct {
        bones: []const Bone,
        point: math.Vec2f,
        fn isBefore(order: @This(), a: usize, b: usize) bool {
            const x = order.bones[a];
            const y = order.bones[b];
            if (x.order != y.order) return x.order > y.order;
            return measureDistance(order.point, x.start, x.end) < measureDistance(order.point, y.start, y.end);
        }
    };
    const order: Order = .{ .bones = bones, .point = point };
    var count: usize = 0;
    for (bones, 0..) |bone, index| {
        if (measureDistance(point, bone.start, bone.end) > @max(bone.half_width, tolerance)) continue;
        // Its place in the list as it stands, kept in order, the last dropped when it is full.
        var at = count;
        while (at > 0 and order.isBefore(index, under[at - 1])) at -= 1;
        if (at == max_under) continue;
        const end = @min(count, max_under - 1);
        var move = end;
        while (move > at) : (move -= 1) under[move] = under[move - 1];
        under[at] = index;
        count = @min(count + 1, max_under);
    }
    return under[0..count];
}

/// The bone a click picks among `under`, frontmost first: the next after `current` when the click is
/// again on it — `again`, a click where the last one was — so clicking on one place goes through every
/// bone there in turn; else the frontmost. `null` for a click on nothing.
pub fn cycle(under: []const usize, current: ?usize, again: bool) ?usize {
    if (under.len == 0) return null;
    if (again) if (current) |picked| for (under, 0..) |index, at| {
        if (index == picked) return under[(at + 1) % under.len];
    };
    return under[0];
}

test "every bone under the cursor is listed, the frontmost first, and clicking again goes through them in turn" {
    // A near and a far arm drawn one over the other, and a leg away from both.
    const bones = [_]Bone{
        .{ .start = .{ .x = 0, .y = 0 }, .end = .{ .x = 0, .y = -20 }, .half_width = 5, .order = 0 },
        .{ .start = .{ .x = 0, .y = 0 }, .end = .{ .x = 0, .y = -20 }, .half_width = 5, .order = 3 },
        .{ .start = .{ .x = 30, .y = 0 }, .end = .{ .x = 30, .y = -20 }, .half_width = 5, .order = 1 },
    };
    var under: [max_under]usize = undefined;
    const found = findUnder(&bones, .{ .x = 2, .y = -10 }, 1, &under);
    try std.testing.expectEqualSlices(usize, &.{ 1, 0 }, found);
    // The first click takes the front, the next the one behind it, and the next the front again.
    const first = cycle(found, null, false).?;
    try std.testing.expectEqual(@as(usize, 1), first);
    const second = cycle(found, first, true).?;
    try std.testing.expectEqual(@as(usize, 0), second);
    try std.testing.expectEqual(@as(usize, 1), cycle(found, second, true).?);
    // A click elsewhere starts from the front, whatever was picked.
    try std.testing.expectEqual(@as(usize, 1), cycle(found, second, false).?);
    // Nothing under the cursor picks nothing; the tolerance reaches a bone with no shape.
    try std.testing.expectEqual(@as(?usize, null), cycle(findUnder(&bones, .{ .x = 15, .y = -10 }, 1, &under), first, true));
    const thin = [_]Bone{.{ .start = .{ .x = 0, .y = 0 }, .end = .{ .x = 10, .y = 0 } }};
    try std.testing.expectEqual(@as(usize, 1), findUnder(&thin, .{ .x = 5, .y = 2 }, 3, &under).len);
    try std.testing.expectEqual(@as(usize, 0), findUnder(&thin, .{ .x = 5, .y = 4 }, 3, &under).len);
}

test "more bones under the cursor than are listed keep the frontmost, wherever they are in the rig" {
    var bones: [max_under + 8]Bone = undefined;
    for (&bones, 0..) |*bone, index| bone.* = .{ .start = .{ .x = 0, .y = 0 }, .end = .{ .x = 10, .y = 0 }, .half_width = 2, .order = @intCast(index) };
    var under: [max_under]usize = undefined;
    const found = findUnder(&bones, .{ .x = 5, .y = 0 }, 1, &under);
    try std.testing.expectEqual(@as(usize, max_under), found.len);
    // The last bones of the list are drawn in front: first, in order, and the ones farthest back gone.
    try std.testing.expectEqual(@as(usize, max_under + 7), found[0]);
    try std.testing.expectEqual(@as(usize, 8), found[max_under - 1]);
}
