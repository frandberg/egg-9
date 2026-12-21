//! A figure's silhouettes: parts drawn flat together into one shape, outlined around the whole of it,
//! shaded, edged, toned and shadowed as it says, and composited back among the figure's other parts in
//! its draw order (`src/engine/CLAUDE.md`, the rig's figure). What a rig's groups are drawn as; the
//! renderer names no rig, so its terms are its own: a silhouette of members, each part a member of one
//! or of none.
//!
//! What is here is pure: the settings, where a pose's members fall into runs, and a silhouette's lengths
//! in the output's pixels.

const std = @import("std");
const math = @import("math");
const SpritePass = @import("../SpritePass.zig");

const Affine = SpritePass.Affine;

/// How a figure's silhouette looks: its effects, and its members' own — what of it a pose may change
/// handed with each pose instead (`Pose`, `Membership`).
pub const Silhouette = struct {
    /// What its lengths are in: widths, offsets and distances alike.
    unit: Unit = .figure,
    /// What its light is a direction in (`Pose.toward_light`).
    light_space: LightSpace = .world,
    /// A line `width` out from the whole silhouette; none draws no outline.
    outline: ?Line = null,
    /// The silhouette darkened where it is not itself moved `offset` toward the light; none shades
    /// nothing.
    shade: ?Shade = null,
    /// A line `width` wide on an earlier member where a later member lies within that of it; none
    /// draws no inner edge.
    inner_edge: ?Line = null,
    /// Its members, by the index a part's `Membership.member` names. At most 255.
    members: []const Member,

    /// The widest any effect is drawn, in the output's pixels, whatever a silhouette asks: an outline, an
    /// inner edge, a shade's or a shadow's offset. What each pixel of the effect pass samples around it is
    /// a disc this wide, so a wider one would cost the square of it.
    pub const max_effect_pixels = 8;

    /// What a silhouette's light is a direction in.
    pub const LightSpace = enum {
        /// The world's: a figure turned or mirrored keeps its shade where the scene's light is not.
        world,
        /// The figure's own frame, before its placement: turned and mirrored with the figure, so art
        /// drawn lit from one side and flipped keeps its shade on the side its drawing has it.
        figure,
    };

    /// What a silhouette's lengths are in.
    pub const Unit = enum {
        /// The figure's own frame, world units before its placement: scaled with the figure and the
        /// camera's zoom, as its art is.
        figure,
        /// The output's points: the same on screen at any zoom, `content_scale` pixels a point.
        points,
    };

    pub const Line = struct {
        width: f32,
        /// Linear, straight alpha.
        color: math.Color = .black,
    };

    pub const Shade = struct {
        offset: f32,
        /// From 0 (none) to 1 (black).
        darkness: f32,
    };

    /// What one member adds to its silhouette's look.
    pub const Member = struct {
        /// Its tone (`Membership.tone`) faded in from its part's `Membership.tone_from`: none of it
        /// there, all of it this far away and beyond. `null` tones the member whole.
        tone_distance: ?f32 = null,
        /// Its inner edge faded by how far it is from its part's `Membership.edge_from`, where its pose
        /// says (`Membership.edge_fade`). `null` draws it whole.
        edge_fade: ?Fade = null,
        /// Its silhouette moved `offset` away from the light, darkening the earlier members it falls on,
        /// where its pose says (`Membership.shadow`). `null` casts none.
        shadow: ?Shade = null,
    };

    /// What of a silhouette a pose sets, handed with each (`PartSet.pose`).
    pub const Pose = struct {
        /// The direction toward the light in its `light_space`, unit length: what its shade and its
        /// members' shadows fall away from.
        toward_light: math.Vec2f = .{ .x = -std.math.sqrt1_2, .y = std.math.sqrt1_2 },
    };

    /// None within `near`, all of it from `far` on, eased between.
    pub const Fade = struct {
        near: f32,
        far: f32,
    };

    /// A posed part's place in its figure's silhouettes: which, which member it is, where that member's
    /// fades are measured from in the figure's frame, as its pose placed them, and its look in this pose.
    /// Each member is at most one part of a pose.
    pub const Membership = struct {
        silhouette: u8,
        member: u8,
        /// Its color multiplied by this, faded in by `Member.tone_distance` where it has one.
        tone: f32 = 1,
        /// Whether it draws the inner edge on the earlier members it lies over.
        edge: bool = true,
        /// Whether its inner edge fades by `Member.edge_fade`, where it has one; drawn whole otherwise.
        edge_fade: bool = true,
        /// Whether it casts `Member.shadow`, where it has one.
        shadow: bool = true,
        /// Where `Member.tone_distance` is measured from.
        tone_from: math.Vec2f = .{ .x = 0, .y = 0 },
        /// Where `Member.edge_fade` is measured from.
        edge_from: math.Vec2f = .{ .x = 0, .y = 0 },
    };
};

/// A run of a silhouette's members: posed parts `start` to `end`, next to each other in the draw order
/// with no other part between, ranked `first` to `last` among the silhouette's members — what one
/// composite quad draws, where `start` is drawn.
pub const Run = struct {
    silhouette: u8,
    start: u32,
    end: u32,
    first: u8,
    last: u8,
};

/// Each posed part's rank among its silhouette's members in the draw order, from 1 (0 for a part in
/// none), into `ranks`, and the runs they fall into, in the order they start, into `runs`. `owners` is
/// each posed part's silhouette, or `null` for none: a part of another silhouette ends a run as one in
/// none does. A silhouette holds at most 255 members (`Silhouette.members`), so a rank fits a byte.
pub fn findRuns(owners: []const ?u8, ranks: []u8, runs: *std.ArrayList(Run), allocator: std.mem.Allocator) std.mem.Allocator.Error!void {
    std.debug.assert(ranks.len == owners.len);
    runs.clearRetainingCapacity();
    var counts: [256]u8 = @splat(0);
    for (owners, ranks, 0..) |owner, *rank, index| {
        const silhouette = owner orelse {
            rank.* = 0;
            continue;
        };
        counts[silhouette] += 1;
        rank.* = counts[silhouette];
        const continues = index > 0 and owners[index - 1] == silhouette;
        if (continues) {
            const run = &runs.items[runs.items.len - 1];
            run.end = @intCast(index + 1);
            run.last = rank.*;
        } else try runs.append(allocator, .{ .silhouette = silhouette, .start = @intCast(index), .end = @intCast(index + 1), .first = rank.*, .last = rank.* });
    }
}

/// What `length`, in `unit`, is in the output's pixels: a figure's length through `figure_to_pixels` —
/// its placement and the screen map together — taken by how it scales an area, so a stretched figure's
/// is its mean; a point by `content_scale`.
pub fn measurePixels(length: f32, unit: Silhouette.Unit, figure_to_pixels: Affine, content_scale: f32) f32 {
    return switch (unit) {
        .figure => length * @sqrt(@abs(figure_to_pixels.determinant())),
        .points => length * content_scale,
    };
}

/// `measurePixels`, held to `Silhouette.max_effect_pixels`: what an effect's width or offset is drawn at.
pub fn measureEffectPixels(length: f32, unit: Silhouette.Unit, figure_to_pixels: Affine, content_scale: f32) f32 {
    return @min(measurePixels(length, unit, figure_to_pixels, content_scale), Silhouette.max_effect_pixels);
}

/// `direction` in the world turned into the output's pixels by `screen_map`, unit length — y down —
/// or zero for none.
pub fn turnDirection(direction: math.Vec2f, screen_map: Affine) math.Vec2f {
    const a = screen_map.axes;
    const turned: math.Vec2f = .{ .x = a[0] * direction.x + a[2] * direction.y, .y = a[1] * direction.x + a[3] * direction.y };
    const length = @sqrt(turned.x * turned.x + turned.y * turned.y);
    if (length == 0 or !std.math.isFinite(length)) return .{ .x = 0, .y = 0 };
    return .{ .x = turned.x / length, .y = turned.y / length };
}

test "members next to each other in the draw order are one run, and any other part ends it" {
    var runs: std.ArrayList(Run) = .empty;
    defer runs.deinit(std.testing.allocator);
    // Silhouette 0's members around a part in none, then silhouette 1's between two more of 0's: a
    // part of another silhouette ends a run as one in none does.
    const owners = [_]?u8{ 0, 0, null, 0, 1, 0, 0 };
    var ranks: [owners.len]u8 = undefined;
    try findRuns(&owners, &ranks, &runs, std.testing.allocator);
    try std.testing.expectEqualSlices(u8, &.{ 1, 2, 0, 3, 1, 4, 5 }, &ranks);
    try std.testing.expectEqualSlices(Run, &.{
        .{ .silhouette = 0, .start = 0, .end = 2, .first = 1, .last = 2 },
        .{ .silhouette = 0, .start = 3, .end = 4, .first = 3, .last = 3 },
        .{ .silhouette = 1, .start = 4, .end = 5, .first = 1, .last = 1 },
        .{ .silhouette = 0, .start = 5, .end = 7, .first = 4, .last = 5 },
    }, runs.items);

    // None at all, and every part one run.
    try findRuns(&.{ null, null }, ranks[0..2], &runs, std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 0), runs.items.len);
    try findRuns(&.{ 2, 2, 2 }, ranks[0..3], &runs, std.testing.allocator);
    try std.testing.expectEqualSlices(Run, &.{.{ .silhouette = 2, .start = 0, .end = 3, .first = 1, .last = 3 }}, runs.items);
}

test "a length is in pixels by the figure's scale or the display's, an effect held to its widest, a light turned" {
    // Two pixels a unit, the figure stretched to three times as wide: six pixels a unit across, two up, a mean of √12.
    const figure_to_pixels: Affine = .{ .axes = .{ 6, 0, 0, -2 }, .origin = .{ 0, 0, 0 } };
    try std.testing.expectApproxEqAbs(@as(f32, 2 * @sqrt(12.0)), measurePixels(2, .figure, figure_to_pixels, 1), 1e-5);
    try std.testing.expectEqual(@as(f32, 6), measurePixels(3, .points, figure_to_pixels, 2));
    try std.testing.expectEqual(@as(f32, Silhouette.max_effect_pixels), measureEffectPixels(20, .points, figure_to_pixels, 1));
    try std.testing.expectEqual(@as(f32, 5), measureEffectPixels(5, .points, figure_to_pixels, 1));
    // A light up in the world is up the output, which is y down.
    const toward = turnDirection(.{ .x = 0, .y = 1 }, figure_to_pixels);
    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = -1 }, toward);
}
