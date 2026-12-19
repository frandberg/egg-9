//! Easing curves: how far along its way something is by how far through its time it is, each from 0 at
//! 0 to 1 at 1 — Robert Penner's family and CSS's cubic Bézier. What every system that eases a value
//! over time asks, written once.

const std = @import("std");

pub fn inQuad(t: f32) f32 {
    return t * t;
}

pub fn outQuad(t: f32) f32 {
    return 1 - (1 - t) * (1 - t);
}

pub fn inOutQuad(t: f32) f32 {
    return if (t < 0.5) 2 * t * t else 1 - 2 * (1 - t) * (1 - t);
}

pub fn inCubic(t: f32) f32 {
    return t * t * t;
}

pub fn outCubic(t: f32) f32 {
    const u = 1 - t;
    return 1 - u * u * u;
}

pub fn inOutCubic(t: f32) f32 {
    if (t < 0.5) return 4 * t * t * t;
    const u = 1 - t;
    return 1 - 4 * u * u * u;
}

/// Penner's back curves at his usual 1.70158, which pass their end — or, going in, their start — by
/// a tenth.
const back: f32 = 1.70158;

pub fn inBack(t: f32) f32 {
    return (back + 1) * t * t * t - back * t * t;
}

pub fn outBack(t: f32) f32 {
    return 1 - inBack(1 - t);
}

pub fn inOutBack(t: f32) f32 {
    const c = back * 1.525;
    if (t < 0.5) return (2 * t) * (2 * t) * ((c + 1) * 2 * t - c) / 2;
    const u = 2 * t - 2;
    return (u * u * ((c + 1) * u + c) + 2) / 2;
}

/// CSS's `cubic-bezier(x1, y1, x2, y2)` at `t`: the curve from (0, 0) to (1, 1) through those control
/// points, read as y at x = `t`. Each x from 0 to 1, so the curve is a function of x; a y past 0 or 1
/// overshoots.
pub fn cubicBezier(x1: f32, y1: f32, x2: f32, y2: f32, t: f32) f32 {
    if (t <= 0) return 0;
    if (t >= 1) return 1;
    // The curve's parameter at x = t: Newton's steps from t, then halving should they stall, as
    // browsers solve it.
    const ax = 3 * x1 - 3 * x2 + 1;
    const bx = 3 * x2 - 6 * x1;
    const cx = 3 * x1;
    var s = t;
    for (0..8) |_| {
        const x = ((ax * s + bx) * s + cx) * s - t;
        if (@abs(x) < 1e-6) return sample(y1, y2, s);
        const slope = (3 * ax * s + 2 * bx) * s + cx;
        if (@abs(slope) < 1e-6) break;
        s -= x / slope;
    }
    var low: f32 = 0;
    var high: f32 = 1;
    s = t;
    for (0..32) |_| {
        const x = ((ax * s + bx) * s + cx) * s;
        if (@abs(x - t) < 1e-6) break;
        if (x < t) low = s else high = s;
        s = (low + high) / 2;
    }
    return sample(y1, y2, s);
}

fn sample(p1: f32, p2: f32, s: f32) f32 {
    const a = 3 * p1 - 3 * p2 + 1;
    const b = 3 * p2 - 6 * p1;
    const c = 3 * p1;
    return ((a * s + b) * s + c) * s;
}

const curves = [_]*const fn (f32) f32{ inQuad, outQuad, inOutQuad, inCubic, outCubic, inOutCubic, inBack, outBack, inOutBack };

test "every curve runs from 0 at 0 to 1 at 1" {
    for (curves) |curve| {
        try std.testing.expectApproxEqAbs(@as(f32, 0), curve(0), 1e-6);
        try std.testing.expectApproxEqAbs(@as(f32, 1), curve(1), 1e-6);
    }
    try std.testing.expectEqual(@as(f32, 0), cubicBezier(0.25, 0.1, 0.25, 1, 0));
    try std.testing.expectEqual(@as(f32, 1), cubicBezier(0.25, 0.1, 0.25, 1, 1));
}

test "the in-out curves are halfway at half time, and a curve going in is its going-out turned round" {
    for ([_]*const fn (f32) f32{ inOutQuad, inOutCubic, inOutBack }) |curve| try std.testing.expectApproxEqAbs(@as(f32, 0.5), curve(0.5), 1e-6);
    for ([_][2]*const fn (f32) f32{ .{ inQuad, outQuad }, .{ inCubic, outCubic }, .{ inBack, outBack } }) |pair| {
        for (0..11) |step| {
            const t = @as(f32, @floatFromInt(step)) / 10;
            try std.testing.expectApproxEqAbs(1 - pair[0](1 - t), pair[1](t), 1e-6);
        }
    }
}

test "the back curves pass their end by a tenth, and the others never leave 0 to 1" {
    var highest: f32 = 0;
    var lowest: f32 = 0;
    for (0..1001) |step| {
        const t = @as(f32, @floatFromInt(step)) / 1000;
        highest = @max(highest, outBack(t));
        lowest = @min(lowest, inBack(t));
        for ([_]*const fn (f32) f32{ inQuad, outQuad, inOutQuad, inCubic, outCubic, inOutCubic }) |curve| {
            try std.testing.expect(curve(t) >= -1e-6 and curve(t) <= 1 + 1e-6);
        }
    }
    try std.testing.expectApproxEqAbs(@as(f32, 1.1), highest, 0.005);
    try std.testing.expectApproxEqAbs(@as(f32, -0.1), lowest, 0.005);
}

test "a cubic Bézier is the straight line on its diagonal, and CSS's ease where browsers put it" {
    for (0..11) |step| {
        const t = @as(f32, @floatFromInt(step)) / 10;
        try std.testing.expectApproxEqAbs(t, cubicBezier(1.0 / 3.0, 1.0 / 3.0, 2.0 / 3.0, 2.0 / 3.0, t), 1e-5);
    }
    // CSS's `ease` at x = 0.5 is 0.8024..., as browsers compute it.
    try std.testing.expectApproxEqAbs(@as(f32, 0.8024), cubicBezier(0.25, 0.1, 0.25, 1, 0.5), 1e-3);
    // Steep control points that stall Newton's steps are still solved, by halving.
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), cubicBezier(0, 0, 1, 1, 0.5), 1e-4);
}
