//! The viewport's grid: world-aligned lines at the snapping step, thinned as the view zooms out.

const std = @import("std");
const engine = @import("egg-9");

const math = engine.math;

/// Lines closer than this on screen, in ImGui's units, are thinned out.
pub const min_gap = 10;

/// The distance between drawn lines: `step` while lines that far apart are at least `min_gap` apart on
/// screen, else doubled until they are. **Doubled, so every drawn line is still on the step** — a line
/// a moved entity snaps to is always one the grid shows, at any zoom. Never finer than `step`, since a
/// line between steps is a place nothing snaps to.
pub fn findLineGap(step: f32, screen_per_unit: f32) f32 {
    if (!(step > 0) or !(screen_per_unit > 0) or !std.math.isFinite(screen_per_unit)) return step;
    var gap = step;
    // Bounded: 2^40 steps is past any world an editor is zoomed out over.
    for (0..40) |_| {
        if (gap * screen_per_unit >= min_gap) break;
        gap *= 2;
    }
    return gap;
}

/// The lines along one axis of the visible range, as multiples of `gap`: line `i` is at `i · gap`.
/// Indices rather than positions, so the lines land exactly on multiples of the step however far the
/// view has moved, rather than drifting from a running sum.
pub fn findLines(min: f32, max: f32, gap: f32) struct { first: i64, last: i64 } {
    return .{ .first = @intFromFloat(@ceil(min / gap)), .last = @intFromFloat(@floor(max / gap)) };
}

/// `value` on the nearest multiple of `step` — where a dropped entity lands while snapping is on.
pub fn snap(value: f32, step: f32) f32 {
    if (!(step > 0)) return value;
    return @round(value / step) * step;
}

test "lines thin out by doubling until they are far enough apart" {
    // A 0.5 step at 4 points per unit is 2 points apart; doubling three times makes it 16.
    try std.testing.expectEqual(@as(f32, 4), findLineGap(0.5, 4));
    // Zoomed in, the step itself.
    try std.testing.expectEqual(@as(f32, 0.5), findLineGap(0.5, 1000));
    // Every drawn line is still on the step.
    const gap = findLineGap(0.25, 3.3);
    try std.testing.expectEqual(@as(f32, 0), @mod(gap, 0.25));
}

test "the visible lines are every multiple of the gap in range" {
    const range = findLines(-1.2, 2.3, 1);
    try std.testing.expectEqual(@as(i64, -1), range.first);
    try std.testing.expectEqual(@as(i64, 2), range.last);
}

test "a value snaps to the nearest step" {
    try std.testing.expectEqual(@as(f32, 1.5), snap(1.3, 0.5));
    try std.testing.expectEqual(@as(f32, -1.5), snap(-1.3, 0.5));
}
