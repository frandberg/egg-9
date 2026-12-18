//! Where a voice is heard between the speakers: its gain in each, by its pan or by its place.

const std = @import("std");
const math = @import("math");
const core = @import("core");

const Vector = math.Vector;
const Spatial = core.Audio.Voice.Spatial;

/// A mono voice at `pan`, -1 left to 1 right, by an equal-power law: the left gain cos θ, the right
/// sin θ, θ = (pan + 1)·π/4, so their squares sum to one and the voice is as loud wherever it sits.
pub fn equalPower(pan: f32) [2]f32 {
    const angle = (pan + 1) * std.math.pi / 4;
    return .{ @cos(angle), @sin(angle) };
}

/// A stereo voice at `pan` by balance: the channel away from the pan turned down, linearly to nothing
/// at the far side, the other left as it is — so a stereo voice at 0 is its two channels unchanged.
pub fn balance(pan: f32) [2]f32 {
    return .{ @min(1, 1 - pan), @min(1, 1 + pan) };
}

/// A placed voice's gain in each speaker, heard by `listener` from `position`: attenuated by its
/// distance (`attenuate`) and panned by an equal-power law by how far to the listener's right it is —
/// the cosine of its angle from the listener's right axis, so a voice ahead, behind, above or at the
/// listener is in the middle. The listener's scale is unused.
pub fn placedGains(listener: math.Transform3D, position: math.Vec3f, spatial: Spatial) [2]f32 {
    const relative = listener.rotation.conjugate().rotate(Vector.sub(position, listener.position));
    const distance = Vector.length(relative);
    const pan = if (distance > 0) std.math.clamp(relative.x / distance, -1, 1) else 0;
    const gains = equalPower(pan);
    const gain = attenuate(distance, spatial);
    return .{ gains[0] * gain, gains[1] * gain };
}

/// A voice's gain at `distance` from its listener: 1 within `min_distance`, falling by its rolloff to
/// `max_distance` and held there beyond (`core.Audio.Voice.Rolloff`).
pub fn attenuate(distance: f32, spatial: Spatial) f32 {
    const d = std.math.clamp(distance, spatial.min_distance, spatial.max_distance);
    return switch (spatial.rolloff) {
        .inverse => spatial.min_distance / d,
        .linear => if (spatial.max_distance == spatial.min_distance) 1 else 1 - (d - spatial.min_distance) / (spatial.max_distance - spatial.min_distance),
        .exponential => (spatial.min_distance / d) * (spatial.min_distance / d),
    };
}

test "an equal-power pan keeps the sum of its gains' squares at one, and its ends one side each" {
    for ([_]f32{ -1, -0.6, -0.25, 0, 0.3, 0.75, 1 }) |pan| {
        const gains = equalPower(pan);
        try std.testing.expectApproxEqAbs(1, gains[0] * gains[0] + gains[1] * gains[1], 1e-6);
    }
    try std.testing.expectApproxEqAbs(0, equalPower(1)[0], 1e-7);
    try std.testing.expectApproxEqAbs(0, equalPower(-1)[1], 1e-7);
    // The middle is both at √½: 3 dB down in each, as loud overall.
    try std.testing.expectApproxEqAbs(@sqrt(0.5), equalPower(0)[0], 1e-7);
    try std.testing.expectApproxEqAbs(@sqrt(0.5), equalPower(0)[1], 1e-7);
    // Right of the middle is louder on the right.
    try std.testing.expect(equalPower(0.3)[1] > equalPower(0.3)[0]);
}

test "a balance leaves both channels whole at the middle and silences one at each end" {
    try std.testing.expectEqual([2]f32{ 1, 1 }, balance(0));
    try std.testing.expectEqual([2]f32{ 0, 1 }, balance(1));
    try std.testing.expectEqual([2]f32{ 1, 0 }, balance(-1));
    try std.testing.expectEqual([2]f32{ 0.5, 1 }, balance(0.5));
}

test "attenuation is whole within the near distance, held at the far one, and falls between" {
    for ([_]core.Audio.Voice.Rolloff{ .inverse, .linear, .exponential }) |rolloff| {
        const spatial: Spatial = .{ .min_distance = 2, .max_distance = 50, .rolloff = rolloff };
        try std.testing.expectEqual(1, attenuate(0, spatial));
        try std.testing.expectEqual(1, attenuate(2, spatial));
        // Tight at the near end: past it, quieter at once.
        try std.testing.expect(attenuate(2.01, spatial) < 1);
        // Falling all the way, and never below what it is at the far end.
        const far = attenuate(50, spatial);
        var last: f32 = 1;
        var distance: f32 = 2;
        while (distance <= 50) : (distance += 0.25) {
            const gain = attenuate(distance, spatial);
            try std.testing.expect(gain <= last);
            try std.testing.expect(gain >= far);
            last = gain;
        }
        // Tight at the far end: held there, and still falling just before it.
        try std.testing.expectEqual(far, attenuate(500, spatial));
        try std.testing.expect(attenuate(49.9, spatial) > far);
    }
    // Each curve's far value by its formula: 2/50, nothing, (2/50)².
    try std.testing.expectApproxEqAbs(0.04, attenuate(50, .{ .min_distance = 2, .max_distance = 50, .rolloff = .inverse }), 1e-7);
    try std.testing.expectEqual(0, attenuate(50, .{ .min_distance = 2, .max_distance = 50, .rolloff = .linear }));
    try std.testing.expectApproxEqAbs(0.0016, attenuate(50, .{ .min_distance = 2, .max_distance = 50, .rolloff = .exponential }), 1e-7);
    // And between: twice the near distance is half by the inverse, a quarter by its square.
    try std.testing.expectApproxEqAbs(0.5, attenuate(4, .{ .min_distance = 2, .max_distance = 50, .rolloff = .inverse }), 1e-7);
    try std.testing.expectApproxEqAbs(0.25, attenuate(4, .{ .min_distance = 2, .max_distance = 50, .rolloff = .exponential }), 1e-7);
    try std.testing.expectApproxEqAbs(0.5, attenuate(26, .{ .min_distance = 2, .max_distance = 50, .rolloff = .linear }), 1e-6);
}

test "a range whose near and far distances are one is whole at every distance, by every rolloff" {
    for ([_]core.Audio.Voice.Rolloff{ .inverse, .linear, .exponential }) |rolloff| {
        const spatial: Spatial = .{ .min_distance = 5, .max_distance = 5, .rolloff = rolloff };
        for ([_]f32{ 0, 5, 100 }) |distance| try std.testing.expectEqual(1, attenuate(distance, spatial));
    }
}

test "a voice is heard on the side of the listener it is on, and a turned listener hears it on the other" {
    const spatial: Spatial = .{};
    const right: math.Vec3f = .{ .x = 5, .y = 0, .z = 0 };
    const facing = placedGains(.identity, right, spatial);
    try std.testing.expectApproxEqAbs(0, facing[0], 1e-6);
    try std.testing.expectApproxEqAbs(0.2, facing[1], 1e-6);

    // Turned half round about its up, the listener has the voice on its left.
    const turned: math.Transform3D = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = .fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, std.math.pi) };
    const behind = placedGains(turned, right, spatial);
    try std.testing.expectApproxEqAbs(0.2, behind[0], 1e-6);
    try std.testing.expectApproxEqAbs(0, behind[1], 1e-6);

    // Whichever way the listener is turned, a voice along its right is all in the right ear, one along
    // its left all in the left, and one along its forward in the middle.
    const turns = [_]math.Quat{
        .fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, std.math.pi / 2.0),
        .fromAxisAngle(.{ .x = 0, .y = 0, .z = 1 }, 0.8),
        .fromAxisAngle(.{ .x = 1, .y = 2, .z = -1 }, 2.1),
    };
    for (turns) |rotation| {
        const listener: math.Transform3D = .{ .position = .{ .x = 1, .y = 2, .z = 3 }, .rotation = rotation };
        const on_right = placedGains(listener, listener.apply(.{ .x = 3, .y = 0, .z = 0 }), spatial);
        try std.testing.expectApproxEqAbs(0, on_right[0], 1e-6);
        const on_left = placedGains(listener, listener.apply(.{ .x = -3, .y = 0, .z = 0 }), spatial);
        try std.testing.expectApproxEqAbs(0, on_left[1], 1e-6);
        const in_front = placedGains(listener, listener.apply(.{ .x = 0, .y = 0, .z = 3 }), spatial);
        try std.testing.expectApproxEqAbs(in_front[0], in_front[1], 1e-6);
    }

    // Ahead, it is in the middle; at the listener, in the middle and whole.
    const ahead = placedGains(.identity, .{ .x = 0, .y = 0, .z = 4 }, spatial);
    try std.testing.expectApproxEqAbs(ahead[0], ahead[1], 1e-7);
    try std.testing.expectApproxEqAbs(@sqrt(0.5) / 4.0, ahead[0], 1e-6);
    const here = placedGains(.{ .position = .{ .x = 3, .y = 1, .z = 2 } }, .{ .x = 3, .y = 1, .z = 2 }, spatial);
    try std.testing.expectApproxEqAbs(@sqrt(0.5), here[0], 1e-7);
    try std.testing.expectApproxEqAbs(@sqrt(0.5), here[1], 1e-7);
}

test "a 2D placement is heard as the same layout on a 3D world's ground" {
    // A 2D camera at (3, -2) turned 0.6 radians, and voices about it at z 0; the same layout laid on a
    // 3D world's ground — 2D's x and y its x and z, the camera's up its forward — heard the same.
    const angle = 0.6;
    const listener_2d: math.Transform3D = .fromTransform2D(.{ .position = .{ .x = 3, .y = -2, .z = 0 }, .rotation = angle });
    const listener_3d: math.Transform3D = .{
        .position = .{ .x = 3, .y = 0, .z = -2 },
        .rotation = .fromBasis(
            .{ .x = @cos(angle), .y = 0, .z = @sin(angle) },
            .{ .x = 0, .y = 1, .z = 0 },
            .{ .x = -@sin(angle), .y = 0, .z = @cos(angle) },
        ),
    };
    const spatial: Spatial = .{ .min_distance = 1, .max_distance = 40 };
    for ([_][2]f32{ .{ 10, 1 }, .{ -4, 7 }, .{ 3, -9 }, .{ 3.5, -2 }, .{ -20, -30 } }) |at| {
        const flat = placedGains(listener_2d, .{ .x = at[0], .y = at[1], .z = 0 }, spatial);
        const ground = placedGains(listener_3d, .{ .x = at[0], .y = 0, .z = at[1] }, spatial);
        try std.testing.expectApproxEqAbs(flat[0], ground[0], 1e-6);
        try std.testing.expectApproxEqAbs(flat[1], ground[1], 1e-6);
    }
    // And not because every place sounds alike: the first is right of the camera, the second left.
    const first = placedGains(listener_2d, .{ .x = 10, .y = 1, .z = 0 }, spatial);
    const second = placedGains(listener_2d, .{ .x = -4, .y = 7, .z = 0 }, spatial);
    try std.testing.expect(first[1] > first[0]);
    try std.testing.expect(second[0] > second[1]);
}
